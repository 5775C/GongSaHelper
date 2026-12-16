#Requires -Version 5.1
# Project paths and append-only per-thread transcripts. No provider/session configuration is copied here.
function AP-Name([string]$Value){
    $n=$Value.Trim().Normalize([Text.NormalizationForm]::FormC) -replace '\s+','_'
    if(!$n -or $n.Length -gt 74 -or $n -match '[\x00-\x1f\\/:"<>|?*]' -or $n -match '(^\.|\.$)|(?i)^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]|CONIN\$|CONOUT\$)(?:\.|$)'){
        throw '프로젝트 이름을 확인하세요. Windows 금지 문자·예약 이름은 사용할 수 없습니다.'
    }
    $n
}
function AP-Canonical([string]$Path){
    if([string]::IsNullOrWhiteSpace($Path) -or -not [IO.Path]::IsPathRooted($Path) -or $Path -match '^(?:\\\\[?.]\\|[A-Za-z]:(?![\\/]))'){throw '올바른 프로젝트 폴더를 선택하세요.'}
    $full=[IO.Path]::GetFullPath($Path)
    $root=[IO.Path]::GetPathRoot($full)
    if($full.Length -gt $root.Length){$full=$full.TrimEnd('\','/')}
    $full
}
function AP-AssertPlain([string]$Path){
    $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw '연결된 파일 또는 폴더는 프로젝트 보관에 사용할 수 없습니다.'}
}
function AP-EnsureDir([string]$Path){
    if([IO.Directory]::Exists($Path)){AP-AssertPlain $Path;return}
    [void][IO.Directory]::CreateDirectory($Path)
    AP-AssertPlain $Path
}
function AP-Read([string]$Path,[int]$Limit=262144){
    $scope=if(Get-Command AD-RecordScope -ErrorAction SilentlyContinue){AD-RecordScope $Path}
    if($scope -and ($scope.Key -cne '프로젝트.json' -or [IO.File]::Exists($scope.Db))){
        if($scope.Key -ceq '프로젝트.json'){
            try{$meta=@(AD-Query $scope.Db "SELECT body FROM ac_records WHERE kind='project';" -ReadOnly);$raw=if($meta.Count){$meta[0].body}}catch{throw}
            if(!$raw){$raw=AD-ReadLegacy $Path $Limit}
            if((ConvertFrom-Json -InputObject ([string]$raw) -ErrorAction Stop).Id -cne $scope.Id){throw '다른 공사의 SQLite 파일입니다.'}
            if($script:ADUtf8.GetByteCount([string]$raw) -gt $Limit){throw '공사 정보 파일이 너무 큽니다.'}
        }else{$raw=AD-ReadText $scope $Limit}
        if($raw){ConvertFrom-Json -InputObject $raw -ErrorAction Stop}
        return
    }
    if(-not [IO.File]::Exists($Path)){return}
    AP-AssertPlain $Path
    if((Get-Item -LiteralPath $Path -Force).Length -gt $Limit){throw '저장 파일이 너무 커서 열 수 없습니다.'}
    try{[IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop}
    catch{throw '저장한 프로젝트 또는 대화 파일을 읽지 못했습니다. 기존 파일은 바꾸지 않았습니다.'}
}
function AP-Write([string]$Path,$Value,[switch]$CreateOnly){
    $scope=if(Get-Command AD-RecordScope -ErrorAction SilentlyContinue){AD-RecordScope $Path}
    if($scope){
        AD-WriteText $scope (ConvertTo-Json -InputObject $Value -Depth 12 -Compress) -CreateOnly:$CreateOnly
        return
    }
    $parent=[IO.Path]::GetDirectoryName($Path)
    AP-EnsureDir $parent
    $tmp=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    $bak=$tmp+'.backup'
    $data=[Text.Encoding]::UTF8.GetBytes(($Value|ConvertTo-Json -Depth 12 -Compress))
    try{
        $stream=New-Object IO.FileStream($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{$stream.Write($data,0,$data.Length);$stream.Flush($true)}finally{$stream.Dispose()}
        if(!$CreateOnly -and [IO.File]::Exists($Path)){AP-AssertPlain $Path;[IO.File]::Replace($tmp,$Path,$bak)}
        else{[IO.File]::Move($tmp,$Path)}
    }finally{foreach($p in @($tmp,$bak)){if([IO.File]::Exists($p)){[IO.File]::Delete($p)}}}
}
function AP-Home([string]$DataRoot){Join-Path (AP-Canonical $DataRoot) '프로젝트'}
function AP-OpenProject([string]$Path){
    $path=AP-Canonical $Path
    if(![IO.Directory]::Exists($path)){throw '프로젝트 폴더가 없습니다. 이동했다면 새 위치에서 불러오세요.'}
    AP-AssertPlain $path
    $display=AP-Name ([IO.Path]::GetFileName($path))
    $p=AP-Read (Join-Path $path '프로젝트.json')
    if(!$p -or $p.Schema -cne 'artcraft-project-1' -or [string]$p.Id -cnotmatch '^[a-f0-9]{32}$' -or (AP-Name ([string]$p.Case)) -cne $p.Case){
        throw '이 앱의 프로젝트 폴더를 선택하세요. 일반 자료 폴더는 새 프로젝트를 만든 뒤 첨부하세요.'
    }
    [pscustomobject]@{Path=$path;Name=(AP-ProjectDisplay $p $display);FolderName=$display;Case=[string]$p.Case;Id=[string]$p.Id}
}
function AP-NewProject([string]$DataRoot,[string]$Name){
    $name=AP-Name $Name
    $projectHome=AP-Home $DataRoot
    AP-EnsureDir $projectHome
    $path=Join-Path $projectHome $name
    if(@(Get-ChildItem -LiteralPath $projectHome -Force|Where-Object Name -ieq $name).Count){throw '같은 이름의 폴더가 이미 있습니다. 기존 프로젝트는 불러오기를 사용하세요.'}
    AP-AssertProjectLabelAvailable $DataRoot $name
    AP-EnsureDir $path
    $created=[DateTime]::UtcNow.ToString('o')
    AP-Write (Join-Path $path '프로젝트.json') ([ordered]@{Schema='artcraft-project-1';Id=[Guid]::NewGuid().ToString('N');Case=$name;CreatedUtc=$created;ModifiedUtc=$created}) -CreateOnly
    AP-OpenProject $path
}
function AP-ReadIndex([string]$DataRoot){
    $projectHome=AP-Home $DataRoot
    if([IO.Directory]::Exists($projectHome)){AP-AssertPlain $projectHome}
    $s=AP-Read (Join-Path $projectHome '최근_프로젝트.json')
    if($s -and $s.Schema -cne 'artcraft-project-index-1'){throw '최근 프로젝트 기록의 형식이 올바르지 않습니다.'}
    $s
}
function AP-SaveIndex([string]$DataRoot,$Project,[string]$LegacyCase){
    $old=AP-ReadIndex $DataRoot
    $p=if($Project){[string]$Project.Path}else{''}
    $seen=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $collected=@(foreach($x in (@($p)+@($old.Recent))){if($x -and $seen.Add([string]$x)){[string]$x}})
    $recent=@($collected|Select-Object -First 80)
    if(!$LegacyCase){$LegacyCase=[string]$old.LegacyCase}
    AP-Write (Join-Path (AP-Home $DataRoot) '최근_프로젝트.json') ([ordered]@{Schema='artcraft-project-index-1';Path=$p;LegacyCase=$LegacyCase;Recent=$recent})
}
function AP-Projects([string]$DataRoot){
    $projectHome=AP-Home $DataRoot
    $index=AP-ReadIndex $DataRoot
    $sources=@($index.Recent)
    if([IO.Directory]::Exists($projectHome)){$sources+=@(Get-ChildItem -LiteralPath $projectHome -Directory|ForEach-Object FullName)}
    $seen=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($x in $sources){
        if(!$x -or !$seen.Add([string]$x)){continue}
        try{AP-OpenProject $x}catch{}
    }
}
function AP-Fingerprint([string]$Value){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$bytes=$sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))}finally{$sha.Dispose()}
    [BitConverter]::ToString($bytes).Replace('-','').ToLowerInvariant()
}
function AP-ChatRoot([string]$Root,[string]$Case,[bool]$IsProject){
    $chat=Join-Path $Root '대화내역'
    if([IO.Directory]::Exists($chat)){AP-AssertPlain $chat}
    if($IsProject){return $chat}
    Join-Path $chat ('기존_'+(AP-Fingerprint $Case))
}
function AP-ThreadPath([string]$ChatRoot,[string]$Id){
    if($Id -cnotmatch '^[a-f0-9]{32}$'){throw '유효한 대화를 선택하세요.'}
    if([IO.Directory]::Exists($ChatRoot)){AP-AssertPlain $ChatRoot}
    Join-Path $ChatRoot $Id
}
function AP-NewThread {
    [pscustomobject]@{Id=[Guid]::NewGuid().ToString('N');Title='새 대화';Created=[DateTime]::UtcNow.ToString('o');Turns=@()}
}
function AP-ThreadMeta([string]$ChatRoot,[string]$Id){
    $dir=AP-ThreadPath $ChatRoot $Id
    $scope=if(Get-Command AD-ChatScope -ErrorAction SilentlyContinue){AD-ChatScope $ChatRoot}
    if($scope){
        $rows=@(AD-ListRecords $scope 'chat_thread' ('대화내역/'+$Id+'/'))
        if(!$rows.Count){return}
        if($rows.Count -ne 1){throw '대화 식별자가 중복되었습니다.'}
        return (AP-DatabaseThreadMeta $rows[0])
    }
    if(![IO.Directory]::Exists($dir)){return}
    AP-AssertPlain $dir
    $m=AP-Read (Join-Path $dir '대화.json')
    if(!$m -or $m.Schema -cne 'artcraft-thread-1' -or $m.Id -cne $Id -or ([string]$m.Title).Length -gt 100){
        throw '이 대화의 제목 파일을 읽지 못했습니다.'
    }
    [pscustomobject]@{Id=$Id;Title=[string]$m.Title;Created=[string]$m.Created;LastWrite=[IO.Directory]::GetLastWriteTimeUtc($dir)}
}
function AP-DatabaseThreadMeta($Record){
    $id=([string]$Record.key -split '/')[1]
    $m=ConvertFrom-Json -InputObject ([string]$Record.body)
    if(!$m -or $m.Schema -cne 'artcraft-thread-1' -or $id -cnotmatch '^[a-f0-9]{32}$' -or $m.Id -cne $id -or ([string]$m.Title).Length -gt 100){throw '저장한 대화 제목을 확인하지 못했습니다.'}
    [pscustomobject]@{Id=$id;Title=[string]$m.Title;Created=[string]$m.Created;LastWrite=[DateTime]::Parse([string]$Record.changed_utc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)}
}
function AP-ThreadList([string]$ChatRoot){
    $scope=if(Get-Command AD-ChatScope -ErrorAction SilentlyContinue){AD-ChatScope $ChatRoot}
    if($scope){
        @(foreach($record in @(AD-ListRecords $scope 'chat_thread')){try{AP-DatabaseThreadMeta $record}catch{}})|Sort-Object LastWrite -Descending
        return
    }
    if(![IO.Directory]::Exists($ChatRoot)){return}
    AP-AssertPlain $ChatRoot
    @(Get-ChildItem -LiteralPath $ChatRoot -Directory|Where-Object Name -cmatch '^[a-f0-9]{32}$'|ForEach-Object {
        try{AP-ThreadMeta $ChatRoot $_.Name}catch{}
    })|Sort-Object LastWrite -Descending
}
function AP-ReadThread([string]$ChatRoot,[string]$Id){
    $meta=AP-ThreadMeta $ChatRoot $Id
    if(!$meta){throw '선택한 대화 파일을 찾지 못했습니다.'}
    $scope=if(Get-Command AD-ChatScope -ErrorAction SilentlyContinue){AD-ChatScope $ChatRoot}
    if($scope){
        $turns=@(foreach($row in @(AD-ListRecords $scope 'chat_turn' ('대화내역/'+$Id+'/'))){
            $t=ConvertFrom-Json -InputObject ([string]$row.body)
            if(!$t -or $t.Schema -cne 'artcraft-turn-1' -or $t.Kind -cnotin 'AI','Local','Review','Work' -or $t.Thread -cne $Id -or ([IO.Path]::GetFileNameWithoutExtension([string]$row.key)) -cne $t.Key){throw '저장한 대화를 일부 읽을 수 없습니다.'}
            $t
        })
        return [pscustomobject]@{Id=$Id;Title=$meta.Title;Created=$meta.Created;Turns=$turns}
    }
    $dir=AP-ThreadPath $ChatRoot $Id
    $turns=@(foreach($item in @(Get-ChildItem -LiteralPath $dir -File -Filter 'turn-*.json'|Sort-Object Name)){
        if($item.Name -cnotmatch '^turn-[0-9]{17}-[a-f0-9]{32}\.json$'){continue}
        $t=AP-Read $item.FullName
        if(!$t -or $t.Schema -cne 'artcraft-turn-1' -or $t.Kind -cnotin 'AI','Local','Review','Work' -or $t.Thread -cne $Id -or $item.BaseName -cne $t.Key){throw '저장한 대화 일부를 열 수 없습니다. 기존 파일은 수정하지 않았습니다.'}
        $t
    })
    [pscustomobject]@{Id=$Id;Title=$meta.Title;Created=$meta.Created;Turns=$turns}
}
function AP-GetCurrentThread([string]$ChatRoot){
    $scope=if(Get-Command AD-ChatScope -ErrorAction SilentlyContinue){AD-ChatScope $ChatRoot}
    if($scope){
        $cur=AP-Read (Join-Path $ChatRoot '최근_대화.json')
        if($cur){
            if($cur.Schema -cne 'artcraft-thread-current-1' -or [string]$cur.Id -cnotmatch '^[a-f0-9]{32}$'){throw '최근 대화 저장 형식을 확인하지 못했습니다.'}
            if(AP-ThreadMeta $ChatRoot $cur.Id){return (AP-ReadThread $ChatRoot $cur.Id)}
        }
        $last=AP-ThreadList $ChatRoot|Select-Object -First 1
        if($last){return (AP-ReadThread $ChatRoot $last.Id)}
        return (AP-NewThread)
    }
    if(![IO.Directory]::Exists($ChatRoot)){return (AP-NewThread)}
    AP-AssertPlain $ChatRoot
    $cur=AP-Read (Join-Path $ChatRoot '최근_대화.json')
    if($cur){
        if($cur.Schema -cne 'artcraft-thread-current-1' -or [string]$cur.Id -cnotmatch '^[a-f0-9]{32}$'){throw '최근 대화 기록의 형식이 올바르지 않습니다.'}
        if([IO.Directory]::Exists((AP-ThreadPath $ChatRoot $cur.Id))){return (AP-ReadThread $ChatRoot $cur.Id)}
    }
    $last=AP-ThreadList $ChatRoot|Select-Object -First 1
    if($last){return (AP-ReadThread $ChatRoot $last.Id)}
    AP-NewThread
}
function AP-ActivateThread([string]$ChatRoot,$Thread,[switch]$PersistEmpty){
    $dir=AP-ThreadPath $ChatRoot $Thread.Id
    $meta=Join-Path $dir '대화.json'
    $inDb=[bool](Get-Command AD-Exists -ErrorAction SilentlyContinue)
    $present=if($inDb){AD-Exists $meta}else{[IO.File]::Exists($meta)}
    if(!$present){
        if(!$PersistEmpty -and !$Thread.Turns.Count){return}
        AP-EnsureDir $ChatRoot
        AP-Write $meta ([ordered]@{Schema='artcraft-thread-1';Id=$Thread.Id;Title=$Thread.Title;Created=$Thread.Created}) -CreateOnly
    }elseif([IO.Directory]::Exists($dir)){AP-AssertPlain $dir}
    AP-Write (Join-Path $ChatRoot '최근_대화.json') ([ordered]@{Schema='artcraft-thread-current-1';Id=$Thread.Id})
}
function AP-ChatSecrets($OpenKey,$LawKey,$ActiveLaw){
    $OpenKey;$LawKey;$ActiveLaw
    if($script:mpUi -and $script:mpUi.Rows){
        foreach($vendor in 'Gemini','Claude'){
            $row=$script:mpUi.Rows[$vendor]
            if($row -and $row.Field){([string]$row.Field.Text).Trim()}
        }
    }
}
function AP-SafeText([string]$Text,[string[]]$Secrets){
    foreach($s in $Secrets){if($s -and $s.Length -ge 8){$Text=$Text.Replace($s,'[비밀값 제외]')}}
    $Text -replace '(?i)\bsk-[A-Za-z0-9_-]{18,}|\bBearer[ \t]+[A-Za-z0-9._~+/-]{16,}={0,2}','[비밀값 제외]'
}
function AP-NormalTurnTime([string]$Value){
    if($Value -cnotmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,7})?(?:Z|[+-][0-9]{2}:[0-9]{2})$'){return ''}
    $stamp=[DateTimeOffset]::MinValue
    if(![DateTimeOffset]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$stamp)){return ''}
    $stamp.ToUniversalTime().ToString('o')
}
function AP-ShowTurnTime([string]$Value){
    $valid=AP-NormalTurnTime $Value
    if($valid){([DateTimeOffset]::Parse($valid,[Globalization.CultureInfo]::InvariantCulture)).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture)}
}
function AP-NewTurn([string]$ThreadId,[string]$Kind,[string]$Question,[string]$Display,[string]$Memory,[string[]]$Secrets,[string]$QuestionAt='',[string]$AnswerAt=''){
    if($ThreadId -cnotmatch '^[a-f0-9]{32}$' -or $Kind -cnotin 'AI','Local','Review','Work'){throw '유효한 대화 종류나 번호가 아닙니다.'}
    $at=[DateTime]::UtcNow
    $q=AP-SafeText $Question $Secrets
    $body=AP-SafeText $Display $Secrets
    $m=AP-SafeText $Memory $Secrets
    $answered=AP-NormalTurnTime $AnswerAt
    if(!$answered){$answered=$at.ToString('o')}
    [ordered]@{Schema='artcraft-turn-1';Thread=$ThreadId;Key=('turn-'+$at.ToString('yyyyMMddHHmmssfff',[Globalization.CultureInfo]::InvariantCulture)+'-'+[Guid]::NewGuid().ToString('N'));At=$answered;QuestionAt=(AP-NormalTurnTime $QuestionAt);Kind=$Kind;Question=$q;Display=$body;Memory=$m}
}
function AP-WriteTurn([string]$ChatRoot,$Thread,$Turn){
    $dir=AP-ThreadPath $ChatRoot $Thread.Id
    $p=Join-Path $dir ($Turn.Key+'.json')
    if($Turn.Thread -cne $Thread.Id -or $Turn.Key -cnotmatch '^turn-[0-9]{17}-[a-f0-9]{32}$'){throw '잘못된 대화 기록입니다.'}
    AP-ActivateThread $ChatRoot $Thread -PersistEmpty
    $present=if(Get-Command AD-Exists -ErrorAction SilentlyContinue){AD-Exists $p}else{[IO.File]::Exists($p)}
    if(!$present){AP-Write $p $Turn -CreateOnly}
    elseif([IO.File]::Exists($p)){AP-AssertPlain $p}
    if($Thread.Title -eq '새 대화'){
        $title=$Turn.Question -replace '[\r\n\t]+',' '
        $title=$title.Trim()
        if($title.Length -gt 48){$title=$title.Substring(0,48)+'…'}
        if($title){
            AP-Write (Join-Path $dir '대화.json') ([ordered]@{Schema='artcraft-thread-1';Id=$Thread.Id;Title=$title;Created=$Thread.Created})
            $Thread.Title=$title
        }
    }
}
function AP-PersistBinding($Project,$Drawing){
    if(!$Project -or $Drawing.Case -cne $Project.Case -or $Drawing.Port -lt 1024 -or $Drawing.Port -gt 65535 -or ([string]$Drawing.Fingerprint).Length -gt 16000){throw '이 프로젝트의 도면 연결을 보관할 수 없습니다.'}
    AP-Write (Join-Path $Project.Path '도면_연결.json') ([ordered]@{Schema='artcraft-cad-binding-1';ProjectId=$Project.Id;Port=[int]$Drawing.Port;FingerprintHash=(AP-Fingerprint ([string]$Drawing.Fingerprint));Name=[IO.Path]::GetFileName(([string]$Drawing.Name).Replace('\','/'))})
}
function AP-ReadBinding($Project){
    if(!$Project){return}
    $d=AP-Read (Join-Path $Project.Path '도면_연결.json')
    if($d -and $d.Schema -ceq 'artcraft-cad-binding-1' -and $d.ProjectId -ceq $Project.Id -and $d.Port -ge 1024 -and $d.Port -le 65535 -and [string]$d.FingerprintHash -cmatch '^[a-f0-9]{64}$'){
        [pscustomobject]@{Case=$Project.Case;Port=[int]$d.Port;Fingerprint='';FingerprintHash=[string]$d.FingerprintHash;Name=[string]$d.Name}
    }
}
