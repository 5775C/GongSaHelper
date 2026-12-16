#Requires -Version 5.1
# Function definitions only: loading this module never creates folders or reads secrets.
function Get-CadAskInstallRoot([string]$AppDir=$PSScriptRoot){
    $base=[IO.Path]::GetFullPath($AppDir)
    if([IO.File]::Exists((Join-Path $base 'packaged-layout-v1'))){return [IO.Path]::GetDirectoryName($base.TrimEnd('\','/'))}
    $base
}
function Get-CadAskConfigPath([string]$AppDir=$PSScriptRoot){
    $base=[IO.Path]::GetFullPath($AppDir)
    if([IO.File]::Exists((Join-Path $base 'packaged-layout-v1'))){
        return (Join-Path (Get-CadAskInstallRoot $base) '설정\CadAsk.ini')
    }
    Join-Path $base 'CadAsk.ini'
}
function Get-CadAskDefaults([string]$AppDir=$PSScriptRoot){
    $packed=[IO.File]::Exists((Join-Path $AppDir 'packaged-layout-v1'))
    [ordered]@{
        DataDirectory=$(if($packed){'자료함'}else{'Data\Evidence'})
        WorkingDirectory=$(if($packed){'도면 작업본'}else{'Work\Drawings'})
        PdfViewerMode='Auto'
        PdfViewerExecutable=''
        PdfExtractMode='Pdfium'
        CadCraftExecutable=$(if($packed){'_app\runtime\CADCraft\cadcraft.exe'}else{'CADCraft\cadcraft.exe'})
        CadCraftTokenDirectory=$(if($packed){'_app\Runtime\CADCraft'}else{'Runtime\CADCraft'})
        CadCraftConfigDirectory=$(if($packed){'_app\Runtime\CADCraft\config'}else{'Runtime\CADCraft\config'})
        CadViewerMode='Auto'
        CadViewerCustomExe=''
        CadViewerCraftExe=''
        CadCraftPort=7979
        CadLinkZoomPercent=15
        AnswerFontFamily=''
        AnswerFontSize=11
        Model=''
        AccountModel=''
        ApiModel=''
        DefaultJurisdiction='미지정'
        AnswerProvider='ChatGPTPlan'
        OpenAiKeyVault=''
        LawOcVault=''
        TopMost=$false
        DetailedDiagnostics=$false
        Prompt='한국어로 답하고, 확실히 아는 내용과 확인이 필요한 내용을 구분해 주세요.'
    }
}
function Resolve-CadAskPath {
    param([string]$AppDir=$PSScriptRoot,[Parameter(Mandatory=$true)][string]$Value)
    if([string]::IsNullOrWhiteSpace($AppDir) -or [string]::IsNullOrWhiteSpace($Value)){throw '앱 폴더와 설정 경로를 확인하세요.'}
    $v=$Value.Trim()
    if($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')){$v=$v.Substring(1,$v.Length-2)}
    if(-not $v -or $v -match '[\x00-\x1f"<>|]' -or $v -match '^[A-Za-z]:(?![\\/])' -or $v -match '%[A-Za-z_][A-Za-z0-9_]*%|\$env:'){throw '경로에는 환경 변수 대신 설치 폴더 기준 상대경로나 절대경로를 적어 주세요.'}
    if([IO.Path]::DirectorySeparatorChar -eq '/'){$v=$v.Replace('\','/')}
    try{
        $base=Get-CadAskInstallRoot $AppDir
        if([IO.Path]::IsPathRooted($v)){return [IO.Path]::GetFullPath($v)}
        [IO.Path]::GetFullPath((Join-Path $base $v))
    }catch{throw '설정 경로를 해석할 수 없습니다.'}
}
function Get-ArtCraftCadCraftInstallPath {
    'C:\Program Files\ArtCraft\CADCraft\cadcraft.exe'
}
function Test-ArtCraftLocalCadExe([string]$Path){
    if(!$Path -or $Path -notmatch '^[A-Za-z]:[\\/]'){return $false}
    try{
        $file=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
           $file.Extension -ine '.exe' -or $file.Length -lt 64 -or
           ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($file.FullName))).DriveType -notin 'Fixed','Removable','Ram'){return $false}
        $stream=[IO.File]::OpenRead($file.FullName)
        try{$stream.ReadByte() -eq 77 -and $stream.ReadByte() -eq 90}finally{$stream.Dispose()}
    }catch{$false}
}
function Test-ArtCraftCadCraftGuiPath([string]$Path){
    [bool]($Path -and [IO.Path]::GetFileName($Path) -ieq 'cadcraft.exe' -and (Test-ArtCraftLocalCadExe $Path))
}
function Get-ArtCraftCadCraftInstalledCandidates([string]$Exe){
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){return}
    foreach($base in 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths'){
        try{
            $key=Get-Item -LiteralPath (Join-Path $base $Exe) -ErrorAction Stop
            ([string]$key.GetValue('')).Trim().Trim('"')
        }catch{}
    }
    $paths=@('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach($item in @(Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue | Where-Object {$_.DisplayName -match '(?i)^(ArtCraft|CADCraft)(?:[ -]|$)'})){
        $root=([string]$item.InstallLocation).Trim().Trim('"')
        if($root -notmatch '^[A-Za-z]:[\\/]'){
            $icon=([string]$item.DisplayIcon -replace ',\s*-?\d+\s*$','').Trim().Trim('"')
            if($icon -match '^[A-Za-z]:[\\/]'){$root=[IO.Path]::GetDirectoryName($icon)}
        }
        if($root -match '^[A-Za-z]:[\\/]'){
            foreach($child in $Exe,('CADCraft\'+$Exe),('bin\'+$Exe)){Join-Path $root $child}
        }
    }
    $roots=@($env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),$(if($env:LOCALAPPDATA){Join-Path $env:LOCALAPPDATA 'Programs'}))
    foreach($root in $roots){
        if(!$root){continue}
        foreach($child in ('ArtCraft\CADCraft\'+$Exe),('ArtCraft\'+$Exe),('CADCraft\'+$Exe)){Join-Path $root $child}
    }
    Join-Path ([IO.Path]::GetDirectoryName((Get-ArtCraftCadCraftInstallPath))) $Exe
}
function Resolve-ArtCraftCadCraftExecutable {
    param([string]$AppDir=$PSScriptRoot,[System.Collections.IDictionary]$Config=$null)
    foreach($path in @((Join-Path $AppDir 'runtime\CADCraft\cadcraft.exe'),(Join-Path $AppDir 'runtime\cadcraft.exe'))){
        if(Test-ArtCraftCadCraftGuiPath $path){return [IO.Path]::GetFullPath($path)}
    }
    foreach($path in @(Get-ArtCraftCadCraftInstalledCandidates 'cadcraft.exe')){
        if(Test-ArtCraftCadCraftGuiPath $path){return [IO.Path]::GetFullPath($path)}
    }
}
function Resolve-ArtCraftCadCraftCli([string]$AppDir=$PSScriptRoot,$Config=$null){
    foreach($path in @((Join-Path $AppDir 'runtime\CADCraft-cli\cadcraft-cli.exe'),(Join-Path $AppDir 'runtime\CADCraft\cadcraft-cli.exe'))){
        if(Test-ArtCraftLocalCadExe $path){return [IO.Path]::GetFullPath($path)}
    }
    foreach($path in @(Get-ArtCraftCadCraftInstalledCandidates 'cadcraft-cli.exe')){
        if(Test-ArtCraftLocalCadExe $path){return [IO.Path]::GetFullPath($path)}
    }
}

# Packed defaults share only the CAD control token per Windows user across ZIP updates.
# A custom path still takes precedence. The CADCraft config/profile directory is unchanged.
function Resolve-ArtCraftCadTokenDirectory([string]$AppDir,$Config){
    $value=[string]$Config.CadCraftTokenDirectory
    $packed=[IO.File]::Exists((Join-Path $AppDir 'packaged-layout-v1'))
    if($packed -and ($value.Replace('/','\') -ieq '_app\Runtime\CADCraft')){
        $local=[string]$env:LOCALAPPDATA
        if(!$local -or ![IO.Path]::IsPathRooted($local) -or $local.StartsWith('\\')){throw 'CADCRAFT_LOCAL_PROFILE_REQUIRED'}
        return (Join-Path $local 'GongsaReview\CADCraft')
    }
    Resolve-CadAskPath -AppDir $AppDir -Value $value
}
function Test-ArtCraftLegacySol([string]$Slug){
    $Slug -cmatch '^gpt-6(?:\.0)?-sol(?:-\d{4}-\d{2}-\d{2})?$'
}
function ConvertTo-CadAskConfig {
    param([Parameter(Mandatory=$true)][System.Collections.IDictionary]$Config,[string]$AppDir=$PSScriptRoot)
    $out=Get-CadAskDefaults -AppDir $AppDir
    foreach($key in $Config.Keys){
        # Old INI files can retain these settings; no automatic right-edge docking remains.
        if($key -iin 'DockRight','PanelWidth','PdfCraftCliExecutable','PdfToolDirectory','CadViewerCadianExe'){continue}
        if(-not $out.Contains($key)){throw '지원하지 않는 INI 항목입니다. API 키와 토큰 내용은 설정 파일에 저장하지 마세요.'}
        $out[$key]=$Config[$key]
    }
    foreach($key in 'DataDirectory','WorkingDirectory','CadCraftExecutable','CadCraftTokenDirectory','CadCraftConfigDirectory'){
        $v=[string]$out[$key]
        if([string]::IsNullOrWhiteSpace($v) -or $v.Length -gt 480 -or $v -match '[\r\n\x00]'){throw 'INI의 폴더·프로그램 경로를 확인하세요.'}
        $out[$key]=$v.Trim()
    }
    $out.PdfViewerExecutable=([string]$out.PdfViewerExecutable).Trim()
    if($out.PdfViewerMode -iin 'PdfCraft','PdfXChange' -or $out.PdfViewerExecutable.Replace([char]92,[char]47) -match '(?i)(^|/)(?:pdfcraft(?:[-_ .][^/]+)?|PXCEditor|PDFXEdit|PDFXViewer)\.exe$'){
        $out.PdfViewerMode='Auto';$out.PdfViewerExecutable=''
    }
    if($out.PdfViewerMode -ceq 'SumatraOnly'){$out.PdfViewerMode='Sumatra'}
    if($out.PdfViewerExecutable -match '(?i)(^|[\\/])Tools[\\/]SumatraPDF[\\/]SumatraPDF[.]exe$'){$out.PdfViewerExecutable=''}
    if([string]$out.PdfViewerMode -cnotin 'Auto','Default','Custom','Sumatra'){throw 'PDF 연결프로그램 방식이 올바르지 않습니다.'}
    if($out.PdfViewerExecutable.Length -gt 480 -or $out.PdfViewerExecutable -match '[\x00-\x1f]' -or ($out.PdfViewerMode -ceq 'Custom' -and !$out.PdfViewerExecutable)){
        throw 'PDF 연결프로그램 실행 파일 경로를 확인하세요.'
    }
    if($out.PdfExtractMode -notin 'Auto','PdfCraft','Poppler','Pdfium'){throw 'PDF 전처리 방식을 확인하세요.'}
    $out.PdfExtractMode='Pdfium'
    # Old INI keys are accepted but cannot preselect a project viewer.
    $out.CadViewerMode='Auto';$out.CadViewerCraftExe=''
    foreach($k in 'CadViewerCustomExe'){
        $v=([string]$out[$k]).Trim()
        if($v.Length -gt 480 -or $v -match '[\x00-\x1f]'){throw 'CAD 뷰어 실행파일 경로를 확인하세요.'}
        $out[$k]=$v
    }
    $port=0
    if(-not [int]::TryParse([string]$out.CadCraftPort,[ref]$port) -or $port -lt 1024 -or $port -gt 65535){throw 'CADCraft 포트는 1024~65535 사이의 숫자여야 합니다.'}
    $out.CadCraftPort=$port
    $zoom=0
    if(-not [int]::TryParse([string]$out.CadLinkZoomPercent,[ref]$zoom) -or $zoom -lt 15 -or $zoom -gt 100){throw '도면 바로가기 확대 비율은 15~100 사이의 정수로 설정하세요.'}
    $out.CadLinkZoomPercent=$zoom
    $out.AnswerFontFamily=([string]$out.AnswerFontFamily).Trim()
    if($out.AnswerFontFamily -and $out.AnswerFontFamily -notmatch '^[\p{L}\p{N} ._()\-]{1,64}$'){throw '답변 글꼴 이름을 확인하세요.'}
    $answerSize=0
    if(-not [int]::TryParse([string]$out.AnswerFontSize,[ref]$answerSize) -or $answerSize -lt 8 -or $answerSize -gt 28){throw '답변 글자 크기는 8~28pt 사이로 설정하세요.'}
    $out.AnswerFontSize=$answerSize
    if([string]$out.TopMost -notmatch '^(?i:true|false)$'){throw 'INI의 화면 설정은 true 또는 false로 적어 주세요.'}
    $out.TopMost=([string]$out.TopMost -ieq 'true')
    if([string]$out.DetailedDiagnostics -notmatch '^(?i:true|false)$'){throw 'INI의 상세 로깅 설정은 true 또는 false로 적어 주세요.'}
    $out.DetailedDiagnostics=([string]$out.DetailedDiagnostics -ieq 'true')
    if([string]$out.AnswerProvider -cnotin 'ChatGPTPlan','ApiKey'){throw 'INI의 질답 연결 방식을 확인하세요.'}
    $out.OpenAiKeyVault=[string]$out.OpenAiKeyVault
    if($out.OpenAiKeyVault.Length -gt 4096 -or $out.OpenAiKeyVault -match '[\x00-\x1f]'){throw 'INI의 API 키 암호화 값이 올바르지 않습니다.'}
    $out.DefaultJurisdiction=([string]$out.DefaultJurisdiction).Trim()
    if(!$out.DefaultJurisdiction -or $out.DefaultJurisdiction.Length -gt 60 -or $out.DefaultJurisdiction -match '[\x00-\x1f]'){throw '기본 관할을 60자 이내로 적어 주세요.'}
    $out.LawOcVault=[string]$out.LawOcVault
    if($out.LawOcVault -and ($out.LawOcVault.Length -gt 1000 -or $out.LawOcVault -cnotmatch '^v1\.[A-Za-z0-9+/]+={0,2}$')){throw '법제처 OC 저장 형식이 올바르지 않습니다.'}
    $out.Model=([string]$out.Model).Trim()
    if($out.Model -and $out.Model -notmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$'){throw 'INI의 모델 ID를 확인하세요.'}
    # Migrate an old shared model only into the connection it belonged to.
    $activeModel=if($out.AnswerProvider -ceq 'ApiKey'){'ApiModel'}else{'AccountModel'}
    if($Config.Keys -inotcontains $activeModel -and $out.Model){$out[$activeModel]=$out.Model}
    foreach($m in 'AccountModel','ApiModel'){
        $out[$m]=([string]$out[$m]).Trim()
        if($out[$m] -and $out[$m] -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$'){throw 'INI의 모델 ID를 확인하세요.'}
        if(Test-ArtCraftLegacySol $out[$m]){$out[$m]='gpt-6.2-sol'}
    }
    $out.Model=$out[$activeModel]
    $out.Prompt=[string]$out.Prompt
    if($out.Prompt.Length -gt 3800 -or $out.Prompt -match '[\x00-\x08\x0b\x0c\x0e-\x1f]'){throw '답변 프롬프트는 3,800자 이내로 적어 주세요.'}
    $out
}
function Read-CadAskConfig {
    param([string]$AppDir=$PSScriptRoot)
    $path=Get-CadAskConfigPath $AppDir
    if(-not [IO.File]::Exists($path)){return (Get-CadAskDefaults -AppDir $AppDir)}
    if((Get-Item -LiteralPath $path).Length -gt 65536){throw 'CadAsk.ini가 너무 큽니다.'}
    $values=@{};$section=''
    foreach($line in [IO.File]::ReadAllLines($path,[Text.Encoding]::UTF8)){
        $s=$line.Trim()
        if(-not $s -or $s.StartsWith(';') -or $s.StartsWith('#')){continue}
        if($s -match '^\[([^\]]+)\]$'){$section=$Matches[1];continue}
        if($section -ine 'CadAsk'){continue}
        $pos=$s.IndexOf('=')
        if($pos -le 0){throw 'CadAsk.ini의 항목은 이름=값 형식이어야 합니다.'}
        $key=$s.Substring(0,$pos).Trim();$value=$s.Substring($pos+1).Trim()
        if($values.ContainsKey($key)){throw 'CadAsk.ini에 같은 설정 항목이 두 번 있습니다.'}
        if($key -ieq 'Prompt'){
            $value=[regex]::Replace($value,'\\(\\|n|r)',{param($m);switch($m.Groups[1].Value){'n'{"`n"};'r'{"`r"};default{'\'}}})
        }
        $values[$key]=$value
    }
    ConvertTo-CadAskConfig $values -AppDir $AppDir
}
function Remove-ArtCraftSettingsStagingFile([string]$Path){
    if([IO.File]::Exists($Path)){[IO.File]::Delete($Path)}
}
function Write-ArtCraftAtomicSettingsFile([string]$Path,[byte[]]$Bytes){
    $tmp=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp';$bak=$tmp+'.bak'
    $step='TEMP_WRITE'
    try{
        [IO.File]::WriteAllBytes($tmp,$Bytes)
        $step='FILE_COMMIT'
        if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,$bak)}
        else{[IO.File]::Move($tmp,$Path)}
    }catch{
        # Carry only a fixed stage code, not filenames or contents, to the caller.
        try{$_.Exception.GetBaseException().Data['ArtCraftSettingsWriteStep']=$step}catch{}
        throw
    }finally{
        # Cleanup is not the commit. A blocked backup deletion can't invalidate an already replaced file
        # or mask the real error from creating/replacing the settings file.
        foreach($staged in @($tmp,$bak)){
            try{Remove-ArtCraftSettingsStagingFile $staged}catch{
                try{if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){
                    Write-ArtCraftDiagnostic App settings_staging_cleanup_pending '-' -Code 'STAGING_CLEANUP_BLOCKED'
                }}catch{}
            }
        }
    }
}
function Save-CadAskConfig {
    param([string]$AppDir=$PSScriptRoot,[Parameter(Mandatory=$true)][System.Collections.IDictionary]$Config)
    $c=ConvertTo-CadAskConfig $Config -AppDir $AppDir
    $base=[IO.Path]::GetFullPath($AppDir)
    if(-not [IO.Directory]::Exists($base)){throw '설정을 저장할 앱 폴더가 없습니다.'}
    foreach($key in 'DataDirectory','WorkingDirectory','CadCraftExecutable','CadCraftTokenDirectory','CadCraftConfigDirectory'){
        $null=Resolve-CadAskPath -AppDir $base -Value $c[$key]
    }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('; UTF-8. Relative paths are based on the folder containing the launchers.')
    $lines.Add('; API keys are never stored in plaintext. OpenAiKeyVault, when set, uses Windows CurrentUser DPAPI. OAuth tokens are not stored here.')
    $lines.Add('[CadAsk]')
    foreach($key in $c.Keys){
        $v=[string]$c[$key]
        if($key -eq 'Prompt'){$v=$v.Replace('\','\\').Replace("`r",'\r').Replace("`n",'\n')}
        elseif($c[$key] -is [bool]){$v=$v.ToLowerInvariant()}
        $lines.Add($key+'='+$v)
    }
    $path=Get-CadAskConfigPath $base
    $parent=[IO.Path]::GetDirectoryName($path)
    if(-not [IO.Directory]::Exists($parent)){throw '설정 폴더가 없습니다. 압축 전체를 다시 풀어 주세요.'}
    if((Get-Item -LiteralPath $parent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw '연결된 설정 폴더에는 설정을 저장할 수 없습니다.'}
    $encoding=[Text.UTF8Encoding]::new($true)
    $bytes=[byte[]]($encoding.GetPreamble()+$encoding.GetBytes(($lines -join "`r`n")+"`r`n"))
    Write-ArtCraftAtomicSettingsFile $path $bytes
}
