#Requires -Version 5.1
# Startup model catalogs are read-only. The separate law probe remains opt-in.
$script:HESOnlineRegistry='Software\GongsaReview\Environment'
function HES-OnlineSetting($Value=$null){
    $k=$null
    try{
        if($null -ne $Value){
            $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:HESOnlineRegistry)
            $k.SetValue('StartupOnlineCheck',[int][bool]$Value,[Microsoft.Win32.RegistryValueKind]::DWord)
            return $true
        }
        $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:HESOnlineRegistry)
        [bool]($k -and $k.GetValue('StartupOnlineCheck',0) -eq 1)
    }catch{$false}finally{if($k){$k.Dispose()}}
}
function HES-StartupCredentials([string]$App){
    $c=Read-CadAskConfig -AppDir $App
    $api='';$law=''
    if($c.OpenAiKeyVault){
        try{
            Assert-CadAskVaultLocalPath $App
            $a=Read-ArtCraftApiVault $c.OpenAiKeyVault
            if($a.Status -ceq 'restored'){$api=[string]$a.Key}
            if($a){$a.Key=''}
        }catch{}
    }
    if($c.LawOcVault){
        try{Assert-CadAskVaultLocalPath $App;$law=Unprotect-ArtCraftLawOc $c.LawOcVault}catch{}
    }
    [pscustomobject]@{Api=$api;Law=[string]$law;ApiVault=[string]$c.OpenAiKeyVault;LawVault=[string]$c.LawOcVault}
}
function HES-OnlineProbe([string]$Api,[string]$Law,[switch]$RequireConsent,$Gate=$null,[string]$Account='',[switch]$ModelsAtStartup){
    # Only official read-only connection probes. No prompt, model inference, or documents.
    if($Api -and (!$Gate -or !$Gate.Stopped) -and ($ModelsAtStartup -or !$RequireConsent -or (HES-OnlineSetting))){
        try{[pscustomobject]@{Role='Api';Status='ok';Models=@(Request-OpenAIModels $Api)}}
        catch{
            $status=if($_.Exception.Message -match '^모델 목록 HTTP (401|403)\b'){'rejected'}else{'unavailable'}
            [pscustomobject]@{Role='Api';Status=$status;Models=@()}
        }
    }
    if($Account -and (!$Gate -or !$Gate.Stopped)){
        try{
            if((Get-ArtCraftSiwcStatus).CatalogIdentity -ceq $Account){
                $rows=@(Invoke-ArtCraftPlan 'Models' '')
                if((Get-ArtCraftSiwcStatus).CatalogIdentity -ceq $Account){[pscustomobject]@{Role='Account';Status='ok';Models=$rows}}
            }
        }catch{[pscustomobject]@{Role='Account';Status='unavailable';Models=@()}}
    }
    if($Law -and (!$Gate -or (!$Gate.Stopped -and !$Gate.StopLaw)) -and (!$RequireConsent -or (HES-OnlineSetting))){
        try{$r=Test-ArtCraftLawOcConnection $Law;[pscustomobject]@{Role='Law';Status=$r.Status;Phase=$r.Phase}}
        catch{[pscustomobject]@{Role='Law';Status='unavailable';Phase='list'}}
    }
}
function HES-ApplyOnline($Job,$Results,[string]$LiveApi,[string]$LiveLaw,[string]$LiveAccount=''){
    foreach($r in @($Results)){
        if($r.Role -ceq 'Api' -and $Job.Api -and $Job.Api -ceq $LiveApi -and [object]::ReferenceEquals($Job.ApiBefore,$script:hesApiProof)){
            HES-RecordApi $Job.Api ($r.Status -ceq 'ok') $r.Models
            $script:hesApiProof|Add-Member NoteProperty AutoStatus ([string]$r.Status) -Force
            if($r.Status -ceq 'ok' -and @($r.Models|Where-Object {Test-ArtCraftVisibleOpenAiModel $_}).Count){
                $now=$model.Text.Trim()
                Set-ArtCraftOpenAiModelList $model $now $r.Models -SkipUpgrade:($now -cne $Job.ApiModel)
                HES-RefreshModelPickers
            }
        }elseif($r.Role -ceq 'Account' -and $Job.Account -and $Job.Account -ceq $LiveAccount -and $Job.AccountRevision -eq $script:hesAccountCatalogRevision){
            if($r.Status -ceq 'ok' -and @($r.Models|Where-Object {Test-ArtCraftVisibleOpenAiModel $_.Slug}).Count){
                $now=[string]$accountModel.SelectedItem.Slug
                Set-ArtCraftOpenAiModelList $accountModel $now $r.Models -Account -SkipUpgrade:($now -cne $Job.AccountModel)
                HES-RefreshModelPickers
            }
        }elseif($r.Role -ceq 'Law' -and $Job.Law -and $Job.Law -ceq $LiveLaw -and [object]::ReferenceEquals($Job.LawBefore,$script:hesLawProof)){
            HES-RecordLaw $Job.Law $r
            $script:hesLawProof|Add-Member NoteProperty AutoStatus ([string]$r.Status) -Force
        }
    }
}
function HES-RefreshModelPickers {
    if($script:ic){IC-Refresh}
    UR-RefreshAiChoices -CatalogRefresh
}
function HES-OnlineTick($Timer){
    $job=$script:hesOnlineJob
    if(!$job){return}
    # Take the completion snapshot before draining, so no terminal receipt is lost.
    $done=$job.Handle.IsCompleted
    $results=[Collections.Generic.List[object]]::new()
    $row=$null
    while($job.Results.TryDequeue([ref]$row)){$results.Add($row);$row=$null}
    if(!$done -and !$results.Count){return}
    try{
        if($results.Count){
            $disk=try{Read-CadAskConfig -AppDir $script:appDir}catch{$null}
            $api=if($disk -and $job.Api -and $disk.OpenAiKeyVault -ceq $job.ApiVault -and $key.Text.Trim()){Get-ArtCraftKeyIdentity $key.Text}
            $law=if($disk -and $job.Law -and (HES-OnlineSetting) -and $disk.LawOcVault -ceq $job.LawVault){
                try{$active=Get-ArtCraftActiveLawOc;if($active){Get-ArtCraftLawOcProof $active}}catch{}
            }
            $account=if(@($results|Where-Object Role -CEQ 'Account').Count){
                try{(Get-ArtCraftSiwcStatus).CatalogIdentity}catch{}
            }
            foreach($receipt in $results){
                if($receipt.Role -cin 'Api','Account'){
                    Write-ArtCraftDetailedDiagnostic App startup_model_catalog '-' -Code (($receipt.Role+'_'+$receipt.Status).ToUpperInvariant()) -Number @($receipt.Models).Count
                }
            }
            HES-ApplyOnline $job $results.ToArray() $api $law $account
        }
    }catch{}finally{
        foreach($receipt in $results){
            if($receipt.Role -ceq 'Api'){$job.ApiPending=$false}
            if($receipt.Role -ceq 'Law'){$job.LawPending=$false}
        }
        if($done){
            $Timer.Stop();$Timer.Dispose();$script:hesOnlineJob=$null
            try{$null=$job.Pipe.EndInvoke($job.Handle)}catch{}
            finally{$job.Pipe.Dispose()}
        }
    }
    HES-Refresh
}
function HES-StopOnline {
    $j=$script:hesOnlineJob
    if(!$j){return}
    $j.Gate.Stopped=$true
    $j.Timer.Stop();$j.Timer.Dispose()
    $script:hesOnlineJob=$null
    if($j.Handle.IsCompleted){$j.Pipe.Dispose()}
    else{try{[void]$j.Pipe.BeginStop($null,$null)}catch{}}
}
function HES-ClaimStartupModels([bool]$Startup){
    if(!$Startup -or $script:hesStartupModelsClaimed){return $false}
    $script:hesStartupModelsClaimed=$true
    return $true
}
function HES-StartOnline([switch]$Startup) {
    if($Startup){$script:hesStartupProbePending=$false}
    if($script:hesOnlineJob){HES-Refresh;return}
    $modelStartup=HES-ClaimStartupModels ([bool]$Startup)
    $creds=[pscustomobject]@{Api='';Law='';ApiVault='';LawVault=''}
    try{$creds=HES-StartupCredentials $script:appDir}catch{}
    if(!$modelStartup){$creds.Api=''}
    if(!(HES-OnlineSetting)){$creds.Law=''}
    $account=if($modelStartup){
        try{$session=Get-ArtCraftSiwcStatus;if($session.Connected){[string]$session.CatalogIdentity}}catch{''}
    }
    if(!$creds.Api -and !$creds.Law -and !$account){HES-Refresh;return}
    $pipe=[PowerShell]::Create()
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=150
    $gate=[hashtable]::Synchronized(@{Stopped=$false;StopLaw=$false})
    $results=[Collections.Concurrent.ConcurrentQueue[object]]::new()
    try{
        [void]$pipe.AddScript({
            param($main,$api,$law,$optRegistry,$gate,$results,$account)
            $ErrorActionPreference='Stop'
            . $main -CoreOnly
            $script:HESOnlineRegistry=$optRegistry
            HES-OnlineProbe $api $law -RequireConsent -Gate $gate -Account $account -ModelsAtStartup | ForEach-Object {$results.Enqueue($_)}
        }.ToString()).AddArgument($script:scriptFile).AddArgument($creds.Api).AddArgument($creds.Law).AddArgument($script:HESOnlineRegistry).AddArgument($gate).AddArgument($results).AddArgument($account)
        $script:hesOnlineJob=[pscustomobject]@{Pipe=$pipe;Timer=$timer;Gate=$gate;Handle=$pipe.BeginInvoke();
            Api=$(if($creds.Api){Get-ArtCraftKeyIdentity $creds.Api});Law=$(if($creds.Law){Get-ArtCraftLawOcProof $creds.Law});
            Account=$account;AccountRevision=$script:hesAccountCatalogRevision;AccountModel=[string]$accountModel.SelectedItem.Slug;ApiModel=$model.Text.Trim();
            ApiBefore=$script:hesApiProof;LawBefore=$script:hesLawProof;Results=$results;
            ApiPending=[bool]$creds.Api;LawPending=[bool]$creds.Law;ApiVault=$creds.ApiVault;LawVault=$creds.LawVault}
        $timer.Add_Tick({param($o,$e);HES-OnlineTick $o})
        $timer.Start()
    }catch{$timer.Dispose();$pipe.Dispose();$script:hesOnlineJob=$null}
    finally{$creds.Api='';$creds.Law=''}
    HES-Refresh
}
function HES-ChangeOnline($Control){
    if($Control.Checked -and !(HES-OnlineSetting)){
        $msg='시작 시 법제처 OC로 공개 테스트 조문도 조회합니다. ChatGPT와 OpenAI 모델 목록은 연결을 저장한 경우 별도로 자동 조회합니다. 질문·도면·문서는 보내지 않고 AI 답변도 생성하지 않습니다. 자동 조회를 켤까요?'
        if([Windows.Forms.MessageBox]::Show($Control.FindForm(),$msg,'시작 시 온라인 점검','YesNo','Question','Button2') -ne 'Yes'){return}
    }
    if(HES-OnlineSetting ([bool]$Control.Checked)){
        if($Control.Checked){HES-StartOnline}elseif($script:hesOnlineJob){$script:hesOnlineJob.Gate.StopLaw=$true;$script:hesOnlineJob.LawPending=$false}
        HES-Refresh
    }
}
function HES-Row([string]$Id,[string]$Label,[string]$Group,[string]$State,[string]$Caption,[string]$Detail=''){
    [pscustomobject]@{Id=$Id;Label=$Label;Group=$Group;State=$State;Caption=$Caption;Detail=$Detail}
}
function HES-RecordApi([string]$Identity,[bool]$Passed,$Models=@()){
    if(!$Identity){return}
    $script:hesApiProof=[pscustomobject]@{Identity=$Identity;Passed=$Passed;Models=@($Models | Where-Object {$_ -cmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$'} | Select-Object -First 1024)}
}
function HES-RecordLaw([string]$Identity,$Result){
    if(!$Identity -or !$Result){return}
    $script:hesLawProof=[pscustomobject]@{Identity=$Identity;Status=[string]$Result.Status;Phase=[string]$Result.Phase}
}
function HES-ReadApi($Config,[string]$KeyText,[string]$ModelText,$Proof,[bool]$AccountConnected){
    $optional=($AccountConnected -and $Config.AnswerProvider -cne 'ApiKey')
    if(!$KeyText.Trim()){
        if($Config.OpenAiKeyVault){
            if($script:hesApiRestoreState -ceq 'checking' -or !$script:hesApiRestoreState){return (HES-Row Api 'OpenAI API' Account Info '확인 중' '저장된 키를 읽고 있어요.')}
            return (HES-Row Api 'OpenAI API' Account Pending '저장 키 확인' '저장 기록은 있지만 현재 키를 읽지 못했어요. 계정·API에서 확인하세요.')
        }
        if($optional){return (HES-Row Api 'OpenAI API' Account Optional '미사용' 'ChatGPT 계정으로 대신 사용할 수 있어요.')}
        return (HES-Row Api 'OpenAI API' Account Failed '키 미입력' 'API 키를 입력하거나 ChatGPT 계정을 연결하세요.')}
    if($KeyText.Trim() -notmatch '^[!-~]{1,500}$'){return (HES-Row Api 'OpenAI API' Account Pending '키 형식 확인' 'API 키에 공백이나 허용되지 않는 문자가 있어요.')}
    $hash=Get-ArtCraftKeyIdentity $KeyText
    $saved=($Config.OpenAiKeyVault -and $script:storedApiIdentity -ceq $hash)
    $checking=($script:hesStartupProbePending -and $saved) -or
        ($script:hesOnlineJob -and $script:hesOnlineJob.ApiPending -and $script:hesOnlineJob.Api -ceq $hash) -or
        ($script:job -and !$script:job.Plan -and $script:job.Kind -ceq 'Models' -and $script:job.Context.HomeProof -ceq $hash)
    if($checking){return (HES-Row Api 'OpenAI API' Account Info '확인 중' 'OpenAI 모델 목록을 읽고 있어요.')}
    if(!$Proof -or $Proof.Identity -cne $hash){
        if($saved){return (HES-Row Api 'OpenAI API' Account Ok 'API 키 저장됨' '저장한 키를 읽었어요. 이번 실행의 서버 연결을 확인한 것은 아닙니다.')}
        if(!$ModelText.Trim()){return (HES-Row Api 'OpenAI API' Account Pending '모델 선택' '키는 입력되었어요. 답변에 사용할 모델을 선택하세요.')}
        return (HES-Row Api 'OpenAI API' Account Info '키 입력됨' '아직 저장하거나 온라인 연결을 확인하지 않았어요.')
    }
    if($Proof.AutoStatus -ceq 'unavailable'){return (HES-Row Api 'OpenAI API' Account Pending '연결 미확인' 'OpenAI 모델 목록을 확인하지 못했어요. 저장된 키는 그대로입니다.')}
    if(!$Proof.Passed){return (HES-Row Api 'OpenAI API' Account Pending '연결 확인 필요' '이 키의 최근 모델 목록 확인이 실패했어요. 키·접근 권한·연결을 확인하세요.')}
    if(!$ModelText.Trim()){return (HES-Row Api 'OpenAI API' Account Pending '모델 선택' '키로 모델 목록을 받았어요. 답변에 사용할 모델을 선택하세요.')}
    if($Proof.Models -cnotcontains $ModelText.Trim()){return (HES-Row Api 'OpenAI API' Account Pending '모델 확인' '최근 목록에 이 모델이 없어 이용 가능 여부를 확인하지 못했어요.')}
    HES-Row Api 'OpenAI API' Account Ok '확인 완료' '현재 키의 최근 모델 목록에서 선택한 모델을 확인했어요. 답변·과금 한도를 검사한 것은 아닙니다.'
}
function HES-ReadAccount($Local,[bool]$Checked,[bool]$ModelSelected,$Api,$Config){
    if(!$Checked){return (HES-Row Account 'ChatGPT' Account Pending '확인 필요' '현재 Windows 사용자의 계정 연결 상태를 읽지 못했어요.')}
    if(!$Local -or !$Local.Connected){
        if($Config.AnswerProvider -ceq 'ApiKey' -and $Api.State -ceq 'Ok'){return (HES-Row Account 'ChatGPT' Account Optional '미사용' 'OpenAI API를 기본 연결로 사용 중이에요.')}
        return (HES-Row Account 'ChatGPT' Account Failed '미연결' '이 PC의 ChatGPT 플랜 연결을 확인하지 못했어요.')}
    if(!$ModelSelected){return (HES-Row Account 'ChatGPT' Account Pending '모델 확인' '이 PC의 계정 연결은 확인됐어요. 계정 모델 목록을 불러와 모델을 선택하세요.')}
    HES-Row Account 'ChatGPT' Account Ok '연결됨' '이 PC의 계정 연결 기록을 확인했어요. 서버 응답이나 사용량 한도는 테스트하지 않았습니다.'
}
function HES-ReadLaw($Config,[string]$Value,$Proof){
    if(!$Value){
        if($Config.LawOcVault){return (HES-Row Law '법제처' Law Failed '저장 OC 확인' '저장한 OC를 현재 Windows 사용자에서 읽지 못했어요.')}
        return (HES-Row Law '법제처' Law Failed 'OC 미등록' '법령 원문 확인에 필요한 준필수 설정입니다. OC 없이도 기존 검색과 검토는 계속할 수 있어요.')}
    $id=Get-ArtCraftLawOcProof $Value
    if(($script:hesStartupProbePending -and (HES-OnlineSetting)) -or ($script:hesOnlineJob -and $script:hesOnlineJob.LawPending -and $script:hesOnlineJob.Law -ceq $id)){return (HES-Row Law '법제처' Law Info '확인 중')}
    if(!$Proof -or $Proof.Identity -cne $id){
        return (HES-Row Law '법제처' Law Ok 'OC 저장됨' '로컬 설정은 읽었어요. 이번 실행에서 온라인 조회는 확인하지 않았습니다.')}
    if($Proof.AutoStatus -and $Proof.AutoStatus -cnotin 'ok','rejected','ip_registration'){
        return (HES-Row Law '법제처' Law Pending '조회 미확인' (Get-ArtCraftLawOcProbeMessage $Proof))}
    if($Proof.Status -ceq 'ok'){return (HES-Row Law '법제처' Law Ok '원문 확인' (Get-ArtCraftLawOcProbeMessage $Proof))}
    HES-Row Law '법제처' Law Failed '조회 확인 필요' (Get-ArtCraftLawOcProbeMessage $Proof)
}
function HES-ReadPdf([string]$Role,$Plan,$Proof){
    $id=if($Role -ceq 'CadCli'){'CadCli'}else{'Pdf'+$Role}
    $label=switch($Role){View{'PDF 뷰어'}CadCli{'도면 분석'}default{'PDF 분석'}}
    if(!$Plan){return (HES-Row $id $label Tools Pending '확인 필요')}
    if($Plan.Code -ceq 'failed'){return (HES-Row $id $label Tools Failed '경로 확인' $Plan.Text)}
    if($Proof -and $Plan.Key -and $Proof.Key -ceq $Plan.Key){
        if($Proof.Result.Code -ceq 'success'){return (HES-Row $id $label Tools Ok $(switch($Role){CadCli{'실행 확인'}View{'열기 확인'}default{'샘플 확인'}}) $Proof.Result.Text)}
        if($Proof.Result.Code -ceq 'failed'){return (HES-Row $id $label Tools Failed '확인 실패' $Proof.Result.Text)}
        if($Proof.Result.Code -ceq 'pending'){return (HES-Row $id $label Tools Pending '확인 필요' $Proof.Result.Text)}
    }
    if($Role -ceq 'View'){
        $cached=PDS-CachedViewer View $Plan.Exe
        if($cached){return (HES-Row $id $label Tools Ok '경로 확인' $cached.Text)}
        if($Plan.Exe){return (HES-Row $id $label Tools Ok '설치 확인' '실행 파일을 찾았어요. 자동으로 문서를 열지는 않았습니다.')}
    }
    HES-Row $id $label Tools Pending '확인 필요' ($Plan.Text+' · 파일·도구에서 다시 확인할 수 있어요.')
}
function HES-CadCaption($Viewer){
    if(!$Viewer){return '미선택'}
    $name=CVX-QuickCaption $Viewer $script:appDir
    $name
}
function HES-ReadCadViewer($Viewer,$Window){
    $label='도면 뷰어'
    if(!$Viewer -or ![IO.File]::Exists([string]$Viewer.Path)){
        return (HES-Row CadView $label Tools Failed '경로 확인' '선택한 도면 뷰어 실행 파일이 없습니다.')
    }
    $name=HES-CadCaption $Viewer
    if($Window -and $Window.Exe -ieq $Viewer.Path){
        PDS-ViewerCache 'CadView' $Viewer.Path Save
        return (HES-Row CadView $label Tools Ok ($name+' 연결됨') $Viewer.Path)
    }
    if(PDS-CachedViewer 'CadView' $Viewer.Path){
        return (HES-Row CadView $label Tools Ok ($name+' 경로 확인') '이전 점검 성공 · 같은 위치에 실행 파일이 있어요.')
    }
    $detail='실행 파일을 찾았어요. 창 연결이나 위치 이동을 확인한 것은 아닙니다.'
    HES-Row CadView $label Tools Ok ($name+' 설치 확인') $detail
}
function HES-PickCadViewer {
    try{
        if(!(CVX-CanChooseProjectViewer)){return}
        $null=CVX-ChooseProjectViewer $f
        DT-SyncChromeToggle
        HES-Refresh
    }catch{Set-Status $_.Exception.Message}
}
function HES-ReadVendor([string]$Vendor,$Row){
    $label=$Vendor+' API'
    if($Row){
        if($Row.Pending){return (HES-Row $Vendor $label Account Info '확인 중')}
        if($Row.Unreadable -and !$Row.Revision){return (HES-Row $Vendor $label Account Pending '저장 키 확인' '현재 Windows 사용자에서 저장된 키를 읽지 못했어요.')}
        if($Row.Failed){return (HES-Row $Vendor $label Account Pending '연결 미확인' '계정·API에서 연결 결과를 확인하세요.')}
        if($Row.Verified -and $Row.Field.Text.Trim()){
            $caption=if($Vendor -ceq 'Gemini'){'Neon 확인 이력'}else{'모델 확인'}
            return (HES-Row $Vendor $label Account Ok $caption '직접 실행한 점검 결과입니다. 앱이 시작할 때 이 서비스에 요청하지 않습니다.')
        }
        if($Row.Field.Text.Trim()){
            if($Row.Remember.Checked -and !$Row.Revision){
                return (HES-Row $Vendor $label Account Ok '키 저장됨' '로컬에 저장한 키를 읽었어요. 서버 연결은 확인하지 않았습니다.')
            }
            return (HES-Row $Vendor $label Account Info '키 입력됨' '서버 연결은 확인하지 않았습니다.')
        }
        return (HES-Row $Vendor $label Account Optional '미사용' '필요할 때 계정·API에서 연결하세요.')
    }
    try{
        $stored=MP-Key $Vendor
        if($stored){
            if($Vendor -ceq 'Gemini' -and $stored.StartsWith('neon-verified-v1 ')){return (HES-Row $Vendor $label Account Ok 'Neon 확인 이력' '이 PC에 저장한 점검 이력입니다.')}
            return (HES-Row $Vendor $label Account Ok '키 저장됨' '로컬 저장 키를 읽었어요. 서버 연결은 확인하지 않았습니다.')
        }
    }catch{return (HES-Row $Vendor $label Account Pending '저장 키 확인' '현재 Windows 사용자에서 저장된 키를 읽지 못했어요.')}
    HES-Row $Vendor $label Account Optional '미사용'
}
function HES-ReadSemantic([bool]$Ready,[bool]$Enabled,[string]$Status,[string]$Endpoint,[string]$Detail){
    if($Ready){
        if(!$Enabled){return (HES-Row Semantic '의미 벡터' Tools Optional '꺼짐' '팩은 준비됐지만 사용자가 껐어요. 기존 검색은 유지됩니다.')}
        return (HES-Row Semantic '의미 벡터' Tools Ok '팩 준비' '이 PC에서 모델 실행을 확인했어요. 개별 공사의 색인 상태는 자료 탭에서 확인하세요.')
    }
    if($Status -cin 'checking','installing','busy'){return (HES-Row Semantic '의미 벡터' Tools Info '준비 중' (SPK-Text $Status $Endpoint $Detail))}
    HES-Row Semantic '의미 벡터' Tools Optional '선택 사항' ((SPK-Text $Status $Endpoint $Detail)+' · 필요하면 파일·도구에서 준비할 수 있어요.')
}
function HES-Snapshot {
    $c=$script:appConfig
    try{$c=Read-CadAskConfig -AppDir $script:appDir}catch{}
    $acc=$null;$known=$false
    try{$acc=Get-ArtCraftSiwcStatus;$known=$true}catch{}
    $api=HES-ReadApi $c ([string]$key.Text) ([string]$model.Text) $script:hesApiProof ([bool]$acc.Connected)
    $vendors=@(foreach($vendor in 'Gemini','Claude'){
        $row=if($script:mpUi -and $script:mpUi.Rows){$script:mpUi.Rows[$vendor]}
        HES-ReadVendor $vendor $row
    })
    if(!$acc.Connected -and $known -and @($vendors|Where-Object {$_.State -ceq 'Ok'}).Count){
        HES-Row Account 'ChatGPT' Account Optional '미연결' '작업마다 등록한 API를 선택할 수 있습니다.'
    }else{HES-ReadAccount $acc $known ([bool]($accountModel -and $accountModel.SelectedItem)) $api $c}
    $api
    $vendors
    HES-ReadSemantic ([bool]$script:spkReady) ([bool]($script:urUi -and $script:urUi.Semantic.Checked)) $script:spkStatus $script:spkEndpoint $script:spkDetail
    HES-ReadLaw $c (Get-ArtCraftActiveLawOc) $script:hesLawProof
    $pdf=$null
    if($script:pdfExtractSettings){$pdf=$script:pdfExtractSettings.StatusUi}
    foreach($role in 'View','Extract','CadCli'){
        $check=if($pdf -and $pdf.Panels[$role]){$pdf.Panels[$role].Proof}
        $r=PDS-Plan $script:appDir $role $c
        if($pdf -and $pdf.Job -and $pdf.Job.Role -ceq $role -and $pdf.Job.Key -ceq $r.Key){
            $id=if($role -ceq 'CadCli'){'CadCli'}else{'Pdf'+$role}
            $label=switch($role){View{'PDF 뷰어'}CadCli{'도면 분석'}default{'PDF 분석'}}
            HES-Row $id $label Tools Info '점검 중'
        }else{HES-ReadPdf $role $r $check}
    }
    $viewer=$null;$window=$null
    try{$viewer=CVX-Current;if($viewer -and [IO.File]::Exists($viewer.Path)){$window=MR-CadWindow}}catch{}
    HES-ReadCadViewer $viewer $window
    $data=[string]$script:projectDataHome
    if($data -and [IO.Directory]::Exists($data)){
        HES-Row Data '자료 폴더' Tools Ok '폴더 확인' '현재 등록 자료 폴더가 있어요. 쓰기 테스트는 하지 않았습니다.'
    }else{HES-Row Data '자료 폴더' Tools Failed '폴더 없음' '설정된 자료 폴더가 있는지 확인하세요. 경로를 바꾸면 앱을 다시 열어야 합니다.'}
}
function HES-OpenSettings([string]$Kind){
    if($Kind -cnotin 'Account','Law','Tools'){return}
    MR-ShowSettings $Kind
}
function HES-Create {
    $box=[Windows.Forms.TableLayoutPanel]::new();$box.Name='ArtCraftHomeEnvironment'
    $box.AutoSize=$true;$box.AutoSizeMode='GrowAndShrink';$box.Anchor='Top,Right'
    $ids='Account','Api','Gemini','Claude','Law','Semantic','PdfView','PdfExtract','CadView','CadCli','Data'
    $buttonsRow=[int][Math]::Ceiling($ids.Count/2.0)+1
    $box.ColumnCount=2;$box.RowCount=$buttonsRow+1;$box.Margin=[Windows.Forms.Padding]::new(8,0,0,0)
    $box.Padding=[Windows.Forms.Padding]::new(7,4,7,4);$box.BackColor=[Drawing.Color]::White
    for($i=0;$i -lt 2;$i++){[void]$box.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))}
    for($i=0;$i -le $buttonsRow;$i++){[void]$box.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))}
    $title=[Windows.Forms.Label]::new();$title.Text='환경 점검';$title.AutoSize=$true
    $title.Font=[Drawing.Font]::new($title.Font,[Drawing.FontStyle]::Bold)
    $box.Controls.Add($title,0,0)
    $auto=[Windows.Forms.CheckBox]::new();$auto.Name='ArtCraftHomeStartupOnline';$auto.Text='시작 시 온라인 점검';$auto.AutoSize=$true;$auto.Anchor='Right'
    $auto.Checked=HES-OnlineSetting
    $auto.Add_Click({param($sender,$e);HES-ChangeOnline $sender;$sender.Checked=HES-OnlineSetting})
    $box.Controls.Add($auto,1,0)
    $badges=@{};$i=0
    foreach($id in $ids){
        $label=[Windows.Forms.Label]::new()
        $label.Name='ArtCraftHomeEnv'+$id;$label.AutoSize=$true
        $label.Margin=[Windows.Forms.Padding]::new(2,1,12,1)
        $badges[$id]=$label;$box.Controls.Add($label,($i%2),([int][Math]::Floor($i/2)+1));$i++
    }
    $row=[Windows.Forms.FlowLayoutPanel]::new()
    $row.AutoSize=$true;$row.AutoSizeMode='GrowAndShrink';$row.WrapContents=$false
    $row.Margin=[Windows.Forms.Padding]::Empty;$row.Anchor='Right'
    $actions=@{}
    foreach($k in 'Account','Law','Tools'){
        $b=[Windows.Forms.Button]::new();$b.AutoSize=$true;$b.Name='ArtCraftHomeEnvFix'+$k
        $b.Text=switch($k){Account{'계정·API 설정'}Law{'법제처 설정'}Tools{'파일·도구 설정'}}
        $b.Tag=$k;$b.Visible=$false
        $b.Add_Click({param($sender,$e) HES-OpenSettings ([string]$sender.Tag)})
        $actions[$k]=$b;$row.Controls.Add($b)
    }
    $pick=[Windows.Forms.Button]::new();$pick.Name='ArtCraftHomePickCadViewer';$pick.AutoSize=$true;$pick.Text='도면 뷰어 선택'
    $pick.Visible=CVX-CanChooseProjectViewer
    $pick.Add_Click({HES-PickCadViewer});$row.Controls.Add($pick)
    $box.Controls.Add($row,0,$buttonsRow);$box.SetColumnSpan($row,2)
    $tip=[Windows.Forms.ToolTip]::new()
    $tip.SetToolTip($auto,(Format-ArtCraftToolTip ('저장된 키의 모델 목록과 공개 테스트 조문만 조회합니다. 공사 자료와 AI 질문은 보내지 않습니다.')))
    $box.Tag=[pscustomobject]@{Badges=$badges;Buttons=$actions;ViewerPick=$pick;Tip=$tip}
    $box.Add_Disposed({param($sender,$e);$sender.Tag.Tip.Dispose()})
    $box
}
function HES-Paint($Box,$Rows){
    if(!$Box -or $Box.IsDisposed){return}
    $fix=@{Account=$false;Law=$false;Tools=$false}
    $Box.SuspendLayout()
    try{
        foreach($r in @($Rows)){
            $label=$Box.Tag.Badges[$r.Id]
            if(!$label){continue}
            $glyph=switch($r.State){Ok{[char]0x2713}Failed{[char]0x2717}default{[char]0x2022}}
            $label.ForeColor=switch($r.State){
                Ok{[Drawing.Color]::FromArgb(31,107,61)}
                Failed{[Drawing.Color]::FromArgb(176,37,48)}
                Pending{[Drawing.Color]::FromArgb(118,81,16)}
                default{[Drawing.Color]::FromArgb(78,88,103)}
            }
            $label.Text=('{0} {1} · {2}' -f $glyph,$r.Label,$r.Caption)
            $label.AccessibleName=$r.Label+' '+$r.Caption
            $label.AccessibleDescription=$r.Detail
            $Box.Tag.Tip.SetToolTip($label,(Format-ArtCraftToolTip ([string]$r.Detail)))
            if($r.State -cin 'Failed','Pending'){$fix[$r.Group]=$true}
        }
        foreach($k in $fix.Keys){$Box.Tag.Buttons[$k].Visible=$fix[$k]}
        if($Box.Tag.ViewerPick){$Box.Tag.ViewerPick.Visible=CVX-CanChooseProjectViewer}
    }finally{$Box.ResumeLayout($true)}
}
function HES-Refresh {
    $box=if($script:artHome){$script:artHome.Environment}
    if(!$box -or !$box.Visible -or $box.IsDisposed){return}
    try{HES-Paint $box @(HES-Snapshot)}
    catch{
        $labels=[ordered]@{Account='ChatGPT';Api='OpenAI API';Gemini='Gemini API';Claude='Claude API';Semantic='의미 벡터';Law='법제처';Data='자료 폴더';PdfView='PDF 뷰어';PdfExtract='PDF 분석';CadView='도면 뷰어';CadCli='도면 분석'}
        HES-Paint $box @(foreach($id in $labels.Keys){
            $group=if($id -cin 'Account','Api','Gemini','Claude'){'Account'}elseif($id -ceq 'Law'){'Law'}else{'Tools'}
            if($id -ceq 'Semantic'){HES-Row $id $labels[$id] $group Optional '선택 사항';continue}
            HES-Row $id $labels[$id] $group Pending '확인 필요' '설정에서 현재 상태를 확인하세요.'
        })
    }
}
function HES-Header($Left,$Box){
    $h=[Windows.Forms.TableLayoutPanel]::new()
    $h.AutoSize=$true;$h.AutoSizeMode='GrowAndShrink';$h.ColumnCount=2;$h.RowCount=2
    $h.Margin=[Windows.Forms.Padding]::Empty
    [void]$h.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$h.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))
    [void]$h.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    [void]$h.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    $h.Controls.Add($Left,0,0);$h.Controls.Add($Box,1,0)
    $h.Tag=[pscustomobject]@{Box=$Box;Left=$Left;Stacked=$false}
    $h.Add_SizeChanged({
        param($sender,$e)
        $s=$sender.Tag
        if(!$sender.Width -or !$s.Box.Visible){return}
        $next=$sender.Width -lt ($s.Box.GetPreferredSize([Drawing.Size]::Empty).Width+$s.Left.GetPreferredSize([Drawing.Size]::Empty).Width+26)
        if($s.Stacked -eq $next){return}
        $s.Stacked=$next
        $sender.SuspendLayout()
        try{
            if($next){
                $sender.SetCellPosition($s.Box,[Windows.Forms.TableLayoutPanelCellPosition]::new(0,1))
                $sender.SetColumnSpan($s.Box,2);$sender.SetColumnSpan($s.Left,2)
            }else{
                $sender.SetColumnSpan($s.Left,1);$sender.SetColumnSpan($s.Box,1)
                $sender.SetCellPosition($s.Box,[Windows.Forms.TableLayoutPanelCellPosition]::new(1,0))
            }
        }finally{$sender.ResumeLayout($true)}
    })
    $h
}
