#Requires -Version 5.1
$script:mpCheckFile=Join-Path $PSScriptRoot 'ArtCraftProviderCheck.ps1'
function MPU-PreferencePath {Join-Path (Split-Path -Parent (MP-SecretPath Gemini)) 'selection.json'}
function MPU-Active($Route){
    if(!$script:mpUi){return ''}
    $row=$script:mpUi.Rows[$Route]
    if(!$row -or $row.Pending -or $row.Failed){return ''}
    $v=$row.Field.Text.Trim()
    if($v -cnotmatch '\A[!-~]{1,500}\z'){return ''}
    if($Route -ceq 'Gemini' -and !$row.Verified){return ''}
    $v
}
function MPU-Wire($Picker){
    $Picker.DrawMode='OwnerDrawFixed';$Picker.ItemHeight=$Picker.Font.Height+6
    $Picker.Tag=@{Last=-1;Changing=$false}
    $Picker.Add_DrawItem({param($sender,$ev)
        if($ev.Index -lt 0){return}
        $item=$sender.Items[$ev.Index]
        $ev.DrawBackground()
        $color=if(!$item.Ready){[Drawing.SystemColors]::GrayText}else{$ev.ForeColor}
        $caption=$item.Label+$(if(!$item.Ready){'  ·  등록 필요'})
        [Windows.Forms.TextRenderer]::DrawText($ev.Graphics,$caption,$ev.Font,$ev.Bounds,$color,([Windows.Forms.TextFormatFlags]::Left -bor [Windows.Forms.TextFormatFlags]::VerticalCenter -bor [Windows.Forms.TextFormatFlags]::EndEllipsis))
        $ev.DrawFocusRectangle()
    })
    $Picker.Add_SelectedIndexChanged({param($sender,$ev)
        $state=$sender.Tag
        if($state.Changing){return}
        if($sender.SelectedItem -and !$sender.SelectedItem.Ready){
            $state.Changing=$true
            try{$sender.SelectedIndex=$state.Last}finally{$state.Changing=$false}
        }else{$state.Last=$sender.SelectedIndex}
    })
    $Picker.Add_KeyDown({param($sender,$ev)
        if($ev.KeyCode -notin 'Up','Down' -or $ev.Alt){return}
        $delta=if($ev.KeyCode -eq 'Up'){-1}else{1}
        $ev.SuppressKeyPress=$true
        for($j=$sender.SelectedIndex+$delta;$j -ge 0 -and $j -lt $sender.Items.Count;$j+=$delta){
            if($sender.Items[$j].Ready){$sender.SelectedIndex=$j;break}
        }
    })
}
function MPU-Refresh([switch]$CheckAccount){
    $ui=$script:mpUi
    if(!$ui -or $ui.Head.IsDisposed){return}
    if($CheckAccount){$ui.Connected=try{[bool](Get-ArtCraftSiwcStatus).Connected}catch{$false}}
    if($claudeCache){Update-ArtCraftCacheUI}
    UR-RefreshAiChoices
    HES-Refresh
}
function MPU-Note($Row,$Text,[bool]$Failed=$false){
    $Row.Status.Text=$Text
    $Row.Status.ForeColor=MAC-ResultColor $(if($Failed){'fail'}elseif($Row.Verified){'ok'}else{'pending'})
    if($script:mpUi.Body.Tag){MAC-Reflow $script:mpUi.Body}
}
function MPU-Stop($Row){
    if($Row.Pending){
        $Row.Timer.Stop()
        $Row.Pending.Pipe.Dispose()
        $Row.Pending=$null
    }
}
function MPU-MergeVerifiedPreference([string]$Vendor,[string]$Model){
    $path=MPU-PreferencePath
    $prefs=[ordered]@{}
    if([IO.File]::Exists($path)){
        if(([IO.FileInfo]::new($path)).Length -gt 64KB){throw 'PROVIDER_PREFS_INVALID'}
        $disk=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path)) -ErrorAction Stop
        if($disk -isnot [pscustomobject]){throw 'PROVIDER_PREFS_INVALID'}
        foreach($p in $disk.PSObject.Properties){$prefs[$p.Name]=$p.Value}
    }
    if([string]$prefs[$Vendor] -cne $Model){
        $prefs[$Vendor]=$Model
        MPU-Write $path ([Text.Encoding]::UTF8.GetBytes(($prefs|ConvertTo-Json -Depth 12 -Compress)))
    }
}
function MPU-SaveVerifiedRow($Row){
    if(!$Row.Verified -or $Row.Vendor -cnotin 'Gemini','Claude'){throw 'VERIFIED_DRAFT_CHANGED'}
    $vendor=[string]$Row.Vendor;$model=[string]$Row.Model.Text
    MP-Assert $vendor $model
    $keyAction=MPU-RememberedAction $Row $vendor
    $changeModel=(!$script:mpUi.SavedPrefs -or $script:mpUi.SavedPrefs[$vendor] -cne $model)
    if($keyAction -cne 'none' -or $changeModel){
        Invoke-ArtCraftApiVaultLock $script:appDir {
            if($keyAction -cne 'none'){APW-KeyStoreAllowed;MPU-UpdateRememberedKey $Row $vendor $keyAction}
            if($changeModel){
                MPU-MergeVerifiedPreference $vendor $model
                $script:mpUi.SavedPrefs[$vendor]=$model
            }
        }
    }
    if($Row.Remember.Checked){'키 저장됨'}elseif($keyAction -ceq 'remove'){'저장된 키 삭제 · 이번 실행에만 사용'}else{'키는 이번 실행에만 사용'}
}
function MPU-Finish($Row){
    $job=$Row.Pending
    if(!$job -or !$job.Async.IsCompleted){return}
    $Row.Timer.Stop()
    $result=$null
    try{$out=$job.Pipe.EndInvoke($job.Async);if($out.Count -eq 1){$result=$out[0]}}catch{}
    finally{MPU-Stop $Row}
    $Row.Field.Enabled=$true;$Row.Test.Enabled=$true;$Row.Model.Enabled=$true
    if($job.Revision -ne $Row.Revision){return}
    $Row.Verified=[bool]$result.Ok;$Row.Failed=!$Row.Verified
    $text=if($result.Text){$result.Text}else{'API 연결 상태를 확인하지 못했습니다.'}
    $saved=$false
    if($Row.Verified){
        try{
            $disposition=MPU-SaveVerifiedRow $Row
            MPU-Note $Row ($text+' · '+$disposition)
            $saved=$true
        }catch{MPU-Note $Row ($text+' · '+(Get-ArtCraftVerifiedSaveFeedback $_)) $true}
    }else{MPU-Note $Row $text $true}
    MPU-Refresh
    if($job.SaveAfter){
        if($saved -and $script:mrSettingKey -eq 'Account'){Save-ArtCraftSettingsUi}
        else{MAC-Result Save fail '전체 설정은 저장하지 않았습니다. 해당 API 카드의 확인 결과를 보세요.'}
    }
}
function MPU-Start($Row){
    if($Row.Pending -or $Row.Authorizing){return}
    $v=$Row.Field.Text.Trim()
    $Row.Dirty=$false
    if(!$v -or $v -cnotmatch '\A[!-~]{1,500}\z'){MPU-Note $Row '공백 없이 API 키를 입력하세요.' $true;return}
    if($Row.Vendor -ceq 'Gemini'){
        $Row.Authorizing=$true
        $revision=$Row.Revision
        try{$approved=APW-Confirm ($Row.Field.FindForm()) 'Gemini 연결 확인: Neon에 유료 테스트를 1회 보냅니다.'}
        finally{$Row.Authorizing=$false}
        if(!$approved -or $revision -ne $Row.Revision){
            $Row.Verified=$false;$Row.Failed=$true
            if($Row.Field.Text.Trim()){MPU-Note $Row '유료 연결 확인을 보내지 않았어요.' $true}
            return
        }
    }
    $pipe=[PowerShell]::Create()
    try{
        $task={param($file,$vendor,$secret,$slug)
            . $file
            MPC-Probe $vendor $secret $slug
        }
        [void]$pipe.AddScript($task.ToString()).AddArgument($script:mpCheckFile).AddArgument($Row.Vendor).AddArgument($v).AddArgument($Row.Model.Text)
        $Row.Pending=@{Pipe=$pipe;Async=$pipe.BeginInvoke();Revision=$Row.Revision;SaveAfter=$false}
        $Row.Field.Enabled=$false;$Row.Test.Enabled=$false;$Row.Model.Enabled=$false
        MPU-Note $Row '연결 확인 중…'
        $Row.Timer.Start()
    }catch{
        $pipe.Dispose();$Row.Pending=$null;$Row.Failed=$true
        $Row.Field.Enabled=$true;$Row.Test.Enabled=$true;$Row.Model.Enabled=$true
        MPU-Note $Row '연결 확인을 시작하지 못했습니다.' $true
    }
    MPU-Refresh
}
function MPU-AllowSave {
    $row=$script:mpUi.Rows.Gemini
    if(!$row){return $true}
    if($row.Dirty -and $row.Field.Text.Trim()){MPU-Start $row}
    if($row.Pending){$row.Pending.SaveAfter=$true;MAC-Result Save pending 'Neon 확인 후 저장합니다.';return $false}
    if($row.Field.Text.Trim() -and !$row.Verified -and ($row.Revision -or $row.Failed)){
        MAC-Result Save fail 'Gemini 키를 확인하거나 비운 후 저장하세요.';return $false
    }
    if($script:mpUi.Rows.Claude.Pending){MAC-Result Save pending 'Claude 확인 후 다시 저장하세요.';return $false}
    return $true
}
function MPU-Write($Path,[byte[]]$Bytes){
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    Write-ArtCraftAtomicSettingsFile $Path $Bytes
}
function MPU-Preferences($Ui){
    [ordered]@{Route=[string]$Ui.Desired;Gemini=[string]$Ui.Rows.Gemini.Model.Text;Claude=[string]$Ui.Rows.Claude.Model.Text}
}
function MPU-RememberedAction($Row,[string]$Vendor){
    if(!$Row){return 'none'}
    $value=$Row.Field.Text.Trim()
    if(!$Row.Remember.Checked -or !$value){
        # An empty, unused row has nothing to delete. Leave unreadable, untouched storage alone.
        if($Row.StoredIdentity){return 'remove'}
        return 'none'
    }
    if($Vendor -ceq 'Gemini' -and !$Row.Verified){return 'none'}
    if($Row.StoredIdentity -and $Row.StoredIdentity -ceq (Get-ArtCraftKeyIdentity $value)){return 'none'}
    'store'
}
function MPU-NeedsVaultWrite {
    if(!$script:mpUi){return $false}
    foreach($vendor in 'Gemini','Claude'){
        if((MPU-RememberedAction $script:mpUi.Rows[$vendor] $vendor) -cne 'none'){return $true}
    }
    $false
}
function MPU-UpdateRememberedKey($Row,[string]$Vendor,[string]$Action){
    if($Action -ceq 'none'){return}
    $path=MP-SecretPath $Vendor
    if($Action -ceq 'remove'){
        [IO.File]::Delete($path)
        $Row.StoredIdentity=''
        return
    }
    $value=$Row.Field.Text.Trim()
    if($value -cnotmatch '\A[!-~]{1,500}\z'){throw 'VAULT_INVALID_KEY'}
    $identity=Get-ArtCraftKeyIdentity $value
    if($Vendor -ceq 'Gemini'){$value="neon-verified-v1 "+$value}
    $bytes=[Text.Encoding]::UTF8.GetBytes($value)
    try{
        $data=[Security.Cryptography.ProtectedData]::Protect($bytes,[Text.Encoding]::UTF8.GetBytes("ArtCraft.$Vendor"),'CurrentUser')
        MPU-Write $path $data
        $Row.StoredIdentity=$identity
        $Row.Unreadable=$false
    }finally{[Array]::Clear($bytes,0,$bytes.Length)}
}
function MPU-Save {
    $u=$script:mpUi
    if(!$u){return}
    $prefs=MPU-Preferences $u
    $actions=[ordered]@{}
    foreach($vendor in 'Gemini','Claude'){
        $actions[$vendor]=MPU-RememberedAction $u.Rows[$vendor] $vendor
        if($u.SavedPrefs -and $prefs[$vendor] -cne $u.SavedPrefs[$vendor]){MP-Assert $vendor $prefs[$vendor]}
    }
    if(@($actions.Values|Where-Object {$_ -cne 'none'}).Count){
        APW-KeyStoreAllowed
        foreach($vendor in $actions.Keys){
            if($actions[$vendor] -cne 'none'){MPU-UpdateRememberedKey $u.Rows[$vendor] $vendor $actions[$vendor]}
        }
    }
    if($u.SavedPrefs -and ($prefs.Route -cne $u.SavedPrefs.Route -or $prefs.Gemini -cne $u.SavedPrefs.Gemini -or $prefs.Claude -cne $u.SavedPrefs.Claude)){
        MPU-Write (MPU-PreferencePath) ([Text.Encoding]::UTF8.GetBytes(($prefs|ConvertTo-Json -Compress)))
        $u.SavedPrefs=$prefs
    }
}
function MPU-Card($Surface,$Vendor,$Prefs){
    $field=[Windows.Forms.TextBox]::new();$field.UseSystemPasswordChar=$true;$field.Name=$Vendor+'Key'
    $remember=[Windows.Forms.CheckBox]::new();$remember.Text='이 PC에 API 키 암호화 저장';$remember.Name=$Vendor+'Remember'
    $link=[Windows.Forms.LinkLabel]::new();$link.Text='API 키 발급 안내 ↗'
    $link.Tag=if($Vendor -ceq 'Gemini'){'https://ai.google.dev/gemini-api/docs/api-key'}else{'https://platform.claude.com/docs/ko/get-started#create-an-api-key'}
    $link.Add_LinkClicked({param($sender,$ev);try{Start-Process -FilePath $sender.Tag -ErrorAction Stop}catch{$settingsStatus.Text='브라우저를 확인하세요.'}})
    $models=[Windows.Forms.ComboBox]::new();$models.DropDownStyle='DropDownList';$models.Name=$Vendor+'Model'
    $models.Items.AddRange([object[]]@(MP-Models $Vendor));$models.SelectedIndex=0
    if($models.Items.Contains([string]$Prefs.$Vendor)){$models.SelectedItem=[string]$Prefs.$Vendor}
    $test=[Windows.Forms.Button]::new();$test.Text=if($Vendor -eq 'Gemini'){'연결 확인·저장 (Neon 테스트)'}else{'연결 확인·저장 (모델 조회)'}
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=140
    $status=MAC-Text '키를 입력하세요.';$status.Name=$Vendor+'ApiTestResult'
    $row=@{Vendor=$Vendor;Field=$field;Model=$models;Test=$test;Timer=$timer;Status=$status;Remember=$remember;Revision=0;Verified=$false;Failed=$false;Dirty=$false;StoredIdentity=''}
    $script:mpUi.Rows[$Vendor]=$row
    try{
        $stored=if(!$QuestionFirstSmoke -and !$SmokeTest){MP-Key $Vendor}
        if($stored){
            if($Vendor -eq 'Gemini' -and $stored.StartsWith('neon-verified-v1 ')){$row.Verified=$true;$stored=$stored.Substring(17)}
            $field.Text=$stored;$remember.Checked=$true;$row.StoredIdentity=Get-ArtCraftKeyIdentity $stored
            $status.Text=if($Vendor -eq 'Claude'){'키 저장됨 · 서버 미확인'}elseif($row.Verified){'Neon 테스트 통과 이력 있음'}else{'기존 키 · Neon 테스트가 필요합니다.'}
        }
    }catch{$row.Unreadable=$true;$status.Text='저장된 키를 읽지 못했습니다. 다시 입력하세요.'}
    $field.Tag=$row;$test.Tag=$row;$timer.Tag=$row;$models.Tag=$row
    $field.Add_TextChanged({param($sender,$ev)
        $r=$sender.Tag;$r.Revision++;$r.Verified=$false;$r.Failed=$false;$r.Dirty=$true
        MPU-Note $r $(if($sender.Text.Trim()){'새 키 · 연결 미확인'}elseif($r.StoredIdentity){'키를 비웠어요. 저장하면 기존 키가 삭제됩니다.'}else{'키 미등록 · 설정하지 않아도 됩니다.'})
        MPU-Refresh
    })
    if($Vendor -eq 'Gemini'){
        $field.Add_Leave({param($sender,$ev);if($sender.Tag.Dirty -and $sender.Text.Trim() -and !(APW-NeedsPrompt)){MPU-Start $sender.Tag}})
        $field.Add_KeyDown({param($sender,$ev);if($ev.KeyCode -eq 'Enter'){$ev.SuppressKeyPress=$true;MPU-Start $sender.Tag}})
    }else{
        $models.Add_SelectedIndexChanged({param($sender,$ev);$sender.Tag.Failed=$false;$sender.Tag.Verified=$false;MPU-Note $sender.Tag '선택한 모델 미확인';MPU-Refresh})
    }
    $timer.Add_Tick({param($sender,$ev);MPU-Finish $sender.Tag})
    $test.Add_Click({param($sender,$ev);MPU-Start $sender.Tag})
    $test.Add_Disposed({param($sender,$ev);MPU-Stop $sender.Tag;$sender.Tag.Timer.Dispose()})
    $rows=@(
        (MAC-Row Text (MAC-Text 'API 키'))
        (MAC-Row Field $field)
        (MAC-Row Actions @($remember,$link))
        (MAC-Row Text (MAC-Text '기본 모델'))
        (MAC-Row Field $models)
        (MAC-Row Feedback @($test,$status))
    )
    if($Vendor -eq 'Gemini'){
        $rows+=@(MAC-Row Text (MAC-Text '연결 확인은 Neon에 유료 테스트 질문 1건을 보냅니다. 요청 비밀번호를 켠 경우 자동 확인하지 않습니다. 무료 등급은 입력이 학습에 사용될 수 있어 허용하지 않습니다.'))
    }else{
        $rows+=@(MAC-Row Text (MAC-Text 'Fable은 기본적으로 30일 데이터 보관이 필요합니다. 이 앱은 조직별 예외 계약을 확인할 수 없어 공사자료 보호를 위해 제외합니다.'))
    }
    MAC-Card $Surface ("ArtCraft"+$Vendor+"ApiCard") ("$Vendor API") $rows
}

