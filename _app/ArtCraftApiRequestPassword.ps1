#Requires -Version 5.1
$script:apwOpened=[DateTime]::UtcNow.Ticks
function APW-Path {
    $id=(Get-ArtCraftKeyIdentity ([IO.Path]::GetFullPath($script:appDir).ToUpperInvariant())) -replace '[^A-Za-z0-9]',''
    Join-Path (Split-Path -Parent (MP-SecretPath Gemini)) ('request-password-'+$id+'.dpapi')
}
function APW-Crypt([byte[]]$Bytes,[bool]$Read){
    $entropy=[Text.Encoding]::ASCII.GetBytes('ArtCraft/APIRequestPassword/UserSecret/v1')
    if($Read){return ,([Security.Cryptography.ProtectedData]::Unprotect($Bytes,$entropy,'CurrentUser'))}
    ,([Security.Cryptography.ProtectedData]::Protect($Bytes,$entropy,'CurrentUser'))
}
function APW-Empty {
    [pscustomobject]@{V=1;Salt='';Hash='';Erase=$false;Failures=0;Pending=$false;Revoked=0L}
}
function APW-Read {
    $path=APW-Path
    try{$file=Get-Item -LiteralPath $path -Force -ErrorAction Stop}
    catch [System.Management.Automation.ItemNotFoundException]{return (APW-Empty)}
    $plain=$null
    try{
        if($file.PSIsContainer -or $file.Length -gt 8192 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'APW_FILE'}
        $plain=APW-Crypt ([IO.File]::ReadAllBytes($path)) $true
        $s=[Text.Encoding]::UTF8.GetString($plain)|ConvertFrom-Json -ErrorAction Stop
        if($s.V -ne 1 -or $s.Erase -isnot [bool] -or $s.Pending -isnot [bool] -or $s.Failures -lt 0 -or $s.Failures -gt 5 -or $s.Revoked -lt 0 -or
            (($s.Salt -or $s.Hash) -and ($s.Salt -cnotmatch '^[A-Za-z0-9+/]{22}==$' -or $s.Hash -cnotmatch '^[A-Za-z0-9+/]{43}=$')) -or
            ($s.Pending -and (!$s.Hash -or !$s.Erase -or $s.Failures -ne 5 -or !$s.Revoked))){throw 'APW_FORMAT'}
        $s
    }catch{throw 'API 요청 비밀번호 설정을 읽지 못했어요. 유료 요청을 보내지 않았습니다.'}
    finally{if($plain){[Array]::Clear($plain,0,$plain.Length)}}
}
function APW-Write($State){
    $plain=[Text.Encoding]::UTF8.GetBytes(($State|ConvertTo-Json -Compress))
    try{MPU-Write (APW-Path) (APW-Crypt $plain $false)}
    finally{[Array]::Clear($plain,0,$plain.Length)}
}
function APW-Derive([string]$Text,[byte[]]$Salt){
    $k=[Security.Cryptography.Rfc2898DeriveBytes]::new($Text,$Salt,300000)
    try{,($k.GetBytes(32))}finally{$k.Dispose()}
}
function APW-Matches($State,[string]$Text){
    $a=APW-Derive $Text ([Convert]::FromBase64String($State.Salt));$b=[Convert]::FromBase64String($State.Hash)
    try{
        $d=0
        for($i=0;$i -lt 32;$i++){$d=$d -bor ($a[$i] -bxor $b[$i])}
        $d -eq 0
    }finally{[Array]::Clear($a,0,$a.Length);[Array]::Clear($b,0,$b.Length)}
}
function APW-KeyStoreAllowed {
    $s=APW-Read
    if($s.Pending -or [long]$s.Revoked -gt $script:apwOpened){throw 'API 키 삭제 상태가 바뀌었어요. 앱을 다시 시작하세요.'}
}
function APW-DeleteKeys {
    $disk=Read-CadAskConfig -AppDir $script:appDir
    if($disk.OpenAiKeyVault){$disk.OpenAiKeyVault='';Save-CadAskConfig -AppDir $script:appDir -Config $disk}
    foreach($vendor in 'Gemini','Claude'){[IO.File]::Delete((MP-SecretPath $vendor))}
}
function APW-FinishPurge($s){
    APW-DeleteKeys
    $s.Pending=$false;$s.Failures=0
    APW-Write $s
    $script:apwOpened=[long]$s.Revoked
}
function APW-Check($Prior,[string]$Text){
    Invoke-ArtCraftApiVaultLock $script:appDir {
        $s=APW-Read
        if($s.Pending){APW-FinishPurge $s;return 'erased'}
        if([long]$s.Revoked -gt $script:apwOpened){throw '다른 창에서 API 키를 삭제했어요. 앱을 다시 시작하세요.'}
        if($s.Hash -cne $Prior.Hash -or $s.Salt -cne $Prior.Salt -or $s.Erase -ne $Prior.Erase){return 'changed'}
        if(APW-Matches $s $Text){
            if($s.Failures){$s.Failures=0;APW-Write $s}
            return 'accepted'
        }
        $s.Failures=[Math]::Min(5,([int]$s.Failures+1))
        if($s.Erase -and $s.Failures -eq 5){
            $s.Pending=$true;$s.Revoked=[DateTime]::UtcNow.Ticks
            APW-Write $s
            APW-FinishPurge $s
            return 'erased'
        }
        APW-Write $s
        'wrong'
    }
}
function APW-ResetKeyFields {
    $script:appConfig.OpenAiKeyVault=''
    $script:storedApiIdentity='';$script:preserveUnreadableVault=$false;$script:hesApiRestoreState='none'
    $key.Clear();$rememberApiKey.Checked=$false
    foreach($row in $script:mpUi.Rows.Values){
        $row.Field.Clear();$row.Remember.Checked=$false
        $row.Verified=$false;$row.Dirty=$false;$row.Failed=$false;$row.Unreadable=$false
    }
    MPU-Refresh;HES-Refresh
}
function APW-Dialog($Owner,[string]$Notice,$State,[switch]$Edit){
    $dlg=[Windows.Forms.Form]::new()
    $first=[Windows.Forms.TextBox]::new();$second=[Windows.Forms.TextBox]::new()
    try{
        $dlg.Text=if($Edit){'API 요청 비밀번호 설정'}else{'유료 API 요청 확인'}
        $dlg.StartPosition='CenterParent';$dlg.FormBorderStyle='FixedDialog';$dlg.MaximizeBox=$false;$dlg.MinimizeBox=$false
        $dlg.ClientSize=[Drawing.Size]::new(535,$(if($Edit){400}else{260}))
        $body=[Windows.Forms.FlowLayoutPanel]::new();$body.Dock='Fill';$body.FlowDirection='TopDown'
        $body.WrapContents=$false;$body.Padding=[Windows.Forms.Padding]::new(14);$body.AutoScroll=$true
        $dlg.Controls.Add($body)
        $label={param($Text);$l=[Windows.Forms.Label]::new();$l.AutoSize=$true;$l.MaximumSize=[Drawing.Size]::new(465,0);$l.Text=$Text;$body.Controls.Add($l)}
        & $label $Notice
        $enable=[Windows.Forms.CheckBox]::new();$enable.AutoSize=$true;$enable.Text='API 요청 비밀번호 사용';$enable.Checked=[bool]$State.Hash
        $erase=[Windows.Forms.CheckBox]::new();$erase.AutoSize=$true;$erase.Text='5회 연속 틀리면 저장된 API 키 모두 삭제';$erase.Checked=[bool]$State.Erase
        foreach($field in $first,$second){$field.UseSystemPasswordChar=$true;$field.Width=350;$field.MaxLength=128}
        $first.AccessibleName='API 요청 비밀번호';$second.AccessibleName='새 비밀번호 확인'
        if($Edit){$body.Controls.Add($enable)}
        & $label $(if($Edit){'새 비밀번호 (8자 이상)'}else{'비밀번호'})
        $body.Controls.Add($first)
        if($Edit){
            & $label '새 비밀번호 다시 입력'
            $body.Controls.Add($second);$body.Controls.Add($erase)
            & $label '삭제 대상은 이 설치본의 OpenAI 키와 이 Windows 사용자의 Gemini·Claude 키입니다. 법제처 OC와 ChatGPT 계정은 유지합니다.'
            $first.Enabled=$enable.Checked;$second.Enabled=$enable.Checked;$erase.Enabled=$enable.Checked
            $enable.Add_CheckedChanged({$first.Enabled=$enable.Checked;$second.Enabled=$enable.Checked;$erase.Enabled=$enable.Checked}.GetNewClosure())
        }
        $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.AutoSize=$true;$body.Controls.Add($bar)
        $ok=Add-Button $bar $(if($Edit){'저장'}else{'확인'})
        $cancel=Add-Button $bar '취소';$cancel.DialogResult='Cancel';$dlg.AcceptButton=$ok;$dlg.CancelButton=$cancel
        $ok.Add_Click({
            if(!$Edit -and !$first.Text){return}
            if($Edit -and $enable.Checked -and ($first.Text.Length -lt 8 -or [string]::IsNullOrWhiteSpace($first.Text) -or $first.Text -cne $second.Text)){
                [void][Windows.Forms.MessageBox]::Show($dlg,'8자 이상인 같은 비밀번호를 두 칸에 입력해 주세요.');return
            }
            if($Edit -and $enable.Checked -and $erase.Checked -and !$State.Erase){
                if([Windows.Forms.MessageBox]::Show($dlg,'5회 연속 틀리면 저장된 AI API 키를 삭제합니다. 앱에서는 삭제된 키를 되돌릴 수 없습니다. 이 옵션을 켤까요?','자동 삭제 확인','YesNo','Warning','Button2') -ne 'Yes'){return}
            }
            $dlg.DialogResult='OK'
        }.GetNewClosure())
        $dlg.Add_Shown({if($first.Enabled){[void]$first.Focus()}else{[void]$enable.Focus()}}.GetNewClosure())
        if($dlg.ShowDialog($Owner) -ne 'OK'){return}
        [pscustomobject]@{Secret=$first.Text;Enable=$enable.Checked;Erase=$erase.Checked}
    }finally{$first.Clear();$second.Clear();$dlg.Dispose()}
}
function APW-Confirm($Owner,[string]$Reason){
    if($script:apwPrompting){return $false}
    $script:apwPrompting=$true
    try{
        $hint=''
        while($true){
            $s=APW-Read
            if($s.Pending){
                Invoke-ArtCraftApiVaultLock $script:appDir {$pending=APW-Read;if($pending.Pending){APW-FinishPurge $pending}}
                APW-ResetKeyFields;throw '이전 연속 실패로 AI API 키를 삭제했어요. 설정에서 새 키를 등록하세요.'
            }
            if([long]$s.Revoked -gt $script:apwOpened){throw '다른 창에서 API 키를 삭제했어요. 앱을 다시 시작하세요.'}
            if(!$s.Hash){return $true}
            $msg=@($Reason)
            if($hint){$msg+=$hint}
            if($s.Erase){$msg+='5회 연속 실패 시 저장된 키를 삭제합니다. 남은 시도: '+(5-[int]$s.Failures)}
            $v=APW-Dialog $Owner ($msg -join [Environment]::NewLine) $s
            if(!$v){return $false}
            try{$result=APW-Check $s $v.Secret}finally{$v.Secret=''}
            if($result -ceq 'accepted'){return $true}
            if($result -ceq 'erased'){APW-ResetKeyFields;throw '5회 연속 실패로 저장된 AI API 키를 삭제했어요. 설정에서 새 키를 등록하세요.'}
            $hint=if($result -ceq 'wrong'){'비밀번호가 일치하지 않아요.'}else{'설정이 바뀌었어요. 현재 비밀번호를 입력하세요.'}
        }
    }catch{
        [void][Windows.Forms.MessageBox]::Show($Owner,($_.Exception.Message -replace '^VAULT_.+$','이 PC의 로컬 앱 폴더와 다른 실행 창을 확인하세요.'),'API 요청 확인')
        return $false
    }finally{$script:apwPrompting=$false}
}
function APW-Caption {
    try{$s=APW-Read;if($s.Pending){return 'API 요청 비밀번호: 확인 필요…'};if($s.Hash){return 'API 요청 비밀번호: 사용 중…'}}
    catch{return 'API 요청 비밀번호: 확인 필요…'}
    'API 요청 비밀번호: 꺼짐…'
}
function APW-Edit($Button){
    if($script:job -or $script:urRun -or $script:apwPrompting){return}
    $owner=$Button.FindForm()
    try{
        Assert-CadAskVaultLocalPath $script:appDir
        $s=APW-Read
        if(($s.Pending -or $s.Hash) -and !(APW-Confirm $owner '설정을 바꾸려면 현재 비밀번호를 입력하세요.')){return}
        $v=APW-Dialog $owner '선택 사항입니다. 켜면 채팅 전송·자료 분석 시작 등 유료 기능을 시작할 때 한 번 확인합니다.' $s -Edit
        if(!$v){return}
        try{
            Invoke-ArtCraftApiVaultLock $script:appDir {
                APW-KeyStoreAllowed
                $cur=APW-Read
                if($cur.Hash -cne $s.Hash -or $cur.Erase -ne $s.Erase){throw 'APW_CHANGED'}
                $n=APW-Empty;$n.Revoked=$cur.Revoked
                if($v.Enable){
                    $salt=[byte[]]::new(16);$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
                    try{$rng.GetBytes($salt)}finally{$rng.Dispose()}
                    $hash=APW-Derive $v.Secret $salt
                    try{$n.Salt=[Convert]::ToBase64String($salt);$n.Hash=[Convert]::ToBase64String($hash)}finally{[Array]::Clear($hash,0,$hash.Length)}
                    $n.Erase=[bool]$v.Erase
                }
                APW-Write $n
            }
            $Button.Text=APW-Caption;MAC-Result Password ok '비밀번호 설정을 저장했어요.'
        }finally{$v.Secret=''}
    }catch{MAC-Result Password fail '저장하지 못했어요. 로컬 폴더와 다른 실행 창을 확인하세요.'}
}
# Authorize the entry point, never persist or reuse the approval for another run.
function APW-Stamp($State){
    Get-ArtCraftKeyIdentity ('{0}|{1}|{2}|{3}|{4}' -f $State.Salt,$State.Hash,$State.Erase,$State.Pending,$State.Revoked)
}
function APW-AuthorizeAnalysis($Owner,$Run){
    $before=APW-Stamp (APW-Read)
    if(!(APW-Confirm $Owner '자료 분석을 시작합니다. 이 실행에 필요한 유료 API 요청을 승인하세요.')){return}
    $after=APW-Stamp (APW-Read)
    if($before -cne $after){throw 'API 비밀번호 설정이 바뀌었어요. 자료 분석을 다시 시작하세요.'}
    [pscustomobject]@{Stamp=$after;Route=[string]$Run.AiRoute;Model=[string]$Run.Model;Consumed=$false}
}
function APW-UseAnalysis($Run){
    APW-KeyStoreAllowed
    $a=$Run.ApiPasswordApproval
    if(!$a -or $a.Consumed -or $a.Route -cne $Run.AiRoute -or $a.Model -cne $Run.Model -or $a.Stamp -cne (APW-Stamp (APW-Read))){
        throw '유료 전송 승인이 변경됐어요. 자료 분석을 다시 시작하면 로컬 결과를 이어서 사용할 수 있습니다.'
    }
    $a.Consumed=$true
}
function APW-NeedsPrompt {
    try{$s=APW-Read;[bool]($s.Hash -or $s.Pending -or [long]$s.Revoked -gt $script:apwOpened)}catch{$true}
}
