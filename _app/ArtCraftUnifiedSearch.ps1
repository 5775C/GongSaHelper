#Requires -Version 5.1
. (Join-Path $PSScriptRoot ArtCraftSearchQuery.ps1)
# This search reads evidence tables only: no notes, chat, AI review or model calls.
function AUS-WizardFiles($Project,$Catalog){
    $s=AUS-SourceRows $Project $Catalog
    foreach($x in @($s.Docs)+@($s.Cad)){
        [pscustomobject]@{Name=$x.n;Role=$x.r;Caption=($x.n+'  ·  '+$x.r)}
    }
}
function AUS-SourceRows($Project,$Catalog){
    $tags=Get-ArtCraftIntakeTagMap $Project
    $Docs=@(foreach($d in @($Catalog)){
        if($d.Case -ceq $Project.Case -and $d.Id -cmatch '^[a-f0-9]{24}$' -and $d.Sha -cmatch '^[a-f0-9]{64}$'){
            $role=Get-ArtCraftDocumentIntakeRole $d $tags
            [pscustomobject]@{i=[string]$d.Id;s=[string]$d.Sha;n=[string]$d.Name;r=$role;e=$(if($d.Ext -ieq '.pdf' -and !$d.VerifiedLaw -and $role -ceq '도면 PDF'){'@drawing'}else{[string]$d.Ext})}
        }
    })
    $Drawings=@(foreach($d in @(Get-ArtCraftDrawingRegistry $Project)){
        if($d.Id -cmatch '^G[a-f0-9]{32}$' -and $d.Sha -cmatch '^[a-f0-9]{64}$'){
            [pscustomobject]@{i=[string]$d.Id;s=[string]$d.Sha;n=[string]$d.Name;r='CAD 도면'}
        }
    })
    [pscustomobject]@{Docs=$Docs;Cad=$Drawings}
}
function AUS-Sources($Project,$Catalog){
    $rows=AUS-SourceRows $Project $Catalog
    $Docs=$rows.Docs;$Drawings=$rows.Cad
    [pscustomobject]@{Documents=(AD-Literal (ConvertTo-Json -InputObject $Docs -Compress));Drawings=(AD-Literal (ConvertTo-Json -InputObject $Drawings -Compress))}
}
# A preview is stored per sheet row. Drop it only if the same query already
# has a precise cell hit on that exact sheet/physical row in the current index.
# Keep fallback for an unindexed row/sheet, and for matches spanning cells.
function AUS-XlsxPreviewGate([string]$Location,[string]$CellNeedle){
    if(!$CellNeedle){return ''}
    @"
 AND (d.e<>'.xlsx' OR NOT EXISTS (
    SELECT 1
    FROM ac_xlsx_workbook w
    JOIN ac_xlsx_sheet h ON h.doc_id=w.doc_id AND h.sha=w.sha AND h.readable=1
    JOIN ac_xlsx_cell c ON c.doc_id=h.doc_id AND c.sha=h.sha AND c.sheet=h.ordinal
        AND c.row_no=CAST(substr($Location,length(h.name)+4) AS INTEGER)
    WHERE w.doc_id=d.i AND w.sha=d.s AND w.version=1
      AND $Location=h.name||' · '||c.row_no||'행'
      AND $CellNeedle
 ))
"@
}
# Chat-only broad matching. The manual search UI retains its all-word filter.
function AUS-ChatGroups([string]$Question){
    $groups=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($d in [regex]::Matches($Question,'(?i)(?:[ø⌀∅φ]|지름)\s*(?<d>\d{1,6}(?:[.,]\d{1,3})?)')){
        $value=$d.Groups['d'].Value
        if($groups.Count -ge 8){break}
        if(!$seen.Add(('diameter:'+$value))){continue}
        $v=@('ø'+$value;'Ø'+$value;'φ'+$value;'Φ'+$value;'⌀'+$value;'∅'+$value;'지름 '+$value;'지름'+$value)
        $groups.Add([pscustomobject]@{Exact=$d.Value;Variants=@($v)+@($d.Value)})
    }
    $rest=[regex]::Replace($Question,'(?i)(?:[ø⌀∅φ]|지름)\s*\d{1,6}(?:[.,]\d{1,3})?',' ')
    foreach($word in [regex]::Matches($rest,'[\p{L}\p{Nd}]+(?:[-_.][\p{L}\p{Nd}]+)*')){
        if($groups.Count -ge 8){break}
        $v=$word.Value
        if($v.Length -lt 2 -or $v.Length -gt 60 -or !$seen.Add($v)){continue}
        $alternates=@(AS-Terms $v|Where-Object Alias|Select-Object -First 5|ForEach-Object Text)
        $groups.Add([pscustomobject]@{Exact=$v;Variants=@($v)+$alternates})
    }
    $groups.ToArray()
}
function AUS-ChatEvidenceCheck([string]$Column,$Group){
    $tests=@(foreach($variant in $Group.Variants){"instr(lower($Column),lower($(AD-Literal $variant)))>0"})
    '('+($tests -join ' OR ')+')'
}
function AUS-ChatAccelerator([string]$Table,[string]$Column,[string]$Row,$Groups){
    $variants=@($Groups|ForEach-Object Variants|Where-Object {$_}|Select-Object -Unique)
    $trigrams=@($variants|Where-Object {$_ -cmatch '^[A-Za-z0-9가-힣]{3,}$'})
    if(!$trigrams.Count){return ''}
    $flat=@($variants|Where-Object {$_ -cnotin $trigrams})
    $fts=AD-Literal (@($trigrams|ForEach-Object {'"'+$_+'"'}) -join ' OR ')
    $checks=@("$Row IN (SELECT rowid FROM $Table WHERE $Table MATCH $fts)")
    $checks+=@(foreach($word in $flat){"instr(lower($Column),lower($(AD-Literal $word)))>0"})
    '('+($checks -join ' OR ')+')'
}
function AUS-ChatSide([string]$Prefix,[string]$Side,[int]$Size,[int]$Offset,[string]$Any,[string]$Phrase,[string]$Terms,[string]$Literal){
    # Diversify first results, without discarding later CAD entities in the same area.
    $rawName=if($Prefix -eq 'doc'){'docs_raw'}else{'cad_raw'}
    @"
$($Prefix)_matches AS (
 SELECT *, ($Phrase) AS phrase_hit, ($Terms) AS terms_hit, ($Literal) AS literal_hits,
 CASE WHEN pg>0 THEN 'p:'||pg
      WHEN loc LIKE 'PDF %쪽%' AND instr(loc,'쪽')>5 THEN 'p:'||substr(loc,5,instr(loc,'쪽')-5)
      WHEN kind='cad' THEN 'cad:'||loc
      WHEN kind='excel' THEN 'cell:'||sheet||'!'||cell
      WHEN loc<>'' THEN 'loc:'||loc ELSE tie END AS area_key
 FROM $rawName WHERE $Any
),
$($Prefix)_areas AS (
 SELECT *,row_number() OVER(PARTITION BY i,area_key
        ORDER BY phrase_hit DESC,terms_hit DESC,literal_hits DESC,rank,tie) AS same_area
 FROM $($Prefix)_matches
),
$($Prefix)_spread AS (
 SELECT *,row_number() OVER(PARTITION BY i
        ORDER BY same_area,phrase_hit DESC,terms_hit DESC,literal_hits DESC,rank,tie) AS source_slot
 FROM $($Prefix)_areas WHERE same_area=1 OR kind='cad'
),
$($Prefix)_hits AS (
 SELECT '$Side' AS side,kind,i,s,n,loc,pg,sheet,cell,origin,stable,substr(body,1,500) AS excerpt,terms_hit,phrase_hit,literal_hits
 FROM $($Prefix)_spread
 ORDER BY (same_area>1),(source_slot>3),phrase_hit DESC,terms_hit DESC,literal_hits DESC,rank,source_slot,n COLLATE NOCASE,tie
 LIMIT $($Size+1) OFFSET $Offset
)
"@
}
function AUS-Search($Project,$Catalog,[string]$Question,[ValidateRange(0,1000000)][int]$DocOffset=0,[ValidateRange(0,1000000)][int]$CadOffset=0,$ChatSources=$null){
    if(!$Project){throw '먼저 공사를 열어 주세요.'}
    $normalized=AS-Normalize $Question
    $limit=if($ChatSources){120}else{360}
    if(!$normalized -or $Question.Length -gt $limit -or $Question -match '[\x00-\x1f]'){throw "검색어를 ${limit}자 이내로 입력해 주세요."}
    $advanced=if(!$ChatSources -and (AUQ-Advanced $Question)){AUQ-Parse $Question}
    $tokens=@($normalized -split ' ' | Where-Object {$_} | Select-Object -Unique)
    $chatGroups=@(if($ChatSources){AUS-ChatGroups $normalized})
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return [pscustomobject]@{Docs=@();Cad=@();DocMore=$false;CadMore=$false;NoIndex=$true}}
    $src=if($ChatSources){$ChatSources}else{AUS-Sources $Project $Catalog}
    $schema=@{};foreach($t in @(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table';" -ReadOnly)){$schema[[string]$t.name]=$true}
    $doc=[Collections.Generic.List[string]]::new()
    $cad=[Collections.Generic.List[string]]::new()
    # File names are separate hits: a filename match must not bury real text hits in repeated copies.
    $doc.Add("SELECT 'file',i,s,n,'' AS loc,0 AS pg,'' AS sheet,'' AS cell,'' AS origin,'' AS stable,n AS body,n AS searchable,i AS tie,0 AS rank FROM docs WHERE e<>'@drawing'")
    $cad.Add("SELECT 'cad-file',i,s,n,'등록 도면',0,'','','','',n,n,i,0 FROM drawings")
    $cad.Add("SELECT 'drawing-pdf-file',i,s,n,'도면 PDF',0,'','','','',n,n,i,0 FROM docs WHERE e='@drawing'")
    $docBody=[Collections.Generic.List[string]]::new()
    $pdfGate=''
    $cadGate=''
    if($chatGroups.Count){
        $pdfFilter=if($schema.ac_chat_pdf_fts){AUS-ChatAccelerator 'ac_chat_pdf_fts' 'p.lines' 'p.rowid' $chatGroups}
        $cadFilter=if($schema.ac_chat_cad_fts){AUS-ChatAccelerator 'ac_chat_cad_fts' 't.content' 't.rowid' $chatGroups}
        if($pdfFilter){$pdfGate=' AND '+$pdfFilter}
        if($cadFilter){$cadGate=' WHERE '+$cadFilter}
    }

    $cellText="coalesce(c.value,'')||' '||coalesce(c.formula,'')||' '||h.name||'!'||c.address"
    $cellNeedle=''
    if($schema.ac_xlsx_workbook -and $schema.ac_xlsx_sheet -and $schema.ac_xlsx_cell){
        $cellNeedle=if($advanced){AUQ-Sql $advanced.Tree cell}
            else{@(foreach($token in $tokens){"instr(lower($cellText),lower($(AD-Literal $token)))>0"}) -join ' AND '}
    }
    if($schema.ac_records){
        $cache=@'
SELECT 'text',d.i,d.s,d.n,coalesce(json_extract(j.value,'$.Location'),''),0,'','','','',
       coalesce(json_extract(j.value,'$.Text'),''),coalesce(json_extract(j.value,'$.Text'),''),
       d.i||':cache:'||printf('%09d',j.key),3
FROM docs d JOIN ac_records r ON r.key='cache/'||d.i||'.json' AND r.kind='source_cache'
JOIN json_each(r.body) j WHERE j.type='object' AND coalesce(json_extract(j.value,'$.Text'),'')<>''
'@
        $cacheGate=''
        if($ChatSources -and $schema.ac_tree_pdf){
            $cacheGate=" AND (d.e NOT IN ('.pdf','@drawing') OR NOT EXISTS (SELECT 1 FROM ac_tree_pdf p WHERE p.doc_id=d.i AND p.sha=d.s LIMIT 1))"
        }elseif($schema.ac_tree_pdf){
            # Keep unmatched preview lines. Prefer the verified page hit for identical text.
            $cacheGate=@'
 AND (d.e NOT IN ('.pdf','@drawing') OR NOT EXISTS (
   SELECT 1 FROM ac_tree_pdf p
   WHERE p.doc_id=d.i AND p.sha=d.s
     AND p.page=CAST(substr(json_extract(j.value,'$.Location'),5) AS INTEGER)
     AND json_extract(j.value,'$.Location')='PDF '||p.page||'쪽'
     AND EXISTS (SELECT 1 FROM json_each(p.lines) line
                 WHERE line.type='text' AND line.value=json_extract(j.value,'$.Text'))
 ))
'@
        }
        $docBody.Add($cache+(AUS-XlsxPreviewGate "json_extract(j.value,'$.Location')" $cellNeedle)+$cacheGate)
    }
    if($schema.ac_tree_pdf){
        $pdfBody=@'
SELECT CASE WHEN d.e='@drawing' THEN 'drawing-pdf-page' ELSE 'pdf' END,d.i,d.s,d.n,'PDF '||p.page||'쪽',p.page,'','',p.origin,'',
       CAST(j.value AS TEXT),CAST(j.value AS TEXT),d.i||':pdf:'||printf('%09d:%09d',p.page,j.key),1
FROM ac_tree_pdf p JOIN docs d ON d.i=p.doc_id AND d.s=p.sha
JOIN json_each(p.lines) j WHERE j.type='text'
'@
        $docBody.Add($pdfBody+$pdfGate)
    }
    # AI visual extraction is a separate locator, never a native text read.
    if($schema.ac_pdf_visual_candidate){
        $docBody.Add(@'
SELECT CASE WHEN d.e='@drawing' THEN 'drawing-pdf-visual' ELSE 'pdf-visual' END,d.i,d.s,d.n,
       'PDF '||v.page||'쪽',v.page,'','','ai_visual:'||v.model,'',
       trim(coalesce(json_extract(j.value,'$.label'),'')||' '||coalesce(json_extract(j.value,'$.value'),'')||' '||
            coalesce(json_extract(j.value,'$.unit'),'')||' '||coalesce(json_extract(j.value,'$.verbatim'),'')),
       trim(coalesce(json_extract(j.value,'$.label'),'')||' '||coalesce(json_extract(j.value,'$.value'),'')||' '||
            coalesce(json_extract(j.value,'$.unit'),'')||' '||coalesce(json_extract(j.value,'$.verbatim'),'')),
       d.i||':visual:'||printf('%09d:%09d:',v.page,j.key)||v.model||':'||v.profile,2
FROM ac_pdf_visual_candidate v JOIN docs d ON d.i=v.doc_id AND d.s=v.sha
JOIN json_each(v.body,'$.items') j
WHERE v.state='candidates' AND v.page>0 AND j.type='object' AND d.e IN ('.pdf','@drawing')
'@)
    }
    if($schema.ac_xlsx_cell -and $schema.ac_xlsx_sheet){
        $doc.Add(@"
SELECT 'excel',d.i,d.s,d.n,h.name||'!'||c.address,0,h.name,c.address,'','',
       coalesce(c.value,'')||CASE WHEN c.formula IS NOT NULL THEN ' · 수식: '||c.formula ELSE '' END,
       $cellText,
       d.i||':excel:'||printf('%06d:%09d:%06d',c.sheet,c.row_no,c.col_no),1
FROM docs d JOIN ac_xlsx_cell c ON c.doc_id=d.i AND c.sha=d.s
JOIN ac_xlsx_sheet h ON h.doc_id=c.doc_id AND h.sha=c.sha AND h.ordinal=c.sheet
WHERE d.e='.xlsx' AND h.readable=1
"@)
    }
    if($schema.ac_tree_entry){
        $cadBody=@'
SELECT 'cad',d.i,d.s,d.n,
       trim(coalesce(json_extract(t.content,'$.Layout'),'')||' '||coalesce(json_extract(t.content,'$.ViewTitle'),'')||' '||
       coalesce(json_extract(t.content,'$.Floor'),'')||' '||coalesce(json_extract(t.content,'$.Room'),'')),0,'','','',t.stable_key,
       coalesce(json_extract(t.content,'$.Label'),json_extract(t.content,'$.SourceText'),''),
       coalesce(json_extract(t.content,'$.Label'),'')||' '||coalesce(json_extract(t.content,'$.SourceText'),'')||' '||
       coalesce(json_extract(t.content,'$.Layout'),'')||' '||coalesce(json_extract(t.content,'$.ViewTitle'),'')||' '||
       coalesce(json_extract(t.content,'$.Floor'),'')||' '||coalesce(json_extract(t.content,'$.Room'),'')||' '||
       coalesce(json_extract(t.content,'$.Layer'),'')||' '||coalesce(json_extract(t.content,'$.Block'),'')||' '||
       coalesce(json_extract(t.content,'$.LegendLabel'),'')||' '||coalesce(json_extract(t.content,'$.Handle'),''),
       t.stable_key,1
FROM ac_tree_entry t JOIN drawings d ON d.i=json_extract(t.content,'$.DrawingId') AND d.s=json_extract(t.content,'$.DrawingSha')
'@
        $cad.Add($cadBody+$cadGate)
    }
    if($schema.ac_search_row){
        $extra=''
        if($schema.ac_tree_snapshot){$extra=" AND NOT EXISTS (SELECT 1 FROM ac_tree_snapshot x WHERE x.version=$([int]$script:ADTRev) AND instr('|'||x.drawings||'|','|'||d.i||'|')>0)"}
        $cad.Add("SELECT 'cad-file',d.i,d.s,d.n,'위치 미확인',0,'','','','',r.excerpt,r.excerpt||' '||r.handle,d.i||':legacy:'||r.id,4 FROM ac_search_row r JOIN drawings d ON d.i=r.source_id AND d.s=r.sha WHERE r.kind='drawing'$extra")
        $extra=''
        if($schema.ac_records){$extra=" AND NOT EXISTS (SELECT 1 FROM ac_records x WHERE x.key='cache/'||d.i||'.json' AND x.kind='source_cache' AND json_array_length(x.body)>0)"}
        $docBody.Add("SELECT 'pdf',d.i,d.s,d.n,r.location,r.page,'','','','',r.excerpt,r.excerpt,d.i||':legacy:'||r.id,4 FROM ac_search_row r JOIN docs d ON 'D'||d.i=r.source_id AND d.s=r.sha WHERE r.kind='document'$extra AND (r.page=0 OR d.e IN ('.pdf','@drawing'))"+(AUS-XlsxPreviewGate 'r.location' $cellNeedle))
    }
    $fields='kind,i,s,n,loc,pg,sheet,cell,origin,stable,body,searchable,tie,rank'
    if($docBody.Count){
        $doc.Add("SELECT v.* FROM doc_content v JOIN docs d ON d.i=v.i WHERE d.e<>'@drawing'")
        $cad.Add("SELECT v.* FROM doc_content v JOIN docs d ON d.i=v.i WHERE d.e='@drawing'")
    }
    $bodyCte=if($docBody.Count){"doc_content($fields) AS ($($docBody -join ' UNION ALL ')),"}else{''}
    # First UNION arm defines every column name, for branches that join back to the document catalog.
    # SQLite top-level input is always code-owned; user text is passed only as a hex-encoded literal.
    $needle=if($advanced){
        $prefix=if(!$advanced.HasText){'rank=0 AND '}else{''}
        $prefix+'('+(AUQ-Sql $advanced.Tree)+')'
    }else{@(foreach($token in $tokens){"instr(lower(searchable),lower($(AD-Literal $token)))>0"}) -join ' AND '}
    $exact=AD-Literal $normalized
    $size=if($ChatSources){16}else{60}
    $coverage=''
    $sides=''
    if($chatGroups.Count){
        $union=@($chatGroups|ForEach-Object {AUS-ChatEvidenceCheck 'searchable' $_})
        $any=$union -join ' OR '
        $terms=@($union|ForEach-Object {"CASE WHEN $_ THEN 1 ELSE 0 END"}) -join ' + '
        $direct=@($chatGroups|ForEach-Object {"CASE WHEN instr(lower(searchable),lower($(AD-Literal $_.Exact)))>0 THEN 1 ELSE 0 END"}) -join ' + '
        $phrase="(instr(lower(searchable),$exact)>0)"
        $sides=(AUS-ChatSide 'doc' 'doc' $size $DocOffset $any $phrase $terms $direct)+','+(AUS-ChatSide 'cad' 'cad' $size $CadOffset $any $phrase $terms $direct)
    }
    if($ChatSources -and !$DocOffset -and !$CadOffset){
        $hasPage=if($schema.ac_tree_pdf){' AND NOT EXISTS(SELECT 1 FROM ac_tree_pdf p WHERE p.doc_id=docs.i AND p.sha=docs.s)'}else{''}
        $reasons="SELECT 'coverage','pdf_without_page_index',i,s,n,'',0,'','','','',''"
        if($chatGroups.Count){$reasons+=',0,0,0'}
        $coverage=" UNION ALL SELECT * FROM ($reasons FROM docs WHERE e IN ('.pdf','@drawing')$hasPage ORDER BY n,i LIMIT 13)"
    }
    if(!$sides){$sides=@"
doc_hits AS (SELECT 'doc' AS side,kind,i,s,n,loc,pg,sheet,cell,origin,stable,substr(body,1,500) AS excerpt FROM docs_raw WHERE $needle ORDER BY rank,(instr(lower(searchable),$exact)>0) DESC,n COLLATE NOCASE,tie LIMIT $($size+1) OFFSET $DocOffset),
cad_hits AS (SELECT 'cad' AS side,kind,i,s,n,loc,pg,sheet,cell,origin,stable,substr(body,1,500) AS excerpt FROM cad_raw WHERE $needle ORDER BY rank,(instr(lower(searchable),$exact)>0) DESC,n COLLATE NOCASE,tie LIMIT $($size+1) OFFSET $CadOffset)
"@}
    $q=@"
WITH docs(i,s,n,e,r) AS (SELECT json_extract(value,'$.i'),json_extract(value,'$.s'),json_extract(value,'$.n'),json_extract(value,'$.e'),json_extract(value,'$.r') FROM json_each($($src.Documents))),
drawings(i,s,n,r) AS (SELECT json_extract(value,'$.i'),json_extract(value,'$.s'),json_extract(value,'$.n'),json_extract(value,'$.r') FROM json_each($($src.Drawings))),
$bodyCte
docs_raw($fields) AS ($($doc -join ' UNION ALL ')),
cad_raw($fields) AS ($($cad -join ' UNION ALL ')),
$sides
SELECT * FROM doc_hits UNION ALL SELECT * FROM cad_hits$coverage;
"@
    $rows=@(AD-Query $db $q -ReadOnly)
    $d=@($rows|Where-Object side -CEQ 'doc');$c=@($rows|Where-Object side -CEQ 'cad')
    $unindexed=@($rows|Where-Object side -CEQ 'coverage')
    [pscustomobject]@{Docs=@($d|Select-Object -First $size);Cad=@($c|Select-Object -First $size);DocMore=$d.Count -gt $size;CadMore=$c.Count -gt $size;UnindexedPdf=@($unindexed|Select-Object -First 12);MoreUnindexedPdf=$unindexed.Count -gt 12;Size=$size;NoIndex=(!$schema.ac_tree_entry -and !$schema.ac_tree_pdf -and !$schema.ac_records -and !$schema.ac_search_row -and !$schema.ac_xlsx_cell -and !$schema.ac_pdf_visual_candidate)}
}

# Public search keeps its keyword ranking and pagination. Local vector matches are distinct candidates.
function AUS-BrowserSemanticTerm([string]$Question){
    if(AUQ-Advanced $Question){return ''}
    $term=SE-QueryTerm $Question
    if($term -and $term.Length -le 120){$term}
}
function AUS-BrowserSemanticRows($CatalogRows,$Scope,$Hits,$Lexical,[switch]$Docs,[switch]$Drawings){
    $current=@{}
    foreach($entry in @($Scope)){$current[[string]$entry.i]=[string]$entry.s}
    $sources=@{}
    foreach($entry in @($CatalogRows.Docs)+@($CatalogRows.Cad)){
        if($entry -and $current[[string]$entry.i] -ceq [string]$entry.s){$sources[[string]$entry.i]=$entry}
    }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($row in @($Lexical.Docs)+@($Lexical.Cad)){
        if($row.stable){[void]$seen.Add('C|'+$row.i+'|'+$row.stable)}
        elseif($row.pg -gt 0){[void]$seen.Add('P|'+$row.i+'|'+$row.pg)}
    }
    foreach($hit in @($Hits)){
        $id=[string]$hit.i;$sha=[string]$hit.s;$source=$sources[$id]
        if(!$id -or !$source -or $source.s -cne $sha -or $sha -cnotmatch '^[a-f0-9]{64}$'){continue}
        $row=@{i=$id;s=$sha;n=$source.n;loc='';pg=0;sheet='';cell='';origin='';stable='';semantic=$true
            excerpt=(ConvertTo-QfSafeLabel ([string]$hit.excerpt) 180)}
        if($hit.kind -ceq 'pdf' -and $id -cmatch '^[a-f0-9]{24}$' -and $source.e -cin '.pdf','@drawing' -and [string]$hit.physical_page -cmatch '^[1-9][0-9]{0,4}$'){
            $page=[int]$hit.physical_page
            $row.side=if($source.e -ceq '@drawing'){'cad'}else{'doc'}
            if(($row.side -ceq 'doc' -and !$Docs) -or ($row.side -ceq 'cad' -and !$Drawings) -or !$seen.Add('P|'+$id+'|'+$page)){continue}
            $row.kind=if($row.side -ceq 'cad'){'drawing-pdf-page'}else{'pdf'}
            $row.pg=$page;$row.loc='PDF '+$page+'쪽'
        }elseif($Drawings -and $hit.kind -ceq 'cad' -and $id -cmatch '^G[a-f0-9]{32}$' -and $hit.stable -cmatch '^AT[a-f0-9]{64}$' -and $seen.Add('C|'+$id+'|'+$hit.stable)){
            $row.side='cad';$row.kind='cad';$row.stable=[string]$hit.stable;$row.loc=ConvertTo-QfSafeLabel ([string]$hit.location) 110
        }else{continue}
        [pscustomobject]$row
    }
}
function AUS-BrowserSemanticQuery($Project,$Pack,[string]$Term,$Scope){
    $proc=$null
    try{
        $packet=ConvertTo-Json -InputObject @{scope=@($Scope);term=$Term} -Depth 5 -Compress
        if($packet.Length -gt 499999){throw 'SEMANTIC_SCOPE_TOO_LARGE'}
        $proc=SE-StartProcess $Project $Pack 'query' (SE-Threads $false)
        $p=$proc.Process
        $bytes=[Text.Encoding]::UTF8.GetBytes($packet+[Environment]::NewLine)
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $write=$p.StandardInput.BaseStream.WriteAsync($bytes,0,$bytes.Length)
        if(!$write.Wait(12000)){throw 'SEMANTIC_LOCAL_TIMEOUT'}
        $flush=$p.StandardInput.BaseStream.FlushAsync()
        if(!$flush.Wait([Math]::Max(0,(12000-[int]$clock.ElapsedMilliseconds)))){throw 'SEMANTIC_LOCAL_TIMEOUT'}
        $pending=$p.StandardOutput.ReadLineAsync()
        if(!$pending.Wait([Math]::Max(0,(12000-[int]$clock.ElapsedMilliseconds))) -or !$pending.Result -or $pending.Result.Length -gt 64000){throw 'SEMANTIC_LOCAL_TIMEOUT'}
        $reply=ConvertFrom-Json -InputObject $pending.Result -ErrorAction Stop
        if($reply.status -cne 'ok'){throw 'SEMANTIC_LOCAL_UNAVAILABLE'}
        @($reply.hits|Select-Object -First 8)
    }finally{SE-Stop $proc}
}
function AUS-SearchBrowser($Project,$Catalog,[string]$Question,[int]$DocOffset,[int]$CadOffset,[string]$SemanticMode='off',$Progress=$null){
    $base=AUS-Search $Project $Catalog $Question $DocOffset $CadOffset
    $result=[pscustomobject]@{Docs=$base.Docs;Cad=$base.Cad;DocMore=$base.DocMore;CadMore=$base.CadMore;NoIndex=$base.NoIndex
        SemanticStatus='off';SemanticDocs=@();SemanticCad=@()}
    if($SemanticMode -cnotin 'on','busy'){return $result}
    $term=AUS-BrowserSemanticTerm $Question
    if(!$term){$result.SemanticStatus='exact';return $result}
    if($DocOffset -gt 0 -and $CadOffset -gt 0){return $result}
    if($SemanticMode -ceq 'busy'){$result.SemanticStatus='busy';return $result}
    try{
        $pack=SE-Pack
        $side=Join-Path $Project.Path 'artcraft-semantic-1.1.sqlite3'
        if(!$pack -or ![IO.File]::Exists($side)){$result.SemanticStatus='missing';return $result}
        AP-AssertPlain $side
        $scope=@(SE-Scope $Project)
        $result.SemanticStatus='ready'
        if(!$scope.Count){return $result}
        if($Progress){$Progress.Baseline=$base}
        $hits=@(AUS-BrowserSemanticQuery $Project $pack $term $scope)
        if(!$hits.Count){return $result}
        # Recheck the project's registrations and protected material after the worker returns.
        $rows=@(AUS-BrowserSemanticRows (AUS-SourceRows $Project $Catalog) @(SE-Scope $Project) $hits $base -Docs:($DocOffset -eq 0) -Drawings:($CadOffset -eq 0))
        $result.SemanticDocs=@($rows|Where-Object side -CEQ 'doc')
        $result.SemanticCad=@($rows|Where-Object side -CEQ 'cad')
    }catch{$result.SemanticStatus='unavailable'}
    $result
}
