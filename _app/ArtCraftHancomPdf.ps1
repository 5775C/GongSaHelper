#Requires -Version 5.1
# Discovery never changes the registry, starts setup, or approves access prompts.
function HP-MajorToYear([int]$Major){switch($Major){11{'2020'};12{'2022'};13{'2024'};default{''}}}
function HP-PathVersion([string]$Exe){
    try{
        $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($Exe)
        foreach($n in $v.ProductMajorPart,$v.FileMajorPart){$year=HP-MajorToYear $n;if($year){return $year}}
    }catch{}
    if($Exe -match '(?i)[\\/]HOffice(110|120|130)[\\/]'){return (HP-MajorToYear ([int]$Matches[1]/10))}
    ''
}
function HP-CheckLocalFile([string]$Path,[switch]$MissingLeaf){
    if(!$Path -or $Path -notmatch '^[A-Za-z]:[\\/]' -or $Path -match '[\x00-\x1F"]'){throw 'HP_LOCAL_PATH'}
    $full=[IO.Path]::GetFullPath($Path)
    if($full.Substring(2).Contains(':') -or ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))).DriveType -ne 'Fixed'){throw 'HP_LOCAL_PATH'}
    $p=if($MissingLeaf){[IO.Path]::GetDirectoryName($full)}else{$full}
    $first=$true
    while($p){
        $item=Get-Item -LiteralPath $p -Force -ErrorAction Stop
        if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'HP_REPARSE'}
        if($first -and !$MissingLeaf -and $item.PSIsContainer){throw 'HP_NOT_FILE'}
        if((!$first -or $MissingLeaf) -and !$item.PSIsContainer){throw 'HP_NOT_DIRECTORY'}
        $first=$false
        if($p -eq [IO.Path]::GetPathRoot($p)){break}
        $p=[IO.Path]::GetDirectoryName($p)
    }
    $full
}
function HP-DefaultInstallPaths {
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($folder in @($env:ProgramW6432,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),$(if($env:LOCALAPPDATA){Join-Path $env:LOCALAPPDATA 'Programs'}))){
        if(!$folder){continue}
        foreach($pair in @(@('2024','130'),@('2022','120'),@('2020','110'))){
            foreach($suffix in @(
                ('Hnc\Office '+$pair[0]+'\HOffice'+$pair[1]+'\Bin\Hwp.exe'),
                ('Hnc\Office '+$pair[0]+'\WindowsDesktopOffice\Bin\Hwp.exe')
            )){
                $p=Join-Path $folder $suffix
                if($seen.Add($p)){[pscustomobject]@{Version=$pair[0];Path=$p}}
            }
        }
    }
}
function HP-RegistryDefault($Base,[string]$Key){
    $h=$Base.OpenSubKey($Key,$false)
    if(!$h){return}
    try{[string]$h.GetValue('')}finally{$h.Dispose()}
}
function HP-VerifiedPublisher([string]$Exe){
    try{
        $s=Get-AuthenticodeSignature -LiteralPath $Exe -ErrorAction Stop
        $s.Status -eq 'Valid' -and $s.SignerCertificate -and $s.SignerCertificate.Subject -match '(?i)HANCOM|한글과컴퓨터'
    }catch{$false}
}

