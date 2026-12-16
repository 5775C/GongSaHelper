#Requires -Version 5.1

function Read-ArtCraftReviewJson([string]$Path,[switch]$Receipt){
    $file=Get-Item -LiteralPath $Path -ErrorAction Stop
    if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Extension -ine '.json' -or $file.Length -gt 2MB){throw '지원하는 검토 JSON 파일이 아닙니다(최대 2MB).'}
    $stream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $bytes=$null
    $scratch=[IO.MemoryStream]::new()
    try{
        $buf=New-Object byte[] 4096
        do {
            $n=$stream.Read($buf,0,$buf.Length)
            if($scratch.Length+$n -gt 2MB){throw '검토 JSON 크기 제한을 초과했습니다.'}
            if($n){$scratch.Write($buf,0,$n)}
        } while($n)
        $bytes=$scratch.ToArray()
    }finally{$scratch.Dispose();$stream.Dispose()}
    $enc=[Text.UTF8Encoding]::new($false,$true)
    try{$json=$enc.GetString($bytes).TrimStart([char]0xFEFF).Trim()}
    catch{throw '검토 JSON은 UTF-8이어야 합니다.'}
    if(!$json.StartsWith('{',[StringComparison]::Ordinal)){throw '검토 JSON의 최상위는 객체여야 합니다.'}
    try{$decoded=ConvertFrom-Json -InputObject $json -ErrorAction Stop}catch{throw '검토 JSON을 읽을 수 없습니다.'}
    if($null -eq $decoded -or $decoded -isnot [pscustomobject]){throw '검토 JSON을 읽을 수 없습니다.'}
    if($Receipt){
        $hasher=[Security.Cryptography.SHA256]::Create()
        try{$hash=[BitConverter]::ToString($hasher.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()}
        finally{$hasher.Dispose()}
        return [pscustomobject]@{Data=$decoded;Sha256=$hash}
    }
    $decoded
}

function Get-ArtCraftReviewText($Value,[int]$Limit,[string]$Label,[switch]$Optional){
    if($Optional -and ($null -eq $Value -or $Value -ceq '')){return ''}
    if($Value -isnot [string] -or $Value.Length -gt $Limit -or !$Value.Trim() -or $Value -match '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]'){
        throw ('다음 텍스트 항목이 비었거나 올바르지 않습니다: '+$Label)
    }
    $Value
}

function Assert-ArtCraftReviewArray($Value,[int]$Max,[string]$Label){
    if($null -eq $Value -or $Value -isnot [array] -or $Value.Count -gt $Max){
        throw ('다음 배열 항목이 없거나 범위를 넘습니다: '+$Label)
    }
}

function Get-ArtCraftReviewPage($Value,$Source){
    $n=0
    if($null -eq $Value -or [string]$Value -notmatch '^[1-9][0-9]{0,5}$' -or -not [int]::TryParse([string]$Value,[ref]$n)){
        throw 'PDF 근거에 올바른 페이지가 없습니다.'
    }
    if($null -eq $Source.PdfPages -or $n -gt [int]$Source.PdfPages){throw 'PDF 페이지가 실제 범위에서 확인되지 않습니다.'}
    $n
}

function Get-ArtCraftWorkManifest([string]$Root,[string]$Case,[string]$ResultPath) {
    $rootPath=[IO.Path]::GetFullPath($Root)
    $base=Join-Path $rootPath '검토 준비'
    $local=[IO.Path]::GetFullPath($ResultPath)
    $folder=[IO.Path]::GetDirectoryName($local)
    $parent=[IO.Path]::GetDirectoryName($folder)
    if(![string]::Equals($parent,$base,[StringComparison]::OrdinalIgnoreCase) -or
       [IO.Path]::GetFileName($folder) -cnotmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$'){
        throw '현재 프로젝트의 검토 준비 폴더에 있는 검토결과.json을 선택하세요.'
    }
    if([IO.Path]::GetFileName($local) -cne '검토결과.json'){throw '검토결과.json을 선택하세요.'}
    foreach($p in $rootPath,$base,$folder){
        $d=Get-Item -LiteralPath $p -ErrorAction Stop
        if(!$d.PSIsContainer -or ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '일반 프로젝트 검토 폴더만 사용할 수 있습니다.'}
    }
    $manifest=Join-Path $folder '검토자료.json'
    $read=Read-ArtCraftReviewJson $manifest -Receipt
    $m=$read.Data
    if($m.schema -cne 'artcraft.review-prep.v1' -or $m.project -cne $Case){throw '다른 프로젝트이거나 지원하지 않는 검토 자료입니다.'}
    Assert-ArtCraftReviewArray $m.sources 1000 '검토자료 sources'
    if(!$m.sources.Count){throw '검토 자료에 원본 목록이 없습니다.'}
    $rows=@(for($i=0;$i -lt $m.sources.Count;$i++){
        $s=$m.sources[$i]
        if($s.kind -cnotin 'document','drawing' -or [string]$s.sha256 -cnotmatch '^[a-f0-9]{64}$'){throw '검토 자료에 원본 식별값이 빠졌습니다.'}
        $name=Get-ArtCraftReviewText $s.name 300 '검토자료 파일명'
        $path=Get-ArtCraftReviewText $s.path 4096 '검토자료 경로'
        $ext=[IO.Path]::GetExtension($name)
        if($ext -eq '.pdf' -and $null -ne $s.pdfPages -and [string]$s.pdfPages -notmatch '^[1-9][0-9]{0,5}$'){throw '원본 목록 PDF 쪽 수를 확인할 수 없습니다.'}
        [pscustomobject]@{Id=('S'+($i+1));Kind=$s.kind;Name=$name;Path=$path;Sha=$s.sha256;Ext=$ext;PdfPages=$s.pdfPages}
    })
    [pscustomobject]@{ResultPath=$local;ManifestPath=$manifest;ManifestSha=$read.Sha256;Rows=$rows}
}

