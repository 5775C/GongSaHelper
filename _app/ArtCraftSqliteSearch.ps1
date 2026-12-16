#Requires -Version 5.1
# App-local retrieval: SQLite literal/alias ranking. No paid API; never treats matches as a substantive finding.
$script:ASVersion='1'
function AS-Normalize([string]$Value){
    if(!$Value){return ''}
    (($Value.Normalize([Text.NormalizationForm]::FormKC).ToLowerInvariant() -replace '[‐‑‒–—−]','-' -replace '\s+',' ').Trim())
}
function AS-Schema([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_search_source (
 id TEXT PRIMARY KEY, sha TEXT NOT NULL, kind TEXT NOT NULL,
 fingerprint TEXT NOT NULL, partial INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS ac_search_row (
 id INTEGER PRIMARY KEY, source_id TEXT NOT NULL, sha TEXT NOT NULL, kind TEXT NOT NULL,
 name TEXT NOT NULL, location TEXT NOT NULL, page INTEGER NOT NULL, handle TEXT NOT NULL,
 excerpt TEXT NOT NULL, norm TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ac_search_row_source ON ac_search_row(source_id);
'@
    # FTS5 is optional. Fall back to exact normalized matching if the bundled build cannot create trigram.
    try{
        AD-Exec $Db "CREATE VIRTUAL TABLE IF NOT EXISTS ac_search_fts USING fts5(norm, content='ac_search_row', content_rowid='id', tokenize='trigram');"
        AD-Exec $Db @'
BEGIN IMMEDIATE;
CREATE TRIGGER IF NOT EXISTS ac_search_ftsi AFTER INSERT ON ac_search_row BEGIN
 INSERT INTO ac_search_fts(rowid,norm) VALUES(new.id,new.norm);
END;
CREATE TRIGGER IF NOT EXISTS ac_search_ftsd AFTER DELETE ON ac_search_row BEGIN
 INSERT INTO ac_search_fts(ac_search_fts,rowid,norm) VALUES('delete',old.id,old.norm);
END;
-- Versioned marker lets an existing fallback index be rebuilt only once.
CREATE TABLE IF NOT EXISTS ac_search_feature (name TEXT PRIMARY KEY);
INSERT INTO ac_search_fts(ac_search_fts)
 SELECT 'rebuild' WHERE NOT EXISTS(SELECT 1 FROM ac_search_feature WHERE name='trigram-1');
INSERT OR IGNORE INTO ac_search_feature VALUES('trigram-1');
COMMIT;
'@
        return $true
    }catch{return $false}
}
function AS-Terms([string]$Question){
    $q=AS-Normalize $Question
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    # Small transparent synonym groups supplement literal matching, not a routing policy or an embedding model.
    $groups=@(
        @('cctv','영상감시','폐쇄회로','감시카메라'),
        @('idf','중간분배함','층분배함'),
        @('mdf','주배선반','주배선함','주분배반'),
        @('utp','랜케이블','랜 케이블','비차폐 연선'),
        @('광케이블','광섬유','광선로','optical fiber'),
        @('배선관','전선관','케이블 관로','conduit'),
        @('접지','어싱','earthing','grounding'),
        @('시방서','시공기준','시공 기준','특기시방'),
        @('산출내역','물량내역','수량산출','수량 산출','물량 산출')
    )
    $stop=@('찾아줘','찾아','검색','보여줘','어디','어디야','무엇','뭐야','관련','자료','도면','내용','있나','설명','요약','도면에서','자료에서','알려줘','알려','어디에','있는지','확인해','위치','검색해','해당','근거')
    $out=[Collections.Generic.List[object]]::new()
    if($q.Length -le 120){
        foreach($match in [regex]::Matches($q,'["“]([^"”]{1,40})["”]')){
            $v=$match.Groups[1].Value.Trim()
            if($v -and $seen.Add($v)){$out.Add([pscustomobject]@{Text=$v;Weight=15;Alias=$false})}
        }
    }
    foreach($m in [regex]::Matches($q,'[\p{L}\p{Nd}]+(?:[-_.][\p{L}\p{Nd}]+)*')){
        if($out.Count -ge 10){break}
        $v=$m.Value
        if($v.Length -gt 40 -or $v -cin $stop){continue}
        if($v -cmatch '^[가-힣]{3,}$'){
            $stem=$v -replace '(에서|으로|까지|이라면|에는|에|을|를|은|는|이|가)$',''
            if($stem.Length -ge 2 -and $stem -cnotin $stop -and $stem -cne $v){$v=$stem}
        }
        if($seen.Add($v)){$out.Add([pscustomobject]@{Text=$v;Weight=10;Alias=$false})}
    }
    foreach($g in $groups){
        if($out.Count -ge 24){break}
        $hits=@($g|Where-Object {$q.Contains($_)})
        if(!$hits.Count){continue}
        foreach($v in $g){
            if($out.Count -ge 24){break}
            if($seen.Add($v)){$out.Add([pscustomobject]@{Text=$v;Weight=$(if($v -cin $hits){9}else{4});Alias=$v -cnotin $hits})}
        }
    }
    $out.ToArray()
}
function AS-GetPlain([string]$Path,[long]$Max){
    $f=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Length -gt $Max){throw '검색 자료 파일 범위를 벗어났습니다.'}
    $f
}
function AS-ReadJson([string]$Path,[long]$Max){
    $f=AS-GetPlain $Path $Max
    $bytes=[IO.File]::ReadAllBytes($f.FullName)
    if($bytes.Length -gt $Max){throw '검색 자료가 너무 큽니다.'}
    [pscustomobject]@{Hash=(E-Hash $bytes);Data=(([Text.UTF8Encoding]::new($false,$true)).GetString($bytes).TrimStart([char]0xfeff)|ConvertFrom-Json -ErrorAction Stop)}
}
function AS-CadArtifacts($Project,$Drawings){
    $base=Join-Path $Project.Path '검토 준비'
    if(![IO.Directory]::Exists($base)){return}
    AP-AssertPlain $base
    $lookup=@{}
    $count=@{}
    foreach($d in $Drawings){
        if($d.Id -cnotmatch '^G[a-f0-9]{32}$' -or $d.Sha -cnotmatch '^[a-f0-9]{64}$'){continue}
        $key=$d.Sha+'|'+$d.Name
        if($count.ContainsKey($key)){$count[$key]++;continue}
        $count[$key]=1
        $lookup[$key]=$d
    }
    if(!$lookup.Count){return}
    $done=@{}
    foreach($packetDir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction Stop | Where-Object {$_.Name -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-ArtCraftUnconfirmedPacket $_.FullName)} | Sort-Object Name -Descending | Select-Object -First 12)){
        try{
            AP-AssertPlain $packetDir.FullName
            if(Test-ArtCraftUnconfirmedPacket $packetDir.FullName){continue}
            $manifest=AS-ReadJson (Join-Path $packetDir.FullName '검토자료.json') 4MB
            if($manifest.Data.schema -cne 'artcraft.review-prep.v1' -or $manifest.Data.project -cne $Project.Case -or $manifest.Data.sources.Count -gt 300){continue}
            $out=Join-Path $packetDir.FullName '추출 자료'
            AP-AssertPlain $out
            $receipt=(AS-ReadJson (Join-Path $out 'coverage.json') 4MB).Data
            if($receipt.schema -cne 'artcraft.review-extract.v1' -or $receipt.status -cnotin 'partial','artifacts_ready' -or
               $receipt.manifest_sha256 -cne $manifest.Hash -or $receipt.sources.Count -ne $manifest.Data.sources.Count){continue}
            for($i=0;$i -lt $manifest.Data.sources.Count;$i++){
                $s=$manifest.Data.sources[$i]
                if($s.kind -cne 'drawing'){continue}
                $key=$s.sha256+'|'+$s.name
                $d=$lookup[$key]
                if(!$d -or $count[$key] -ne 1 -or $done.ContainsKey($d.Id)){continue}
                try{
                    $work=Get-ArtCraftRegisteredDrawingWork $Project $d
                    $previous=[IO.Path]::GetFullPath([string]$s.path)
                    if($previous -ine [IO.Path]::GetFullPath([string]$work.DrawingPath)){
                        # A moved portable project may retain the producer's old absolute path.
                        # Never read that path. Bind the receipt to the exact local session and SHA.
                        $portableSuffix='/도면_작업본/'+$d.Session+'/'+[IO.Path]::GetFileName($work.DrawingPath)
                        if(!$previous.Replace([char]92,'/').EndsWith($portableSuffix,[StringComparison]::OrdinalIgnoreCase)){continue}
                    }
                    $src=$receipt.sources[$i]
                    if($src.sha256 -cne $d.Sha -or $src.name -cne $d.Name -or $src.kind -cne 'drawing' -or
                       $src.id -cne ('S'+($i+1)) -or $src.folder -cne ('source-{0:D3}' -f ($i+1)) -or $src.source_reverified -ne $true){continue}
                    $dir=Join-Path $out $src.folder
                    AP-AssertPlain $dir
                    $layouts=(AS-ReadJson (Join-Path $dir 'layouts.json') 4MB).Data
                    $model=@($layouts.processed | Where-Object {$_.name -ceq 'Model' -and $_.space -ceq 'model' -and $_.folder -ceq 'space-001'})
                    if($model.Count -ne 1 -or $model[0].issues -contains 'layout_unverified'){continue}
                    $meta=$model[0].texts
                    if($meta.file -cne 'texts.jsonl' -or [string]$meta.sha256 -cnotmatch '^[a-f0-9]{64}$' -or
                       [string]$meta.observed -notmatch '^[0-9]{1,7}$' -or [string]$meta.expected -notmatch '^[0-9]{1,7}$'){continue}
                    $m=Join-Path $dir 'space-001'
                    AP-AssertPlain $m
                    $f=AS-GetPlain (Join-Path $m 'texts.jsonl') 32MB
                    if((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash -ine $meta.sha256){continue}
                    $done[$d.Id]=$true
                    [pscustomobject]@{Id=$d.Id;Sha=$d.Sha;Name=$d.Name;BytesPath=$f.FullName;TextSha=$meta.sha256;Observed=[int]$meta.observed;
                        Partial=($src.status -cne 'artifacts_ready' -or [int]$meta.observed -ne [int]$meta.expected)}
                }catch{}
            }
        }catch{}
    }
}
function AS-Sync($Project,$Catalog){
    $opened=AP-OpenProject $Project.Path
    if(!$opened -or $opened.Id -cne $Project.Id -or $opened.Case -cne $Project.Case){throw '다른 공사의 검색 자료입니다.'}
    $db=AD-ProjectDb $opened
    $fts=AS-Schema $db
    $previous=@{}
    foreach($row in @(AD-Query $db 'SELECT id,fingerprint,partial FROM ac_search_source;')){$previous[[string]$row.id]=$row}
    $alive=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $part=0;$skipped=0
    $drawings=@(Get-ArtCraftDrawingRegistry $opened)
    $sources=[Collections.Generic.List[object]]::new()
    foreach($d in @($Catalog|Where-Object {$_.Case -ceq $opened.Case -and !$_.VerifiedLaw -and !$_.Image -and $_.Id -cmatch '^[a-f0-9]{24}$' -and $_.Sha -cmatch '^[a-f0-9]{64}$'})){
        try{
            $null=E-OriginalPath $opened.Path $d
            $known=[string]$d.CacheSha
            $docid='D'+$d.Id
            if($known -cmatch '^[a-f0-9]{64}$' -and $previous.ContainsKey($docid) -and
               $previous[$docid].fingerprint -ceq ($script:ASVersion+'|'+$d.Sha+'|'+$known+'|'+$d.Name)){
                [void]$alive.Add($docid);$part+=[int]$previous[$docid].partial;continue
            }
            $rows=@(E-Parts $opened.Path $d)
            if(!$rows.Count){$skipped++;continue}
            $finger=[string]$d.CacheSha
            if($finger -cnotmatch '^[a-f0-9]{64}$'){
                $finger=E-Hash ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $rows -Depth 5 -Compress)))
            }
            $sources.Add([pscustomobject]@{Id='D'+$d.Id;Sha=$d.Sha;Name=$d.Name;Kind='document';Finger="$finger";Rows=$rows;Partial=$false})
        }catch{$skipped++}
    }
    $cad=@(AS-CadArtifacts $opened $drawings)
    $cadIds=@($cad|ForEach-Object Id)
    $missingDrawings=@($drawings|Where-Object {$_.Id -cnotin $cadIds}|ForEach-Object Name)
    $skipped+=$missingDrawings.Count
    foreach($d in $cad){
        $sources.Add([pscustomobject]@{Id=$d.Id;Sha=$d.Sha;Name=$d.Name;Kind='drawing';Finger=$d.TextSha;Rows=$null;
            BytesPath=$d.BytesPath;Observed=$d.Observed;Partial=[bool]$d.Partial})
    }
    foreach($src in $sources){
        if(!$alive.Add($src.Id)){continue}
        $finger=$script:ASVersion+'|'+$src.Sha+'|'+$src.Finger+'|'+$src.Name
        if($previous.ContainsKey($src.Id) -and $previous[$src.Id].fingerprint -ceq $finger){
            $part+=[int]$previous[$src.Id].partial
            continue
        }
        $sql=[Text.StringBuilder]::new()
        $id=AD-Literal $src.Id
        $name=AD-Literal $src.Name
        $sha=AD-Literal $src.Sha
        $kind=AD-Literal $src.Kind
        [void]$sql.AppendLine("BEGIN IMMEDIATE; DELETE FROM ac_search_row WHERE source_id=$id;")
        $stored=0;$chars=0;$p=[bool]$src.Partial
        $stream=$null
        try{
            if($src.Kind -ceq 'drawing'){
                $bytes=[IO.File]::ReadAllBytes($src.BytesPath)
                if($bytes.Length -gt 32MB -or (E-Hash $bytes) -cne $src.Finger){throw '도면 추출 결과가 변경됐습니다.'}
                $stream=[IO.StreamReader]::new([IO.MemoryStream]::new($bytes),[Text.UTF8Encoding]::new($false,$true),$true)
            }
            $seen=0
            while($true){
                if($stream){
                    $line=$stream.ReadLine()
                    if($null -eq $line){break}
                    if(!$line.Trim()){continue}
                    $r=$line|ConvertFrom-Json -ErrorAction Stop
                    $handle=[string]$r.handle
                    if($handle -cnotmatch '^[0-9a-fA-F]{1,20}$'){throw '도면 객체 식별자가 올바르지 않습니다.'}
                    $text=[string]$r.text;$location='Model · '+$handle;$page=0
                }else{
                    if($seen -ge $src.Rows.Count){break}
                    $r=$src.Rows[$seen]
                    $text=[string]$r.Text;$location=[string]$r.Location;$handle='';$page=0
                    if($location -cmatch '^PDF ([1-9][0-9]{0,4})쪽'){$page=[int]$Matches[1]}
                }
                $seen++
                if(!$text.Trim()){continue}
                if($stored -ge 6000 -or $chars -ge 1000000){$p=$true;break}
                $excerpt=$text.Trim()
                if($excerpt.Length -gt 1200){$excerpt=$excerpt.Substring(0,1200)}
                if($location.Length -gt 130){$location=$location.Substring(0,130)}
                $norm=AS-Normalize ($src.Name+' '+$excerpt+' '+$handle)
                $chars+=$norm.Length
                [void]$sql.AppendLine("INSERT INTO ac_search_row(source_id,sha,kind,name,location,page,handle,excerpt,norm) VALUES($id,$sha,$kind,$name,$(AD-Literal $location),$page,$(AD-Literal $handle),$(AD-Literal $excerpt),$(AD-Literal $norm));")
                $stored++
            }
            if($stream -and !$p -and $seen -ne $src.Observed){throw '도면 추출 행 수가 일치하지 않습니다.'}
        }catch{
            $skipped++;[void]$alive.Remove($src.Id);continue
        }finally{if($stream){$stream.Dispose()}}
        if(!$stored){$skipped++;[void]$alive.Remove($src.Id);continue}
        $partial=[int]$p
        [void]$sql.AppendLine("DELETE FROM ac_search_source WHERE id=$id; INSERT INTO ac_search_source VALUES($id,$sha,$kind,$(AD-Literal $finger),$partial); COMMIT;")
        AD-Exec $db $sql.ToString()
        $part+=$partial
    }
    foreach($row in $previous.Values){
        if(!$alive.Contains([string]$row.id)){
            $id=AD-Literal ([string]$row.id)
            AD-Exec $db "BEGIN IMMEDIATE; DELETE FROM ac_search_row WHERE source_id=$id; DELETE FROM ac_search_source WHERE id=$id; COMMIT;"
        }
    }
    [pscustomobject]@{Db=$db;Fts=$fts;IndexedFiles=$alive.Count;SkippedFiles=$skipped;MissingDrawingFiles=$missingDrawings;PartialFiles=$part;LiveIds=@($alive)}
}
function AS-Search($Project,$Catalog,[string]$Question,[ValidateRange(1,40)][int]$Limit=12,$EvidenceScope=$null){
    if(!$Project -or !$Question.Trim()){throw '공사와 검색어를 지정하세요.'}
    $terms=@(AS-Terms $Question)
    $state=AS-Sync $Project $Catalog
    $results=@()
    $live=@($state.LiveIds)
    $partial=$state.PartialFiles;$skipped=$state.SkippedFiles;$missing=@($state.MissingDrawingFiles)
    if($EvidenceScope -and $EvidenceScope.Restricted){
        $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($d in $EvidenceScope.Documents){[void]$ids.Add('D'+$d.Id)}
        foreach($g in $EvidenceScope.Drawings){[void]$ids.Add($g.Id)}
        $live=@($live|Where-Object {$ids.Contains([string]$_)})
        $skipped=$ids.Count-$live.Count
        $missing=@($EvidenceScope.Drawings|Where-Object {$_.Id -cnotin $live}|ForEach-Object Name)
        $partial=0
        if($live.Count){
            $indexed=(@($live|ForEach-Object {AD-Literal $_}) -join ',')
            $partial=[int](@(AD-Query $state.Db "SELECT COALESCE(SUM(partial),0) AS n FROM ac_search_source WHERE id IN ($indexed);")[0].n)
        }
    }
    if($terms.Count -and $live.Count){
        $scores=[Collections.Generic.List[string]]::new()
        $condition=[Collections.Generic.List[string]]::new()
        $allowed=(@($live|ForEach-Object {AD-Literal $_}) -join ',')
        foreach($term in $terms){
            $literal=AD-Literal $term.Text
            $check="instr(norm,$literal)>0"
            $scores.Add("(CASE WHEN lower(handle)=$literal THEN 20 ELSE 0 END + CASE WHEN $check THEN $($term.Weight) ELSE 0 END)")
            if($state.Fts -and $term.Text.Length -ge 3){
                $phrase=AD-Literal ('"'+$term.Text.Replace('"','""')+'"')
                $condition.Add("id IN (SELECT rowid FROM ac_search_fts WHERE ac_search_fts MATCH $phrase)")
            }else{$condition.Add($check)}
        }
        $where=($condition -join ' OR ')
        $score=$scores -join '+'
        # Limit candidates before opening raw source files in the result UI; exact matches outrank expansions.
        $rows=@(AD-Query $state.Db "SELECT source_id AS SourceId, sha AS Sha, kind AS Kind, name AS Name, location AS Location, page AS Page, handle AS Handle, excerpt AS Excerpt, norm AS Norm, ($score) AS Score FROM ac_search_row WHERE source_id IN ($allowed) AND ($where) ORDER BY Score DESC, source_id ASC, id ASC LIMIT $Limit;")
        $results=@(foreach($r in $rows){
            $via=@($terms|Where-Object {$r.Norm.Contains($_.Text)}|ForEach-Object {if($_.Alias){'유사어: '+$_.Text}else{$_.Text}})
            [pscustomobject]@{Kind=$r.Kind;SourceId=$r.SourceId;Sha=$r.Sha;Name=$r.Name;Location=$r.Location;Page=[int]$r.Page;
                Handle=$r.Handle;Excerpt=$r.Excerpt;Score=[int]$r.Score;MatchedVia=$via}
        })
    }
    [pscustomobject]@{Hits=$results;IndexedFiles=$live.Count;SkippedFiles=$skipped;MissingDrawingFiles=$missing;PartialFiles=$partial;
        Matcher=$(if($state.Fts){'sqlite-trigram-alias'}else{'sqlite-literal-alias'})}
}