function HP-DefaultExeMatch([string]$Exe){
    foreach($root in @($env:ProgramW6432,$env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'))){
        if(!$root){continue}
        $lead=$root.TrimEnd([char]92)+'\'
        if($Exe.StartsWith($lead,[StringComparison]::OrdinalIgnoreCase) -and $Exe.Substring($lead.Length) -match '^Hnc\\Office (?:2020\\(?:HOffice110|WindowsDesktopOffice)|2022\\(?:HOffice120|WindowsDesktopOffice)|2024\\(?:HOffice130|WindowsDesktopOffice))\\Bin\\Hwp\.exe$'){return $true}
    }
    $false
}
function HP-HasCompetingExe([string]$Exe){
    # CreateProcess can try any space-delimited executable prefix before the true path.
    # Negative File.Exists is not enough: it also returns false on access errors.
    foreach($space in [regex]::Matches($Exe,' ')){
        $prefix=$Exe.Substring(0,$space.Index)
        foreach($tryPath in @($prefix,($prefix+'.exe'))){
            try{
                $attributes=[IO.File]::GetAttributes($tryPath)
                if(!($attributes -band [IO.FileAttributes]::Directory) -or ($attributes -band [IO.FileAttributes]::ReparsePoint)){return $true}
            }catch [IO.FileNotFoundException]{}catch [IO.DirectoryNotFoundException]{}catch{return $true}
        }
    }
    $false
}
function HP-GetAutomationExe([string]$Command,[string]$Explicit){
    $cmd=$Command.Trim()
    $quoted='(?i)^"([A-Z]:\\[^"\r\n]*?\\Hwp\.exe)"(?:\s+-(?:Automation|Embedding)){0,2}\s*$'
    $simple='(?i)^([A-Z]:\\[^\s"]*?\\Hwp\.exe)(?:\s+-(?:Automation|Embedding)){0,2}\s*$'
    $unquoted='(?i)^([A-Z]:\\[^"\r\n]*?\\Hwp\.exe)\s+-Automation\s*$'
    if($cmd -match $quoted -or $cmd -match $simple){
        if(!$Explicit -or $Explicit -ieq $Matches[1]){return $Matches[1]}
        return
    }
    if($cmd -notmatch $unquoted){return}
    $p=$Matches[1]
    if($Explicit){if($Explicit -ieq $p){return $p};return}
    # The installer can register an unquoted -Automation path. Only accept the exact vendor
    # installation shape under Program Files (never a user-writable custom root), and reject
    # any existing or inaccessible competing launch target.
    if((HP-DefaultExeMatch $p) -and !(HP-HasCompetingExe $p)){return $p}
}
function HP-Registration([string]$View){
    $root=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::ClassesRoot,[Microsoft.Win32.RegistryView]$View)
    try{
        foreach($progId in 'HWPFrame.HwpObject','HWPFrame.HwpObject.2','HWPFrame.HwpObject.1'){
            try{
                $id=HP-RegistryDefault $root ($progId+'\CLSID')
                if(!$id){
                    $cur=HP-RegistryDefault $root ($progId+'\CurVer')
                    if($cur -match '^HWPFrame\.HwpObject(?:\.[0-9]{1,3}){1,2}$'){$id=HP-RegistryDefault $root ($cur+'\CLSID')}
                }
                $guid=[guid]::Empty
                if(!$id -or ![guid]::TryParse($id,[ref]$guid)){continue}
                $class='CLSID\'+$guid.ToString('B')
                # A service or alias can override local-server selection.
                if($guid.ToString('D') -ine '2291cf00-64a1-4877-a9b4-68cfe89612d6' -or (HP-RegistryDefault $root ($class+'\TreatAs')) -or (HP-RegistryDefault $root ($class+'\AutoTreatAs'))){continue}
                $classKey=$root.OpenSubKey($class,$false)
                if(!$classKey){continue}
                try {
                    if($classKey.GetValue('LocalService')){continue}
                    $appId=[string]$classKey.GetValue('AppID')
                    if($appId){
                        $app=$root.OpenSubKey(('AppID\'+$appId),$false)
                        if($app){try{if($app.GetValue('LocalService') -or $app.GetValue('RunAs')){continue}}finally{$app.Dispose()}}
                    }
                    $server=$classKey.OpenSubKey('LocalServer32',$false)
                    if(!$server){continue}
                    try{
                        $cmd=[string]$server.GetValue('')
                        $explicit=[string]$server.GetValue('ServerExecutable')
                    }finally{$server.Dispose()}
                }finally{$classKey.Dispose()}
                $candidate=HP-GetAutomationExe $cmd $explicit
                if(!$candidate){continue}
                $exe=HP-CheckLocalFile $candidate
                $year=HP-PathVersion $exe
                if(!$year -or !(HP-VerifiedPublisher $exe)){continue}
                [pscustomobject]@{Status='ready';Version=$year;Path=$exe;ProgId=$progId;RegistryView=$View;Clsid=$guid.ToString('B');Notes='이 PC의 한글 COM 등록을 확인했습니다.'}
                return
            }catch{}
        }
    }finally{$root.Dispose()}
}
function HP-ResolveInstallation {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){
        return [pscustomobject]@{Status='unavailable';Version='';Path='';ProgId='';RegistryView='';Notes='Windows 한글 2020·2022·2024에서 변환할 수 있어요.'}
    }
    $views=if([Environment]::Is64BitOperatingSystem){@('Registry64','Registry32')}else{@('Registry32')}
    foreach($view in $views){try{$reg=HP-Registration $view;if($reg){return $reg}}catch{}}
    foreach($r in @(HP-DefaultInstallPaths)){
        if([IO.File]::Exists($r.Path)){
            try{
                $f=HP-CheckLocalFile $r.Path
                return [pscustomobject]@{Status='unregistered';Version=$r.Version;Path=$f;ProgId='';RegistryView='';Notes='한글 실행 파일은 찾았지만 사용할 수 있는 오토메이션 등록을 확인하지 못했어요.'}
            }catch{}
        }
    }
    [pscustomobject]@{Status='unavailable';Version='';Path='';ProgId='';RegistryView='';Notes='검증된 한글 2020·2022·2024 오토메이션을 찾지 못했어요.'}
}
function HP-Result([string]$Status,[string]$Version='', [string]$Path='', [string]$Note='', [string]$Reason=''){
    [pscustomobject]@{Status=$Status;Version=$Version;Path=$Path;Note=$Note;Reason=$Reason}
}
function HP-KnownStage([string]$Path){
    try{
        if(![IO.File]::Exists($Path) -or ([IO.FileInfo]::new($Path)).Length -gt 40){return ''}
        $label=[IO.File]::ReadAllText($Path,[Text.Encoding]::ASCII).Trim()
        if($label -cin 'preflight','activate','new_document','open_document','save_pdf','closing_document'){return $label}
    }catch{}
    ''
}
function HP-Hash([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function HP-PdfReady([string]$Path){
    try{
        $null=HP-CheckLocalFile $Path
        $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try{
            if($stream.Length -lt 55 -or $stream.Length -gt 500MB){return $false}
            $head=[byte[]]::new(8)
            if($stream.Read($head,0,$head.Length) -ne $head.Length -or [Text.Encoding]::ASCII.GetString($head) -cnotmatch '^%PDF-[0-9]\.[0-9]'){return $false}
            $m=[int][Math]::Min(4096,$stream.Length)
            $tail=[byte[]]::new($m)
            $null=$stream.Seek(-$m,[IO.SeekOrigin]::End)
            $n=$stream.Read($tail,0,$m)
            [Text.Encoding]::ASCII.GetString($tail,0,$n) -match '%%EOF[\x00\s]*$'
        }finally{$stream.Dispose()}
    }catch{$false}
}
function HP-WorkerShell([string]$RegistryView){
    if($RegistryView -ceq 'Registry32' -and [Environment]::Is64BitOperatingSystem){return (Join-Path $env:windir 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe')}
    if($RegistryView -ceq 'Registry64' -and ![Environment]::Is64BitProcess){return (Join-Path $env:windir 'Sysnative\WindowsPowerShell\v1.0\powershell.exe')}
    Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
}
function HP-ConvertLocalPdf {
    param(
        [Parameter(Mandatory=$true)][string]$Source,
        [Parameter(Mandatory=$true)][string]$Destination,
        [string]$ExpectedSha='',
        [ValidateRange(1000,240000)][int]$TimeoutMs=45000,
        [scriptblock]$ProgressCallback
    )
    $scratch=$null;$proc=$null;$year=''
    try{
        $p=HP-CheckLocalFile $Source
        $out=HP-CheckLocalFile $Destination -MissingLeaf
        $ext=[IO.Path]::GetExtension($p).ToLowerInvariant()
        if($ext -cnotin '.hwp','.hwpx' -or [IO.Path]::GetExtension($out) -ine '.pdf' -or (Test-Path -LiteralPath $out) -or (Get-Item -LiteralPath $p).Length -gt 128MB -or ($ExpectedSha -and $ExpectedSha -cnotmatch '^[a-f0-9]{64}$')){
            return (HP-Result 'input_rejected' '' '' 'HWP/HWPX 원본과 비어 있는 새 PDF 경로를 확인하세요.')
        }
        $data=HP-ResolveInstallation;$year=$data.Version
        if($data.Status -cne 'ready'){return (HP-Result 'unavailable' $year '' $data.Notes $(if($data.Status -ceq 'unregistered'){'registration_not_usable'}else{'not_installed_or_registration_missing'}))}
        $before=HP-Hash $p
        if($ExpectedSha -and $ExpectedSha -cne $before){return (HP-Result 'input_rejected' $year '' '등록한 한글 자료가 바뀌었어요. 다시 등록한 후 분석하세요.')}
        $scratch=Join-Path ([IO.Path]::GetDirectoryName($out)) ('.hwp-pdf-'+[Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($scratch)
        $copy=Join-Path $scratch ('input'+$ext)
        $pdf=Join-Path $scratch 'temp.pdf'
        [IO.File]::Copy($p,$copy,$false)
        if((HP-Hash $copy) -cne $before){return (HP-Result 'input_rejected' $year '' '원본이 복사 중 바뀌었어요. 다시 등록하세요.')}
        [IO.File]::SetAttributes($copy,([IO.File]::GetAttributes($copy) -bor [IO.FileAttributes]::ReadOnly))
        $job=[ordered]@{Input=$copy;Output=$pdf;Ext=$ext;Install=$data}
        [IO.File]::WriteAllText((Join-Path $scratch 'job.json'),($job|ConvertTo-Json -Depth 4 -Compress),[Text.UTF8Encoding]::new($false))
        $worker=Join-Path $PSScriptRoot 'ArtCraftHancomPdfWorker.ps1'
        $jobPath=(Join-Path $scratch 'job.json').Replace("'","''")
        $command="& '"+$worker.Replace("'","''")+"' -Job '"+$jobPath+"'"
        $info=[Diagnostics.ProcessStartInfo]::new()
        $info.FileName=HP-WorkerShell $data.RegistryView
        $info.Arguments='-NoLogo -NoProfile -STA -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $info.WorkingDirectory=$scratch
        $info.UseShellExecute=$false;$info.CreateNoWindow=$true
        $stage=Join-Path $scratch 'stage.txt'
        $proc=[Diagnostics.Process]::Start($info)
        $watch=[Diagnostics.Stopwatch]::StartNew()
        $last=''
        while($proc -and !$proc.WaitForExit(180) -and $watch.ElapsedMilliseconds -lt $TimeoutMs){
            if($ProgressCallback){
                $current=HP-KnownStage $stage
                if($current -and $current -cne $last){
                    try{$null=& $ProgressCallback $current}catch{}
                    $last=$current
                }
            }
        }
        if(!$proc -or !$proc.HasExited){
            if($proc -and !$proc.HasExited){try{$proc.Kill();[void]$proc.WaitForExit(1500)}catch{}}
            return (HP-Result 'timeout' $year '' '한글 PDF 저장을 기다리다 시간이 초과됐어요. 한글 창의 경고를 확인하거나 수동 PDF 사본을 첨부하세요.' (HP-KnownStage $stage))
        }
        $receipt=Join-Path $scratch 'result.json'
        if(![IO.File]::Exists($receipt)){return (HP-Result 'blocked_or_failed' $year '' '한글 자동 변환을 완료하지 못했어요. 설치와 승인 창을 확인하세요.' $(if($stageCode=HP-KnownStage $stage){$stageCode}else{'worker_not_started'}))}
        $r=[IO.File]::ReadAllText($receipt,[Text.Encoding]::UTF8)|ConvertFrom-Json
        if($r.Status -ceq 'input_rejected'){return (HP-Result 'input_rejected' $year '' '이 한글 문서는 보호·스크립트·외부 연결 또는 파일 형식을 확인해야 해서 자동 변환하지 않았어요.' 'security_preflight')}
        if($r.Status -cne 'converted' -or $proc.ExitCode -ne 0 -or !(HP-PdfReady $pdf)){
            return (HP-Result 'blocked_or_failed' $year '' '한글에서 PDF 저장을 완료하지 못했어요. 경고나 설치를 확인하거나 안전한 PDF 사본을 추가하세요.' (HP-KnownStage $stage))
        }
        if((HP-Hash $p) -cne $before){return (HP-Result 'input_rejected' $year '' 'PDF 변환 중 한글 원본이 바뀌었어요. 다시 등록하세요.')}
        [IO.File]::Move($pdf,$out)
        HP-Result 'converted' $year $out ('한글 '+$year+'로 분석용 PDF 사본을 만들었어요.')
    }catch{
        HP-Result 'blocked_or_failed' $year '' '한글 변환용 로컬 경로 또는 실행 권한을 확인하세요.' 'local_path_or_worker'
    }finally{
        if($proc){$proc.Dispose()}
        if($scratch -and [IO.Directory]::Exists($scratch)){
            try{
                foreach($e in '.hwp','.hwpx'){
                    $f=Join-Path $scratch ('input'+$e)
                    if([IO.File]::Exists($f)){[IO.File]::SetAttributes($f,[IO.FileAttributes]::Normal)}
                }
                [IO.Directory]::Delete($scratch,$true)
            }catch{}
        }
    }
}