# Per-user compatibility entries. This editor stores model IDs only and never calls an API.
function MPU-WriteManualModels($Values){
    $payload=[ordered]@{Schema='artcraft.api-manual-models.v1'}
    foreach($route in 'ApiKey','Gemini','Claude'){
        $id=$Values[$route]
        if(!$id){continue}
        if($id -isnot [string] -or !(MP-TestManualModel $route $id)){throw 'INVALID_MANUAL_MODEL_ID'}
        $payload[$route]=$id
    }
    MPU-Write (MP-ManualModelPath) ([Text.Encoding]::UTF8.GetBytes(($payload|ConvertTo-Json -Compress)))
}
function MPU-ManualLink([string]$Caption,[string]$Url){
    $link=[Windows.Forms.LinkLabel]::new();$link.Text=$Caption;$link.Tag=$Url
    $link.AutoSize=$true;$link.Margin=[Windows.Forms.Padding]::new(0,4,18,0)
    $link.Add_LinkClicked({param($sender,$ev)
        try{Start-Process -FilePath $sender.Tag -ErrorAction Stop}
        catch{[void][Windows.Forms.MessageBox]::Show($sender.FindForm(),'공식 페이지를 열지 못했습니다. 기본 브라우저를 확인하세요.','링크 열기')}
    })
    return ,$link
}
# Dialog state belongs to each WinForms control; a dynamic GetNewClosure module cannot resolve the app's script-local helpers.
function MPU-FitManualModels($Panel){
    $s=$Panel.Tag
    if(!$s -or $s.Sizing){return}
    $s.Sizing=$true
    $Panel.SuspendLayout()
    try{
        $w=[Math]::Max(320,$Panel.ClientSize.Width-$Panel.Padding.Horizontal-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth-8)
        foreach($label in $s.Labels){$label.Size=[Drawing.Size]::new($w,(MRG-TextHeight $label $w))}
        foreach($field in $s.Fields.Values){$field.Width=$w}
        foreach($linkPanel in $s.Panels){$linkPanel.MaximumSize=[Drawing.Size]::new($w,0)}
    }finally{
        $Panel.ResumeLayout($true)
        $s.Sizing=$false
    }
}
function MPU-SaveManualModelFields($State){
    $values=@{}
    foreach($r in $State.Rows){
        $field=$State.Fields[$r.Key];$id=$field.Text.Trim()
        if($id -and !(MP-TestManualModel $r.Key $id)){
            [void][Windows.Forms.MessageBox]::Show($State.Dialog,($r.Title+' 모델 ID가 지원되는 형식이 아닙니다. 공식 목록의 API 모델 ID를 확인하세요. 제한된 모델은 추가할 수 없습니다.'),'모델 ID 확인',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)
            [void]$field.Focus();return
        }
        $values[$r.Key]=$id
    }
    try{MPU-WriteManualModels $values;$State.Dialog.DialogResult=[Windows.Forms.DialogResult]::OK}
    catch{MAC-Result Advanced fail '수동 모델 설정을 저장하지 못했어요.';[void][Windows.Forms.MessageBox]::Show($State.Dialog,'수동 모델을 저장하지 못했습니다. 기존 설정은 그대로 유지됩니다.','저장 실패')}
}