function Assert-ArtCraftWorkSourceVersions($Bundle,[string]$Root,[string]$Case,$Catalog,[string[]]$TrustedDrawingPaths) {
    $localDocs=@($Catalog|Where-Object {$_.Case -ceq $Case -and !$_.VerifiedLaw})
    $trusted=@{}
    foreach($p in @($TrustedDrawingPaths)){
        if(!$p){continue}
        $verifiedItem=Get-Item -LiteralPath $p -ErrorAction Stop
        $trusted[$verifiedItem.FullName]=$verifiedItem.FullName
    }
    foreach($s in $Bundle.Rows){
        if($s.Kind -ceq 'document'){
            $docs=@($localDocs|Where-Object {$_.Sha -ceq $s.Sha -and $_.Name -ceq $s.Name})
            $same=$false
            foreach($doc in $docs){
                $p=(Get-Item -LiteralPath (E-OriginalPath $Root $doc) -ErrorAction Stop).FullName
                if([string]::Equals($p,[string]$s.Path,[StringComparison]::OrdinalIgnoreCase)){
                    if($s.Ext -ieq '.pdf' -and $null -ne $s.PdfPages){
                        $pageCount=Get-ArtCraftPdfPageCount $p
                        if($pageCount -ne [int]$s.PdfPages){throw '현재 PDF 쪽 수가 원본 목록과 다릅니다.'}
                    }
                    $same=$true;break
                }
            }
            if(!$same){throw ('현재 프로젝트에서 같은 버전의 참고자료를 확인하지 못했습니다: '+$s.Name)}
        }else{
            if(!$trusted.ContainsKey([string]$s.Path)){throw ('도면을 다시 연결하거나 현재 파일을 선택하세요: '+$s.Name)}
            $now=Get-ArtCraftPrepFile ([string]$trusted[[string]$s.Path]) 'drawing' $s.Name $s.Sha
            if($now.sha256 -cne $s.Sha){throw ('도면이 변경되었습니다: '+$s.Name)}
        }
    }
}

function Get-ArtCraftWorkEvidence($Value,$Sources,[string]$ExpectedKind) {
    if($Value -isnot [pscustomobject] -or $Value.sourceId -isnot [string] -or !$Sources.ContainsKey([string]$Value.sourceId)){throw '결과 근거가 알려진 원본을 가리키지 않습니다.'}
    $source=$Sources[[string]$Value.sourceId]
    if($source.Kind -cne $ExpectedKind){throw '검토 결과의 시방서 또는 도면 근거 종류가 잘못되었습니다.'}
    $loc=Get-ArtCraftReviewText $Value.location 400 '근거 위치'
    $page=$null
    if($source.Ext -ieq '.pdf'){$page=Get-ArtCraftReviewPage $Value.page $source}
    [pscustomobject]@{sourceId=$source.Id;name=$source.Name;location=$loc;page=$page}
}

