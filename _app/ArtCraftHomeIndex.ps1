#Requires -Version 5.1
# Home opens only the global index on normal list/search. Project membership is
# rebuilt from portable manifests on demand; no extraction records live here.
$script:ADHReady=@{}
function ADH-Namespace([string]$DataRoot){AP-Fingerprint ((AP-Canonical $DataRoot).ToUpperInvariant())}
function ADH-Text([string]$Value){$Value.Normalize([Text.NormalizationForm]::FormC).ToUpperInvariant()}
function ADH-Ensure {
    $db=AD-GlobalDb
    if(!$script:ADHReady.ContainsKey($db) -or ![IO.File]::Exists($db)){
        AD-Exec $db @'
CREATE TABLE IF NOT EXISTS ac_home_state(root_key TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS ac_home_project(
  root_key TEXT NOT NULL, path TEXT NOT NULL COLLATE NOCASE,
  project_id TEXT NOT NULL, display_name TEXT NOT NULL,
  folder_name TEXT NOT NULL, case_name TEXT NOT NULL, search_text TEXT NOT NULL,
  PRIMARY KEY(root_key,path)
);
CREATE INDEX IF NOT EXISTS ac_home_project_by_name ON ac_home_project(root_key,display_name);
CREATE TABLE IF NOT EXISTS ac_home_project_dates(
 path TEXT NOT NULL COLLATE NOCASE, project_id TEXT NOT NULL,
 created_utc TEXT NOT NULL, modified_utc TEXT NOT NULL, PRIMARY KEY(path,project_id)
);
CREATE TABLE IF NOT EXISTS ac_home_project_stage(
 path TEXT NOT NULL COLLATE NOCASE, project_id TEXT NOT NULL,
 stage TEXT NOT NULL, updated_utc TEXT NOT NULL, PRIMARY KEY(path,project_id)
);
CREATE TABLE IF NOT EXISTS ac_home_schema(name TEXT PRIMARY KEY);
BEGIN IMMEDIATE;
DELETE FROM ac_home_state WHERE NOT EXISTS (SELECT 1 FROM ac_home_schema WHERE name='project_dates_v1');
INSERT INTO ac_home_schema(name) VALUES('project_dates_v1') ON CONFLICT DO NOTHING;
COMMIT;
'@
        $script:ADHReady[$db]=$true
    }
    $db
}
function ADH-ProjectIso([string]$Value){
    if($Value -notmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,7})?Z$'){return ''}
    $dt=[DateTime]::MinValue
    if(![DateTime]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$dt)){return ''}
    $dt.ToUniversalTime().ToString('o')
}
function ADH-ProjectDates($Project,$Info=$null,[string]$ExistingDb=''){
    $created='';$modified=''
    try{
        if(!$Info){$Info=AP-Read (Join-Path $Project.Path '프로젝트.json')}
        if(!$Info -or $Info.Id -cne $Project.Id){return [pscustomobject]@{CreatedUtc='';ModifiedUtc=''}}
        $created=ADH-ProjectIso ([string]$Info.CreatedUtc)
        $modified=ADH-ProjectIso ([string]$Info.ModifiedUtc)
        if(!$ExistingDb){$ExistingDb=AD-ProjectDb $Project}
        if([IO.File]::Exists($ExistingDb)){
            # Exclude opens/current-pointer, runtime caches, diagnostics, and usage bookkeeping.
            $dbInfo=@(AD-Query $ExistingDb "SELECT changed_utc FROM ac_records WHERE kind IN ('documents','drawings','tags','checklist','chat_turn') AND EXISTS(SELECT 1 FROM ac_state WHERE name='project_id' AND value=$(AD-Literal $Project.Id)) ORDER BY changed_utc DESC LIMIT 8;" -ReadOnly)
            foreach($r in $dbInfo){
                $at=ADH-ProjectIso ([string]$r.changed_utc)
                if($at -cgt $modified){$modified=$at}
            }
        }
    }catch{}
    if($created -cgt $modified){$modified=$created}
    [pscustomobject]@{CreatedUtc=$created;ModifiedUtc=$modified}
}
function ADH-ProjectDateInsert($Project,$Dates){
    $values=@($Project.Path,$Project.Id,$Dates.CreatedUtc,$Dates.ModifiedUtc)|ForEach-Object {AD-Literal ([string]$_)}
    "INSERT INTO ac_home_project_dates(path,project_id,created_utc,modified_utc) VALUES ("+($values -join ',')+") ON CONFLICT(path,project_id) DO UPDATE SET created_utc=excluded.created_utc,modified_utc=max(ac_home_project_dates.modified_utc,excluded.modified_utc);"
}
function ADH-MarkProjectDate([string]$Path,[string]$Id,[string]$At){
    $db=ADH-Ensure
    AD-Exec $db ("UPDATE ac_home_project_dates SET modified_utc=max(modified_utc,$(AD-Literal $At)) WHERE path=$(AD-Literal $Path) AND project_id=$(AD-Literal $Id);")
}
function ADH-StageName([string]$Stage){
    if($Stage -cin '공사 전','공사 중','공사 후'){$Stage}
}
function ADH-StageTime($Value){
    # Newer PowerShell versions deserialize ISO dates in JSON into DateTime.
    if($Value -is [DateTime]){return $Value.ToUniversalTime().ToString('o')}
    if($Value -is [DateTimeOffset]){return $Value.UtcDateTime.ToString('o')}
    ADH-ProjectIso ([string]$Value)
}
function ADH-ProjectStageRecord($Project,[string]$Db){
    if(![IO.File]::Exists($Db)){return}
    $id=AD-Literal $Project.Id
    $rec=@(AD-Query $Db "SELECT s.value AS project_id,p.value AS phase_json,EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_material_review_state') AS legacy FROM ac_state s LEFT JOIN ac_state p ON p.name='material_review_stage_v1' WHERE s.name='project_id' AND s.value=$id;" -ReadOnly)
    if($rec.Count -ne 1){return}
    if($rec[0].phase_json){
        $phase=ConvertFrom-Json -InputObject ([string]$rec[0].phase_json) -ErrorAction Stop
        $stage=ADH-StageName $phase.stage;$at=ADH-StageTime $phase.updated_utc
        if($stage -and $at){[pscustomobject]@{Stage=$stage;UpdatedUtc=$at}}
    }elseif([int]$rec[0].legacy){
        # Recover a prior verified run on first explicit open or full refresh.
        $valid=@('공사 전','공사 중','공사 후'|ForEach-Object {AD-Literal $_}) -join ','
        $legacy=@(AD-Query $Db "SELECT stage,started_utc FROM ac_material_review_state WHERE stage IN ($valid) AND local_state IN ('complete','partial') AND EXISTS (SELECT 1 FROM ac_state WHERE name='project_id' AND value=$id) ORDER BY seq DESC LIMIT 1;" -ReadOnly)
        if($legacy.Count -eq 1){
            $stage=ADH-StageName $legacy[0].stage;$at=ADH-StageTime $legacy[0].started_utc
            if($stage -and $at){[pscustomobject]@{Stage=$stage;UpdatedUtc=$at}}
        }
    }
}
function ADH-ProjectStageInsert($Project,[string]$Stage,[string]$At){
    $phase=ADH-StageName $Stage;$time=ADH-ProjectIso $At
    if(!$phase -or !$time -or $Project.Id -cnotmatch '^[a-f0-9]{32}$' -or !$Project.Path){return}
    $v=@($Project.Path,$Project.Id,$phase,$time)|ForEach-Object {AD-Literal ([string]$_)}
    "INSERT INTO ac_home_project_stage(path,project_id,stage,updated_utc) VALUES ("+($v -join ',')+") ON CONFLICT(path,project_id) DO UPDATE SET stage=excluded.stage,updated_utc=excluded.updated_utc WHERE excluded.updated_utc>=ac_home_project_stage.updated_utc;"
}
function ADH-MarkProjectStage($Project,[string]$Stage,[string]$At){
    $stmt=ADH-ProjectStageInsert $Project $Stage $At
    if($stmt){AD-Exec (ADH-Ensure) $stmt}
}
function ADH-ReadProjectStageInsert($Project,[string]$Db){
    try{
        $r=ADH-ProjectStageRecord $Project $Db
        if($r){ADH-ProjectStageInsert $Project $r.Stage $r.UpdatedUtc}
    }catch{} # Cached list and other metadata stay available if phase lookup fails.
}
function ADH-ProjectInsert([string]$RootKey,$Project){
    if(!$Project -or $Project.Id -cnotmatch '^[a-f0-9]{32}$' -or !$Project.Path){return}
    $ordered=@($RootKey,$Project.Path,$Project.Id,$Project.Name,$Project.FolderName,$Project.Case,
        (ADH-Text ($Project.Name+' '+$Project.FolderName+' '+$Project.Case)))|ForEach-Object {AD-Literal ([string]$_)}
    "INSERT INTO ac_home_project(root_key,path,project_id,display_name,folder_name,case_name,search_text) VALUES ("+($ordered -join ',')+") ON CONFLICT(root_key,path) DO UPDATE SET project_id=excluded.project_id,display_name=excluded.display_name,folder_name=excluded.folder_name,case_name=excluded.case_name,search_text=excluded.search_text;"
}
function ADH-Register([string]$DataRoot,$Project){
    if(!$Project){return}
    $db=ADH-Ensure
    $stmt=ADH-ProjectInsert (ADH-Namespace $DataRoot) $Project
    if($stmt){
        $dates=ADH-ProjectDateInsert $Project (ADH-ProjectDates $Project)
        $phase=ADH-ReadProjectStageInsert $Project (AD-ProjectDb $Project)
        AD-Exec $db (@($stmt,$dates,$phase) -join [Environment]::NewLine)
    }
}
function ADH-Refresh([string]$DataRoot,$Progress=$null,[switch]$Receipt){
    $db=ADH-Ensure
    $key=ADH-Namespace $DataRoot
    $sqlKey=AD-Literal $key
    $recent=AP-ReadIndex $DataRoot
    $projectHome=AP-Home $DataRoot
    $paths=@($recent.Path)+@($recent.Recent)
    if([IO.Directory]::Exists($projectHome)){
        AP-AssertPlain $projectHome
        $paths+=@(Get-ChildItem -LiteralPath $projectHome -Directory | Sort-Object Name | ForEach-Object FullName)
    }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $sql=[Collections.Generic.List[string]]::new()
    $sql.Add('BEGIN IMMEDIATE;')
    $sql.Add('DELETE FROM ac_home_project WHERE root_key='+$sqlKey+';')
    $verified=0;$legacy=0;$skipped=0;$at=0
    foreach($p in $paths){
        if(!$p -or !$seen.Add([string]$p)){continue}
        $at++
        if($Progress){$Progress.Label=('공사 DB 확인 중 · {0}/{1}' -f $at,$paths.Count)}
        try{
            $full=AP-Canonical ([string]$p)
            AP-AssertPlain $full
            $folder=[IO.Path]::GetFileName($full)
            $dbFile=Join-Path $full '프로젝트.sqlite3'
            $portable=AD-ReadLegacy (Join-Path $full '프로젝트.json') 262144|ConvertFrom-Json
            if(!$portable -or $portable.Schema -cne 'artcraft-project-1' -or $portable.Id -cnotmatch '^[a-f0-9]{32}$'){throw 'PROJECT_MANIFEST_REQUIRED'}
            if([IO.File]::Exists($dbFile)){
                $found=AD-ProjectDb ([pscustomobject]@{Id=$portable.Id;Path=$full})
                $sqlInfo="SELECT a.value AS version,r.body,(SELECT value FROM ac_state WHERE name='project_id') AS db_id FROM ac_state a CROSS JOIN ac_records r WHERE a.name='store_schema' AND r.kind='project' AND r.key="+(AD-Literal '프로젝트.json')+" AND (SELECT count(*) FROM sqlite_schema WHERE type='table' AND name IN ('ac_state','ac_records'))=2;"
                $records=@(AD-Query $found $sqlInfo -ReadOnly)
                if($records.Count -ne 1 -or $records[0].version -cne '1' -or $records[0].db_id -cne $portable.Id){throw 'PROJECT_SQLITE_SCHEMA_OR_INFO_MISMATCH'}
                $info=ConvertFrom-Json -InputObject ([string]$records[0].body) -ErrorAction Stop
                if($info.Schema -cne 'artcraft-project-1' -or $info.Id -cne $portable.Id -or (AP-Name ([string]$info.Case)) -cne $info.Case){throw 'PROJECT_SQLITE_INFO_MISMATCH'}
                $verified++
            }else{
                # Legacy JSON compatibility: do not create/migrate a project DB merely by listing.
                $info=$portable
                if((AP-Name ([string]$info.Case)) -cne $info.Case){throw 'LEGACY_PROJECT_MISMATCH'}
                $legacy++
            }
            $project=[pscustomobject]@{Id=$info.Id;Name=(AP-ProjectDisplay $info $folder);Path=$full;FolderName=$folder;Case=$info.Case}
            $stmt=ADH-ProjectInsert $key $project
            if($stmt){
                $sql.Add($stmt)
                $sql.Add((ADH-ProjectDateInsert $project (ADH-ProjectDates $project $info $dbFile)))
                $phase=ADH-ReadProjectStageInsert $project $dbFile
                if($phase){$sql.Add($phase)}
            }
        }catch{$skipped++}
    }
    $sql.Add('INSERT INTO ac_home_state(root_key) VALUES ('+$sqlKey+') ON CONFLICT DO NOTHING;')
    $sql.Add('COMMIT;')
    AD-Exec $db ($sql -join [Environment]::NewLine)
    if($Receipt){[pscustomobject]@{Verified=$verified;Legacy=$legacy;Skipped=$skipped}}
}
function ADH-ListReady([string]$DataRoot){
    $db=ADH-Ensure;$key=AD-Literal (ADH-Namespace $DataRoot)
    [bool]@(AD-Query $db ('SELECT 1 AS ready FROM ac_home_state WHERE root_key='+$key+';')).Count
}
function ADH-BuildPortableList([string]$DataRoot){
    $db=ADH-Ensure;$key=ADH-Namespace $DataRoot;$sqlKey=AD-Literal $key
    if(ADH-ListReady $DataRoot){return [pscustomobject]@{Listed=0;Skipped=0}}
    $recent=AP-ReadIndex $DataRoot;$projectsRoot=AP-Home $DataRoot
    $paths=@($recent.Path)+@($recent.Recent)
    if([IO.Directory]::Exists($projectsRoot)){
        AP-AssertPlain $projectsRoot
        $paths+=@(Get-ChildItem -LiteralPath $projectsRoot -Directory | ForEach-Object FullName)
    }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $sql=[Collections.Generic.List[string]]::new()
    $sql.Add('BEGIN IMMEDIATE;')
    $listed=0;$skipped=0
    foreach($path in $paths){
        if(!$path -or !$seen.Add([string]$path)){continue}
        try{
            $full=AP-Canonical ([string]$path);AP-AssertPlain $full
            $file=Join-Path $full '프로젝트.json'
            # Only portable metadata here. Never open the individual project SQLite or content.
            $m=AD-ReadLegacy $file 262144 | ConvertFrom-Json -ErrorAction Stop
            if(!$m -or $m.Schema -cne 'artcraft-project-1' -or $m.Id -cnotmatch '^[a-f0-9]{32}$' -or (AP-Name ([string]$m.Case)) -cne $m.Case){throw 'PROJECT_PORTABLE_METADATA'}
            $folder=AP-Name ([IO.Path]::GetFileName($full))
            $pr=[pscustomobject]@{Id=$m.Id;Name=(AP-ProjectDisplay $m $folder);Path=$full;FolderName=$folder;Case=$m.Case}
            $stmt=ADH-ProjectInsert $key $pr
            if(!$stmt){continue}
            # A project opened/renamed while this scan runs has better metadata.
            $sql.Add(($stmt -replace ' ON CONFLICT\(root_key,path\) DO UPDATE SET .+$',' ON CONFLICT(root_key,path) DO NOTHING;'))
            $created=ADH-ProjectIso ([string]$m.CreatedUtc);$modified=ADH-ProjectIso ([string]$m.ModifiedUtc)
            if($created -cgt $modified){$modified=$created}
            $dates=[pscustomobject]@{CreatedUtc=$created;ModifiedUtc=$modified}
            $sql.Add(((ADH-ProjectDateInsert $pr $dates) -replace ' ON CONFLICT\(path,project_id\) DO UPDATE SET .+$',' ON CONFLICT(path,project_id) DO NOTHING;'))
            $listed++
        }catch{$skipped++}
    }
    $sql.Add('INSERT INTO ac_home_state(root_key) VALUES ('+$sqlKey+') ON CONFLICT DO NOTHING;')
    $sql.Add('COMMIT;')
    AD-Exec $db ($sql -join [Environment]::NewLine)
    [pscustomobject]@{Listed=$listed;Skipped=$skipped}
}
function ADH-List([string]$DataRoot,[string]$Query,[bool]$RecentOnly,[int]$MaxCount,[switch]$CachedOnly){
    $db=ADH-Ensure
    $key=AD-Literal (ADH-Namespace $DataRoot)
    if(!$CachedOnly -and !(ADH-ListReady $DataRoot)){ADH-Refresh $DataRoot}
    $index=AP-ReadIndex $DataRoot
    $look=@($index.Path)+@($index.Recent)
    $rank=[Collections.Generic.List[string]]::new();$recent=[Collections.Generic.List[string]]::new()
    foreach($path in @($look|Where-Object {$_}|Select-Object -Unique -First 80)){
        $literal=AD-Literal ([string]$path)
        $rank.Add('WHEN path='+$literal+' THEN '+$rank.Count)
        $recent.Add($literal)
    }
    $q=([string]$Query).Trim()
    if($q.Length -gt 148){return}
    $clauses=@('root_key='+$key)
    foreach($token in @($q -split '[\s_]+'|Where-Object {$_})){
        $clauses+=@('instr(search_text,'+(AD-Literal (ADH-Text $token))+') > 0')
    }
    if($RecentOnly){if(!$recent.Count){return};$clauses+=@('path IN ('+($recent -join ',')+')')}
    $order=if($rank.Count){'CASE '+($rank -join ' ')+' ELSE 9999 END, display_name COLLATE NOCASE, path'}else{'display_name COLLATE NOCASE, path'}
    $max=[Math]::Max(1,[Math]::Min(160,$MaxCount))
    $sql='SELECT path,project_id,display_name,folder_name,case_name,created_utc,modified_utc,stage FROM ac_home_project LEFT JOIN ac_home_project_dates USING(path,project_id) LEFT JOIN ac_home_project_stage USING(path,project_id) WHERE '+($clauses -join ' AND ')+' ORDER BY '+$order+' LIMIT '+$max+';'
    foreach($r in @(AD-Query $db $sql)){
        [pscustomobject]@{Path=[string]$r.path;Name=[string]$r.display_name;FolderName=[string]$r.folder_name;Case=[string]$r.case_name;Id=[string]$r.project_id;CreatedUtc=[string]$r.created_utc;ModifiedUtc=[string]$r.modified_utc;ReviewStage=[string]$r.stage}
    }
}
