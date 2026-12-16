#Requires -Version 5.1

function Get-CraftTokenPath {
    param([int]$Port,[string]$AppDir=$PSScriptRoot)
    $configScript=Join-Path $AppDir 'Config.ps1'
    if(-not (Test-Path -LiteralPath $configScript -PathType Leaf)){throw 'Config.ps1이 없습니다. 배포 ZIP 전체를 다시 풀어 주세요.'}
    . $configScript
    $config=Read-CadAskConfig -AppDir $AppDir
    $directory=Resolve-ArtCraftCadTokenDirectory $AppDir $config
    if([string]::IsNullOrWhiteSpace($directory)){throw 'CadAsk.ini의 CADCraft 토큰 폴더를 확인하세요.'}
    Join-Path $directory ("cadcraft-control-$Port.token")
}

# Restrict this window preference to the two side panels and the verified CADCraft loopback process.
function Invoke-CraftSidePanels {
    param([int]$Port,[string]$AppDir=$PSScriptRoot,[switch]$Toggle,[int]$ExpectedPid=0)
    . (Join-Path $AppDir 'Config.ps1')
    $exe=Resolve-ArtCraftCadCraftExecutable -AppDir $AppDir
    if(-not ('ArtCraftCadLaunch' -as [type])){Add-Type -Path (Join-Path $AppDir 'ArtCraftCadLaunch.cs') -ErrorAction Stop}
    $p=[ArtCraftCadLaunch]::ProbeControl($Port,$exe)
    if($p.Status -cne 'controlled' -or ($ExpectedPid -and $p.ProcessId -ne $ExpectedPid)){throw 'CADCraft 제어 연결이 없어요. 작업을 저장하고 CADCraft를 다시 연결하세요.'}
    $born=[ArtCraftCadLaunch]::BirthOf($p.ProcessId,$exe)
    if(!$born){throw 'CADCraft 창이 바뀌었어요. 다시 눌러주세요.'}
    $path=Get-CraftTokenPath -Port $Port -AppDir $AppDir
    $file=Get-Item -LiteralPath $path -ErrorAction Stop
    if($file.PSIsContainer -or $file.Length -gt 512 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'CADCraft 제어 정보를 확인하지 못했어요.'}
    $token=[IO.File]::ReadAllText($file.FullName).Trim()
    if($token -cnotmatch '^[0-9a-fA-F]{32,128}$'){throw 'CADCraft 제어 정보를 확인하지 못했어요.'}
    $before=(Invoke-CraftTransport -Port $Port -Action Inspect -Request @{id=1;token=$token;method='ui.inspect';params=@{}}).ui
    if($before.showToolsets -isnot [bool] -or $before.showPalettes -isnot [bool]){throw '이 CADCraft 버전에서 좌우 패널 상태를 확인하지 못했어요.'}
    $show=($Toggle -and !$before.showToolsets -and !$before.showPalettes)
    if($before.showToolsets -ne $show -or $before.showPalettes -ne $show){
        $now=[ArtCraftCadLaunch]::ProbeControl($Port,$exe)
        if($now.Status -cne 'controlled' -or $now.ProcessId -ne $p.ProcessId -or [ArtCraftCadLaunch]::BirthOf($now.ProcessId,$exe) -ne $born){throw 'CADCraft 창이 바뀌었어요. 다시 눌러주세요.'}
        $null=Invoke-CraftTransport -Port $Port -Action Inspect -Request @{id=1;token=$token;method='ui.set';params=@{showToolsets=$show;showPalettes=$show}}
    }
    $after=(Invoke-CraftTransport -Port $Port -Action Inspect -Request @{id=1;token=$token;method='ui.inspect';params=@{}}).ui
    if($after.showToolsets -isnot [bool] -or $after.showPalettes -isnot [bool] -or $after.showToolsets -ne $show -or $after.showPalettes -ne $show){throw '좌우 패널 전환을 확인하지 못했어요.'}
    [pscustomobject]@{Before=$before;After=$after;Expanded=$show}
}

function Read-CraftNavigationToken([int]$Port,[string]$Action,[string]$AppDir=$PSScriptRoot){
    if($Port -lt 1024 -or $Port -gt 65535){throw '제어 포트는 1024~65535 사이여야 합니다.'}
    $path=Get-CraftTokenPath -Port $Port -AppDir $AppDir
    $noConnection='CADCraft 제어 연결이 없어요. 열린 도면을 저장하고 CADCraft를 닫은 뒤 도우미에서 다시 연결하세요.'
    try{
        $fi=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if($fi.PSIsContainer -or $fi.Length -gt 512 -or ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint)){
            throw 'CADCraft 제어 토큰 형식이 잘못됐습니다.'
        }
        $token=[IO.File]::ReadAllText($fi.FullName).Trim()
    }catch{
        $cause=$_.Exception.GetBaseException()
        if($cause -is [Management.Automation.ItemNotFoundException] -or $cause -is [IO.FileNotFoundException] -or $cause -is [IO.DirectoryNotFoundException]){
            throw (New-CraftReconnectException 'connect' $Action $noConnection)
        }
        throw
    }
    if($token -notmatch '^[0-9a-fA-F]{32,128}$'){throw 'CADCraft 제어 토큰 형식이 잘못됐습니다.'}
    $token
}

