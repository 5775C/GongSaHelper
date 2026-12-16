#Requires -Version 5.1
# Document-level candidate inventory. The official API receives titles, never project names,
# paths, pages, original text, model suggestions, or a document attachment.
function SDLC-Schema([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_spec_document_law (
 doc_id TEXT NOT NULL, doc_sha TEXT NOT NULL, run_id TEXT NOT NULL, state TEXT NOT NULL,
 checked_utc TEXT NOT NULL, relative_path TEXT NOT NULL, total INTEGER NOT NULL,
 attempted INTEGER NOT NULL, extracted_lines INTEGER NOT NULL, coverage TEXT NOT NULL,
 PRIMARY KEY(doc_id,doc_sha)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS ac_spec_document_law_candidate (
 doc_id TEXT NOT NULL, doc_sha TEXT NOT NULL, ordinal INTEGER NOT NULL, title TEXT NOT NULL,
 mst TEXT NOT NULL, effective TEXT NOT NULL, url TEXT NOT NULL, status TEXT NOT NULL,
 source_kind TEXT NOT NULL, occurrence_count INTEGER NOT NULL,
 PRIMARY KEY(doc_id,doc_sha,ordinal),
 FOREIGN KEY(doc_id,doc_sha) REFERENCES ac_spec_document_law(doc_id,doc_sha)
) WITHOUT ROWID; 
CREATE TABLE IF NOT EXISTS ac_spec_document_law_citation (
 doc_id TEXT NOT NULL, doc_sha TEXT NOT NULL, ordinal INTEGER NOT NULL, title TEXT NOT NULL,
 mst TEXT NOT NULL, effective TEXT NOT NULL, article INTEGER NOT NULL, branch INTEGER NOT NULL,
 paragraph INTEGER NOT NULL, location TEXT NOT NULL, status TEXT NOT NULL,
 PRIMARY KEY(doc_id,doc_sha,ordinal),
 FOREIGN KEY(doc_id,doc_sha) REFERENCES ac_spec_document_law(doc_id,doc_sha)
) WITHOUT ROWID;
'@
}
function SDLC-Identity([string]$Id,[string]$Sha){$Id -cmatch '^[a-f0-9]{24}$' -and $Sha -cmatch '^[a-f0-9]{64}$'}
function SDLC-Read($Project,[string]$DocId,[string]$Sha){
    $r=[pscustomobject]@{State='empty';Candidates=@();RelativePath='';CheckedUtc='';Total=0;Attempted=0;ExtractedLines=0;Coverage='';RunId='';Citations=@()}
    if(!(SDLC-Identity $DocId $Sha)){return $r}
    try{
        $db=AD-ProjectDb $Project
        if(![IO.File]::Exists($db)){return $r}
        $exists=@(AD-Query $db "SELECT name FROM sqlite_master WHERE type='table' AND name='ac_spec_document_law';" -ReadOnly)
        if(!$exists.Count){return $r}
        $id=AD-Literal $DocId;$shaLiteral=AD-Literal $Sha
        $rec=@(AD-Query $db "SELECT * FROM ac_spec_document_law WHERE doc_id=$id AND doc_sha=$shaLiteral;" -ReadOnly)
        if(!$rec.Count){
            if(@(AD-Query $db "SELECT 1 AS present FROM ac_spec_document_law WHERE doc_id=$id LIMIT 1;" -ReadOnly).Count){$r.State='stale'}
            return $r
        }
        $x=$rec[0];$r.State=[string]$x.state;$r.RunId=[string]$x.run_id;$r.CheckedUtc=[string]$x.checked_utc
        $r.Total=[int]$x.total;$r.Attempted=[int]$x.attempted;$r.ExtractedLines=[int]$x.extracted_lines;$r.Coverage=[string]$x.coverage
        if($x.relative_path -ceq ('연관법령/법령후보-'+$DocId+'-'+$Sha+'.md')){
            $p=Join-Path $Project.Path $x.relative_path
            try{AD-AssertLocal $p;if([IO.File]::Exists($p)){$r.RelativePath=[string]$x.relative_path}}catch{}
        }
        $r.Candidates=@(foreach($c in @(AD-Query $db "SELECT * FROM ac_spec_document_law_candidate WHERE doc_id=$id AND doc_sha=$shaLiteral ORDER BY ordinal;" -ReadOnly)){
            $status=[string]$c.status;$url=''
            if($status -ceq 'verified_candidate'){
                $check='https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+[string]$c.mst
                if([string]$c.mst -cmatch '^[1-9][0-9]{0,10}$' -and [string]$c.url -ceq $check -and (SL-IsOfficialLink $check)){$url=$check}
                else{$status='edition_unresolved'}
            }
            [pscustomobject]@{Title=[string]$c.title;Mst=[string]$c.mst;Effective=[string]$c.effective;Url=$url;Status=$status;Article='';SourceKind=[string]$c.source_kind;Occurrences=[int]$c.occurrence_count}
        })
        $citationTable=@(AD-Query $db "SELECT name FROM sqlite_master WHERE type='table' AND name='ac_spec_document_law_citation';" -ReadOnly)
        if($citationTable.Count){
            $r.Citations=@(foreach($c in @(AD-Query $db "SELECT * FROM ac_spec_document_law_citation WHERE doc_id=$id AND doc_sha=$shaLiteral ORDER BY ordinal;" -ReadOnly)){
                $edition=@($r.Candidates|Where-Object {$_.Status -ceq 'verified_candidate' -and $_.Mst -ceq [string]$c.mst -and $_.Effective -ceq [string]$c.effective -and $_.Title -ceq [string]$c.title})
                if($c.status -cne 'verified' -or $edition.Count -ne 1 -or [int]$c.article -lt 1 -or [int]$c.article -gt 9999 -or [int]$c.branch -lt 0 -or [int]$c.branch -gt 99 -or [int]$c.paragraph -lt 0 -or [int]$c.paragraph -gt 999 -or !$c.location){continue}
                $label=SL-LawLabel $edition[0].Title ([int]$c.article) ([int]$c.branch) ([int]$c.paragraph)
                [pscustomobject]@{Title=$edition[0].Title;Label=$label;Effective=$edition[0].Effective;Url=$edition[0].Url;Location=[string]$c.location}
            })
        }
    }catch{$r.State='failed';$r.Candidates=@();$r.Citations=@();$r.RelativePath=''}
    $r
}
function SDLC-Title([string]$Value){
    $v=($Value -replace '[ \t]+',' ').Trim()
    if($v -cmatch '^[가-힣][가-힣 ()·0-9-]{1,80}(?:법률|시행령|시행규칙|조례|규칙|규정|고시|훈령|예규|법|령)$' -and
       $v -notmatch '(?:시방서|프로젝트|담당자|이메일|주소|현장명|안내문)'){return $v}
}
function SDLC-Increment($Map,[string]$Name,[string]$Kind){
    $title=SDLC-Title $Name
    if(!$title){return}
    $key=$title -replace '\s',''
    if(!$Map.ContainsKey($key)){$Map[$key]=[pscustomobject]@{Title=$title;Key=$key;SourceKind=$Kind;Occurrences=0}}
    $x=$Map[$key];$x.Occurrences++
    if($Kind -ceq 'explicit'){$x.SourceKind='explicit';$x.Title=$title}
}
function SDLC-Scan($Project,$Doc){
    $map=@{};$loaded='unavailable';$refs=[Collections.Generic.List[object]]::new();$seenRefs=@{}
    $head='(?<title>[가-힣][가-힣 ()·0-9-]{1,80}(?:법률|시행령|시행규칙|조례|규칙|규정|고시|훈령|예규|법|령))'
    $quoted=[regex]::new('[「『《【]'+$head+'[」』》】]')
    # Narrow local topic triggers, sent only as a fixed canonical law title; not an applicability judgment.
    $topics=[ordered]@{
        '정보통신공사업법'='정보\s*통신\s*공사업법|정보\s*통신\s*공사|착공\s*전\s*설계도\s*확인'
        '정보통신공사업법 시행령'='정보\s*통신\s*공사업법\s*시행령|사용\s*전\s*검사|착공\s*전\s*설계도\s*확인'
        '방송통신설비의 기술기준에 관한 규정'='방송\s*통신\s*설비의\s*기술\s*기준에\s*관한\s*규정|구내\s*통신\s*선로\s*설비|방송\s*공동\s*수신\s*설비'
        '전기공사업법'='전기공사업법|전기\s*공사(?:\s|$)'
        '소방시설공사업법'='소방시설공사업법|소방\s*시설\s*공사'
        '건설기술 진흥법'='건설기술\s*진흥법|건설\s*공사\s*품질관리계획'
        '산업안전보건법'='산업안전보건법|산업안전보건관리비'
        '건축법'='건축법|건축\s*허가\s*도서'
        '건축물의 설비기준 등에 관한 규칙'='건축물의\s*설비기준\s*등에\s*관한\s*규칙'
        '지방자치단체를 당사자로 하는 계약에 관한 법률'='지방자치단체를\s*당사자로\s*하는\s*계약에\s*관한\s*법률|지방계약법'
    }
    # Only exact references in the same extracted source line; no article guesses from topic matches.
    $bare=@($topics.Keys|Sort-Object Length -Descending|ForEach-Object{(([string]$_ -replace '\s','').ToCharArray()|ForEach-Object {[regex]::Escape([string]$_)}) -join '\s*'}) -join '|'
    $citation=[regex]::new('(?:[「『《【]'+$head+'[」』》】]|(?<![가-힣A-Za-z0-9])(?<title>'+$bare+'))\s*(?:의\s*)?제\s*(?<article>[1-9]\d{0,3})\s*조(?:\s*의\s*(?<branch>[1-9]\d?)(?!\d))?(?!\s*의\s*\d)(?:\s*제\s*(?<paragraph>[1-9]\d{0,2})\s*항)?(?!\s*제\s*\d+\s*항)')
    $scan={param([string]$Line,[string]$Location)
        $scope.LinesRead++
        if($scope.LinesRead -gt 100000){$scope.Capped=$true;return}
        if(!($Line -match '\S')){$scope.LinesRead--;return}
        if($Line.Length -gt 16384){$scope.Capped=$true;return}
        $hits=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($m in $quoted.Matches($Line)){
            $title=$m.Groups['title'].Value
            if($hits.Add(($title -replace '\s',''))){SDLC-Increment $map $title 'explicit'}
        }
        foreach($m in $citation.Matches($Line)){
            $candidate=SDLC-Title $m.Groups['title'].Value
            if(!$candidate){continue}
            $k=$candidate -replace '\s',''
            foreach($canonical in $topics.Keys){if(($canonical -replace '\s','') -ceq $k){$candidate=[string]$canonical;break}}
            if($hits.Add($k)){SDLC-Increment $map $candidate 'explicit'}
            elseif($map.ContainsKey($k)){$map[$k].SourceKind='explicit';$map[$k].Title=$candidate}
            $a=[int]$m.Groups['article'].Value;$b=[int]$m.Groups['branch'].Value;$h=[int]$m.Groups['paragraph'].Value
            $refKey="$k|$a|$b|$h"
            if($Location -and !$seenRefs.ContainsKey($refKey) -and $refs.Count -lt 200){
                $seenRefs[$refKey]=$true
                $refs.Add([pscustomobject]@{Key=$k;Article=$a;Branch=$b;Paragraph=$h;Location=(SL-SafeText $Location 140)})
            }
        }
        foreach($t in $topics.Keys){
            if($Line -match $topics[$t] -and $hits.Add(([string]$t -replace '\s',''))){SDLC-Increment $map $t 'topic'}
        }
    }
    $scope=@{LinesRead=0;Capped=$false;Partial=$false}
    try{
        $null=E-OriginalPath $Project.Path $Doc
        if($Doc.Ext -ceq '.pdf' -or (HPAR-IsHancom $Doc)){
            foreach($pg in @(ADT-CollectPdfRows $Project @($Doc))){
                if([string]$pg.DocId -cne [string]$Doc.Id){continue}
                $loaded='pdf_local_text'
                if($pg.Partial){$scope.Partial=$true}
                foreach($line in @($pg.Lines)){& $scan $line $(if([int]$pg.Page -gt 0){'PDF '+$pg.Page+'쪽'});if($scope.LinesRead -gt 100000){break}}
                if($scope.LinesRead -gt 100000){break}
            }
        }
        if($loaded -ceq 'unavailable' -and $Doc.CacheSha -cmatch '^[a-f0-9]{64}$'){
            $parts=@(E-Parts $Project.Path $Doc)
            if($parts.Count){$loaded='local_excerpt_cache'}
            foreach($p in $parts){
                foreach($line in ([string]$p.Text -split '\r?\n')){& $scan $line ([string]$p.Location);if($scope.LinesRead -gt 100000){break}}
                if($scope.LinesRead -gt 100000){break}
            }
        }
    }catch{$loaded=if($scope.LinesRead){'partial_extraction'}else{'unavailable'}}
    [pscustomobject]@{Doc=$Doc;ExtractedLines=[Math]::Min(100000,[int]$scope.LinesRead);Coverage=$(if($scope.Capped){$loaded+'_bounded'}elseif($scope.Partial){'partial_'+$loaded}else{$loaded});Citations=$refs.ToArray()
        Titles=@($map.Values|Sort-Object @{Expression={if($_.SourceKind -ceq 'explicit'){0}else{1}}},@{Expression='Occurrences';Descending=$true},Title)}
}
function SDLC-Analyze($Project,$Docs,[string]$Oc,[string]$Route){
    $clock=[Diagnostics.Stopwatch]::StartNew();$asOf=Get-ArtCraftKoreaDay;$official=@{};$articleMemo=@{};$requests=0;$cutoff=$false
    foreach($doc in @($Docs)){
        $p=SDLC-Scan $Project $doc
        $rows=[Collections.Generic.List[object]]::new();$attempted=0;$failed=0;$unverified=0
        foreach($t in @($p.Titles|Select-Object -First 12)){
            $e=$null
            if($Route -ceq 'work-only'){$status='local_only'}
            elseif(!$Oc){$status='not_connected'}
            else{
                if(!$official.ContainsKey($t.Key) -and $requests -lt 18 -and $clock.Elapsed.TotalSeconds -lt 38 -and !$cutoff){
                    $requests++
                    try{
                        $raw=SL-OfficialEdition $t.Title $asOf $Oc
                        $status='edition_unresolved'
                        if($raw -and ($raw.Title -replace '\s','') -ceq $t.Key -and [string]$raw.Mst -cmatch '^[1-9][0-9]{0,10}$' -and [string]$raw.Effective -cmatch '^\d{8}$'){
                            $e=$raw;$status='verified_candidate'
                        }
                    }catch{
                        $status='unavailable'
                        if($requests -ge 3 -and !@($official.Values|Where-Object Status -eq 'verified_candidate').Count){$cutoff=$true}
                    }
                    $official[$t.Key]=[pscustomobject]@{Status=$status;Edition=$e}
                }
                if($official.ContainsKey($t.Key)){
                    $z=$official[$t.Key];$status=$z.Status;$e=$z.Edition;$attempted++
                    if($status -ceq 'unavailable'){$failed++}
                    if($status -cne 'verified_candidate'){$unverified++}
                }else{$status='bounded'}
            }
            $rows.Add([pscustomobject]@{Title=$(if($e){$e.Title}else{$t.Title});Status=$status;Mst=[string]$e.Mst;Effective=[string]$e.Effective
                Url=$(if($e){'https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$e.Mst}else{''});SourceKind=$t.SourceKind;Occurrences=$t.Occurrences})
        }
        $citations=@(foreach($ref in @($p.Citations|Where-Object {$_}|Select-Object -First 4)){
            if(!$official.ContainsKey($ref.Key) -or $official[$ref.Key].Status -cne 'verified_candidate' -or $Route -ceq 'work-only' -or !$Oc){continue}
            $e=$official[$ref.Key].Edition;$articleKey=$e.Mst+'|'+$ref.Article+'|'+$ref.Branch
            if(!$articleMemo.ContainsKey($articleKey)){
                # Same bounded background pass; no per-item AI search or project text in requests.
                if($articleMemo.Count -ge 2 -or $clock.Elapsed.TotalSeconds -ge 30){continue}
                try{$articleMemo[$articleKey]=Find-ArtCraftLawArticle $e $ref.Article $ref.Branch $Oc}
                catch{$articleMemo[$articleKey]=@{Status='lookup_failed'}}
            }
            $proof=$articleMemo[$articleKey]
            if($proof.Status -cne 'verified' -or !$proof.Text){continue}
            if($ref.Paragraph){
                $paragraphs=@($proof.Unit.SelectNodes('./*[local-name()="항"]')|Where-Object {
                    (SL-ParagraphNumber (Get-ArtCraftLawField $_ '항번호')) -eq $ref.Paragraph -and (Get-ArtCraftLawField $_ '항내용')
                })
                if($paragraphs.Count -ne 1){continue}
            }
            [pscustomobject]@{Title=$e.Title;Mst=$e.Mst;Effective=$e.Effective;Article=$ref.Article;Branch=$ref.Branch;Paragraph=$ref.Paragraph;Location=$ref.Location;Status='verified'}
        })
        $total=@($p.Titles).Count
        $state=if(!$p.ExtractedLines){'empty'}elseif($Route -ceq 'work-only'){'local_only'}elseif(!$Oc){'no_oc'}elseif(!$total){'no_candidates'}
            elseif($attempted -gt 0 -and $failed -eq $attempted){'failed'}
            elseif($attempted -lt $total -or $unverified -or $p.Coverage -match '_bounded|^partial'){'partial'}
            else{'verified_candidates'}
        [pscustomobject]@{DocId=$doc.Id;DocSha=$doc.Sha;DocName=$doc.Name;State=$state;Total=$total;Attempted=$attempted
            ExtractedLines=$p.ExtractedLines;Coverage=$p.Coverage;Candidates=$rows.ToArray();Citations=$citations}
    }
}
function SDLC-Report($Project,$Result,[string]$Checked){
    $rel='연관법령/법령후보-'+$Result.DocId+'-'+$Result.DocSha+'.md'
    $p=Join-Path $Project.Path $rel;AD-AssertLocal $p
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p))
    $caption=SL-MdText ([string]$Result.DocName) 140
    $state=switch -Exact ($Result.State){
        verified_candidates{'현행 법령 판본 확인';break}
        partial{'일부 후보만 확인 (미조회·판본 미확인·추출 범위 제한 가능)';break}
        failed{'법제처 연결 실패 또는 조회 실패';break}
        no_oc{'법제처 OC 미설정: 로컬 후보만 표시';break}
        local_only{'로컬 준비: 외부 조회 안 함';break}
        no_candidates{'읽은 범위에 문서 후보가 없었음 (해당 법령이 없다는 뜻 아님)';break}
        default{'읽을 수 있는 시방서 추출 내용 없음'}
    }
    $lines=@(
        '# 시방서 관련 법령 후보'
        ''
        ('- 자료: '+$caption)
        ('- 원본 SHA-256: '+$Result.DocSha)
        ('- 조회 기록 시각 (UTC): '+$Checked)
        ('- 결과: '+$state)
        ('- 조회한 후보: '+$Result.Attempted+' / 로컬 후보 '+$Result.Total+'개')
        ('- 읽은 로컬 추출 줄: '+$Result.ExtractedLines+' ('+$Result.Coverage+')')
        '- 현행 판본을 확인한 후보이며, 조문 원문·공사 적용·적합성은 판정하지 않습니다. 누락·스캔 영역·경과 규정은 별도 확인이 필요합니다.'
        ''
        '## 후보 목록'
    )
    foreach($x in @($Result.Candidates)){
        $t=SL-MdText ([string]$x.Title) 100
        $hint=if($x.SourceKind -ceq 'explicit'){'문서 명시 인용'}else{'문서 주제 후보'}
        if($x.Status -ceq 'verified_candidate' -and (SL-IsOfficialLink $x.Url)){
            $lines+=('- ['+$t+']('+$x.Url+') · 시행 '+$x.Effective+' · '+$hint+' · 조문 미확인')
        }else{$lines+=('- '+$t+' · '+$hint+' · 공식 판본 미확인')}
    }
    if(!@($Result.Candidates).Count){$lines+='- 표시할 후보 없음.'}
    $tmp=$p+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllLines($tmp,[string[]]$lines,[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($p)){[IO.File]::Replace($tmp,$p,[NullString]::Value)}else{[IO.File]::Move($tmp,$p)}
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    $rel
}
function SDLC-Commit($Project,[string]$RunId,$Result){
    if(!(SDLC-Identity ([string]$Result.DocId) ([string]$Result.DocSha)) -or $RunId -cnotmatch '^[a-f0-9]{12}$'){throw 'LAW_CACHE_SCOPE'}
    $db=AD-ProjectDb $Project;SDLC-Schema $db
    $id=AD-Literal ([string]$Result.DocId);$sha=AD-Literal ([string]$Result.DocSha);$run=AD-Literal $RunId
    $checked=[DateTimeOffset]::UtcNow.ToString('o')
    $rel=if($Result.State -cne 'pending'){SDLC-Report $Project $Result $checked}else{''}
    $body=[Text.StringBuilder]::new()
    foreach($sql in 'BEGIN IMMEDIATE;',("DELETE FROM ac_spec_document_law_citation WHERE doc_id=$id AND doc_sha=$sha;"),("DELETE FROM ac_spec_document_law_candidate WHERE doc_id=$id AND doc_sha=$sha;"),
        ("DELETE FROM ac_spec_document_law WHERE doc_id=$id AND doc_sha=$sha;")){
        [void]$body.AppendLine($sql)
    }
    [void]$body.AppendLine("INSERT INTO ac_spec_document_law VALUES($id,$sha,$run,$(AD-Literal $Result.State),$(AD-Literal $checked),$(AD-Literal $rel),$([int]$Result.Total),$([int]$Result.Attempted),$([int]$Result.ExtractedLines),$(AD-Literal $Result.Coverage));")
    $i=0
    foreach($c in @($Result.Candidates)){
        $i++
        [void]$body.AppendLine("INSERT INTO ac_spec_document_law_candidate VALUES($id,$sha,$i,$(AD-Literal $c.Title),$(AD-Literal $c.Mst),$(AD-Literal $c.Effective),$(AD-Literal $c.Url),$(AD-Literal $c.Status),$(AD-Literal $c.SourceKind),$([int]$c.Occurrences));")
    }
    $i=0
    foreach($c in @($Result.Citations|Where-Object {$_})){
        $i++
        [void]$body.AppendLine("INSERT INTO ac_spec_document_law_citation VALUES($id,$sha,$i,$(AD-Literal $c.Title),$(AD-Literal $c.Mst),$(AD-Literal $c.Effective),$([int]$c.Article),$([int]$c.Branch),$([int]$c.Paragraph),$(AD-Literal $c.Location),$(AD-Literal $c.Status));")
    }
    [void]$body.AppendLine('COMMIT;');AD-Exec $db $body.ToString()
}
function SDLC-Cancel {
    $j=$script:sdlcJob
    if(!$j){return}
    $script:sdlcJob=$null
    try{$j.Timer.Stop();$j.Timer.Dispose()}catch{}
    try{if(!$j.Handle.IsCompleted){[void]$j.Pipe.BeginStop($null,$null) }else{$j.Pipe.Dispose()}}catch{}
}
function SDLC-Current($Run,$Result){
    if(!(UR-Same $Run)){return $false}
    $hit=@($script:catalog|Where-Object {$_.Case -ceq $Run.Case -and $_.Id -ceq $Result.DocId -and $_.Sha -ceq $Result.DocSha})
    if($hit.Count -ne 1){return $false}
    try{$path=E-OriginalPath $script:managedProject.Path $hit[0];(Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $Result.DocSha}catch{$false}
}
function SDLC-Tick {
    $j=$script:sdlcJob
    if(!$j){return}
    if(!(UR-Same $j.Run)){SDLC-Cancel;return}
    if(!$j.Handle.IsCompleted -and $j.Clock.Elapsed.TotalSeconds -le 70){return}
    $results=@()
    if($j.Handle.IsCompleted){
        try{$results=@($j.Pipe.EndInvoke($j.Handle))}catch{}
    }
    $read=0;$problem=0
    try{
        foreach($d in $j.Docs){
            $r=@($results|Where-Object {$_.DocId -ceq $d.Id -and $_.DocSha -ceq $d.Sha})
            if($r.Count -ne 1){$r=@([pscustomobject]@{DocId=$d.Id;DocSha=$d.Sha;DocName=$d.Name;State='failed';Total=0;Attempted=0;Coverage='run_failed';ExtractedLines=0;Candidates=@()})}
            if(SDLC-Current $j.Run $r[0]){
                try{
                    $old=SDLC-Read $script:managedProject $d.Id $d.Sha
                    if($r[0].State -notin 'local_only','no_oc','failed','empty' -or $old.State -notin 'verified_candidates','partial'){
                        SDLC-Commit $script:managedProject $j.Run.DiagId $r[0]
                    }
                    if($r[0].State -cin 'verified_candidates','no_candidates'){$read++}
                    elseif($r[0].State -ceq 'partial'){$read++;$problem++}
                    else{$problem++}
                }catch{$problem++;Write-ArtCraftDiagnostic Law document_law_cache_write_failed $j.Run.DiagId}
            }else{$problem++}
        }
        if(Get-Command PRST-Queue -ErrorAction SilentlyContinue){PRST-Queue -Force}
    }finally{
        UP-Set $j.Run Law $(if(!$problem){'ok'}elseif($read){'partial'}else{'failed'}) $(if($problem){'법령 후보를 확인하지 못한 자료가 있어요.'}else{'시방서 전체에서 법령 후보를 확인했어요.'})
        SDLC-Cancel
    }
}
function SDLC-Start($Run,[string]$Oc){
    if(!(UR-Same $Run)){return}
    $p=$script:managedProject
    $tags=Get-ArtCraftIntakeTagMap $p
    $docs=@($Run.ReviewDocs|Where-Object {(SDLC-Identity ([string]$_.Id) ([string]$_.Sha)) -and (SR-IsSpec $p $_ $tags)}|Sort-Object Id -Unique)
    if(!$docs.Count){UP-Set $Run Law skipped '법령 후보를 조회할 시방서가 없어요.';return}
    if($Run.Route -ceq 'work-only' -or !$Oc){UP-Set $Run Law skipped $(if($Run.Route -ceq 'work-only'){'로컬만 선택했어요.'}else{'법제처 OC가 설정되지 않았어요.'})}
    else{UP-Set $Run Law running '시방서의 법령 후보를 확인하는 중'}
    SDLC-Cancel
    $pipe=[PowerShell]::Create()
    try{
        foreach($d in $docs){
            $saved=SDLC-Read $p $d.Id $d.Sha
            if($saved.State -notin 'empty','pending','failed','stale'){continue}
            SDLC-Commit $p $Run.DiagId ([pscustomobject]@{DocId=$d.Id;DocSha=$d.Sha;State='pending';Candidates=@()})
        }
        $work={param($Main,$P,$Docs,$Oc,$Route)
            $ErrorActionPreference='Stop'
            . $Main -CoreOnly
            SDLC-Analyze $P $Docs $Oc $Route
        }
        [void]$pipe.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($p).AddArgument($docs).AddArgument($Oc).AddArgument([string]$Run.Route)
        $tm=[Windows.Forms.Timer]::new();$tm.Interval=400;$tm.Add_Tick({SDLC-Tick})
        $script:sdlcJob=[pscustomobject]@{Run=$Run;Docs=$docs;Pipe=$pipe;Handle=$pipe.BeginInvoke();Timer=$tm;Clock=[Diagnostics.Stopwatch]::StartNew()}
        $tm.Start()
    }catch{
        try{$pipe.Dispose()}catch{}
        UP-Set $Run Law failed '법령 후보 조회를 시작하지 못했어요.'
        Write-ArtCraftDiagnostic Law document_law_cache_start_failed $Run.DiagId
    }
}
