#Requires -Version 5.1
function SPK-Preference([string]$Name,[string]$Value,[switch]$Save){
    $key=$null
    try{
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$id=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($script:appDir.ToUpperInvariant()))).Replace('-','').Substring(0,24)}
        finally{$sha.Dispose()}
        $path='Software\GongsaReview\SemanticPack\'+$id
        if($Save){
            $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($path)
            $key.SetValue($Name,$Value,[Microsoft.Win32.RegistryValueKind]::String)
        }else{
            $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($path)
            if($key){[string]$key.GetValue($Name,'')}
        }
    }catch{}finally{if($key){$key.Dispose()}}
}
function SPK-Text([string]$Status,[string]$Endpoint='',[string]$Detail=''){
    $remote=switch -Exact ($Endpoint){huggingface {'Hugging Face'} pypi {'PyPI'} pythonhosted {'PyPI 파일 서버'} default {'공식 다운로드 서버'}}
    switch -Exact ($Status){
        ready {'준비 완료 · 의미 검색 사용 가능'}
        checking {'구성요소 무결성과 오프라인 실행 확인 중…'}
        installing {'Hugging Face·PyPI에서 준비 중… · 약 550MB · 앱을 계속 쓸 수 있어요.'}
        network {"$remote 연결에 실패했어요. 방화벽·프록시·인터넷 연결을 확인하세요."}
        download {"$remote 다운로드를 마치지 못했어요. 네트워크를 확인한 뒤 재시도하세요."}
        packages {'의미 검색 팩 준비에 실패했어요. 준비 재시도를 눌러 주세요.'}
        integrity {'팩의 파일 크기·해시 또는 압축 내용이 맞지 않아 설치하지 않았어요.'}
        runtime {'오프라인 실행 검증 실패'+$(if($Detail){' · '+$Detail}else{''})+' · 상세 진단에서 준비 실패 단계를 확인하세요.'}
        setup_file {'자동 준비 스크립트가 없어요. 현재 릴리즈 후보 폴더를 다시 복사하세요.'}
        python_missing {'공식 Python 3.14 Windows embeddable package (64-bit) ZIP 전체를 _app/runtime/python-win-x64에 푼 뒤 다시 시도하세요. 일반 설치형은 팩 설치에 쓸 수 없습니다.'}
        disk {'디스크 공간이 부족해요. 1.25 GB 이상 확보한 뒤 재시도하세요.'}
        path {'팩 폴더를 확인하거나 쓸 수 없어요. 로컬 폴더 권한을 확인하세요.'}
        busy {'다른 앱 창에서 의미 검색 팩을 준비 중이에요. 잠시 뒤 재시도하세요.'}
        default {'선택 기능 · Hugging Face·PyPI에서 받은 뒤 의미 검색을 사용할 수 있어요.'}
    }
}
function SPK-RefreshUi {
    if($script:spkUi){
        $script:spkUi.Status.Text=SPK-Text $script:spkStatus $script:spkEndpoint $script:spkDetail
        $script:spkUi.Retry.Enabled=[bool](!$script:spkJob)
        $script:spkUi.Retry.Visible=$true
    }
    if(Get-Command AUS-SemanticUi -ErrorAction SilentlyContinue){AUS-SemanticUi}
    $u=$script:urUi
    if(!$u -or !$u.SemanticRow){HES-Refresh;return}
    $u.SemanticRow.Visible=[bool]$script:spkReady
    $u.Semantic.Enabled=[bool]$script:spkReady
    if($script:spkReady -and !$script:spkChoiceApplied){
        $script:spkChoiceApplied=$true
        $script:spkApplyingChoice=$true
        try{
            $u.Semantic.Checked=((SPK-Preference 'Enabled') -cne 'off')
            $u.SemanticFast.Enabled=$u.Semantic.Checked
        }finally{$script:spkApplyingChoice=$false}
    }
    HES-Refresh
}
function SPK-CloseTray {
    $tray=$script:spkTray
    $script:spkTray=$null
    if(!$tray){return}
    if($tray.Timer){try{$tray.Timer.Stop();$tray.Timer.Dispose()}catch{}}
    if($tray.Icon){try{$tray.Icon.Visible=$false}catch{};try{$tray.Icon.Dispose()}catch{}}
}
function SPK-TrayNotice([string]$State){
    $text=switch -CaseSensitive ($State){
        started {'의미 검색 팩을 다운로드 중이에요. 앱을 계속 사용할 수 있어요.'}
        ready {'설치와 검증이 끝났어요. 이제 의미 벡터 검색을 사용할 수 있어요.'}
        default {return}
    }
    if(!$text){return}
    try{
        if(!$script:spkTray){
            $script:spkTray=@{Icon=$null;Timer=$null}
            $script:spkTray.Icon=[Windows.Forms.NotifyIcon]::new()
            $script:spkTray.Icon.Icon=[Drawing.SystemIcons]::Information
            $script:spkTray.Icon.Text='공사자료 AI 검토 도우미'
            $script:spkTray.Timer=[Windows.Forms.Timer]::new()
            $script:spkTray.Timer.Interval=15000
            $script:spkTray.Timer.Add_Tick({SPK-CloseTray})
        }
        $tray=$script:spkTray
        $tray.Timer.Stop()
        $tray.Icon.Visible=$true
        $tray.Icon.ShowBalloonTip(5000,'의미 검색 팩',$text,[Windows.Forms.ToolTipIcon]::Info)
        $tray.Timer.Start()
    }catch{SPK-CloseTray} # Notification failure must not interrupt setup.
}
function SPK-PollProgress($Job){
    # Drain stderr on the UI timer; only a fixed marker is surfaced.
    for($i=0;$i -lt 32 -and $Job.Progress -and $Job.Progress.IsCompleted;$i++){
        try{$line=$Job.Progress.GetAwaiter().GetResult()}catch{$Job.Progress=$null;break}
        if($null -eq $line){$Job.Progress=$null;break}
        if(!$Job.DownloadStarted -and $Job.Mode -ceq 'install' -and $line -ceq 'ARTCRAFT_SEMANTIC_DOWNLOAD_STARTED'){
            $Job.DownloadStarted=$true
            SPK-TrayNotice 'started'
        }
        if($Job.Mode -ceq 'install' -and $script:spkUi -and $line -cmatch '^ARTCRAFT_SEMANTIC_PROGRESS (huggingface|pythonhosted) ([0-9]{1,10}) ([0-9]{1,10})$'){
            $kind=if($Matches[1] -ceq 'huggingface'){'모델 파일'}else{'실행 라이브러리'}
            $received=[long]$Matches[2];$total=[long]$Matches[3]
            $script:spkUi.Status.Text=if($total){
                '의미 검색 팩 · {0} · {1:0.0} / {2:0.0} MiB 받는 중' -f $kind,($received/1MB),($total/1MB)
            }else{
                '의미 검색 팩 · {0} · {1:0.0} MiB 받는 중' -f $kind,($received/1MB)
            }
        }
        try{$Job.Progress=$Job.Process.StandardError.ReadLineAsync()}catch{$Job.Progress=$null}
    }
}
function SPK-StopUi {
    $j=$script:spkJob
    $script:spkJob=$null
    # Setup is self-contained and publishes only a verified pack. If the app closes,
    # an in-flight installation can finish; the next launch validates it.
    if($j){try{$j.Timer.Stop();$j.Timer.Dispose()}catch{};try{$j.Process.Dispose()}catch{}}
}
function SPK-Start([switch]$Manual){
    if($script:spkJob -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){return}
    $ready=$null
    try{$ready=SE-Pack}catch{}
    $prior=SPK-Preference 'SetupOfficial1'
    if(!$Manual -and !$ready){
        if($prior){
            $pair=$prior -split '\|',3
            $script:spkStatus=$pair[0]
            if($script:spkStatus -cin 'checking','installing','ready','later'){$script:spkStatus='missing'}
            $script:spkEndpoint=if($pair.Length -gt 1){$pair[1]}else{''}
            $script:spkDetail=if($pair.Length -gt 2){$pair[2]}else{''}
            SPK-RefreshUi
            return
        }
        if(!(Get-ArtCraftPublicSemanticPython $script:appDir)){
            $script:spkStatus='python_missing';SPK-RefreshUi;return
        }
        $body="선택 기능: 의미 검색 팩을 준비할까요?`r`nHugging Face와 PyPI에서 약 550MB를 받습니다. 공사 자료는 전송하지 않으며 이후 의미 검색은 로컬에서 실행됩니다.`r`n건너뛰면 설정 > 파일·도구에서 나중에 받을 수 있습니다."
        if([Windows.Forms.MessageBox]::Show($f,$body,'의미 검색 팩','YesNo','Information','Button2') -ne 'Yes'){
            SPK-Preference 'SetupOfficial1' 'later' -Save
            $script:spkStatus='missing';SPK-RefreshUi;return
        }
    }
    $mode=if(!$Manual -and $ready){'check'}else{'install'}
    $p=$null
    try{
        $exe=if($mode -ceq 'check'){$ready.Exe}else{Get-ArtCraftPublicSemanticPython $script:appDir}
        $setup=Join-Path $script:appDir 'semantic/semantic_pack_setup.py'
        if(![IO.File]::Exists($setup)){throw 'SEMANTIC_SETUP_FILE_MISSING'}
        if(!(Test-ArtCraftPublicPe $exe)){throw 'SEMANTIC_SETUP_PYTHON_MISSING'}
        foreach($part in @($exe,$setup)){
            if(![IO.File]::Exists($part)){throw 'SEMANTIC_SETUP_RUNTIME_MISSING'}
            AP-AssertPlain $part
        }
        $script:spkStatus=if($mode -ceq 'install'){'installing'}else{'checking'}
        $script:spkEndpoint='';$script:spkDetail=''
        if($mode -ceq 'install'){SPK-Preference 'SetupOfficial1' 'installing' -Save}
        $si=[Diagnostics.ProcessStartInfo]::new()
        $si.FileName=$exe;$si.Arguments='-I -X utf8 -B '+(Quote-ArtCraftExtractionArg $setup)+' '+$mode
        $si.UseShellExecute=$false;$si.CreateNoWindow=$true
        $si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
        $si.StandardOutputEncoding=[Text.Encoding]::UTF8
        $p=[Diagnostics.Process]::new();$p.StartInfo=$si
        if(!$p.Start()){throw 'SEMANTIC_SETUP_PROCESS'}
        try{$p.PriorityClass=[Diagnostics.ProcessPriorityClass]::BelowNormal}catch{}
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=450
        $script:spkJob=@{Timer=$timer;Process=$p;Output=$p.StandardOutput.ReadToEndAsync();Progress=$p.StandardError.ReadLineAsync();Mode=$mode;DownloadStarted=$false}
        $timer.Add_Tick({SPK-Tick})
        $timer.Start()
    }catch{
        if($p){try{$p.Dispose()}catch{}}
        $script:spkStatus=switch -Exact ($_.Exception.Message){
            'SEMANTIC_SETUP_FILE_MISSING' {'setup_file'}
            'SEMANTIC_SETUP_PYTHON_MISSING' {'python_missing'}
            default {'runtime'}
        }
        $script:spkDetail=if($script:spkStatus -ceq 'runtime'){'START_PROCESS'}else{''}
        SPK-Preference 'SetupOfficial1' ($script:spkStatus+'||'+$script:spkDetail) -Save
    }
    SPK-RefreshUi
}
function SPK-Tick {
    $j=$script:spkJob
    if(!$j){return}
    SPK-PollProgress $j
    if(!$j.Process.HasExited -or !$j.Output.IsCompleted -or $j.Progress){return}
    $status='runtime';$endpoint='';$detail='NO_WORKER_RESULT'
    try{
        $data=ConvertFrom-Json -InputObject $j.Output.Result -ErrorAction Stop
        if($j.Process.ExitCode -eq 0 -and $data.status -ceq 'ready' -and (SE-Pack)){$status='ready'}
        elseif($data.status -cin 'missing','network','download','packages','integrity','runtime','disk','path','busy'){$status=$data.status}
        $detail=if($data.detail -cin 'platform','numpy_import','onnx_import','tokenizers_import','package_path','e5_session','child_exit','smoke_timeout','pack_python_launch'){$data.detail.ToUpperInvariant()}else{''}
        if($data.endpoint -cin 'huggingface','pypi','pythonhosted'){$endpoint=$data.endpoint}
    }catch{}
    SPK-StopUi
    $script:spkStatus=$status;$script:spkEndpoint=$endpoint;$script:spkDetail=$detail
    $script:spkReady=($status -ceq 'ready')
    if($status -cne 'busy'){SPK-Preference 'SetupOfficial1' ($status+'|'+$endpoint+'|'+$detail) -Save}
    Write-ArtCraftDiagnostic App semantic_pack_setup '-' -Code $(if($detail){$detail}else{$status.ToUpperInvariant()})
    SPK-RefreshUi
    if($script:spkReady -and $j.DownloadStarted){SPK-TrayNotice 'ready'}
    if($status -ceq 'network' -and $j.Mode -ceq 'install' -and $f -and $f.Visible -and !$script:job -and !$script:urRun){
        $message=(SPK-Text $status $endpoint)+[Environment]::NewLine+'기존 검색은 계속 쓸 수 있어요. 설정 > 파일·도구에서 재시도할 수 있어요.'
        [void][Windows.Forms.MessageBox]::Show($f,$message,'의미 검색 준비','OK','Information')
    }
}
function SPK-SettingsControls {
    $status=[Windows.Forms.TextBox]::new()
    $status.Name='ArtCraftSemanticPackStatus';$status.ReadOnly=$true;$status.TabStop=$false
    $retry=[Windows.Forms.Button]::new();$retry.Name='ArtCraftSemanticPackRetry';$retry.Text='구성요소 설치…'
    $retry.Add_Click({Show-ArtCraftPublicDependencyPage $f -Overview})
    $script:spkUi=@{Status=$status;Retry=$retry}
    SPK-RefreshUi
    $script:spkUi
}