# Fixed inquiry/navigation and managed-copy operations only; never arbitrary model commands.
function Invoke-Craft {
    param([int]$Port,[ValidateSet('Inspect','RenderOverview','RenderCurrent','FocusWindow','Search','Select','Zoom','ZoomContext','Open','Save','SaveAs','Model','BackupGet','BackupSet')] [string]$Action,[string]$Value,[string]$WorkRoot,[string]$ExpectedActivePath,[string]$ExpectedSha,[string]$ExpectedState,[string]$ExpectedManifestSha,[switch]$RequireCleanOpen)
    $token=Read-CraftNavigationToken $Port $Action
    $rpc=@{id=1;token=$token;method='engine.execute';params=@{}}
    switch($Action){
        Inspect {$rpc.method='drawing.inspect';$rpc.params=@{entities=$false}}
        RenderOverview {$rpc.method='ui.render';$rpc.params=@{width=640;height=480;fit=$true;background='dark'}}
        RenderCurrent {$rpc.method='ui.render';$rpc.params=@{width=640;height=480;fit=$false;background='dark'}}
        FocusWindow {$rpc.method='ui.focus';$rpc.params=@{}}
        Search {
            if(-not $Value.Trim() -or $Value.Length -gt 100){throw '도면 검색어는 1~100자로 입력하세요.'}
            $rpc.params=@{command='texts';params=@{contains=$Value;limit=12}}
        }
        Select {
            if($Value -notmatch '^[0-9a-fA-F]{1,16}$'){throw '객체 번호가 올바르지 않습니다.'}
            $rpc.params=@{command='select';params=@{handles=@($Value)}}
        }
        Zoom {$rpc.params=@{command='zoom';params=@{mode='object'}}}
        ZoomContext {
            $percent=0
            if(-not [int]::TryParse($Value,[ref]$percent) -or $percent -lt 15 -or $percent -ge 100){throw '도면 링크 확대 배율이 올바르지 않습니다.'}
            $rpc.params=@{command='zoom';params=@{mode='realtime';factor=$percent/100.0}}
        }
        BackupGet {$rpc.params=@{command='getvar';params=@{name='ISAVEBAK'}}}
        BackupSet {
            if($Value -cnotmatch '^[01]$'){throw '백업 설정 값은 0 또는 1만 허용합니다.'}
            $rpc.params=@{command='setvar';params=@{name='ISAVEBAK';value=[int]$Value}}
        }
        {$_ -in 'Open','Save','SaveAs','Model'} {
            if([string]::IsNullOrWhiteSpace($WorkRoot)){throw '작업 사본 경로가 지정되지 않았습니다.'}
            $workModule=Join-Path $PSScriptRoot 'WorkingCopy.ps1'
            if(-not (Test-Path -LiteralPath $workModule -PathType Leaf)){throw 'WorkingCopy.ps1이 없습니다. 배포 ZIP 전체를 다시 풀어 주세요.'}
            . $workModule
            $targetPath=if($Action -eq 'Model'){$ExpectedActivePath}else{$Value}
            $managed=Get-CadWorkCopy -DrawingPath $targetPath -WorkRoot $WorkRoot
            if(-not $managed){throw '등록된 작업 사본에서만 열기·저장·모형 전환을 할 수 있습니다.'}
            if([string]::IsNullOrWhiteSpace($ExpectedSha) -or $managed.CurrentSha -cne $ExpectedSha){throw '작업 사본 파일이 준비 중 바뀌었습니다. 다시 선택하세요.'}
            if(($Action -in @('Save','SaveAs')) -and [string]::IsNullOrWhiteSpace($ExpectedManifestSha)){throw '작업 사본 등록 기록을 확인하지 못했습니다.'}
            if($ExpectedManifestSha -and $managed.ManifestSha -cne $ExpectedManifestSha){throw '작업 사본 등록 기록이 준비 중 바뀌었습니다. 다시 선택하세요.'}
            if($Action -eq 'Open' -and $RequireCleanOpen){
                $current=Invoke-Craft -Port $Port -Action Inspect
                if(!$ExpectedState -or $current.dirty -ne $false -or $current.blockEditor -or (Get-CraftStateStamp $current) -cne $ExpectedState){
                    throw '지금 열린 도면의 편집 상태가 바뀌었습니다. 저장하거나 닫은 뒤 다시 여세요.'
                }
            }
            if($Action -ne 'Open'){
                if([string]::IsNullOrWhiteSpace($ExpectedActivePath)){throw '저장할 현재 도면을 확인하지 못했습니다.'}
                $current=Invoke-Craft -Port $Port -Action Inspect
                Assert-CraftActivePath -Info $current -ExpectedPath $ExpectedActivePath
                if($current.blockEditor){throw '블록 편집을 마친 뒤 작업 사본을 준비하세요.'}
                if($ExpectedState -and (Get-CraftStateStamp $current) -cne $ExpectedState){throw '준비 중 현재 도면 상태가 바뀌었습니다. 다시 검색하세요.'}
                if($Action -eq 'Save' -and (Get-CraftCanonicalPath $ExpectedActivePath) -ine (Get-CraftCanonicalPath $managed.DrawingPath)){throw '현재 관리 사본과 저장 대상이 일치하지 않습니다.'}
            }
            switch($Action){
                Open {$rpc.method='app.open';$rpc.params=@{path=$managed.DrawingPath}}
                Save {$rpc.method='app.save';$rpc.params=@{path=$managed.DrawingPath}}
                SaveAs {$rpc.method='app.save';$rpc.params=@{path=$managed.DrawingPath}}
                Model {$rpc.params=@{command='layout.set';params=@{name='Model'}}}
            }
        }
    }
    Invoke-CraftTransport -Port $Port -Action $Action -Request $rpc
}

