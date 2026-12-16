#Requires -Version 5.1
function Read-ArtCraftChecklistRows($InputRows) {
    $seen=@{}
    foreach($r in @($InputRows|Where-Object { $_ })){
        $id=[string]$r.Id;$label=([string]$r.Label).Trim()
        if($id -cnotmatch '^[a-z][a-z0-9_-]{0,40}$' -or $seen.ContainsKey($id) -or !$label -or $label.Length -gt 200 -or $label -match '[\r\n\x00-\x1f]'){throw '체크리스트 항목 형식을 확인하세요.'}
        $seen[$id]=$true
        if($seen.Count -gt 60){throw '체크리스트는 60개 항목까지 저장할 수 있습니다.'}
        $url=[string]$r.Url;$cite=[string]$r.Citation
        if($url -and ($url -cnotmatch '^https://www\.law\.go\.kr/LSW/lsEfInfoP\.do\?lsiSeq=[1-9][0-9]{0,10}$' -or !$cite -or $cite.Length -gt 220 -or $cite -match '[\r\n\x00-\x1f]')){throw '법령 근거 주소를 확인하세요.'}
        [pscustomobject]@{Id=$id;Label=$label;Url=$url;Citation=$(if($url){$cite}else{''})}
    }
}
function Get-ArtCraftPresetPath {
    Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'ArtCraft\Checklist\presets.json'
}
function Read-ArtCraftChecklistPresets([string]$Path=(Get-ArtCraftPresetPath)){
    $d=AP-Read $Path 2097152
    if(!$d){return}
    if($d.Schema -cne 'artcraft-personal-checklists.v1'){throw '내 프리셋 파일 형식을 확인하세요.'}
    $names=@{}
    foreach($p in @($d.Presets|Where-Object {$_})){
        $n=([string]$p.Name).Trim()
        if(!$n -or $n.Length -gt 60 -or $n -match '[\r\n\x00-\x1f]' -or $names.ContainsKey($n)){throw '내 프리셋 이름을 확인하세요.'}
        $names[$n]=$true
        if($names.Count -gt 30){throw '내 프리셋은 30개까지 보관할 수 있습니다.'}
        [pscustomobject]@{Name=$n;Rows=@(Read-ArtCraftChecklistRows $p.Rows)}
    }
}
function Save-ArtCraftChecklistPreset([string]$Name,$Rows,[string]$Path=(Get-ArtCraftPresetPath)){
    $Name=$Name.Trim()
    if(!$Name -or $Name.Length -gt 60 -or $Name -match '[\r\n\x00-\x1f]'){throw '프리셋 이름을 1~60자로 입력하세요.'}
    $old=@(Read-ArtCraftChecklistPresets $Path)
    $next=@($old|Where-Object {$_.Name -ine $Name})
    if($next.Count -ge 30){throw '내 프리셋은 30개까지 보관할 수 있습니다.'}
    $next+=@([pscustomobject]@{Name=$Name;Rows=@(Read-ArtCraftChecklistRows $Rows)})
    AP-Write $Path ([ordered]@{Schema='artcraft-personal-checklists.v1';Presets=$next})
}
function Get-ArtCraftChecklistLawIntent([string]$Question,[string]$PreviousTitle){
    $q=$Question.Trim()
    $intent=Get-ArtCraftReviewIntent $q
    if($intent.Historical){return $intent}
    if(-not $intent.Title -and $q -match '^[가-힣A-Za-z0-9 ()·ㆍ의]{2,100}(?:법|시행령|시행규칙|조례|규정|훈령|예규|고시)$'){$intent.Title=$q}
    if(-not $intent.Title -and $PreviousTitle -and $q -match '^(?:(?:그\s*법령|그\s*법|같은\s*법)(?:의)?\s*)?제\s*[0-9]{1,4}\s*조(?:\s*의\s*[0-9]{1,2})?(?:\s*(?:원문|보여줘|는\?|도|도\s*보여줘))?[?.]?$'){$intent.Title=$PreviousTitle}
    $intent
}
function Show-ArtCraftChecklistEditor {
    if(!$script:managedProject -or $script:artHome.Damaged -or $script:job -or $script:agentRun){return}
    $project=$script:managedProject;$setup=Read-ArtCraftHomeSetup $project
    $dlg=[Windows.Forms.Form]::new()
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=100
    try{
        $dlg.Text='체크리스트 편집';$dlg.Name='ArtCraftChecklistEditor';$dlg.StartPosition='CenterParent';$dlg.Size=[Drawing.Size]::new(880,610);$dlg.MinimumSize=[Drawing.Size]::new(630,450);$dlg.Font=$f.Font
        $split=[Windows.Forms.TableLayoutPanel]::new();$split.Dock='Fill';$split.ColumnCount=2;$split.RowCount=1;$split.Padding=[Windows.Forms.Padding]::new(10)
        [void]$split.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',46));[void]$split.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',54))
        [void]$split.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100));$dlg.Controls.Add($split)
        function New-ACEditorColumn($i){
            $p=[Windows.Forms.TableLayoutPanel]::new();$p.ColumnCount=1;$p.Dock='Fill';$split.Controls.Add($p,$i,0);$p
        }
        function Add-ACEditorRow($p,$c,[switch]$Grow){
            $c.Dock='Fill'
            if($Grow){[void]$p.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))}
            else{[void]$p.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))}
            $p.Controls.Add($c,0,$p.RowCount);$p.RowCount++
        }
        function New-ACEditorLabel([string]$s){$l=[Windows.Forms.Label]::new();$l.AutoSize=$true;$l.Text=$s;$l}
        function New-ACEditorBar($p){
            $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.AutoSize=$true;$bar.WrapContents=$true;Add-ACEditorRow $p $bar;$bar
        }
        $l=New-ACEditorColumn 0;$r=New-ACEditorColumn 1
        Add-ACEditorRow $l (New-ACEditorLabel '내 프리셋 · 이 공사와 따로 보관됩니다.')
        $presets=[Windows.Forms.ComboBox]::new();$presets.Name='ArtCraftPresetList';$presets.DropDownStyle='DropDownList';$presets.DisplayMember='Name';Add-ACEditorRow $l $presets
        $presetBar=New-ACEditorBar $l;$load=Add-Button $presetBar '불러오기';$blank=Add-Button $presetBar '빈 목록';$save=Add-Button $presetBar '내 프리셋 저장'
        $name=[Windows.Forms.TextBox]::new();$name.MaxLength=60;$name.AccessibleName='프리셋 이름';Add-ACEditorRow $l (New-ACEditorLabel '프리셋 이름');Add-ACEditorRow $l $name
        Add-ACEditorRow $l (New-ACEditorLabel '편집 중인 항목')
        $rows=[Windows.Forms.ListBox]::new();$rows.Name='ArtCraftChecklistRows';$rows.DisplayMember='Label';$rows.IntegralHeight=$false;Add-ACEditorRow $l $rows -Grow
        $rowText=[Windows.Forms.TextBox]::new();$rowText.MaxLength=200;$rowText.AccessibleName='체크리스트 항목';Add-ACEditorRow $l $rowText
        $editBar=New-ACEditorBar $l;$add=Add-Button $editBar '항목 추가';$edit=Add-Button $editBar '선택 수정';$remove=Add-Button $editBar '선택 제거'
        $applyBar=New-ACEditorBar $l;$apply=Add-Button $applyBar '이 공사에 적용';$cancel=Add-Button $applyBar '닫기'
        $msg=New-ACEditorLabel '';Add-ACEditorRow $l $msg
        Add-ACEditorRow $r (New-ACEditorLabel '법령 대화 · 국가법령정보센터 현행 원문')
        $chat=[Windows.Forms.RichTextBox]::new();$chat.Name='ArtCraftChecklistLawChat';$chat.ReadOnly=$true;$chat.DetectUrls=$false;Add-ACEditorRow $r $chat -Grow
        $result=[Windows.Forms.ComboBox]::new();$result.Name='ArtCraftChecklistLawResult';$result.DropDownStyle='DropDownList';$result.DisplayMember='Citation';Add-ACEditorRow $r $result
        $ask=[Windows.Forms.TextBox]::new();$ask.Name='ArtCraftChecklistLawQuestion';$ask.MaxLength=320;$ask.AccessibleName='법령에 질문';Add-ACEditorRow $r $ask
        $lawBar=New-ACEditorBar $r;$send=Add-Button $lawBar '질문 보내기';$link=Add-Button $lawBar '공식 원문 열기';$link.ForeColor=[Drawing.Color]::RoyalBlue;$use=Add-Button $lawBar '근거 붙여 항목 추가'
        $ctx=[pscustomobject]@{Dialog=$dlg;Rows=$rows;Presets=$presets;Project=$project;Name=$name;Text=$rowText;Msg=$msg;Chat=$chat;Ask=$ask;Result=$result;Send=$send;Timer=$timer;Worker=$null;Async=$null;Title='';LawPath=(Join-Path $PSScriptRoot 'ArtCraftLaw.ps1');Dirty=$false}
        $script:ckEditor=$ctx
        foreach($row in $setup.Rows){[void]$rows.Items.Add($row)}
        foreach($p in @(Read-ArtCraftChecklistPresets)){[void]$presets.Items.Add($p)}
        $chat.Text="법령명과 조문을 질문하세요. 예: 건축법 제22조. 이어서 '제23조도'처럼 물어볼 수 있습니다.`r`n확인된 원문만 표시합니다. 항목 문구는 왼쪽에서 직접 적어 주세요.`r`n질문 전체나 첨부파일은 보내지 않습니다."
        $rows.Add_SelectedIndexChanged({$c=$script:ckEditor;if($c.Rows.SelectedItem){$c.Text.Text=$c.Rows.SelectedItem.Label}})
        $load.Add_Click({
            $c=$script:ckEditor;if(!$c.Presets.SelectedItem){return}
            if($c.Dirty -and [Windows.Forms.MessageBox]::Show($c.Dialog,'편집 중인 목록을 바꿀까요?','프리셋 불러오기','YesNo') -ne 'Yes'){return}
            $p=$c.Presets.SelectedItem;$c.Rows.Items.Clear()
            foreach($row in @(Read-ArtCraftChecklistRows $p.Rows)){[void]$c.Rows.Items.Add($row)}
            $c.Name.Text=$p.Name;$c.Text.Clear();$c.Dirty=$true;$c.Msg.Text='불러왔지만 공사에는 아직 적용하지 않았어요.'
        })
        $blank.Add_Click({
            $c=$script:ckEditor
            if($c.Rows.Items.Count -and [Windows.Forms.MessageBox]::Show($c.Dialog,'편집 중인 목록을 비울까요?','빈 목록','YesNo') -ne 'Yes'){return}
            $c.Rows.Items.Clear();$c.Text.Clear();$c.Name.Clear();$c.Dirty=$true
        })
        $add.Add_Click({Add-ArtCraftEditedCheckItem})
        $use.Add_Click({Add-ArtCraftEditedCheckItem -WithSource})
        $edit.Add_Click({
            $c=$script:ckEditor;$i=$c.Rows.SelectedIndex;if($i -lt 0){return}
            try{$old=$c.Rows.Items[$i];$row=Read-ArtCraftChecklistRows @(@{Id=$old.Id;Label=$c.Text.Text;Url=$old.Url;Citation=$old.Citation});$c.Rows.Items[$i]=$row;$c.Dirty=$true;$c.Msg.Text='문구를 수정했어요.'}
            catch{$c.Msg.Text=$_.Exception.Message}
        })
        $remove.Add_Click({
            $c=$script:ckEditor;$i=$c.Rows.SelectedIndex;if($i -lt 0){return}
            $c.Rows.Items.RemoveAt($i);$c.Text.Clear();$c.Dirty=$true
        })
        $save.Add_Click({
            $c=$script:ckEditor
            try{
                $n=$c.Name.Text.Trim()
                if(@(Read-ArtCraftChecklistPresets|Where-Object {$_.Name -ieq $n}).Count -and [Windows.Forms.MessageBox]::Show($c.Dialog,'같은 이름의 내 프리셋을 바꿀까요?','프리셋 저장','YesNo') -ne 'Yes'){return}
                Save-ArtCraftChecklistPreset $n @($c.Rows.Items)
                $c.Presets.Items.Clear();foreach($p in @(Read-ArtCraftChecklistPresets)){[void]$c.Presets.Items.Add($p);if($p.Name -ieq $n){$c.Presets.SelectedIndex=$c.Presets.Items.Count-1}}
                $c.Msg.Text='내 프리셋으로 저장했어요. 이 공사는 바뀌지 않았어요.'
            }catch{$c.Msg.Text=$_.Exception.Message}
        })
        $apply.Add_Click({
            $c=$script:ckEditor
            try{
                if(!$script:managedProject -or $script:managedProject.Id -cne $c.Project.Id){throw '공사가 바뀌어 적용하지 않았어요.'}
                $latest=Read-ArtCraftHomeSetup $c.Project
                $next=@(Read-ArtCraftChecklistRows @($c.Rows.Items))
                $ids=@(foreach($new in $next){if($latest.Checked.Contains($new.Id) -and @($latest.Rows|Where-Object {$_.Id -ceq $new.Id -and $_.Label -ceq $new.Label -and $_.Url -ceq $new.Url -and $_.Citation -ceq $new.Citation}).Count){$new.Id}})
                Write-ArtCraftHomeSetup $c.Project $latest.Stage $ids -Rows $next
                $c.Dirty=$false;$c.Dialog.DialogResult='OK';$c.Dialog.Close()
            }catch{$c.Msg.Text=$_.Exception.Message}
        })
        $cancel.Add_Click({$script:ckEditor.Dialog.Close()})
        $dlg.Add_FormClosing({
            param($sender,$evt)
            $c=$script:ckEditor
            if($c.Dirty -and [Windows.Forms.MessageBox]::Show($sender,'공사에 적용하지 않고 편집창을 닫을까요?','체크리스트','YesNo') -ne 'Yes'){$evt.Cancel=$true}
        })
        $send.Add_Click({Start-ArtCraftChecklistLawTurn})
        $ask.Add_KeyDown({param($sender,$evt) if($evt.KeyCode -eq 'Enter'){$evt.SuppressKeyPress=$true;Start-ArtCraftChecklistLawTurn}})
        $link.Add_Click({
            $c=$script:ckEditor;$u=[string]$c.Result.SelectedItem.Url
            if($u -cmatch '^https://www\.law\.go\.kr/LSW/lsEfInfoP\.do\?lsiSeq=[1-9][0-9]{0,10}$'){try{Start-Process -FilePath $u -ErrorAction Stop}catch{$c.Msg.Text='공식 원문을 열지 못했어요.'}}
        })
        $timer.Add_Tick({Complete-ArtCraftChecklistLawTurn})
        if($dlg.ShowDialog($f) -eq 'OK'){Update-ArtCraftHome -RefreshSetup;$script:artHome.Message.Text='이 공사 체크리스트를 적용했어요.'}
    }finally{
        $timer.Stop();$timer.Dispose()
        if($script:ckEditor -and $script:ckEditor.Worker){
            try{[void]$script:ckEditor.Worker.BeginStop($null,$null)}catch{}
        }
        $script:ckEditor=$null;$dlg.Dispose()
    }
}
function Add-ArtCraftEditedCheckItem([switch]$WithSource){
    $c=$script:ckEditor
    try{
        if($c.Rows.Items.Count -ge 60){throw '최대 60개 항목을 추가할 수 있어요.'}
        $src=$null
        if($WithSource){
            $src=$c.Result.SelectedItem
            if(!$src -or $src.Status -cne 'verified'){throw '원문까지 확인한 조문을 고른 뒤 추가하세요.'}
        }
        $row=Read-ArtCraftChecklistRows @(@{Id=('u'+[guid]::NewGuid().ToString('N'));Label=$c.Text.Text;Url=$src.Url;Citation=$src.Citation})
        [void]$c.Rows.Items.Add($row);$c.Text.Clear();$c.Dirty=$true;$c.Msg.Text='항목을 추가했어요. 공사 적용 전까지는 초안입니다.'
    }catch{$c.Msg.Text=$_.Exception.Message}
}
function Add-ArtCraftChecklistChatLine($Chat,[string]$Text){
    if($Chat.TextLength -gt 100000){$Chat.Text='(이전 표시 일부 생략)'}
    $Chat.AppendText(([Environment]::NewLine*2)+$Text);$Chat.SelectionStart=$Chat.TextLength;$Chat.ScrollToCaret()
}
function Start-ArtCraftChecklistLawTurn {
    $c=$script:ckEditor
    if($c.Worker -or !$c.Ask.Text.Trim()){return}
    $q=$c.Ask.Text.Trim();$c.Ask.Clear();Add-ArtCraftChecklistChatLine $c.Chat ('나: '+$q)
    $c.Result.Items.Clear()
    $intent=Get-ArtCraftChecklistLawIntent $q $c.Title
    # A failed or ambiguous turn must not reuse the previous verified law.
    $c.Title=''
    if($intent.Historical){Add-ArtCraftChecklistChatLine $c.Chat '법령 조회: 과거 판본·부칙·별표는 자동 확인하지 않습니다.';return}
    if(!$intent.Title){Add-ArtCraftChecklistChatLine $c.Chat '법령 조회: 찾을 법령명과 조문을 알려주세요. 목록에 없는 법령명은 「 」로 감싸도 됩니다.';return}
    $oc=(Get-ArtCraftActiveLawOc)
    if(!$oc){Add-ArtCraftChecklistChatLine $c.Chat '법령 조회: 먼저 앱 설정에 법제처 OC를 넣어 주세요.';return}
    try{
        $c.Worker=[PowerShell]::Create()
        [void]$c.Worker.AddScript('param($path,$intent,$oc); . $path; Get-ArtCraftOfficialClause $intent $oc').AddArgument($c.LawPath).AddArgument($intent).AddArgument($oc)
        $c.Async=$c.Worker.BeginInvoke();$c.Send.Enabled=$false;$c.Timer.Start()
        Add-ArtCraftChecklistChatLine $c.Chat '법령 조회: 현행 판본을 확인 중…'
    }catch{if($c.Worker){$c.Worker.Dispose()};$c.Worker=$null;$c.Send.Enabled=$true;Add-ArtCraftChecklistChatLine $c.Chat '법령 조회를 시작하지 못했어요.'}
}
function Complete-ArtCraftChecklistLawTurn {
    $c=$script:ckEditor
    if(!$c -or !$c.Async -or !$c.Async.IsCompleted){return}
    $c.Timer.Stop()
    try{
        $found=@($c.Worker.EndInvoke($c.Async))|Select-Object -First 1
        if($found.Status -cnotin 'verified','verified_index'){Add-ArtCraftChecklistChatLine $c.Chat ('법령 조회: '+$found.Notice);return}
        $c.Title=$found.Title
        $cite=$found.Title
        if($found.Article){$cite+=' 제'+$found.Article+'조';if($found.Branch){$cite+='의'+$found.Branch}}
        $cite+=' (시행 '+$found.Effective+')'
        [void]$c.Result.Items.Add([pscustomobject]@{Citation=$cite;Url=$found.Url;Status=$found.Status});$c.Result.SelectedIndex=0
        $body=if($found.Status -ceq 'verified'){[string]$found.Text}else{'법령의 현행 판본을 찾았습니다. 조문 번호를 이어서 물어볼 수 있어요.'}
        Add-ArtCraftChecklistChatLine $c.Chat ($cite+[Environment]::NewLine+$body)
    }catch{Add-ArtCraftChecklistChatLine $c.Chat '현행 원문을 확인하지 못했어요. 법제처 연결을 확인해 주세요.'}
    finally{$c.Worker.Dispose();$c.Worker=$null;$c.Async=$null;$c.Send.Enabled=$true}
}
