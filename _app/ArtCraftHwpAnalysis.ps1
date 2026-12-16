#Requires -Version 5.1
# HWP-to-PDF artifacts are derived from, never a substitute identity for, the frozen HWP source.
function HPAR-IsHancom($Doc){
    [bool]($Doc -and [string]$Doc.Ext -cin '.hwp','.hwpx')
}
function HPAR-ReadSmallJson([string]$Path,[int]$Limit=1MB){
    $f=Get-Item -LiteralPath $Path -ErrorAction Stop
    if($f.PSIsContainer -or $f.Length -gt $Limit -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'HANCOM_RECEIPT'}
    [IO.File]::ReadAllText($f.FullName,[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop
}
function HPAR-Plain([string]$Path){
    $p=[IO.Path]::GetFullPath($Path)
    if($p.StartsWith('\\') -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($p)).DriveType -eq [IO.DriveType]::Network){throw 'HANCOM_LOCAL_ONLY'}
    while($p){
        if(([IO.File]::Exists($p) -or [IO.Directory]::Exists($p)) -and ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint)){throw 'HANCOM_REPARSE'}
        $p=[IO.Path]::GetDirectoryName($p)
    }
}
function HPAR-VerifiedArtifact([string]$Folder,$Row,[switch]$MetadataOnly){
    if(!$Row -or [string]$Row.id -cnotmatch '^[a-f0-9]{24}$' -or [string]$Row.source_sha -cnotmatch '^[a-f0-9]{64}$' -or
        [string]$Row.pdf_sha -cnotmatch '^[a-f0-9]{64}$' -or $Row.status -cne 'converted' -or [string]$Row.version -notmatch '^[a-zA-Z0-9.,_()+ -]{0,64}$'){return}
    $p=Join-Path (Join-Path $Folder '한글 PDF') ($Row.id+'.pdf')
    HPAR-Plain $p
    $f=Get-Item -LiteralPath $p -ErrorAction Stop
    # Keep converted artifacts on the same byte limit as attached PDF originals.
    if($f.PSIsContainer -or $f.Length -lt 12 -or $f.Length -gt (Get-ArtCraftPdfFileLimit) -or $f.Length -ne [long]$Row.pdf_bytes){throw 'HANCOM_PDF_SIZE'}
    if(!$MetadataOnly -and (Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash -ine $Row.pdf_sha){throw 'HANCOM_PDF_CHANGED'}
    [pscustomobject]@{Path=$p;Sha=[string]$Row.pdf_sha;Bytes=$f.Length;Version=[string]$Row.version;Folder=$Folder}
}
function HPAR-VerifyManifest([string]$Folder,$Doc,$Report){
    if([string]$Report.manifest_sha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'HANCOM_MANIFEST_HASH'}
    $path=Join-Path $Folder '검토자료.json'
    HPAR-Plain $path
    $f=Get-Item -LiteralPath $path -ErrorAction Stop
    if($f.PSIsContainer -or $f.Length -lt 1 -or $f.Length -gt 4MB){throw 'HANCOM_MANIFEST_SIZE'}
    # Hash and parse the same bytes, including any BOM.
    $bytes=[IO.File]::ReadAllBytes($path)
    if($bytes.Length -ne $f.Length -or $bytes.Length -gt 4MB){throw 'HANCOM_MANIFEST_SIZE'}
    $h=[Security.Cryptography.SHA256]::Create()
    try{$sha=[BitConverter]::ToString($h.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
    if($sha -cne $Report.manifest_sha256){throw 'HANCOM_MANIFEST_CHANGED'}
    $m=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)|ConvertFrom-Json -ErrorAction Stop
    if($m.schema -cne 'artcraft.review-prep.v1' -or $m.project -cne $Doc.Case -or @($m.sources).Count -gt 300){throw 'HANCOM_MANIFEST_SCOPE'}
    # Portable: verify the frozen source suffix and verify current project's registered original separately.
    $suffix='/originals/'+$Doc.Id+$Doc.Ext
    $matches=@($m.sources|Where-Object {$_.kind -ceq 'document' -and $_.sha256 -ceq $Doc.Sha -and
        ([string]$_.path).Replace([char]92,'/').EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)})
    if($matches.Count -ne 1 -or ($Doc.Name -and $matches[0].name -cne $Doc.Name)){throw 'HANCOM_MANIFEST_SOURCE'}
}
function HPAR-Find([string]$Root,$Doc,[switch]$MetadataOnly){
    if(!(HPAR-IsHancom $Doc) -or [string]$Doc.Id -cnotmatch '^[a-f0-9]{24}$' -or [string]$Doc.Sha -cnotmatch '^[a-f0-9]{64}$'){return}
    $base=Join-Path $Root '검토 준비'
    if(![IO.Directory]::Exists($base)){return}
    try{HPAR-Plain $base}catch{return}
    $found=$null
    foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object Name -CMatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' | Sort-Object Name -Descending | Select-Object -First 24)){
        try{
            HPAR-Plain $dir.FullName
            $report=HPAR-ReadSmallJson (Join-Path $dir.FullName 'hwp-conversion.json')
            if($report.schema -cne 'artcraft.hancom-conversion.v1' -or $report.case -cne $Doc.Case){continue}
            $found=@($report.sources|Where-Object {$_.id -ceq $Doc.Id -and $_.source_sha -ceq $Doc.Sha})
            if($found.Count -ne 1){continue}
            # Do not silently substitute an older copy after a failed or invalid newer conversion.
            if($found[0].status -cne 'converted'){return}
            HPAR-VerifyManifest $dir.FullName $Doc $report
            if(!$MetadataOnly){$source=E-OriginalPath $Root $Doc;HPAR-Plain $source}
            return (HPAR-VerifiedArtifact $dir.FullName $found[0] -MetadataOnly:$MetadataOnly)
        }catch{
            if($found -and $found.Count -eq 1){return}
        }finally{$found=$null}
    }
}
function HPAR-ReadParts([string]$Root,$Doc){
    if(!(HPAR-Find $Root $Doc)){return}
    foreach($entry in @(ADT-PacketPdfRows ([pscustomobject]@{Path=$Root;Case=$Doc.Case}) @($Doc))){
        $num=0
        foreach($ln in $entry.Lines){$num++;[pscustomobject]@{Location=('PDF '+$entry.Page+'쪽 · 추출 '+$num+'줄');Text=[string]$ln}}
    }
}