function Get-CraftReconnectReason($Failure,[string]$Action=''){
    for($e=$Failure.Exception;$e;$e=$e.InnerException){
        $kind=[string]$e.Data['ArtCraftCadTransport']
        if($kind -cin 'connect','send','receive','eof','startup'){
            if(!$Action -or [string]$e.Data['ArtCraftCadAction'] -ceq $Action){return $kind}
        }
    }
}
function New-CraftReconnectException([string]$Reason,[string]$Action,[string]$Message){
    $e=[IO.IOException]::new($Message)
    $e.Data['ArtCraftCadTransport']=$Reason
    $e.Data['ArtCraftCadAction']=$Action
    $e
}
function Invoke-CraftTransport {
    param([int]$Port,[string]$Action,[hashtable]$Request)
    $tcp=New-Object Net.Sockets.TcpClient
    $stream=$null;$buf=$null;$phase='connect';$noData=$false
    try{
        $async=$tcp.BeginConnect([Net.IPAddress]::Loopback,$Port,$null,$null)
        try { if(-not $async.AsyncWaitHandle.WaitOne(2000)){throw 'CONNECT_TIMEOUT'}; $tcp.EndConnect($async) } finally {$async.AsyncWaitHandle.Close()}
        $stream=$tcp.GetStream();$rpcTimeout=if($Action -in 'Open','Save','SaveAs'){20000}elseif($Action -in 'RenderOverview','RenderCurrent'){10000}else{3000};$stream.ReadTimeout=$rpcTimeout;$stream.WriteTimeout=$rpcTimeout
        $payload=[Text.Encoding]::UTF8.GetBytes(($Request | ConvertTo-Json -Depth 10 -Compress)+"`n")
        $phase='send'
        $stream.Write($payload,0,$payload.Length)
        $phase='receive'
        $buf=New-Object IO.MemoryStream
        $block=New-Object byte[] 8192
        $finished=$false
        while(-not $finished -and $buf.Length -le 512KB){
            $n=$stream.Read($block,0,$block.Length)
            if($n -le 0){$noData=($buf.Length -eq 0);break}
            $end=[Array]::IndexOf($block,[byte]10,0,$n)
            if($end -ge 0){$buf.Write($block,0,$end);$finished=$true}else{$buf.Write($block,0,$n)}
        }
        $phase=if($noData){'eof'}else{'protocol'}
        if(-not $finished -or $buf.Length -gt 512KB){throw 'BAD_FRAME'}
        $out=[Text.Encoding]::UTF8.GetString($buf.ToArray()) | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $warning='CADCraft 제어 연결에 실패했습니다. 포트, 실행 상태, 제어 옵션을 확인하세요.'
        if($phase -cin 'connect','send','receive','eof'){throw (New-CraftReconnectException $phase $Action $warning)}
        throw $warning
    } finally {
        if($buf){$buf.Dispose()};if($stream){$stream.Dispose()};$tcp.Dispose()
    }
    if($out.id -ne 1 -or $out.ok -ne $true){throw 'CADCraft가 작업을 받아들이지 않았습니다. 도면 및 버전을 확인하세요.'}
    $out.result
}


function Get-CraftCanonicalPath([string]$Path){
    if([string]::IsNullOrWhiteSpace($Path)){throw '저장된 도면 파일을 먼저 선택하세요.'}
    try{[IO.Path]::GetFullPath($Path)}catch{throw '도면 경로를 확인할 수 없습니다.'}
}

