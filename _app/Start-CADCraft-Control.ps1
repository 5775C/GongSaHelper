#Requires -Version 5.1
param([switch]$CoreOnly,[switch]$CheckOnly,[switch]$GuiErrors,[switch]$Startup,[switch]$Minimize,[switch]$PassThru,[string]$ViewerExecutablePath)
$ErrorActionPreference='Stop'

function New-CadCraftProcessInfo {
    param([string]$AppDir=$PSScriptRoot,[string]$ExplicitViewerPath)
    $configScript=Join-Path $AppDir 'Config.ps1'
    if(-not (Test-Path -LiteralPath $configScript -PathType Leaf)){throw 'CONFIG_SCRIPT_MISSING'}
    . $configScript
    $config=Read-CadAskConfig -AppDir $AppDir
    $exe=if($ExplicitViewerPath){$ExplicitViewerPath}else{Resolve-ArtCraftCadCraftExecutable -AppDir $AppDir -Config $config}
    if($ExplicitViewerPath -and !(Test-ArtCraftCadCraftGuiPath $exe)){throw 'CADCRAFT_EXECUTABLE_MISSING'}
    if($exe){$exe=(Get-Item -LiteralPath $exe -ErrorAction Stop).FullName}
    $tokenDir=Resolve-ArtCraftCadTokenDirectory $AppDir $config
    $local=[string]$env:LOCALAPPDATA
    if($local -notmatch '^[A-Za-z]:[\\/]'){throw 'CADCRAFT_LOCAL_PROFILE_REQUIRED'}
    $key=[BitConverter]::ToString(([Security.Cryptography.SHA256]::Create()).ComputeHash([Text.Encoding]::UTF8.GetBytes(([IO.Path]::GetFullPath($AppDir)).ToUpperInvariant()))).Replace('-','').Substring(0,16)
    $configDir=Join-Path $local ('GongsaReview\CADCraftFallback\'+$key)
    if(-not (Test-Path -LiteralPath $exe -PathType Leaf)){throw 'CADCRAFT_EXECUTABLE_MISSING'}
    if([string]::IsNullOrWhiteSpace($tokenDir) -or [string]::IsNullOrWhiteSpace($configDir)){throw 'CADCRAFT_DIRECTORIES_REQUIRED'}
    $port=[int]$config.CadCraftPort
    if($port -lt 1024 -or $port -gt 65535){throw 'CADCRAFT_PORT_INVALID'}
    $startInfo=New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName=$exe
    $startInfo.WorkingDirectory=Split-Path -Parent $exe
    $startInfo.Arguments='--control '+$port
    $startInfo.UseShellExecute=$false
    # Only the new CADCraft process receives these paths. The caller's environment,
    # user profile settings and system PATH are left unchanged.
    $startInfo.EnvironmentVariables['LOCALAPPDATA']=$tokenDir
    $startInfo.EnvironmentVariables['CADCRAFT_CONFIG_DIR']=$configDir
    $startInfo
}

function New-ArtCraftCadStartResult([string]$Status,[int]$ProcessId=0){
    [pscustomobject]@{Status=$Status;ProcessId=$ProcessId}
}
function Test-ArtCraftCadLaunchToken([string]$Folder,[int]$Port){
    # A legacy instance with the right executable/port but without this installation's token
    # must not be restarted or sent commands on behalf of this launcher.
    try{
        $path=Join-Path $Folder ("cadcraft-control-$Port.token")
        $f=Get-Item -LiteralPath $path -ErrorAction Stop
        if($f.PSIsContainer -or $f.Length -lt 32 -or $f.Length -gt 512){return $false}
        [IO.File]::ReadAllText($f.FullName).Trim() -match '^[0-9a-fA-F]{32,128}$'
    }catch{$false}
}
# Stock CADCraft uses the persisted profile; the bundled TextAA fork has no selection-hover hit test.
function Set-ArtCraftCadHoverProfile([string]$Dir,[string]$AppDir) {
    $profile=Join-Path $Dir 'app.ron'
    $template=Join-Path $AppDir 'runtime\CADCraft-fallback-profile.ron'
    $text=if([IO.File]::Exists($profile)){[IO.File]::ReadAllText($profile)}else{[IO.File]::ReadAllText($template)}
    $pattern='(\\"SELECTIONPREVIEW\\"\s*:\s*)[0-9]+'
    if([regex]::Matches($text,$pattern).Count -ne 1){throw 'CADCRAFT_HOVER_PROFILE_INVALID'}
    $patched=[regex]::Replace($text,$pattern,'${1}0')
    if($patched -cne $text -or ![IO.File]::Exists($profile)){
        $tmp=$profile+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        try{[IO.File]::WriteAllText($tmp,$patched,[Text.UTF8Encoding]::new($false));if([IO.File]::Exists($profile)){[IO.File]::Replace($tmp,$profile,($tmp+'.bak'))}else{[IO.File]::Move($tmp,$profile)}}
        finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)};if([IO.File]::Exists($tmp+'.bak')){[IO.File]::Delete($tmp+'.bak')}}
    }
}
function Invoke-ArtCraftCadLaunch {
    param([Diagnostics.ProcessStartInfo]$Spec,[int]$Port,[string]$AppDir=$PSScriptRoot,[switch]$Minimize)
    if(-not ('ArtCraftCadLaunch' -as [type])){
        Add-Type -Path (Join-Path $AppDir 'ArtCraftCadLaunch.cs') -ErrorAction Stop
    }
    $folder=$Spec.EnvironmentVariables['LOCALAPPDATA']
    $gate=[Threading.Mutex]::new($false,('Local\ArtCraft.CadLaunch.'+$Port))
    $owned=$false;$process=$null
    try{
        try{$owned=$gate.WaitOne(3200)}catch [Threading.AbandonedMutexException]{$owned=$true}
        if(!$owned){return (New-ArtCraftCadStartResult 'startup_in_progress')}
        $before=[ArtCraftCadLaunch]::ProbeControl($Port,$Spec.FileName)
        switch -Exact ($before.Status){
            'controlled' {
                if(Test-ArtCraftCadLaunchToken $folder $Port){return (New-ArtCraftCadStartResult 'already_running' $before.ProcessId)}
                return (New-ArtCraftCadStartResult 'control_token_missing' $before.ProcessId)
            }
            'free' {break}
            default {return (New-ArtCraftCadStartResult $before.Status)}
        }
        # Do not compete with an active IPv6-only/wildcard owner or manufacture a duplicate
        # of an instance opened from the same installation without its control channel.
        if(@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object {$_.Port -eq $Port}).Count){
            return (New-ArtCraftCadStartResult 'port_occupied')
        }
        if([ArtCraftCadLaunch]::HasExactProcess($Spec.FileName)){return (New-ArtCraftCadStartResult 'existing_uncontrolled')}
        $null=[IO.Directory]::CreateDirectory($folder)
        $null=[IO.Directory]::CreateDirectory($Spec.EnvironmentVariables['CADCRAFT_CONFIG_DIR'])
        if([IO.Path]::GetFileName($Spec.FileName) -ieq 'cadcraft.exe'){
            Set-ArtCraftCadHoverProfile $Spec.EnvironmentVariables['CADCRAFT_CONFIG_DIR'] $AppDir
        }
        if($Minimize){$Spec.WindowStyle=[Diagnostics.ProcessWindowStyle]::Minimized}
        $process=[Diagnostics.Process]::Start($Spec)
        if(!$process){return (New-ArtCraftCadStartResult 'unavailable')}
        $spawn=$process.Id
        $born=[ArtCraftCadLaunch]::BirthOf($spawn,$Spec.FileName)
        $windowReady=(-not $Minimize);$listenerReady=$false
        $watch=[Diagnostics.Stopwatch]::StartNew()
        do{
            if($process.HasExited){return (New-ArtCraftCadStartResult 'unavailable')}
            if($Minimize -and !$windowReady -and $born -gt 0){
                $windowReady=([ArtCraftCadLaunch]::MinimizeStarted($spawn,$born,$Spec.FileName) -eq 2)
            }
            if(!$listenerReady){
                $probe=[ArtCraftCadLaunch]::ProbeControl($Port,$Spec.FileName)
                $listenerReady=($probe.Status -ceq 'controlled' -and $probe.ProcessId -eq $spawn -and
                    (Test-ArtCraftCadLaunchToken $folder $Port))
            }
            if($listenerReady -and $windowReady){break}
            Start-Sleep -Milliseconds 60
        }while($watch.ElapsedMilliseconds -lt 6500)
        if($listenerReady -and $windowReady){
            if($Minimize){return (New-ArtCraftCadStartResult 'started_minimized' $spawn)}
            return (New-ArtCraftCadStartResult 'started' $spawn)
        }
        if($listenerReady){return (New-ArtCraftCadStartResult 'minimize_unconfirmed' $spawn)}
        # Leave the exact process alone: startup can simply be slow.
        New-ArtCraftCadStartResult 'startup_in_progress' $spawn
    }finally{
        if($process){$process.Dispose()}
        if($owned){$gate.ReleaseMutex()}
        $gate.Dispose()
    }
}

