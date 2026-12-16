#Requires -Version 5.1
# SQLite storage for ArtCraft. Only explicitly known managed JSON records migrate.
. (Join-Path $PSScriptRoot 'ArtCraftPublicDependencies.ps1')
$script:ADBase=Join-Path (Split-Path -Parent $PSScriptRoot) 'database'
$script:ADWindows=([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
$script:ADUtf8=[Text.UTF8Encoding]::new($false,$true)
$script:ADInitialized=@{}

function AD-AssertLocal([string]$Path){
    $full=[IO.Path]::GetFullPath($Path)
    if($full.IndexOf('"') -ge 0 -or ($script:ADWindows -and ($full.StartsWith('\\') -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($full)).DriveType -eq [IO.DriveType]::Network))){
        throw 'database 폴더는 이 PC의 로컬 드라이브에 있어야 합니다.'
    }
    $walk=$full
    while($walk){
        if([IO.Directory]::Exists($walk) -or [IO.File]::Exists($walk)){
            if([IO.File]::GetAttributes($walk) -band [IO.FileAttributes]::ReparsePoint){throw 'SQLite 저장 경로에 연결 폴더나 연결 파일을 사용할 수 없습니다.'}
        }
        $up=[IO.Path]::GetDirectoryName($walk)
        if(!$up -or $up -eq $walk){break}
        $walk=$up
    }
}

function AD-GlobalDb {
    AD-AssertLocal $script:ADBase
    [void][IO.Directory]::CreateDirectory($script:ADBase)
    # Normalize Windows 8.3 aliases on both sides of the global DB ownership check.
    $path=[IO.Path]::GetFullPath((Join-Path $script:ADBase 'index.sqlite3'))
    AD-AssertLocal $path
    $path
}
function AD-ProjectDb($Project){
    if(!$Project -or !$Project.Path -or $Project.Id -cnotmatch '^[a-f0-9]{32}$'){throw '공사 식별자를 확인하지 못했습니다.'}
    $root=[IO.Path]::GetFullPath([string]$Project.Path)
    $manifest=Join-Path $root '프로젝트.json'
    $m=ConvertFrom-Json -InputObject (AD-ReadLegacy $manifest 262144) -ErrorAction Stop
    if($m.Schema -cne 'artcraft-project-1' -or [string]$m.Id -cne $Project.Id){throw '공사 폴더의 식별자가 달라졌습니다.'}
    $p=Join-Path $root '프로젝트.sqlite3'
    AD-AssertLocal $p
    $p
}
function AD-Literal([string]$Value){
    $hex=[BitConverter]::ToString($script:ADUtf8.GetBytes($Value)).Replace('-','')
    "CAST(X'"+$hex+"' AS TEXT)"
}
function Invoke-ArtCraftSqlite([string]$DbPath,[string]$Sql,[scriptblock]$Write=$null,[switch]$ReadOnly){
    AD-AssertLocal $DbPath
    $leaf=[IO.Path]::GetFileName($DbPath)
    if($leaf -ceq 'index.sqlite3'){
        if([IO.Path]::GetFullPath($DbPath) -ine (AD-GlobalDb)){throw '전역 DB 경로가 아닙니다.'}
    }elseif($leaf -ceq '프로젝트.sqlite3'){
        $root=[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($DbPath))
        $raw=ConvertFrom-Json -InputObject (AD-ReadLegacy (Join-Path $root '프로젝트.json') 262144) -ErrorAction Stop
        if($raw.Schema -cne 'artcraft-project-1' -or [string]$raw.Id -cnotmatch '^[a-f0-9]{32}$'){throw '공사 DB 경로가 아닙니다.'}
    }else{throw 'SQLite DB 경로가 아닙니다.'}
    $runtime=Join-Path $script:ADBase $(if($script:ADWindows){'sqlite3.exe'}else{'sqlite3'})
    AD-AssertLocal $runtime
    if(![IO.File]::Exists($runtime) -or ($script:ADWindows -and !(Test-ArtCraftPublicPe $runtime))){
        throw '공식 SQLite CLI를 받아 database/sqlite3.exe에 넣어 주세요.'
    }
    $process=[Diagnostics.Process]::new()
    $si=[Diagnostics.ProcessStartInfo]::new()
    $si.FileName=$runtime
    $empty=if($script:ADWindows){'NUL'}else{'/dev/null'}
    $si.Arguments='-batch -bail -json '+$(if($ReadOnly){'-readonly '}else{''})+'-init '+$empty+' "'+[IO.Path]::GetFullPath($DbPath)+'"'
    $si.UseShellExecute=$false;$si.CreateNoWindow=$true
    $si.RedirectStandardInput=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
    $si.StandardOutputEncoding=$script:ADUtf8;$si.StandardErrorEncoding=[Text.Encoding]::UTF8
    $process.StartInfo=$si
    $ok=$false
    try{
        if(!$process.Start()){throw 'SQLite 런타임을 실행할 수 없습니다.'}
        $out=$process.StandardOutput.ReadToEndAsync();$err=$process.StandardError.ReadToEndAsync()
        $writer=[IO.StreamWriter]::new($process.StandardInput.BaseStream,$script:ADUtf8,65536,$true)
        $writer.WriteLine('.timeout 5000')
        $writer.WriteLine('PRAGMA foreign_keys=ON;')
        if($Sql){$writer.WriteLine($Sql)}
        if($Write){$null=& $Write $writer}
        $writer.Close();$process.StandardInput.Close()
        if(!$process.WaitForExit(30000)){throw 'SQLite 응답 시간이 초과되었습니다.'}
        if(!$out.Wait(5000) -or !$err.Wait(5000)){throw 'SQLite 응답을 읽지 못했습니다.'}
        if($process.ExitCode){
            $hint=switch -Regex ($err.Result){
                'locked|busy' {' (잠금)';break}
                'readonly|read-only|permission|unable to open|cannot open' {' (폴더 권한)';break}
                'malformed|corrupt|not a database' {' (DB 형식 오류)';break}
                'FULL|disk.*full' {' (저장 공간)';break}
                default {''}
            }
            throw ('SQLite 작업에 실패했습니다.'+$hint+' 기존 자료는 삭제하지 않았습니다.')
        }
        $ok=$true
        [string]$out.Result
    }finally{
        if(!$ok){try{if(!$process.HasExited){$process.Kill();[void]$process.WaitForExit(2000)}}catch{}}
        $process.Dispose()
    }
}
function AD-InDatabase([string]$Path){
    $root=[IO.Path]::GetFullPath($script:ADBase).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
    [IO.Path]::GetFullPath($Path).StartsWith($root,[StringComparison]::OrdinalIgnoreCase)
}
function AD-Query([string]$DbPath,[string]$Sql,[switch]$ReadOnly){
    $json=Invoke-ArtCraftSqlite $DbPath $Sql -ReadOnly:$ReadOnly
    if($json.Trim()){$rows=ConvertFrom-Json -InputObject $json -ErrorAction Stop;foreach($row in $rows){$row}}
}
function AD-Exec([string]$DbPath,[string]$Sql){$null=Invoke-ArtCraftSqlite $DbPath $Sql}
function AD-RecordKind([string]$Key){
    switch -CaseSensitive -Regex ($Key){
        '^프로젝트\.json$' {'project';break}
        '^최근_프로젝트\.json:[a-f0-9]{64}$' {'project_index';break}
        '^체크리스트_프리셋\.json:[a-f0-9]{64}$' {'personal_checklists';break}
        '^catalog\.json$' {'documents';break}
        '^도면_목록\.json$' {'drawings';break}
        '^파일_태그\.json$' {'tags';break}
        '^초기_준비\.json$' {'checklist';break}
        '^도면_연결\.json$' {'cad_binding';break}
        '^cache/[a-f0-9]{24}\.json$' {'source_cache';break}
        '^대화내역/최근_대화\.json$' {'chat_current';break}
        '^대화내역/[a-f0-9]{32}/대화\.json$' {'chat_thread';break}
        '^대화내역/[a-f0-9]{32}/turn-[0-9]{17}-[a-f0-9]{32}\.json$' {'chat_turn';break}
        '^대화내역/API사용액/[a-f0-9]{32}\.json$' {'api_cost';break}
    }
}
function AD-ReadLegacy([string]$Path,[int]$Limit=12582912){
    AP-AssertPlain $Path
    $n=[IO.FileInfo]::new($Path).Length
    if($n -gt $Limit){throw '이전 파일이 너무 커서 옮기지 못했습니다.'}
    $content=[IO.File]::ReadAllText($Path,$script:ADUtf8)
    # Do not silently migrate truncated or invalid JSON.
    if(!$content.Trim() -or $null -eq (ConvertFrom-Json -InputObject $content -ErrorAction Stop) -and $content.Trim() -notmatch '^\[\s*\]$'){
        throw '이전 JSON 내용을 확인하지 못했습니다. 기존 파일은 그대로입니다.'
    }
    $content
}
function AD-GlobalScope([string]$Path){
    $leaf=[IO.Path]::GetFileName($Path)
    if($leaf -ceq '최근_프로젝트.json' -and [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($Path)) -ceq '프로젝트'){
        return [pscustomobject]@{Db=(AD-GlobalDb);Key=('최근_프로젝트.json:'+(AP-Fingerprint ([IO.Path]::GetDirectoryName($Path).ToUpperInvariant())));Root=$null;Id=$null;Legacy=$Path}
    }
    if($leaf -ceq 'presets.json' -and [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($Path)) -ceq 'Checklist' -and [IO.Path]::GetFileName([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($Path))) -ceq 'ArtCraft'){
        return [pscustomobject]@{Db=(AD-GlobalDb);Key=('체크리스트_프리셋.json:'+(AP-Fingerprint $Path.ToUpperInvariant()));Root=$null;Id=$null;Legacy=$Path}
    }
}
function AD-RootScope([string]$Root){
    $full=[IO.Path]::GetFullPath($Root)
    $manifest=Join-Path $full '프로젝트.json'
    if(![IO.File]::Exists($manifest)){return}
    AP-AssertPlain $full
    $m=ConvertFrom-Json -InputObject (AD-ReadLegacy $manifest 262144)
    if($m.Schema -cne 'artcraft-project-1' -or [string]$m.Id -cnotmatch '^[a-f0-9]{32}$' -or !$m.Case){throw '공사 폴더의 이전 정보를 확인하지 못했습니다.'}
    [pscustomobject]@{Db=(AD-ProjectDb ([pscustomobject]@{Path=$full;Id=[string]$m.Id}));Root=$full;Id=[string]$m.Id;Key='';Legacy=''}
}
function AD-RecordScope([string]$Path){
    $full=[IO.Path]::GetFullPath($Path)
    $globalScope=AD-GlobalScope $full
    if($globalScope){return $globalScope}
    $leaf=[IO.Path]::GetFileName($full)
    if($leaf -cnotmatch '^(?:프로젝트|catalog|도면_목록|파일_태그|초기_준비|도면_연결|최근_대화|대화|turn-[0-9]{17}-[a-f0-9]{32}|[a-f0-9]{24,32})\.json$'){return}
    $parent=[IO.Path]::GetDirectoryName($full)
    for($i=0;$i -lt 3 -and $parent;$i++){
        if([IO.File]::Exists((Join-Path $parent '프로젝트.json'))){
            $relative=$full.Substring($parent.TrimEnd('\','/').Length+1).Replace('\','/')
            if(!(AD-RecordKind $relative)){return}
            $scope=AD-RootScope $parent
            $scope.Key=$relative;$scope.Legacy=$full
            return $scope
        }
        $parent=[IO.Path]::GetDirectoryName($parent)
    }
}
function AD-ChatScope([string]$ChatRoot){
    $full=[IO.Path]::GetFullPath($ChatRoot)
    if([IO.Path]::GetFileName($full) -cne '대화내역'){return}
    AD-RootScope ([IO.Path]::GetDirectoryName($full))
}
function AD-AllowMigrationPath([string]$Root,[string]$Relative){
    if(!$Relative -or !(AD-RecordKind $Relative)){return}
    $p=$Root
    foreach($part in ($Relative -split '/')){
        $p=Join-Path $p $part
        AP-AssertPlain $p
    }
    $p
}
function Get-ArtCraftLegacyRecordNames([string]$Root){
    foreach($leaf in '프로젝트.json','catalog.json','도면_목록.json','파일_태그.json','초기_준비.json','도면_연결.json','대화내역/최근_대화.json'){
        if([IO.File]::Exists((Join-Path $Root $leaf))){$leaf}
    }
    $cache=Join-Path $Root 'cache'
    if([IO.Directory]::Exists($cache)){
        AP-AssertPlain $cache
        foreach($x in [IO.Directory]::EnumerateFiles($cache,'*.json')){$key='cache/'+[IO.Path]::GetFileName($x);if(AD-RecordKind $key){$key}}
    }
    $chat=Join-Path $Root '대화내역'
    if(![IO.Directory]::Exists($chat)){return}
    AP-AssertPlain $chat
    foreach($dir in [IO.Directory]::EnumerateDirectories($chat)){
        $id=[IO.Path]::GetFileName($dir)
        if($id -cnotmatch '^(?:[a-f0-9]{32}|API사용액)$'){continue}
        AP-AssertPlain $dir
        foreach($x in [IO.Directory]::EnumerateFiles($dir,'*.json')){
            $key='대화내역/'+$id+'/'+[IO.Path]::GetFileName($x)
            if(AD-RecordKind $key){$key}
        }
    }
}
function AD-MigrateRecord($Writer,[string]$Key,[string]$Path){
    $type=AD-RecordKind $Key
    $json=AD-ReadLegacy $Path
    $stamp=[IO.File]::GetLastWriteTimeUtc($Path).ToString('o')
    $Writer.WriteLine(('INSERT INTO ac_records(key,kind,body,changed_utc) VALUES ({0},{1},{2},{3}) ON CONFLICT(key) DO NOTHING;' -f (AD-Literal $Key),(AD-Literal $type),(AD-Literal $json),(AD-Literal $stamp)))
}
function AD-Initialize($Scope){
    $db=[string]$Scope.Db
    if(!$db){throw 'SQLite 저장 대상이 없습니다.'}
    if($script:ADInitialized.ContainsKey($db) -and [IO.File]::Exists($db) -and $Scope.Root){return}
    [void][IO.Directory]::CreateDirectory($script:ADBase)
    $schema=@'
PRAGMA journal_mode=DELETE;
CREATE TABLE IF NOT EXISTS ac_state(name TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ac_records(key TEXT PRIMARY KEY, kind TEXT NOT NULL, body TEXT NOT NULL CHECK(json_valid(body)), changed_utc TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ac_records_kind_key ON ac_records(kind,key);
CREATE VIEW IF NOT EXISTS ac_files AS
 SELECT 'document' AS kind, json_extract(e.value,'$.Id') AS file_id, json_extract(e.value,'$.Name') AS name, json_extract(e.value,'$.Sha') AS sha256
 FROM ac_records r,json_each(r.body) e WHERE r.kind='documents'
 UNION ALL
 SELECT 'drawing', 'G'||json_extract(e.value,'$.Session'), json_extract(e.value,'$.Name'), json_extract(e.value,'$.Sha')
 FROM ac_records r,json_each(r.body,'$.Rows') e WHERE r.kind='drawings';
INSERT INTO ac_state(name,value) VALUES('store_schema','1') ON CONFLICT(name) DO NOTHING;
'@
    if(!$script:ADInitialized.ContainsKey($db) -or ![IO.File]::Exists($db)){
        AD-Exec $db $schema
        $version=@(AD-Query $db "SELECT value FROM ac_state WHERE name='store_schema';")
        if($version.Count -ne 1 -or [string]$version[0].value -cne '1'){throw '지원하지 않는 SQLite 저장 형식입니다.'}
    }
    if($Scope.Root){
        $identity=@(AD-Query $db "SELECT value AS pid FROM ac_state WHERE name='project_id' UNION ALL SELECT json_extract(body,'$.Id') AS pid FROM ac_records WHERE kind='project';")
        if(@($identity|Where-Object {$_.pid -cne $Scope.Id}).Count){throw '다른 공사의 SQLite 파일입니다. 기존 공사 자료를 변경하지 않았습니다.'}
    }
    $marker=if($Scope.Root){'legacy_project_'+$Scope.Id}else{'legacy_'+$Scope.Key}
    $key=AD-Literal $marker
    if(@(AD-Query $db "SELECT name FROM ac_state WHERE name=$key;").Count){
        $script:ADInitialized[$db]=$true
        return
    }
    # All whitelisted legacy rows and migration marker commit together.
    $null=Invoke-ArtCraftSqlite $db 'BEGIN IMMEDIATE;' {
        param($stream)
        if($Scope.Root){
            $projectLiteral=AD-Literal $Scope.Id
            $stream.WriteLine("INSERT INTO ac_state(name,value) VALUES('project_id',$projectLiteral) ON CONFLICT(name) DO NOTHING;")
            foreach($rel in @(Get-ArtCraftLegacyRecordNames $Scope.Root)){AD-MigrateRecord $stream $rel (AD-AllowMigrationPath $Scope.Root $rel)}
        }elseif([IO.File]::Exists($Scope.Legacy)){AD-MigrateRecord $stream $Scope.Key $Scope.Legacy}
        $stream.WriteLine("INSERT INTO ac_state(name,value) VALUES($key,'1') ON CONFLICT(name) DO NOTHING;")
        $stream.WriteLine('COMMIT;')
    }
    $script:ADInitialized[$db]=$true
}
function AD-ReadText($Scope,[int]$Limit){
    AD-Initialize $Scope
    $key=AD-Literal $Scope.Key
    $row=@(AD-Query $Scope.Db "SELECT CASE WHEN length(CAST(body AS BLOB))<=$Limit THEN body END AS body FROM ac_records WHERE key=$key;")
    if(!$row.Count){return}
    if($null -eq $row[0].body){throw '저장 레코드가 너무 커서 읽지 못했습니다.'}
    [string]$row[0].body
}
function AD-WriteText($Scope,[string]$Text,[switch]$CreateOnly){
    AD-Initialize $Scope
    $key=AD-Literal $Scope.Key
    $type=AD-RecordKind $Scope.Key
    $kind=AD-Literal $type
    $body=AD-Literal $Text
    $at=[DateTime]::UtcNow.ToString('o')
    $stamp=AD-Literal $at
    $conflict=if($CreateOnly){''}else{' ON CONFLICT(key) DO UPDATE SET body=excluded.body,changed_utc=excluded.changed_utc WHERE ac_records.body IS NOT excluded.body'}
    $sql="INSERT INTO ac_records(key,kind,body,changed_utc) VALUES($key,$kind,$body,$stamp)$conflict;"
    if($Scope.Root -and $type -cin 'project','documents','drawings','tags','checklist','chat_turn' -and (Get-Command ADH-MarkProjectDate -ErrorAction SilentlyContinue)){
        $done=@(AD-Query $Scope.Db ($sql+' SELECT changes() AS written;'))
        if($done.Count -eq 1 -and [int]$done[0].written -gt 0){
            # The project commit is authoritative. An index lock never loses or reports failure for the edit.
            try{ADH-MarkProjectDate $Scope.Root $Scope.Id $at}catch{}
        }
    }else{AD-Exec $Scope.Db $sql}
}

# Snapshot tokens are the exact stored JSON, not the reconstructed/mutable document objects.
function AD-CatalogSnapshot([string]$Path,[int]$Limit=2MB){
    $p=[IO.Path]::GetFullPath($Path)
    $scope=AD-RecordScope $p
    $body=$null
    if($scope){$body=AD-ReadText $scope $Limit}
    elseif([IO.File]::Exists($p)){$body=AD-ReadLegacy $p $Limit}
    [pscustomobject]@{Path=$p;Scope=$scope;Body=$body;Limit=$Limit}
}
function AD-CompareExchangeCatalog($Snapshot,[string]$NewBody){
    if(!$Snapshot -or !$Snapshot.Path -or $Snapshot.Limit -lt 1 -or $script:ADUtf8.GetByteCount($NewBody) -gt $Snapshot.Limit){
        throw '저장할 자료 목록이 너무 크거나 변경 기록을 확인하지 못했습니다.'
    }
    $leaf=[IO.Path]::GetFileName($Snapshot.Path)
    if($leaf -cnotin 'catalog.json','도면_목록.json'){throw '목록 저장 경로를 확인하지 못했습니다.'}
    $scope=AD-RecordScope $Snapshot.Path
    if([bool]$scope -ne [bool]$Snapshot.Scope -or ($scope -and ($scope.Db -ine $Snapshot.Scope.Db -or $scope.Id -cne $Snapshot.Scope.Id -or $scope.Key -cne $Snapshot.Scope.Key))){
        throw '공사 폴더가 바뀌어 목록을 저장하지 않았습니다.'
    }
    if($scope){
        AD-Initialize $scope
        $key=AD-Literal $scope.Key
        $kind=AD-Literal (AD-RecordKind $scope.Key)
        $body=AD-Literal $NewBody
        $at=[DateTime]::UtcNow.ToString('o')
        $stamp=AD-Literal $at
        # Compare and write inside a single SQLite statement, including first write.
        $sql=if($null -eq $Snapshot.Body){
            "INSERT INTO ac_records(key,kind,body,changed_utc) VALUES($key,$kind,$body,$stamp) ON CONFLICT(key) DO NOTHING;"
        }else{
            $prior=AD-Literal ([string]$Snapshot.Body)
            "UPDATE ac_records SET body=$body,changed_utc=$stamp WHERE key=$key AND kind=$kind AND body=$prior;"
        }
        # Reject a concurrent import or a second intake path that would re-expose a protected revision.
        $pathExpr=if($leaf -ceq 'catalog.json'){'$'}else{'$.Rows'}
        $guard="BEGIN IMMEDIATE; CREATE TEMP TABLE pm_guard(n INTEGER CHECK(n=0)); INSERT INTO pm_guard SELECT 1 FROM ac_records p,json_each($body,'$pathExpr') j WHERE p.kind='private_material' AND (json_extract(j.value,'$.Sha')=json_extract(p.body,'$.Sha') OR json_extract(j.value,'$.HancomSource.Sha')=json_extract(p.body,'$.Sha')) LIMIT 1;"
        $done=@(AD-Query $scope.Db ($guard+$sql+' SELECT changes() AS written; COMMIT;'))
        if($done.Count -ne 1){throw '목록 저장 결과를 확인하지 못했습니다.'}
        if([int]$done[0].written -ne 1){return $false}
        if($scope.Root -and (Get-Command ADH-MarkProjectDate -ErrorAction SilentlyContinue)){
            try{ADH-MarkProjectDate $scope.Root $scope.Id $at}catch{}
        }
        return $true
    }
    # Legacy JSON has no transaction engine. Hold a short exclusive file lock
    # across the compare and atomic replacement. Retain the empty lock file so
    # late callers always lock the same object; an exited process releases it.
    $guard=$Snapshot.Path+'.write-lock'
    AD-AssertLocal $Snapshot.Path
    AD-AssertLocal $guard
    $deadline=[DateTime]::UtcNow.AddSeconds(3)
    $handle=$null
    while(!$handle){
        try{$handle=[IO.File]::Open($guard,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
        catch [IO.IOException]{
            if([DateTime]::UtcNow -ge $deadline){throw '다른 창이 목록을 저장 중입니다. 잠시 뒤 다시 시도하세요.'}
            Start-Sleep -Milliseconds 55
        }
    }
    try{
        $current=AD-CatalogSnapshot $Snapshot.Path $Snapshot.Limit
        if($current.Scope -or $current.Body -cne $Snapshot.Body){return $false}
        AP-WriteCatalogLiteral $Snapshot.Path $NewBody
        $true
    }finally{$handle.Dispose()}
}
function AP-WriteCatalogLiteral([string]$Path,[string]$Json){
    $tmp=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($tmp,$Json,$script:ADUtf8)
        if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,($tmp+'.bak'))}
        else{[IO.File]::Move($tmp,$Path)}
    }finally{foreach($pending in @($tmp,($tmp+'.bak'))){if([IO.File]::Exists($pending)){try{[IO.File]::Delete($pending)}catch{}}}}
}
function AD-MapCatalogRows($Rows,[ValidateSet('Id','Session')][string]$Field){
    $m=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $rx=if($Field -ceq 'Id'){'^[a-f0-9]{24}$'}else{'^[a-f0-9]{32}$'}
    foreach($row in @($Rows)){
        if(!$row){continue}
        $k=[string]$row.$Field
        if($k -cnotmatch $rx -or $m.ContainsKey($k)){throw '유효하지 않거나 중복된 목록 항목이 있습니다.'}
        $m.Add($k,$row)
    }
    return ,$m
}
function AD-SameCatalogRow($One,$Two){
    if($null -eq $One -or $null -eq $Two){return ($null -eq $One -and $null -eq $Two)}
    # Parsed object member order is preserved; treating any different rendering
    # as a conflict is conservative (never overwrite someone else's edit).
    (ConvertTo-Json -InputObject $One -Depth 12 -Compress) -ceq (ConvertTo-Json -InputObject $Two -Depth 12 -Compress)
}
function AD-MergeCatalogRows($Baseline,$Desired,$Current,[ValidateSet('Id','Session')][string]$Field,[int]$Max){
    $base=AD-MapCatalogRows $Baseline $Field
    $want=AD-MapCatalogRows $Desired $Field
    $live=AD-MapCatalogRows $Current $Field
    $mut=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($key in (@($base.Keys)+@($want.Keys|Where-Object {!$base.ContainsKey($_)}))){
        $bef=$base[$key];$aft=$want[$key]
        if(AD-SameCatalogRow $bef $aft){continue}
        $now=$live[$key]
        if(AD-SameCatalogRow $now $aft){continue}
        if(!(AD-SameCatalogRow $now $bef)){throw '다른 창에서 같은 항목을 변경했습니다. 목록을 새로고침한 뒤 다시 시도하세요.'}
        $mut.Add($key,$aft)
    }
    $merged=[Collections.Generic.List[object]]::new()
    foreach($x in @($Current)){
        if(!$x){continue}
        $k=[string]$x.$Field
        if(!$mut.ContainsKey($k)){$merged.Add($x)}
        elseif($null -ne $mut[$k]){$merged.Add($mut[$k])}
    }
    foreach($x in @($Desired)){
        if(!$x){continue}
        $k=[string]$x.$Field
        if(!$live.ContainsKey($k) -and $mut.ContainsKey($k)){$merged.Add($x)}
    }
    if($merged.Count -gt $Max){throw '자료 목록의 최대 등록 개수를 넘었습니다. 일부를 제외한 뒤 다시 시도하세요.'}
    return ,$merged.ToArray()
}

function AD-Exists([string]$Path){
    $scope=AD-RecordScope $Path
    if(!$scope){return [IO.File]::Exists($Path)}
    AD-Initialize $scope
    $k=AD-Literal $scope.Key
    @(AD-Query $scope.Db "SELECT key FROM ac_records WHERE key=$k;").Count -gt 0
}
function AD-ListRecords($Scope,[string]$Kind,[string]$Prefix=''){
    AD-Initialize $Scope
    $sqlKind=AD-Literal $Kind
    $k=AD-Literal $Prefix
    AD-Query $Scope.Db "SELECT key,body,changed_utc FROM ac_records WHERE kind=$sqlKind AND substr(key,1,length($k))=$k ORDER BY key;"
}