function MPU-EditManualModels($Owner){
    if(!$Owner){return}
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Name='ArtCraftApiManualModelDialog';$dlg.Text='고급 설정: API 모델 ID 수동 등록'
        $dlg.Font=$Owner.Font;$dlg.StartPosition='CenterParent';$dlg.ShowInTaskbar=$false
        $dlg.MinimizeBox=$false;$dlg.MaximizeBox=$false
        $dlg.ClientSize=[Drawing.Size]::new(700,558);$dlg.MinimumSize=[Drawing.Size]::new(640,420)
        $main=[Windows.Forms.FlowLayoutPanel]::new();$main.Dock='Fill';$main.FlowDirection='TopDown'
        $main.WrapContents=$false;$main.AutoScroll=$true;$main.Padding=[Windows.Forms.Padding]::new(16,12,16,12)
        $footer=[Windows.Forms.FlowLayoutPanel]::new();$footer.Dock='Bottom';$footer.FlowDirection='RightToLeft'
        $footer.Padding=[Windows.Forms.Padding]::new(10,8,10,8);$footer.Height=[Math]::Max(54,($dlg.Font.Height+34))
        $dlg.Controls.Add($main);$dlg.Controls.Add($footer)
        $title=MAC-Text '⚠ 중요: 외부 AI 서비스의 개인정보·자료 처리 조건 확인'
        $title.ForeColor=[Drawing.Color]::Firebrick;$title.Font=[Drawing.Font]::new($dlg.Font.FontFamily,[single]($dlg.Font.Size+3),[Drawing.FontStyle]::Bold)
        $warning=MAC-Text '질문과 선택된 근거가 해당 API 서비스로 전송될 수 있습니다. 소속 기관의 외부 전송 기준과 서비스별 학습 활용, 데이터 보관, 처리 위치 및 접근 조건을 먼저 확인하세요. 기관이 허용하지 않은 자료는 보내지 마세요.'
        $warning.Font=[Drawing.Font]::new($dlg.Font,[Drawing.FontStyle]::Bold);$warning.ForeColor=[Drawing.Color]::Firebrick
        $intro=MAC-Text '앱 목록보다 새 모델이 먼저 나왔을 때만 공식 API 모델 ID를 넣으세요. 저장 후 채팅의 해당 서비스 목록에 추가되며 기본 모델을 덮어쓰지 않습니다. 미등록 요금은 전송 전 별도 확인을 받으며, 예상액이 필요한 자료분석에서는 선택할 수 없습니다. PDF 페이지용 모델은 기존 분류별 선택을 유지합니다.'
        $main.Controls.AddRange([Windows.Forms.Control[]]@($title,$warning,$intro))
        $rows=@(
            @{Key='ApiKey';Title='OpenAI API';Example='gpt-…';Models='https://developers.openai.com/ko-KR/api/docs/models';Terms='https://openai.com/ko-KR/policies/services-agreement/';Data='https://developers.openai.com/ko-KR/api/docs/guides/your-data'},
            @{Key='Gemini';Title='Google Gemini API';Example='gemini-…';Models='https://ai.google.dev/gemini-api/docs/models?hl=ko';Terms='https://ai.google.dev/gemini-api/terms?hl=ko'},
            @{Key='Claude';Title='Anthropic Claude API';Example='claude-…';Models='https://platform.claude.com/docs/ko/models/overview';Terms='https://www.anthropic.com/legal/commercial-terms';TermsEn=$true;Data='https://platform.claude.com/docs/ko/manage-claude/api-and-data-retention'}
        )
        $stored=MP-ManualModels
        $fields=@{};$labels=@($title,$warning,$intro);$panels=@()
        foreach($r in $rows){
            $label=MAC-Text ($r.Title+' · 모델 ID ('+$r.Example+')')
            $labels+=@($label);$main.Controls.Add($label)
            $field=[Windows.Forms.TextBox]::new();$field.Name='ArtCraftManualModel'+$r.Key;$field.AccessibleName=$r.Title+' 모델 ID'
            $field.MaxLength=96;$field.Text=[string]$stored[$r.Key]
            $fields[$r.Key]=$field;$main.Controls.Add($field)
            $links=[Windows.Forms.FlowLayoutPanel]::new();$links.AutoSize=$true;$links.AutoSizeMode='GrowAndShrink'
            $links.WrapContents=$true;$links.Margin=[Windows.Forms.Padding]::new(3,0,3,7)
            $links.Controls.Add((MPU-ManualLink '공식 API 모델 목록 ↗' $r.Models))
            $links.Controls.Add((MPU-ManualLink $(if($r.TermsEn){'API 서비스 약관 (영문) ↗'}else{'API 서비스 약관 ↗'}) $r.Terms))
            if($r.Data){$links.Controls.Add((MPU-ManualLink 'API 데이터 처리 안내 ↗' $r.Data))}
            $panels+=@($links);$main.Controls.Add($links)
        }
        $help=MAC-Text '비워 두고 저장하면 등록이 해제됩니다. 저장은 연결 또는 사용 가능 여부를 검사하지 않습니다. 채팅에서 쓰려면 모델이 해당 API의 이미지 입력·도구 호출을 지원해야 합니다.'
        $labels+=@($help);$main.Controls.Add($help)
        $state=@{Dialog=$dlg;Rows=$rows;Fields=$fields;Labels=$labels;Panels=$panels;Sizing=$false}
        $main.Tag=$state
        $main.Add_ClientSizeChanged({param($sender,$ev);MPU-FitManualModels $sender})
        $save=[Windows.Forms.Button]::new();$save.AutoSize=$true;$save.Text='저장';$save.Name='ArtCraftManualModelSave';$save.Tag=$state
        $cancel=[Windows.Forms.Button]::new();$cancel.AutoSize=$true;$cancel.Text='취소';$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel
        $footer.Controls.AddRange([Windows.Forms.Control[]]@($save,$cancel));$dlg.CancelButton=$cancel
        $save.Add_Click({param($sender,$ev);MPU-SaveManualModelFields $sender.Tag})
        MPU-FitManualModels $main
        if($dlg.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK){MPU-Refresh;MAC-Result Advanced ok '수동 모델 설정을 저장했어요.'}
    }finally{$dlg.Dispose()}
}