if($CoreOnly){return}
try {
    $startInfo=New-CadCraftProcessInfo -AppDir $PSScriptRoot -ExplicitViewerPath $ViewerExecutablePath
    if($CheckOnly){
        [ordered]@{status='READY';executable_exists=$true;control_arguments=$startInfo.Arguments;token_directory_configured=$true;config_directory_configured=$true}|ConvertTo-Json -Compress
        exit 0
    }
    $port=[int]($startInfo.Arguments.Substring(10))
    $state=Invoke-ArtCraftCadLaunch -Spec $startInfo -Port $port -AppDir $PSScriptRoot -Minimize:$Minimize
    if($state.Status -cin 'started','started_minimized','minimize_unconfirmed'){
        try{
            . (Join-Path $PSScriptRoot 'Bridge.ps1')
            $null=Invoke-CraftSidePanels -Port $port -AppDir $PSScriptRoot -ExpectedPid $state.ProcessId
        }catch{}
    }
}catch {
    $kind=if($_.Exception.Message -ceq 'CADCRAFT_EXECUTABLE_MISSING'){'missing'}else{'unavailable'}
    $state=New-ArtCraftCadStartResult $kind
}
if($Startup -or $PassThru){$state;return}
if($state.Status -in 'already_running','started','started_minimized','startup_in_progress','minimize_unconfirmed'){
    Write-Host 'CADCraft connection is starting or already available.'
    exit 0
}
if($GuiErrors){
    Add-Type -AssemblyName System.Windows.Forms
    $message=switch -Exact ($state.Status){
        'existing_uncontrolled' {'이미 열린 CADCraft 창은 그대로 쓸 수 있어요. 도면 자동 이동이 필요하면 작업을 저장하고 CADCraft를 닫은 뒤 도우미에서 다시 연결하세요.';break}
        'control_token_missing' {'CADCraft가 열려 있지만 이 도우미의 제어 토큰이 없어요. 이전 버전에서 연 창이라면 작업을 저장하고 닫은 뒤 도우미에서 다시 연결하세요.';break}
        'port_occupied' {'설정한 CADCraft 제어 포트를 다른 프로그램이 쓰고 있습니다. 앱 설정을 확인해 주세요.';break}
        default {'CADCraft 실행 파일과 CadAsk.ini의 제어 포트를 확인해 주세요.'}
    }
    [void][Windows.Forms.MessageBox]::Show($message,'CADCraft 연결','OK','Error')
}else{Write-Host 'CADCraft could not be connected. Check CadAsk.ini, the executable path, and the control port.'}
exit 2