function Get-CraftDiskSha([string]$Path){
    try{
        $file=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($file.PSIsContainer -or $file.Extension -notin '.dwg','.dxf'){throw 'INVALID_DRAWING_FILE'}
        (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    }catch{throw 'DWG 또는 DXF 파일을 읽을 수 없습니다. 도면 파일을 다시 선택하세요.'}
}

function Assert-CraftActivePath($Info,[string]$ExpectedPath){
    if(-not $Info.path -or (Get-CraftCanonicalPath ([string]$Info.path)) -ine (Get-CraftCanonicalPath $ExpectedPath)){
        throw '현재 도면이 바뀌었습니다. 작업 사본을 다시 선택하세요.'
    }
}

function Get-CraftStateStamp($Info){
    [ordered]@{path=$(if($Info.path){Get-CraftCanonicalPath ([string]$Info.path)}else{''});dirty=$Info.dirty;space=$Info.space;blockEditor=$Info.blockEditor;entities=$Info.entityCount;extents=$Info.extents}|ConvertTo-Json -Depth 6 -Compress
}

function Get-CraftReadWarnings($Info){
    $notes=if($null -eq $Info.readNotes){0}else{@($Info.readNotes).Count}
    $skipped=0L
    if($Info.skipped){$null=[long]::TryParse([string]$Info.skipped.count,[ref]$skipped)}
    $warnings=@()
    if($notes -gt 0){$warnings+='CADCraft가 도면 판독 안내 '+$notes+'건을 보고했습니다. 일부 객체나 형식이 빠졌을 수 있습니다.'}
    if($skipped -gt 0){$warnings+='CADCraft가 해석하지 못한 레코드가 '+$skipped+'개 있습니다.'}
    [pscustomobject]@{ReadNoteCount=$notes;SkippedCount=$skipped;Warnings=$warnings}
}

function Wait-CraftWorkDrawing([int]$Port,[string]$DrawingPath){
    foreach($delay in @(0,200,600,1200)){
        if($delay){Start-Sleep -Milliseconds $delay}
        $info=Invoke-Craft -Port $Port -Action Inspect
        if($info.path -and (Get-CraftCanonicalPath ([string]$info.path)) -ieq (Get-CraftCanonicalPath $DrawingPath)){return $info}
    }
    throw '작업 사본을 연 상태를 확인하지 못했습니다. CADCraft 창을 확인하세요.'
}

function Get-CraftBackupMode([int]$Port){
    $mode=Invoke-Craft -Port $Port -Action BackupGet
    if(-not $mode -or [string]$mode.name -cne 'ISAVEBAK' -or [string]$mode.value -notin @('0','1')){
        throw 'CADCraft의 ISAVEBAK 값을 확인하지 못했습니다. 저장하지 않았습니다.'
    }
    [int]$mode.value
}

function Save-CraftManagedDrawing {
    param([int]$Port,$Work,[string]$ExpectedActivePath,$ExpectedInfo,[switch]$AdoptMemory)
    . (Join-Path $PSScriptRoot 'WorkingCopy.ps1')
    $currentWork=Get-CadWorkCopy -DrawingPath $Work.DrawingPath -WorkRoot $Work.WorkRoot
    if(-not $currentWork -or $currentWork.SessionId -cne $Work.SessionId -or $currentWork.CurrentSha -cne $Work.CurrentSha -or $currentWork.ManifestSha -cne $Work.ManifestSha -or $currentWork.Revision -ne $Work.Revision){throw '작업 사본의 등록 상태나 내용이 바뀌었습니다. 다시 선택하세요.'}
    $before=Invoke-Craft -Port $Port -Action Inspect
    Assert-CraftActivePath -Info $before -ExpectedPath $ExpectedActivePath
    if($before.blockEditor){throw '블록 편집을 마친 뒤 작업 사본을 준비하세요.'}
    if($ExpectedInfo -and (Get-CraftStateStamp $before) -cne (Get-CraftStateStamp $ExpectedInfo)){throw '저장 준비 중 현재 도면 상태가 바뀌었습니다. 다시 검색하세요.'}
    $stamp=Get-CraftStateStamp $before
    $receipt=Begin-CadWorkSave -Work $currentWork -ExpectedSha $currentWork.CurrentSha
    if(-not $receipt -or $receipt.Mode -cne 'SingleFile' -or $receipt.SessionId -cne $currentWork.SessionId){throw '같은 작업 파일의 저장 준비를 확인하지 못했습니다.'}
    $action=if($AdoptMemory){'SaveAs'}else{'Save'}
    $originalBackup=Get-CraftBackupMode $Port
    $restoreNeeded=$false;$restoreConfirmed=$false;$saveFailed=$false;$result=$null
    try{
        if($originalBackup -ne 0){
            # The flag is set before the request: a lost reply can still mean it changed.
            $restoreNeeded=$true
            $null=Invoke-Craft -Port $Port -Action BackupSet -Value '0'
            if((Get-CraftBackupMode $Port) -ne 0){throw 'BACKUP_SUPPRESSION_NOT_CONFIRMED'}
        }
        # Same managed destination, no checkpoint copy, never pathless QSAVE.
        $saved=Invoke-Craft -Port $Port -Action $action -Value $currentWork.DrawingPath -WorkRoot $currentWork.WorkRoot -ExpectedActivePath $ExpectedActivePath -ExpectedSha $currentWork.CurrentSha -ExpectedState $stamp -ExpectedManifestSha $currentWork.ManifestSha
        if(-not $saved.path -or (Get-CraftCanonicalPath ([string]$saved.path)) -ine (Get-CraftCanonicalPath $currentWork.DrawingPath) -or [long]$saved.bytes -le 0){throw 'SAVE_REPLY_NOT_CONFIRMED'}
        $after=Invoke-Craft -Port $Port -Action Inspect
        Assert-CraftActivePath -Info $after -ExpectedPath $currentWork.DrawingPath
        if($after.dirty -ne $false -or $after.blockEditor){throw 'SAVED_DRAWING_NOT_CLEAN'}
        $updated=Complete-CadWorkSave -Work $currentWork -Receipt $receipt
        if(-not $updated -or $updated.CurrentSha -cne (Get-CraftDiskSha $updated.DrawingPath)){throw 'SAVED_DIGEST_NOT_CONFIRMED'}
        $saveWarnings=if($null -eq $saved.warnings){0}else{@($saved.warnings).Count}
        $result=[pscustomobject]@{Work=$updated;Info=$after;SaveWarningCount=$saveWarnings;BackupModeBefore=$originalBackup;BackupModeRestored=$false}
    }catch{
        # A write with an uncertain outcome is never retried or marked complete here.
        $saveFailed=$true
    }finally{
        if($restoreNeeded){
            # One restore request only. A read can confirm restoration even if its reply was lost.
            try{$null=Invoke-Craft -Port $Port -Action BackupSet -Value ([string]$originalBackup)}catch{}
        }
        try{$restoreConfirmed=((Get-CraftBackupMode $Port) -eq $originalBackup)}catch{$restoreConfirmed=$false}
    }
    if(-not $restoreConfirmed){throw 'CADCraft의 ISAVEBAK 백업 설정 복원을 확인하지 못했습니다. 현재 값을 확인하세요. 저장을 자동 재시도하지 않습니다.'}
    if($saveFailed){throw '같은 작업 파일의 저장 완료를 확인하지 못했습니다. 자동 재시도하지 않습니다. 최초 원본 기준본은 유지했습니다.'}
    $result.BackupModeRestored=$true
    $result
}

function Prepare-CraftDrawing {
    param([int]$Port,[Parameter(Mandatory=$true)][string]$WorkRoot,[string]$ExpectedDrawingPath)
    $workModule=Join-Path $PSScriptRoot 'WorkingCopy.ps1'
    if(-not (Test-Path -LiteralPath $workModule -PathType Leaf)){throw 'WorkingCopy.ps1이 없습니다. 배포 ZIP 전체를 다시 풀어 주세요.'}
    . $workModule
    $info=Invoke-Craft -Port $Port -Action Inspect
    if($ExpectedDrawingPath){Assert-CraftActivePath -Info $info -ExpectedPath $ExpectedDrawingPath}
    if(-not $info.path){throw '먼저 원본 DWG 또는 DXF 파일을 선택하세요. 이름 없는 도면은 자동 저장하지 않습니다.'}
    if($info.blockEditor){throw '블록 편집을 마친 뒤 작업 사본을 준비하세요.'}
    $activePath=Get-CraftCanonicalPath ([string]$info.path)
    $null=Get-CraftDiskSha $activePath
    $readBefore=Get-CraftReadWarnings $info
    $work=Get-CadWorkCopy -DrawingPath $activePath -WorkRoot $WorkRoot
    $created=$false;$adopted=$false;$autoSaved=$false;$switched=$false;$saveWarningCount=0
    $sourcePath='';$sourceSha=''
    if(-not $work){
        $sourcePath=$activePath;$sourceSha=Get-CraftDiskSha $sourcePath
        $stateBeforeCopy=Get-CraftStateStamp $info
        $work=New-CadWorkCopy -SourcePath $sourcePath -WorkRoot $WorkRoot
        $created=$true
        $beforeSha=$work.CurrentSha
        if($work.SourceSha -cne $sourceSha -or (Get-CraftDiskSha $sourcePath) -cne $sourceSha){throw '복사 중 원본 파일이 바뀌었습니다. 원본을 다시 선택하세요.'}
        $now=Invoke-Craft -Port $Port -Action Inspect
        if((Get-CraftStateStamp $now) -cne $stateBeforeCopy){throw '복사 중 현재 도면 상태가 바뀌었습니다. 다시 선택하세요.'}
        if($now.dirty -ne $false){
            # Preserve edits already in memory without reopening the unchanged source bytes.
            $save=Save-CraftManagedDrawing -Port $Port -Work $work -ExpectedActivePath $sourcePath -ExpectedInfo $now -AdoptMemory
            $work=$save.Work;$info=$save.Info;$saveWarningCount+=$save.SaveWarningCount
            $adopted=$true;$autoSaved=$true
        }else{
            $null=Invoke-Craft -Port $Port -Action Open -Value $work.DrawingPath -WorkRoot $work.WorkRoot -ExpectedSha $work.CurrentSha
            $info=Wait-CraftWorkDrawing -Port $Port -DrawingPath $work.DrawingPath
        }
        if((Get-CraftDiskSha $sourcePath) -cne $sourceSha){throw '준비 중 원본 파일의 변경이 감지되었습니다. 최초 기준본을 유지했으니 원본 상태를 확인하세요.'}
    }else{$beforeSha=$work.CurrentSha}
    Assert-CraftActivePath -Info $info -ExpectedPath $work.DrawingPath
    if($info.blockEditor){throw '블록 편집을 마친 뒤 작업 사본을 준비하세요.'}
    if($info.space -ne 'Model'){
        $work=Get-CadWorkCopy -DrawingPath $work.DrawingPath -WorkRoot $WorkRoot
        $null=Invoke-Craft -Port $Port -Action Model -WorkRoot $WorkRoot -ExpectedActivePath $work.DrawingPath -ExpectedSha $work.CurrentSha -ExpectedState (Get-CraftStateStamp $info)
        $info=Invoke-Craft -Port $Port -Action Inspect
        Assert-CraftActivePath -Info $info -ExpectedPath $work.DrawingPath
        if($info.space -ne 'Model'){throw '작업 사본을 모형 공간으로 전환하지 못했습니다.'}
        $switched=$true
    }
    if($info.dirty -ne $false){
        $work=Get-CadWorkCopy -DrawingPath $work.DrawingPath -WorkRoot $WorkRoot
        $save=Save-CraftManagedDrawing -Port $Port -Work $work -ExpectedActivePath $work.DrawingPath -ExpectedInfo $info
        $work=$save.Work;$info=$save.Info;$saveWarningCount+=$save.SaveWarningCount;$autoSaved=$true
    }
    $identity=Get-CraftIdentity $Port
    Assert-CraftActivePath -Info $identity.info -ExpectedPath $work.DrawingPath
    $work=Get-CadWorkCopy -DrawingPath $work.DrawingPath -WorkRoot $WorkRoot
    $identityData=$identity.fingerprint|ConvertFrom-Json
    if($work.CurrentSha -cne $identityData.sha256){throw '준비 확인 중 작업 사본이 바뀌었습니다. 다시 검색하세요.'}
    $readAfter=Get-CraftReadWarnings $identity.info
    $notes=[Math]::Max($readBefore.ReadNoteCount,$readAfter.ReadNoteCount)
    $skipped=[Math]::Max($readBefore.SkippedCount,$readAfter.SkippedCount)
    if($work.WarningCounts){
        $notes=[Math]::Max([long]$notes,[long]$work.WarningCounts.ReadNoteCount)
        $skipped=[Math]::Max([long]$skipped,[long]$work.WarningCounts.SkippedCount)
        $saveWarningCount=[Math]::Max([long]$saveWarningCount,[long]$work.WarningCounts.SaveWarningCount)
    }
    $work=Set-CadWorkWarnings -Work $work -ReadNoteCount $notes -SkippedCount $skipped -SaveWarningCount $saveWarningCount
    $warnings=@()
    if($notes -gt 0){$warnings+='이 작업 사본의 판독 안내가 '+$notes+'건 기록돼 있습니다. 사본 저장 뒤에도 이미 확인된 누락 가능성을 유지합니다.'}
    if($skipped -gt 0){$warnings+='이 작업 사본에 해석하지 못한 레코드 '+$skipped+'개가 기록돼 있습니다.'}
    if($saveWarningCount -gt 0){$warnings+='CADCraft가 작업 사본 저장 안내 '+$saveWarningCount+'건을 보고했습니다. 최초 기준본과 판독 누락을 확인하세요.'}
    [pscustomobject]@{
        Work=$work
        Identity=$identity
        Preparation=[pscustomobject]@{Created=$created;AdoptedMemory=$adopted;AutoSaved=$autoSaved;SwitchedToModel=$switched;BeforeSha=$beforeSha;AfterSha=$work.CurrentSha;ReadNoteCount=$notes;SkippedCount=$skipped;SaveWarningCount=$saveWarningCount;WarningCount=($notes+$skipped+$saveWarningCount);Warnings=$warnings}
    }
}

function Open-CraftWorkDrawing {
    param([int]$Port,[Parameter(Mandatory=$true)][string]$SourcePath,[Parameter(Mandatory=$true)][string]$WorkRoot)
    $workModule=Join-Path $PSScriptRoot 'WorkingCopy.ps1'
    if(-not (Test-Path -LiteralPath $workModule -PathType Leaf)){throw 'WorkingCopy.ps1이 없습니다. 배포 ZIP 전체를 다시 풀어 주세요.'}
    . $workModule
    $source=Get-CraftCanonicalPath $SourcePath
    $sourceSha=Get-CraftDiskSha $source
    $current=Invoke-Craft -Port $Port -Action Inspect
    $sameActive=$current.path -and (Get-CraftCanonicalPath ([string]$current.path)) -ieq $source
    $existing=Get-CadWorkCopy -DrawingPath $source -WorkRoot $WorkRoot
    if($existing){
        # Re-selecting a managed revision keeps its in-memory edits and source identity.
        if($sameActive){return (Prepare-CraftDrawing -Port $Port -WorkRoot $WorkRoot -ExpectedDrawingPath $source)}
        $null=Invoke-Craft -Port $Port -Action Open -Value $existing.DrawingPath -WorkRoot $existing.WorkRoot -ExpectedSha $existing.CurrentSha
        $null=Wait-CraftWorkDrawing -Port $Port -DrawingPath $existing.DrawingPath
        return (Prepare-CraftDrawing -Port $Port -WorkRoot $WorkRoot -ExpectedDrawingPath $existing.DrawingPath)
    }
    if($sameActive -and $current.dirty -ne $false){
        return (Prepare-CraftDrawing -Port $Port -WorkRoot $WorkRoot -ExpectedDrawingPath $source)
    }
    $work=New-CadWorkCopy -SourcePath $source -WorkRoot $WorkRoot
    if($work.SourceSha -cne $sourceSha -or (Get-CraftDiskSha $source) -cne $sourceSha){throw '복사 중 원본 파일이 바뀌었습니다. 원본을 다시 선택하세요.'}
    $null=Invoke-Craft -Port $Port -Action Open -Value $work.DrawingPath -WorkRoot $work.WorkRoot -ExpectedSha $work.CurrentSha
    $null=Wait-CraftWorkDrawing -Port $Port -DrawingPath $work.DrawingPath
    $result=Prepare-CraftDrawing -Port $Port -WorkRoot $WorkRoot -ExpectedDrawingPath $work.DrawingPath
    if((Get-CraftDiskSha $source) -cne $sourceSha){throw '준비 중 원본 파일의 변경이 감지되었습니다. 최초 기준본을 유지했으니 원본 상태를 확인하세요.'}
    $result.Preparation.Created=$true
    $result
}

function Get-CraftIdentity([int]$Port,[string]$ExpectedSpace='Model'){
    $info=Invoke-Craft $Port Inspect
    if(-not $info.path -or $info.dirty -ne $false -or $info.blockEditor -or $info.space -cne $ExpectedSpace){
        if($ExpectedSpace -cne 'Model'){throw '요청한 종이 배치에서 저장된 도면을 확인하지 못했습니다.'}
        throw '먼저 저장된 도면 사본을 CADCraft의 모형 공간에서 열고 편집을 마치세요.'
    }
    $f=Get-Item -LiteralPath ([string]$info.path) -ErrorAction Stop
    if($f.PSIsContainer -or $f.Extension -notin '.dwg','.dxf'){throw '저장된 DWG 또는 DXF가 아닙니다.'}
    $sha=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    $fingerprint=[ordered]@{path=$f.FullName;write=$f.LastWriteTimeUtc.Ticks;size=$f.Length;sha256=$sha;space=$info.space;entities=$info.entityCount;extents=$info.extents} | ConvertTo-Json -Compress -Depth 6
    [pscustomobject]@{fingerprint=$fingerprint;name=$f.Name;info=$info}
}

function Search-CraftEvidence([int]$Port,[string]$Search,[string]$WorkRoot) {
    $searchTerm=$Search.Trim()
    if(-not $searchTerm -or $searchTerm.Length -gt 100){throw '도면 검색어는 1~100자로 입력하세요.'}
    $prepared=$null
    if(-not [string]::IsNullOrWhiteSpace($WorkRoot)){$prepared=Prepare-CraftDrawing -Port $Port -WorkRoot $WorkRoot}
    $d=if($prepared){$prepared.Identity}else{Get-CraftIdentity $Port}
    $found=Invoke-Craft $Port Search $searchTerm
    if((Get-CraftIdentity $Port).fingerprint -cne $d.fingerprint){throw '검색 중 도면이 바뀌었습니다. 다시 검색하세요.'}
    $refs=@{}
    $lines=@()
    $prefix=[Guid]::NewGuid().ToString('N').Substring(0,10).ToUpperInvariant()
    $i=0
    foreach($row in @($found.texts)){
        if([string]$row.handle -notmatch '^[0-9A-Fa-f]{1,16}$' -or [string]::IsNullOrWhiteSpace([string]$row.text)){continue}
        $id='C'+$prefix+'-'+(++$i)
        $rowKey=$row | ConvertTo-Json -Compress -Depth 12
        $refs[$id]=[pscustomobject]@{row=$row;rowKey=$rowKey}
        $label=([string]$row.text -replace '[\r\n\t]+',' ').Trim()
        if($label.Length -gt 160){$label=$label.Substring(0,160)+'…'}
        $layer=[string]$row.layer
        if($layer.Length -gt 80){$layer=$layer.Substring(0,80)+'…'}
        $lines+=('['+$id+'] '+$label+' | 레이어: '+$layer)
    }
    [pscustomobject]@{port=$Port;identity=$d;query=$searchTerm;references=$refs;lines=$lines;total=[int]$found.count;work=$(if($prepared){$prepared.Work}else{$null});preparation=$(if($prepared){$prepared.Preparation}else{$null})}
}

function Get-CraftAnswerRefs($Context,[string]$AnswerText) {
    if(-not $Context){return}
    $seen=@{}
    foreach($m in [regex]::Matches($AnswerText,'\[(C[A-F0-9]{10}-\d{1,2})\]')){
        $id=$m.Groups[1].Value
        if($Context.references.ContainsKey($id) -and -not $seen.ContainsKey($id)){
            $seen[$id]=$true
            $id
        }
    }
}

function Show-CraftReference($Context,[string]$ID,[Threading.CancellationToken]$Cancel = [Threading.CancellationToken]::None,[ValidateRange(15,100)][int]$ZoomPercent=100){
    if(-not $Context -or -not $Context.references.ContainsKey($ID)){throw '현재 검색에서 확인된 근거가 아닙니다.'}
    $Cancel.ThrowIfCancellationRequested()
    $port=[int]$Context.port
    $target=$Context.references[$ID]
    if((Get-CraftIdentity $port).fingerprint -cne $Context.identity.fingerprint){throw '도면 또는 배치가 달라졌습니다. 다시 검색하세요.'}
    $Cancel.ThrowIfCancellationRequested()
    $searchQuery=if($target.query){$target.query}else{$Context.query}
    $now=Invoke-Craft $port Search $searchQuery
    $matched=@($now.texts | Where-Object { ($_ | ConvertTo-Json -Compress -Depth 12) -ceq $target.rowKey })
    if($matched.Count -ne 1 -or (Get-CraftIdentity $port).fingerprint -cne $Context.identity.fingerprint){
        throw '대상 객체를 다시 확인하지 못했습니다. 새로 검색하세요.'
    }
    $Cancel.ThrowIfCancellationRequested()
    $selected=Invoke-Craft $port Select ([string]$target.row.handle)
    if($selected.selected -ne 1 -or $selected.handles[0] -ine $target.row.handle){throw 'CADCraft 화면에 객체가 선택되지 않았습니다.'}
    $Cancel.ThrowIfCancellationRequested()
    $null=Invoke-Craft $port Zoom
    $Cancel.ThrowIfCancellationRequested()
    $after=Get-CraftIdentity $port
    if($ZoomPercent -lt 100){
        if($after.fingerprint -cne $Context.identity.fingerprint -or @($after.info.selection) -inotcontains [string]$target.row.handle){throw '확대 대상이 바뀌었습니다. 도면을 다시 확인하세요.'}
        $Cancel.ThrowIfCancellationRequested()
        $null=Invoke-Craft -Port $port -Action ZoomContext -Value ([string]$ZoomPercent)
        $Cancel.ThrowIfCancellationRequested()
        $after=Get-CraftIdentity $port
    }
    if($after.fingerprint -cne $Context.identity.fingerprint -or @($after.info.selection) -inotcontains [string]$target.row.handle){
        throw '선택 또는 현재 도면을 확인하지 못했습니다. CADCraft 화면을 확인하세요.'
    }
}

function Get-CraftOverviewImage([int]$Port,[string]$Fingerprint,[switch]$CurrentView){
    if([string]::IsNullOrWhiteSpace($Fingerprint) -or (Get-CraftIdentity $Port).fingerprint -cne $Fingerprint){return}
    $picture=Invoke-Craft -Port $Port -Action $(if($CurrentView){'RenderCurrent'}else{'RenderOverview'})
    if((Get-CraftIdentity $Port).fingerprint -cne $Fingerprint){return}
    if($picture.width -ne 640 -or $picture.height -ne 480 -or $picture.bytes -lt 32 -or $picture.bytes -gt 350KB -or [string]$picture.pngBase64 -notmatch '^[A-Za-z0-9+/]+={0,2}$'){return}
    $raw=[Convert]::FromBase64String([string]$picture.pngBase64)
    if($raw.Length -ne $picture.bytes -or [BitConverter]::ToString($raw,0,8) -ne '89-50-4E-47-0D-0A-1A-0A'){return}
    [string]$picture.pngBase64
}