function Import-ArtCraftWorkReview($Bundle) {
    $r=Read-ArtCraftReviewJson $Bundle.ResultPath
    if($r.schema -cne 'artcraft.review-result.v1' -or $r.manifestSha256 -cne $Bundle.ManifestSha){
        throw '다른 자료 묶음의 결과이거나 새 인계문 형식이 아닙니다.'
    }
    if($r.status -cnotin 'partial','unverified'){
        throw '독립적인 전체 추출 검증 없이 완료라고 표시한 결과는 불러오지 않습니다.'
    }
    Assert-ArtCraftReviewArray $r.sources 1000 'sources'
    Assert-ArtCraftReviewArray $r.coverage 1000 'coverage'
    Assert-ArtCraftReviewArray $r.findings 10000 'findings'
    Assert-ArtCraftReviewArray $r.limitations 1000 'limitations'
    if($r.sources.Count -ne $Bundle.Rows.Count -or $r.coverage.Count -ne $Bundle.Rows.Count -or !$r.limitations.Count){throw '원본별 검토 범위나 한계 기록이 빠졌습니다.'}
    $src=@{}
    foreach($s in $Bundle.Rows){$src[$s.Id]=$s}
    $seen=@{}
    foreach($s in $r.sources){
        $id=[string]$s.sourceId
        if($id -cnotmatch '^S[1-9][0-9]{0,3}$' -or !$src.ContainsKey($id) -or $seen.ContainsKey($id)){
            throw '원본 식별자가 누락되었거나 중복되었습니다.'
        }
        if($s.sha256 -cne $src[$id].Sha -or $s.name -cne $src[$id].Name){throw '검토 결과의 원본 버전이 일치하지 않습니다.'}
        $seen[$id]=$true
    }
    $seen.Clear()
    $coverage=@(foreach($c in $r.coverage){
        $id=[string]$c.sourceId
        if($id -cnotmatch '^S[1-9][0-9]{0,3}$' -or !$src.ContainsKey($id) -or $seen.ContainsKey($id) -or $c.state -cnotin 'reported-reviewed','partial','unreadable','missing'){
            throw '원본별 검토 범위에 중복 또는 지원하지 않는 상태가 있습니다.'
        }
        $seen[$id]=$true
        [pscustomobject]@{sourceId=$id;name=$src[$id].Name;state=[string]$c.state;detail=(Get-ArtCraftReviewText $c.detail 2000 '검토 범위')}
    })
    $findings=@(foreach($x in $r.findings){
        if($x.state -cnotin '일치','불일치','해당 없음','확인 불가'){throw '지원하지 않는 대조 결과 상태입니다.'}
        $doc=$null;$dwg=$null
        if($null -ne $x.document){$doc=Get-ArtCraftWorkEvidence $x.document $src 'document'}
        if($null -ne $x.drawing){$dwg=Get-ArtCraftWorkEvidence $x.drawing $src 'drawing'}
        if($x.state -cne '확인 불가' -and (!$doc -or !$dwg)){throw '양쪽 원본 근거가 없는 결과는 확인 불가로 표시하세요.'}
        [pscustomobject]@{item=(Get-ArtCraftReviewText $x.item 1000 '대조 항목');state=[string]$x.state;document=$doc;drawing=$dwg}
    })
    $limitations=@(foreach($line in $r.limitations){Get-ArtCraftReviewText $line 2000 '한계'})
    $tags=@()
    if($r.fileTags -is [array] -and $r.fileTags.Count -le $Bundle.Rows.Count){$tags=@($r.fileTags)}
    [pscustomobject]@{DisplayStatus='외부 검토 결과 · 실제 전체 범위 미검증';Coverage=$coverage;Findings=$findings;Limitations=$limitations;FileTags=$tags}
}

function Format-ArtCraftWorkReview($Review) {
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add([string]$Review.DisplayStatus)
    $lines.Add('원본 버전만 대조했습니다. 판정 및 위치의 내용은 Work가 보고한 값입니다.')
    $lines.Add('');$lines.Add('[원본별 검토 범위]')
    $stateLabels=@{'reported-reviewed'='검토했다고 보고';partial='부분 검토';unreadable='판독 불가';missing='누락'}
    foreach($x in $Review.Coverage){$lines.Add(('{0} {1} ({2}) : {3}' -f $x.sourceId,$x.name,$stateLabels[$x.state],$x.detail))}
    $lines.Add('');$lines.Add('[대조 결과]')
    if(!$Review.Findings.Count){$lines.Add('보고된 대조 항목 없음. 이상 없음으로 해석하지 마세요.')}
    foreach($x in $Review.Findings){
        $lines.Add(('• [{0}] {1}' -f $x.state,$x.item))
        foreach($e in @($x.document,$x.drawing)){
            if($e){$lines.Add(('  {0} {1}{2} · {3}' -f $e.sourceId,$e.name,$(if($e.page){' '+$e.page+'쪽'}else{''}),$e.location))}
        }
    }
    $lines.Add('');$lines.Add('[한계]')
    foreach($x in $Review.Limitations){$lines.Add('• '+$x)}
    $lines -join [Environment]::NewLine
}

function Get-ArtCraftWorkPdfTarget($Bundle,$Evidence,[string]$Root,[string]$Case,$Catalog){
    $source=@($Bundle.Rows|Where-Object {$_.Id -ceq $Evidence.sourceId -and $_.Kind -ceq 'document' -and $_.Ext -ieq '.pdf'})
    if($source.Count -ne 1){throw '등록된 PDF 근거가 아닙니다.'}
    $s=$source[0]
    $page=Get-ArtCraftReviewPage $Evidence.page $s
    foreach($doc in @($Catalog|Where-Object {$_.Case -ceq $Case -and !$_.VerifiedLaw -and $_.Name -ceq $s.Name -and $_.Sha -ceq $s.Sha -and $_.Ext -ieq '.pdf'})){
        $path=(Get-Item -LiteralPath (E-OriginalPath $Root $doc) -ErrorAction Stop).FullName
        if([string]::Equals($path,[string]$s.Path,[StringComparison]::OrdinalIgnoreCase)){
            return [pscustomobject]@{Doc=$doc;Page=$page}
        }
    }
    throw '등록한 PDF 원본을 확인하지 못했습니다.'
}
