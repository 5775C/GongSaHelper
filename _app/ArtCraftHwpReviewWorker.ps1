#Requires -Version 5.1
param([Parameter(Mandatory=$true)][string]$Packet)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'ArtCraftPdfExtraction.ps1')
. (Join-Path $PSScriptRoot 'ArtCraftHwpAnalysis.ps1')
function Write-HancomProgress([string]$Dir,[string]$Phase,[int]$Index,[int]$Total){
    $s=[DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ss+00:00")+" $Phase $Index $Total"+[Environment]::NewLine
    [IO.File]::AppendAllText((Join-Path $Dir 'hwp-progress.log'),$s,[Text.Encoding]::ASCII)
}
$exitCode=2
$proc=$null
try{
    if($Packet.Length -gt 30000){throw 'HANCOM_PACKET'}
    $p=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Packet))|ConvertFrom-Json -ErrorAction Stop
    $m=[IO.Path]::GetFullPath([string]$p.Manifest)
    $dir=[IO.Path]::GetDirectoryName($m)
    $root=[IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($dir))
    foreach($f in $m,$p.Output,$p.Exe){HPAR-Plain $f}
    if([IO.Path]::GetFileName($m) -cne '검토자료.json' -or (Get-Item -LiteralPath $m).Length -gt 4MB -or
        (Get-FileHash -LiteralPath $m -Algorithm SHA256).Hash -ine [string]$p.Hash -or
        [IO.Path]::GetFullPath([string]$p.Output) -ine (Join-Path $dir '추출 자료')){throw 'HANCOM_FROZEN_MANIFEST'}
    $data=[IO.File]::ReadAllText($m,[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop
    if($data.schema -cne 'artcraft.review-prep.v1' -or !$data.project -or @($data.sources).Count -gt 300){throw 'HANCOM_SOURCE_LIST'}
    $inputs=@($data.sources|Where-Object {$_.kind -ceq 'document' -and [IO.Path]::GetExtension([string]$_.path) -iin '.hwp','.hwpx'})
    $report=Join-Path $dir 'hwp-conversion.json'
    $targetDir=Join-Path $dir '한글 PDF'
    if([IO.File]::Exists($report) -or [IO.Directory]::Exists($targetDir)){throw 'HANCOM_OUTPUT_EXISTS'}
    HPAR-Plain $targetDir
    [void][IO.Directory]::CreateDirectory($targetDir)
    $adapter=Join-Path $PSScriptRoot 'ArtCraftHancomPdf.ps1'
    if([IO.File]::Exists($adapter)){. $adapter}
    $out=[Collections.Generic.List[object]]::new()
    $index=0
    foreach($r in $inputs){
        $index++
        Write-HancomProgress $dir hwp_convert $index $inputs.Count
        $in=[IO.Path]::GetFullPath([string]$r.path);$id=[IO.Path]::GetFileNameWithoutExtension($in)
        if($id -cnotmatch '^[a-f0-9]{24}$' -or [IO.Path]::GetDirectoryName($in) -ine (Join-Path $root 'originals') -or
            [string]$r.sha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'HANCOM_SOURCE_OUT_OF_SCOPE'}
        HPAR-Plain $in
        $d=Join-Path $targetDir ($id+'.pdf')
        $row=[ordered]@{id=$id;source_sha=[string]$r.sha256;status='unavailable';reason='adapter_missing';version='';pdf_sha='';pdf_bytes=0}
        try{
            if((Get-Item -LiteralPath $in).Length -ne [long]$r.bytes -or (Get-FileHash -LiteralPath $in -Algorithm SHA256).Hash -ine $r.sha256){throw 'HANCOM_SOURCE_CHANGED'}
            if(Get-Command HP-ConvertLocalPdf -CommandType Function -ErrorAction SilentlyContinue){
                $notify={param($Stage) Write-HancomProgress $dir ('hwp_'+$Stage) $index $inputs.Count}
                $a=HP-ConvertLocalPdf -ProgressCallback $notify -Source $in -Destination $d -ExpectedSha ([string]$r.sha256) -TimeoutMs 45000
                $row.status=if([string]$a.Status -cin 'converted','unavailable','input_rejected','blocked_or_failed','timeout'){[string]$a.Status}else{'blocked_or_failed'}
                $row.reason=if([string]$a.Reason -cin 'registration_not_usable','not_installed_or_registration_missing','security_preflight','local_path_or_worker','worker_not_started','preflight','activate','new_document','open_document','save_pdf','closing_document'){[string]$a.Reason}else{''}
                if([string]$a.Version -match '^[a-zA-Z0-9.,_()+ -]{1,64}$'){$row.version=[string]$a.Version}
                if($row.status -ceq 'converted'){
                    HPAR-Plain $d
                    if(![IO.File]::Exists($d)){throw 'HANCOM_PDF_MISSING'}
                    $f=Get-Item -LiteralPath $d
                    if($f.Length -lt 12 -or $f.Length -gt (Get-ArtCraftPdfFileLimit)){$row.status='pdf_size_limit';throw 'HANCOM_PDF_SIZE'}
                    $s=[IO.File]::OpenRead($d)
                    try{
                        $head=New-Object byte[] 5
                        if($s.Read($head,0,5) -ne 5 -or [Text.Encoding]::ASCII.GetString($head) -cne '%PDF-'){throw 'HANCOM_PDF_MAGIC'}
                    }finally{$s.Dispose()}
                    $row.pdf_sha=(Get-FileHash -LiteralPath $d -Algorithm SHA256).Hash.ToLowerInvariant()
                    $row.pdf_bytes=$f.Length
                }
            }
        }catch{if($row.status -cne 'pdf_size_limit'){$row.status='blocked_or_failed';$row.reason='worker_validation_failed'}}
        if($row.status -cne 'converted' -and [IO.File]::Exists($d)){[IO.File]::Delete($d)}
        $out.Add([pscustomobject]$row)
    }
    $receipt=@{schema='artcraft.hancom-conversion.v1';case=[string]$data.project;manifest_sha256=[string]$p.Hash;sources=$out.ToArray()}
    [IO.File]::WriteAllText($report+'.tmp',($receipt|ConvertTo-Json -Compress -Depth 6),[Text.UTF8Encoding]::new($false))
    [IO.File]::Move($report+'.tmp',$report)
    Write-HancomProgress $dir hwp_handoff $inputs.Count $inputs.Count
    $child=[Diagnostics.ProcessStartInfo]::new()
    $child.FileName=[string]$p.Exe;$child.WorkingDirectory=$dir
    $child.UseShellExecute=$false;$child.CreateNoWindow=$true;$child.Arguments=[string]$p.Arguments
    $proc=[Diagnostics.Process]::Start($child)
    if(!$proc){throw 'HANCOM_PYTHON_START'}
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while(!$proc.WaitForExit(500)){
        if($clock.Elapsed.TotalSeconds -ge 60 -and ![IO.File]::Exists((Join-Path $p.Output 'progress.log')) -and ![IO.File]::Exists((Join-Path $p.Output 'coverage.json'))){
            $proc.Kill();throw 'HANCOM_PYTHON_START_TIMEOUT'
        }
    }
    $exitCode=$proc.ExitCode
}catch{
    # No path, document content, or component messages are exposed here.
    [Console]::Error.WriteLine('ARTCRAFT_HANCOM_ROUTE_STOPPED')
}finally{if($proc){$proc.Dispose()}}
exit $exitCode
