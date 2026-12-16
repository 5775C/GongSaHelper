#Requires -Version 5.1
# AI labels classification templates; SQLite maps labels to unchanged original drawing records.
function AICAD-Schema([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_ai_cad_class(
 stable_key TEXT PRIMARY KEY, drawing_id TEXT NOT NULL, source_sha TEXT NOT NULL,
 major TEXT NOT NULL, middle TEXT NOT NULL, minor TEXT NOT NULL,
 model TEXT NOT NULL, updated_utc TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ac_ai_cad_class_rev ON ac_ai_cad_class(drawing_id, source_sha);
'@
}
function AICAD-NewSignal {
    [hashtable]::Synchronized(@{State='pending'})
}
function AICAD-IndexState($Run,[string]$State){
    if($Run -and $Run.PSObject.Properties['CadAiIndex'] -and $Run.CadAiIndex){$Run.CadAiIndex.State=$State}
}
function AICAD-Revisions($Project){
    foreach($item in @(Get-ArtCraftDrawingRegistry $Project)){
        if($item.Id -cmatch '^G[a-f0-9]{32}$' -and $item.Sha -cmatch '^[a-f0-9]{64}$'){
            [pscustomobject]@{Id=$item.Id;Sha=$item.Sha;Name=$item.Name}
        }
    }
}
function AICAD-RegistryCte($Reg){
    if(!$Reg.Count){return}
    $values=@(foreach($v in $Reg){'('+(AD-Literal $v.Id)+','+(AD-Literal $v.Sha)+')'})
    'rv(drawing_id,source_sha) AS (VALUES '+($values -join ',')+'),'
}
function AICAD-EntriesSql {
@'
entry AS (
 SELECT t.stable_key AS stable_key,t.ordinal AS ordinal,r.drawing_id,r.source_sha,
 json_extract(t.content,'$.Layout') AS layout,
 coalesce(json_extract(t.content,'$.Kind'),'') AS kind,
 coalesce(json_extract(t.content,'$.Layer'),'') AS layer,
 coalesce(json_extract(t.content,'$.Tag'),'') AS tag,
 coalesce(json_extract(t.content,'$.Block'),'') AS blockname,
 trim(coalesce(json_extract(t.content,'$.SourceText'),'')) AS source_text,
 coalesce(json_extract(t.content,'$.Code'),'') AS code,
 coalesce(json_extract(t.content,'$.LegendKey'),'') AS legend_key,
 coalesce(json_extract(t.content,'$.LegendLabel'),'') AS legend_label,
 coalesce(json_extract(t.content,'$.ViewTitle'),'') AS view_title,
 coalesce(json_extract(t.content,'$.IsLegendHeading'),0) AS legend_heading,
 coalesce(json_extract(t.content,'$.IsLegend'),0) AS is_legend,
 coalesce(json_extract(t.content,'$.CanFocus'),0) AS can_focus,
 json_extract(t.content,'$.X') AS x,json_extract(t.content,'$.Y') AS y
 FROM ac_tree_entry t JOIN rv r
  ON r.drawing_id=json_extract(t.content,'$.DrawingId') AND r.source_sha=json_extract(t.content,'$.DrawingSha')
),
cleaned AS (
 SELECT *,upper(trim(replace(replace(source_text,'%%u',''),'%%U',''))) AS clean,
 upper(trim(replace(replace(ltrim(source_text),'%%u',''),'%%U',''))) AS front
 FROM entry
 WHERE legend_heading=0 AND is_legend=0 AND kind IN ('Block','Attribute','Text') AND can_focus=1
  AND length(source_text) BETWEEN 2 AND 90
), heads AS (
 SELECT *, replace(replace(replace(front,'-',' '),'_',' '),'/',' ') AS tokens
 FROM cleaned
), seeds AS (
 SELECT *, substr(tokens,1,instr(tokens||' ',' ')-1) AS head
 FROM heads
), eligible AS (
 SELECT *,
 CASE
  WHEN kind<>'Block' AND length(clean)<=54 AND head IN ('IDF','FDF','MDF','CCTV','RACK','UPS','AHU','FCU','VAV','MCC','PANEL','VALVE','PUMP','FIRE','SMOKE','SPEAKER','WAP','PBX','NVR','SPRINKLER') THEN head
  ELSE '' END AS family,
 CASE
  WHEN kind='Block' AND length(trim(blockname)) BETWEEN 2 AND 90 AND substr(blockname,1,1)<>'*'
    AND blockname GLOB '*[^0-9._ -]*' AND blockname NOT LIKE '%주심도%' AND blockname NOT LIKE '%표제란%' THEN 1 ELSE 0 END AS named_block,
 CASE WHEN kind='Attribute' AND upper(trim(tag)) IN ('DEVICE','EQUIP','EQUIPMENT','EQUIPMENT_ID','PART','TYPE','MODEL','TAG','SYSTEM','기기','장비','기기명','장비명','형식','설비','설비명','기기번호') THEN 1 ELSE 0 END AS typed_attribute
 FROM seeds
 WHERE (kind='Block' OR (
      clean NOT LIKE '%도면목록%' AND clean NOT LIKE '%도면 목록%' AND clean NOT LIKE '%도면 번호%'
  AND clean NOT LIKE '%평면도%' AND clean NOT LIKE '%계통도%' AND clean NOT LIKE '%상세도%'
  AND clean NOT LIKE '%설치한다%' AND clean NOT LIKE '%시공한다%' AND clean NOT LIKE '%하여야%' AND clean NOT LIKE '%해야%' AND clean NOT LIKE '%할 것%'
  AND clean NOT GLOB '[0-9]*. *'
  AND clean NOT LIKE '%시방서%' AND clean NOT LIKE '%주기사항%' AND clean NOT LIKE '%일반사항%'
  AND clean NOT LIKE 'TO:%' AND clean NOT LIKE 'FROM:%' AND clean NOT LIKE 'TO %' AND clean NOT LIKE 'FROM %'
  AND clean NOT LIKE 'SCALE%' AND clean NOT LIKE 'DRAWING %' AND clean NOT LIKE 'SECTION %'
  AND clean NOT GLOB '[0-9]*[0-9].[0-9]*'
  AND clean NOT GLOB 'ET-[0-9]*'))
), objects AS (
 SELECT * ,
   CASE WHEN family<>'' THEN 'family:'||family
        WHEN named_block=1 THEN 'block:'||lower(trim(blockname))
        WHEN legend_key<>'' AND length(legend_key)<=48 AND legend_label<>'' THEN 'legend:'||lower(trim(legend_key))
        ELSE 'label:'||lower(clean) END AS object_key,
   CASE WHEN family<>'' THEN 7
        WHEN legend_key<>'' AND legend_label<>'' THEN 6
        WHEN named_block=1 THEN 5
        WHEN typed_attribute=1 THEN 4
        ELSE 1 END AS priority,
   CASE WHEN (family<>'' OR named_block=1) AND length(layer)>=3 AND upper(layer) NOT IN ('0','TEXT','DIM','DEFPOINTS','STANDARD','기본') THEN ''
        ELSE drawing_id END AS profile_scope
 FROM eligible
 WHERE family<>'' OR named_block=1 OR typed_attribute=1 OR (legend_key<>'' AND length(legend_key)<=48 AND legend_label<>'')
   OR (kind='Text' AND length(clean) BETWEEN 3 AND 42
      AND (clean LIKE '%배선반%' OR clean LIKE '%분전반%' OR clean LIKE '%단자함%' OR clean LIKE '%수신기%' OR clean LIKE '%감지기%'
           OR clean LIKE '%스피커%' OR clean LIKE '%카메라%' OR clean LIKE '%모듈러%잭%' OR clean LIKE '%콘센트%' OR clean LIKE '%통신수구%' OR clean LIKE '%광수구%' OR clean LIKE '%환기팬%' OR clean LIKE '%급기팬%' OR clean LIKE '%배기팬%'
           OR clean LIKE '%댐퍼%' OR clean LIKE '%펌프%' OR clean LIKE '%밸브%' OR clean LIKE '%세면기%' OR clean LIKE '%소화전%'
           OR clean LIKE '%스프링클러%' OR clean LIKE '%점검구%' OR clean LIKE '%전등%'))
)

'@
}
function AICAD-Display([string]$Value,[int]$Limit=70){
    $s=($Value -replace '[\p{Cc}\p{Cf}\[\]<>|]',' ').Trim()
    if($s.Length -gt $Limit){return $s.Substring(0,$Limit-1)+'…'}
    $s
}
function AICAD-Prepare($State,$Progress){
    if(!$State.InitialReview -or !$State.CadAiProject -or !$State.CadReviewIndex){return}
    if($State.CadReviewIndex.State -ceq 'pending'){
        APG-Update $Progress '도면 목록 갱신을 기다리는 중' -Stage prepare_cad_index
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while($State.CadReviewIndex.State -ceq 'pending' -and $clock.Elapsed.TotalSeconds -lt 120){Start-Sleep -Milliseconds 150}
    }
    if($State.CadReviewIndex.State -cne 'ready'){return}
    $Project=$State.CadAiProject
    $reg=@(AICAD-Revisions $Project)
    if(!$reg.Count){return}
    APG-Update $Progress 'AI에 보낼 도면 분류 후보를 정리하는 중' -Stage prepare_cad_candidates
    $db=AD-ProjectDb $Project
    AICAD-Schema $db
    $base='WITH '+(AICAD-RegistryCte $reg)+(AICAD-EntriesSql)
    $sql=$base+@'
, profiles AS (
 SELECT profile_scope,kind,layer,tag,object_key,
        min(stable_key) AS example_key,min(source_text) AS label,max(source_text) AS variant,
        min(view_title) AS sheet_context,min(drawing_id) AS sample_drawing,
        max(legend_label) AS legend_context,max(priority) AS priority,count(*) AS objects,count(DISTINCT drawing_id) AS drawing_count
 FROM objects a WHERE object_key <> ''
 GROUP BY profile_scope,kind,layer,tag,object_key
 HAVING sum(CASE WHEN NOT EXISTS (
   SELECT 1 FROM ac_ai_cad_class c WHERE c.stable_key=a.stable_key AND c.drawing_id=a.drawing_id AND c.source_sha=a.source_sha
 ) THEN 1 ELSE 0 END)>0
), ranked AS (
 SELECT *,row_number() OVER(PARTITION BY sample_drawing ORDER BY priority DESC,objects DESC,example_key) AS slot
 FROM profiles
)
SELECT profile_scope,kind,layer,tag,object_key,example_key,label,variant,sheet_context,legend_context,
 sample_drawing,priority,objects,drawing_count
FROM ranked ORDER BY (CASE WHEN priority>=4 THEN 0 ELSE 1 END),slot,priority DESC,sample_drawing LIMIT 52;

'@
    $items=@(AD-Query $db $sql -ReadOnly)
    $data=[ordered]@{groups=@()}
    $lookup=@{};foreach($r in $reg){$lookup[$r.Id]=$r}
    $g=[ordered]@{}
    foreach($row in $items){
        if($row.example_key -cnotmatch '^AT[a-f0-9]{64}$' -or !$lookup[$row.sample_drawing]){continue}
        $id='C'+($g.Count+1)
        $g[$id]=$row
        $data.groups+=@([ordered]@{id=$id;drawing=(AICAD-Display $lookup[$row.sample_drawing].Name 52);sheet=(AICAD-Display $row.sheet_context 32);
            example=(AICAD-Display $row.label 60);variant=$(if($row.variant -cne $row.label){AICAD-Display $row.variant 46}else{''});
            symbol=(AICAD-Display $row.legend_context 46);entity=$row.kind;layer=(AICAD-Display $row.layer 28);tag=(AICAD-Display $row.tag 22);
            same_type_count=[int]$row.objects;drawing_count=[int]$row.drawing_count})
    }
    if(!$g.Count){return}
    [pscustomobject]@{Groups=$g;Revisions=$reg;Json=(ConvertTo-Json -InputObject $data -Depth 5 -Compress)}
}
function AICAD-Parse([string]$Body,$Packet){
    $rows=[Collections.Generic.List[string]]::new()
    $classes=@{};$duplicates=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($s in ($Body -split '\r?\n')){
        $line=$s.Trim()
        if($line -match '^\[\[CADCLASS:(C[1-9][0-9]?)\|([^|\]]{1,38})\|([^|\]]{1,38})\|([^|\]]{1,38})\]\]$'){
            $id=$Matches[1]
            if($Packet -and $Packet.Groups.Contains($id) -and !$duplicates.Contains($id)){
                if($classes.ContainsKey($id)){$classes.Remove($id);[void]$duplicates.Add($id);continue}
                $labels=@($Matches[2].Trim(),$Matches[3].Trim(),$Matches[4].Trim())
                if(!@($labels|Where-Object {!$_ -or $_ -match '[\p{Cc}\p{Cf}<>\[\]|/\\:#=]' -or $_ -match '^(?:미분류|기타|알 수 없음)$'}).Count){
                    $classes[$id]=$labels
                }
            }
            continue
        }
        # Hide any obsolete panel control lines emitted by an old model preset without acting on them.
        if($line -match '^\[\[CAD(?:CLASS|PANEL):'){continue}
        $rows.Add($s)
    }
    [pscustomobject]@{Text=($rows.ToArray() -join [Environment]::NewLine);Classes=$classes}
}
function AICAD-Save($Project,$Packet,$Parsed,[string]$Model){
    if(!$Project -or !$Packet){return}
    $reg=@(AICAD-Revisions $Project);if(!$reg.Count){return}
    $latest=@{};foreach($r in $reg){$latest[$r.Id]=$r.Sha}
    $db=AD-ProjectDb $Project
    AICAD-Schema $db
    $stamp=[DateTime]::UtcNow.ToString('o')
    $built=[Collections.Generic.List[string]]::new();$built.Add('BEGIN IMMEDIATE;')
    $allowed=@($Packet.Revisions|Where-Object {$latest[$_.Id] -ceq $_.Sha})
    if(!$allowed.Count){return [pscustomobject]@{Groups=0;OfferedGroups=$Packet.Groups.Count;Objects=0}}
    $base='WITH '+(AICAD-RegistryCte $allowed)+(AICAD-EntriesSql)
    $countG=0
    foreach($i in $Parsed.Classes.Keys){
        $r=$Packet.Groups[$i]
        if(!$r -or !$latest[$r.sample_drawing]){continue}
        $sample=@($allowed|Where-Object Id -CEQ $r.sample_drawing)
        if(!$sample.Count){continue}
        $label=$Parsed.Classes[$i]
        $where=@(foreach($key in 'profile_scope','kind','layer','tag','object_key'){$key+'='+(AD-Literal ([string]$r.$key))}) -join ' AND '
        $values=(@($label[0],$label[1],$label[2],(AICAD-Display $Model 90),$stamp)|ForEach-Object {AD-Literal $_}) -join ','
        $built.Add($base+' INSERT OR REPLACE INTO ac_ai_cad_class(stable_key,drawing_id,source_sha,major,middle,minor,model,updated_utc) SELECT stable_key,drawing_id,source_sha,'+$values+' FROM objects WHERE '+$where+';')
        $countG++
    }
    $built.Add('COMMIT;')
    if($countG){AD-Exec $db ($built.ToArray() -join [Environment]::NewLine)}
    $lit=AD-Literal $stamp
    $summary=@(AD-Query $db ('SELECT COUNT(*) AS objects FROM ac_ai_cad_class WHERE updated_utc='+$lit+';') -ReadOnly)[0]
    [pscustomobject]@{Groups=$countG;OfferedGroups=$Packet.Groups.Count;Objects=[int]$summary.objects}
}
# Compatibility reader only; old candidate records remain untouched.

function AICAD-ReadPanels($Project){
    if(!$Project){return}
    try{
        $db=AD-ProjectDb $Project
        if(!(Test-Path -LiteralPath $db -PathType Leaf)){return}
        if(!@(AD-Query $db "SELECT 1 AS ready FROM sqlite_schema WHERE type='table' AND name='ac_ai_cad_panel';" -ReadOnly).Count){return}
        $reg=@(AICAD-Revisions $Project)
        if(!$reg.Count){return}
        $base=(AICAD-RegistryCte $reg).TrimEnd(',')
        AD-Query $db ('WITH '+$base+' SELECT a.stable_key,a.drawing_id,a.source_sha,a.kind FROM ac_ai_cad_panel a JOIN rv b ON a.drawing_id=b.drawing_id AND a.source_sha=b.source_sha ORDER BY a.updated_utc DESC,a.stable_key LIMIT 300;') -ReadOnly
    }catch{}
}
