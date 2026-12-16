#Requires -Version 5.1
# Exports known detailed streams only. Never archive directories, raw logs, settings, or project artifacts.
function ADX-StreamNames {
    'app','intake','preprocess','ai','evidence','tools'
}
function ADX-AssertLocalPlain([string]$Path) {
    if(!$Path -or ![IO.Path]::IsPathRooted($Path) -or $Path.StartsWith('\\') -or
        $Path.StartsWith('//') -or $Path -match '^[A-Za-z]:(?![\\/])'){throw 'DIAGNOSTIC_PATH_NOT_LOCAL'}
    $full=[IO.Path]::GetFullPath($Path)
    $root=[IO.Path]::GetPathRoot($full)
    if($root -and (($full.Substring($root.Length)) -match '[:\x00-\x1f]')){throw 'DIAGNOSTIC_PATH_INVALID'}
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and
       ([IO.DriveInfo]::new($root)).DriveType -eq [IO.DriveType]::Network){throw 'DIAGNOSTIC_PATH_NOT_LOCAL'}
    $walk=$full
    while($walk){
        try{$attr=[IO.File]::GetAttributes($walk)}
        catch [IO.FileNotFoundException]{$attr=$null}
        catch [IO.DirectoryNotFoundException]{$attr=$null}
        if($null -ne $attr -and ($attr -band [IO.FileAttributes]::ReparsePoint)){throw 'DIAGNOSTIC_PATH_REPARSE'}
        $parent=[IO.Path]::GetDirectoryName($walk)
        if(!$parent -or $parent -ieq $walk){break}
        $walk=$parent
    }
    $full
}
function ADX-UtcDate($Value) {
    if($Value -is [DateTimeOffset]){return $Value.UtcDateTime.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
    if($Value -is [DateTime]){if($Value.Kind -eq [DateTimeKind]::Utc){return $Value.ToString('o',[Globalization.CultureInfo]::InvariantCulture)};return}
    if($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?(?:Z|\+00:00)$'){return}
    $dt=[DateTimeOffset]::MinValue
    if([DateTimeOffset]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$dt)){
        return $dt.UtcDateTime.ToString('o',[Globalization.CultureInfo]::InvariantCulture)
    }
}
function ADX-SanitizeLine([string]$Line) {
    if(!$Line -or $Line.Length -gt 2048 -or !$Line.TrimStart().StartsWith('{')){return}
    try{$v=ConvertFrom-Json -InputObject $Line -ErrorAction Stop}catch{return}
    if($v -isnot [pscustomobject]){return}
    $ts=ADX-UtcDate $v.ts
    if(!$ts -or $v.session -isnot [string] -or $v.session -cnotmatch '^[a-f0-9]{12}$' -or
       $v.area -isnot [string] -or $v.area -cnotmatch '^[A-Z][A-Za-z0-9]{0,23}$' -or
       $v.event -isnot [string] -or $v.event -cnotmatch '^[a-z][a-z0-9_.-]{0,39}$' -or
       $v.id -isnot [string] -or $v.id -cnotmatch '^(?:-|[a-f0-9]{12})$'){return}
    $out=[ordered]@{ts=$ts;session=$v.session;area=$v.area;event=$v.event;id=$v.id}
    if($v.parent_id -is [string] -and $v.parent_id -cmatch '^[a-f0-9]{12}$'){$out.parent_id=$v.parent_id}
    if($v.code -is [string] -and $v.code -cmatch '^(?:-|[A-Z0-9][A-Z0-9_.-]{0,63})$'){$out.code=$v.code}
    foreach($n in 'elapsed_ms','count','total','line','round','output_limit','output_tokens'){
        $x=$v.$n
        if(($x -is [int] -or $x -is [long]) -and $x -ge 0 -and $x -le [int]::MaxValue){$out[$n]=[int]$x}
    }
    if($v.module -is [string] -and $v.module -cmatch '^(?:CadAsk\.ps1|Config\.ps1|ChatGptPlan\.ps1|Start-ArtCraftHidden\.ps1|Evidence\.ps1|Bridge\.ps1|ArtCraft[A-Za-z0-9_]{1,40}\.(?:ps1|cs)|artcraft_[a-z0-9_]{1,40}\.py)$'){$out.module=$v.module}
    if($v.inner -is [string] -and $v.inner.ToUpperInvariant() -cin @('TIMEOUTEXCEPTION','IOEXCEPTION','FILENOTFOUNDEXCEPTION','UNAUTHORIZEDACCESSEXCEPTION','INVALIDOPERATIONEXCEPTION','WEBEXCEPTION','FORMATEXCEPTION','ARGUMENTEXCEPTION','RUNTIMEEXCEPTION','METHODINVOCATIONEXCEPTION','DIRECTORYNOTFOUNDEXCEPTION','NOTSUPPORTEDEXCEPTION','SYSTEMEXCEPTION','TASKCANCELEDEXCEPTION','PROCESSFAILED','JSONREADEREXCEPTION','JSONSERIALIZATIONEXCEPTION','EXCEPTION')){$out.inner=$v.inner.ToUpperInvariant()}
    ConvertTo-Json -InputObject $out -Depth 3 -Compress
}
function ADX-ReadStream([string]$Path) {
    $result=[ordered]@{lines=[Collections.Generic.List[string]]::new();skipped=0;limit=$false;unavailable=$false}
    $stream=$null
    try {
        $file=ADX-AssertLocalPlain $Path
        if(![IO.File]::Exists($file)){return [pscustomobject]$result}
        $stream=[IO.File]::Open($file,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        if($stream.Length -gt 512KB){$result.limit=$true;return [pscustomobject]$result}
        # Read at most the length present on opening; appended rows can be exported next time.
        $bytes=New-Object byte[] ([int]$stream.Length)
        $offset=0
        while($offset -lt $bytes.Length){$n=$stream.Read($bytes,$offset,$bytes.Length-$offset);if(!$n){break};$offset+=$n}
        $utf=[Text.UTF8Encoding]::new($false,$true)
        $start=0;$rows=0
        for($i=0;$i -lt $offset;$i++){
            if($bytes[$i] -ne 10){continue}
            $length=$i-$start
            if($rows++ -ge 4096){$result.limit=$true;break}
            if($length -gt 2048){$result.skipped++}
            elseif($length){
                try{
                    $safe=ADX-SanitizeLine ($utf.GetString($bytes,$start,$length).TrimStart([char]0xfeff))
                    if($safe){$result.lines.Add($safe)}else{$result.skipped++}
                }catch{$result.skipped++}
            }
            $start=$i+1
        }
        if(!$result.limit -and $start -lt $offset){$result.skipped++}
    }catch{$result.unavailable=$true}
    finally{if($stream){$stream.Dispose()}}
    [pscustomobject]$result
}
function ADX-WriteEntry($Archive,[string]$Name,[string]$Text) {
    $entry=$Archive.CreateEntry($Name,[IO.Compression.CompressionLevel]::Optimal)
    $out=$entry.Open()
    try{
        $data=[Text.UTF8Encoding]::new($false).GetBytes($Text)
        $out.Write($data,0,$data.Length)
    }finally{$out.Dispose()}
}
function Export-ArtCraftDetailedDiagnostics([string]$Destination,[switch]$Overwrite) {
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    $root=ADX-AssertLocalPlain (Get-ArtCraftDetailedDiagnosticDirectory)
    $dest=ADX-AssertLocalPlain $Destination
    if([IO.Path]::GetExtension($dest) -ine '.zip'){throw 'DIAGNOSTIC_ZIP_EXTENSION'}
    $parent=[IO.Path]::GetDirectoryName($dest)
    if(![IO.Directory]::Exists($parent) -or [IO.Directory]::Exists($dest)){throw 'DIAGNOSTIC_DESTINATION_INVALID'}
    $existing=[IO.File]::Exists($dest)
    if($existing -and !$Overwrite){throw 'DIAGNOSTIC_ZIP_EXISTS'}
    $tmp=$dest+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    $backup=$tmp+'.bak';$replaced=$false
    $file=$zip=$null
    try{
        $file=[IO.File]::Open($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $zip=[IO.Compression.ZipArchive]::new($file,[IO.Compression.ZipArchiveMode]::Create,$true)
        $count=0
        $streams=@(foreach($group in @(ADX-StreamNames)){
            foreach($suffix in '.1',''){
                $name=$group+'.jsonl'+$suffix
                $read=ADX-ReadStream (Join-Path $root $name)
                if($read.lines.Count){ADX-WriteEntry $zip $name (($read.lines -join "`n")+"`n")}
                $count+=$read.lines.Count
                [ordered]@{file=$name;records=$read.lines.Count;dropped=$read.skipped;limit=$read.limit;unavailable=$read.unavailable}
            }
        })
        if(!$count){throw 'DIAGNOSTIC_NO_DETAIL'}
        $builds=[ordered]@{}
        foreach($module in 'CadAsk.ps1','ArtCraftDiagnostics.ps1','ArtCraftDiagnosticExport.ps1'){
            try{
                $src=ADX-AssertLocalPlain (Join-Path $PSScriptRoot $module)
                if([IO.File]::Exists($src) -and [IO.FileInfo]::new($src).Length -le 1MB){
                    $builds[$module]=(Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                }
            }catch{}
        }
        $manifest=[ordered]@{schema='artcraft.diagnostic-bundle.v1';created_utc=[DateTime]::UtcNow.ToString('o');records=$count;
            powershell=$PSVersionTable.PSVersion.ToString();os_version=[Environment]::OSVersion.Version.ToString();module_sha256=$builds;streams=$streams}
        ADX-WriteEntry $zip 'manifest.json' (ConvertTo-Json -InputObject $manifest -Depth 5)
        ADX-WriteEntry $zip 'README.txt' @'
공사자료 AI 검토 도우미 | 상세 진단 묶음
1. manifest.json에서 기록 개수, 버전과 파일별 누락 여부를 확인합니다.
2. JSONL은 줄마다 독립된 기록입니다. 각 파일에서 .1은 이전 묶음입니다.
3. ts(UTC) 순서로 읽고, session(실행) / id(작업)로 연결합니다.
   id가 -인 기록은 특정 작업과 연결되지 않은 앱 이벤트입니다. parent_id는 상위 작업 ID입니다.
   round는 AI 요청 차수, 단위가 _ms로 끝나는 값은 밀리초입니다.
4. 잘린 줄과 허용되지 않는 데이터는 포함하지 않았습니다. 기록 없음이 단계 성공을 뜻하지 않습니다.
   실패는 먼저 해당 작업의 시작, 마지막 성공 단계, 실패 코드 순서로 확인하세요.

질문, 답변, 공사 자료, 파일 경로, API 키, 계정 토큰, 원문 예외 메시지 및 설정 파일은 넣지 않았습니다.
'@
        $zip.Dispose();$zip=$null
        $file.Flush($true)
        if($file.Length -gt 4MB){throw 'DIAGNOSTIC_ZIP_LIMIT'}
        $file.Dispose();$file=$null
        $null=ADX-AssertLocalPlain $dest
        if($existing){
            [IO.File]::Replace($tmp,$dest,$backup);$replaced=$true
        }else{[IO.File]::Move($tmp,$dest)}
        [pscustomobject]@{Records=$count}
    }finally{
        if($zip){$zip.Dispose()}
        if($file){$file.Dispose()}
        if([IO.File]::Exists($tmp)){try{[IO.File]::Delete($tmp)}catch{}}
        if($replaced -and [IO.File]::Exists($backup)){try{[IO.File]::Delete($backup)}catch{}}
    }
}
function ADX-DefaultFileName([DateTime]$Now=[DateTime]::Now){
    '공사자료 AI 검토 도우미-진단-'+$Now.ToString('yyyyMMdd-HHmmss',[Globalization.CultureInfo]::InvariantCulture)+'.zip'
}
function Add-ArtCraftDiagnosticExportButton($Bar,$Dialog) {
    if(!$Bar -or !$Dialog){return}
    $button=[Windows.Forms.Button]::new()
    $button.Name='ArtCraftDiagnosticExport';$button.Text='진단 ZIP 저장…';$button.AutoSize=$true
    $button.Add_Click({
        param($sender,$evt)
        $owner=$sender.FindForm()
        $pick=[Windows.Forms.SaveFileDialog]::new()
        try{
            $pick.Title='상세 진단 ZIP 저장';$pick.Filter='ZIP 파일 (*.zip)|*.zip'
            $pick.AddExtension=$true;$pick.DefaultExt='zip';$pick.OverwritePrompt=$true
            $pick.FileName=ADX-DefaultFileName
            if($pick.ShowDialog($owner) -ne [Windows.Forms.DialogResult]::OK){return}
            $saved=Export-ArtCraftDetailedDiagnostics $pick.FileName -Overwrite
            $sender.Text='진단 ZIP 저장됨 · '+$saved.Records+'건'
        }catch{
            $message=switch -Exact ($_.Exception.Message){
                'DIAGNOSTIC_NO_DETAIL' {'내보낼 상세 기록이 없어요. 이 창에서 상세 로깅을 켠 뒤 문제가 발생한 동작을 다시 실행하세요.'}
                'DIAGNOSTIC_ZIP_LIMIT' {'진단 묶음이 제한(4 MB)을 넘어요. 저장하지 않았습니다.'}
                'DIAGNOSTIC_PATH_NOT_LOCAL' {'이 PC의 로컬 폴더를 선택하세요.'}
                'DIAGNOSTIC_PATH_REPARSE' {'연결된 폴더는 사용할 수 없어요. 다른 로컬 폴더를 선택하세요.'}
                default {'진단 ZIP을 저장하지 못했어요. 로컬 폴더의 쓰기 권한과 여유 공간을 확인하세요.'}
            }
            [void][Windows.Forms.MessageBox]::Show($owner,$message,'진단 ZIP 저장','OK','Information')
        }finally{$pick.Dispose()}
    })
    $Bar.Controls.Add($button)
}
