
#Requires -Version 5.1
function SDQ-Ids([string]$Text){
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($m in [regex]::Matches($Text,'(?i)(?<![A-Z0-9])(?:[A-Z]{1,9}[-_][0-9]{1,5}(?:[-_][A-Z0-9]{1,6})*|(?:MDF|IDF|TPS|EPS|CAM|RACK)[ ]?[0-9]{1,5})(?![A-Z0-9])')){
        $s=$m.Value.ToUpperInvariant() -replace '[_ ]','-'
        if($s -notmatch '^(?:KCS|KS)-' -and $seen.Add($s)){$s}
        if($seen.Count -ge 24){break}
    }
}

# Curated drawing vocabulary, not a declaration that the referenced design is compliant.
# Latin boundaries use A-Z/0-9 so CCTV설비 matches, but identifiers inside words do not.
function SDQ-AliasCatalog {
    if($script:SDQAliasRx){return $script:SDQAliasRx}
    $rows=[ordered]@{
        video='CCTV|감시\s*카메라|감시\s*영상|영상\s*(?:감시|보안)(?:\s*설비)?|security\s*camera|surveillance\s*camera'
        recording='녹화\s*(?:장비|장치|기|서버)|영상\s*저장\s*(?:장치|서버)|NVR|DVR|video\s*recorder'
        coreframe='MDF|주\s*배선반|주\s*단자함|main\s*distribution\s*frame'
        interframe='IDF|중간\s*배선반|층\s*배선반|층\s*단자함|intermediate\s*distribution\s*frame'
        lowoutlet='RJ[- ]?45|정보\s*콘센트|통신\s*아웃렛|통신\s*단자구|정보\s*인출구|정보\s*아울렛|data\s*outlet|telecom\s*outlet'
        copper='UTP|SFTP|FUTP|CAT\.?\s*[5-8](?:E|A)?|꼬임선|연선\s*케이블|twisted\s*pair'
        fiber='광\s*(?:섬유\s*)?(?:케이블|분배함|인출구|접속함)|광\s*(?:단자함|패치\s*코드)|광섬유|optical\s*fiber|fib(?:er|re)\s*(?:optic|cable)|FDF'
        patch='patch\s*panel|패치\s*(?:패널|판넬)'
        tray='케이블\s*(?:트레이|래더)|CABLE\s*(?:TRAY|LADDER)|(?<!KEYBOARD )(?<!PAPER )(?<!TOOL )(?<!SERVING )TRAY|LADDER\s*RACK'
        conduit='전선\s*관|전선\s*배관|배선\s*배관|통신\s*배관|관로\s*(?:매설|인입)|합성\s*수지제?\s*가요\s*전선관|가요\s*전선관|CONDUIT|CD\s*[-_]?\s*(?:1[0-9]|2[0-9]|3[0-9])\s*C?|ELP(?:\s*관)?'
        manhole='맨\s*홀|핸드\s*홀|인입\s*맨홀|MANHOLE|HAND\s*HOLE'
        access='출입\s*(?:통제|제어)|카드\s*(?:리더|판독기)|전기\s*정\s*(?:잠금|도어)|ACCESS\s*CONTROL|CARD\s*READER'
        parking='주차\s*관제|차량\s*번호\s*인식|차량\s*차단기|PARKING\s*CONTROL'
        earth='접지(?:\s*(?:단자|설비|함|봉|선|저항|극|시험))?|보호\s*도체|등전위\s*본딩|GROUNDING|EARTHING|EARTH\s*BAR|BONDING\s*CONDUCTOR'
        ups='무\s*정전\s*전원(?:\s*장치)?|UPS|UNINTERRUPTIBLE\s*POWER'
        voice='방송\s*(?:설비|장비)|비상\s*방송|구내\s*방송|스피커|확성기|LOUD\s*SPEAKER|PUBLIC\s*ADDRESS'
        rack='네트워크\s*(?:장비\s*용\s*)?랙|장비\s*랙|통신\s*랙|서버\s*랙|19\s*인치\s*랙|RACK'
        shaft='EPS\s*실|TPS\s*실|통신\s*샤프트|전기\s*샤프트|EPS|TPS|RISER\s*SHAFT'
        panel='분전\s*반|배전\s*반|전력\s*패널|DISTRIBUTION\s*BOARD|PANELBOARD'
        lumin='조명\s*기구|등기구|매입\s*등|등\s*기구|LUMINAIRE|LIGHT\s*FIXTURE'
        emergency='유도\s*등|비상\s*조명|피난\s*유도|EXIT\s*SIGN|EMERGENCY\s*LIGHT'
        drainage='배수\s*펌프|집수정\s*펌프|SUMP\s*PUMP|DRAINAGE\s*PUMP'
        pipe='배수\s*관|오수\s*관|우수\s*관|통기\s*배관|DRAINAGE\s*PIPE|SEWER\s*PIPE|WASTE\s*PIPE|RAINWATER\s*PIPE'
        checkvalve='역류\s*방지\s*밸브|체크\s*밸브|역지\s*밸브|CHECK\s*VALVE|NON[- ]?RETURN\s*VALVE'
        damper='방화\s*댐퍼|FIRE\s*DAMPER'
        smoke='연기\s*감지기|광전식\s*감지기|SMOKE\s*DETECTOR'
        heat='열\s*감지기|정온식\s*감지기|차동식\s*감지기|HEAT\s*DETECTOR'
        sprinkler='스프링클러|살수\s*헤드|SPRINKLER'
        firestop='내화\s*(?:충전|채움)(?:\s*(?:구조|재))?|방화\s*구획\s*관통|FIRE\s*STOP(?:PING)?|FIRESTOP'
        firedoor='방화\s*문|FIRE\s*DOOR'
        waterproof='방수\s*(?:층|시트|막|재)|WATERPROOFING\s*(?:MEMBRANE|LAYER)|WATERPROOF\s*MEMBRANE'
        thermal='단열\s*(?:재|층|판)|THERMAL\s*INSULATION'
        expansion='신축\s*(?:이음|줄눈)|EXPANSION\s*JOINT'
        waterproofseal='수밀\s*실링|수팽창\s*지수재|지수\s*판|WATER\s*STOP'
        duct='급기\s*덕트|배기\s*덕트|공조\s*덕트|환기\s*덕트|AIR\s*DUCT|EXHAUST\s*DUCT|SUPPLY\s*DUCT'
    }
    $rx=@(foreach($key in $rows.Keys){'(?<'+$key+'>(?<![A-Z0-9])(?:'+$rows[$key]+')(?![A-Z0-9]))'}) -join '|'
    # Non-ASCII adjacent characters remain useful; prevent the wrappers from swallowing a meaningful ASCII identifier.
    $script:SDQAliasRx=[regex]::new($rx,[Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant -bor [Text.RegularExpressions.RegexOptions]::Compiled)
    $script:SDQAliasRx
}
function SDQ-AliasIds([string]$Text){
    if(!$Text){return}
    $rx=SDQ-AliasCatalog
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($m in $rx.Matches($Text)){
        foreach($g in $m.Groups){
            if(!$g.Success -or $g.Name -eq '0'){continue}
            if($seen.Add($g.Name)){$g.Name}
        }
    }
}
function SDQ-CleanHeading([string]$Text){
    (($Text -replace '^\s*(?:(?:제\s*)?\d+\s*[편장절조항]|[①-⑳]|\d+(?:\.\d+)*[.)]?\s+|[가나다라마바사아자차카타파하][.)]\s*)\s*','') -replace '^[\s·:;—–\-]+','').Trim()
}
function SDQ-Salient([string]$Text){
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $skip='^(?:일반|공통|공사|특기|설계|시방서|도면|규격|치수|재질|표준|기술|기준|시설|설비|자료|제출|작업|적용|설치|점검|검사|시험|성능|품질|확인|준수|포함|경우|이상|이하|초과|미만|대상|방법|조건|관리|절차|장비|사항|범위|위치|종류|규정|시방|시공|안전|내용|관련|결과|승인|확보|비교|시행|예비|사용|요구|의무|필수|제조사|담당자|관리자|굴착|공급|보호|장치|처리|기타|이는|한다|있다|없다|한다며|하여야|등으로|할것|기타사항|관리기준|설치기준|일반사항|공통사항|시공방법|품질관리|재료|일반사항|최종|이상의|the|and|for|with|shall|must|type|from|provide|general|common|notes|drawing|details|equipment|specification|standard|system)$'
    foreach($m in [regex]::Matches($Text,'[가-힣]{3,18}|(?i:[A-Z][A-Z0-9]{2,17})')){
        $v=$m.Value.ToLowerInvariant()
        if($v -match '^[가-힣]+$'){$v=$v -replace '(?:으로부터|에대하여|에서는|으로써|이라고|에서|으로|부터|까지|에는|에게|마다|보다|처럼|도록|까지|이며|이나|및|을|를|은|는|와|과|의|도)$',''}
        if($v.Length -lt 3 -or $v -match $skip -or $v -match '(?:한다|하다|하되|있도록|되어야|하여|않도록|바란다|한다는)$'){continue}
        if($seen.Add($v)){$v}
        if($seen.Count -ge 10){break}
    }
}
function SDQ-ScanPlain([string]$Text){
    $Text.Normalize([Text.NormalizationForm]::FormKC).ToLowerInvariant() -replace '\s+',''
}
function SDQ-Indicator([string]$Column,[string]$Value,[int]$Weight){
    "(CASE WHEN instr($Column, $(SDQ-Literal $Value)) > 0 THEN $Weight ELSE 0 END)"
}
function SDQ-Auto($Selection){
    if(!$Selection -or $Selection.Row.Depth -le 0){return}
    $label=SDQ-CleanHeading (([string]$Selection.Row.Label).Normalize([Text.NormalizationForm]::FormKC))
    $body=([string]$Selection.Row.Body).Normalize([Text.NormalizationForm]::FormKC)
    if($body.Length -gt 1500){$body=$body.Substring(0,1500)}
    $ids=@(SDQ-Ids ($label+' '+$body)|Select-Object -First 6)
    $aliases=@(SDQ-AliasIds ($label+' '+$body)|Select-Object -First 10)
    $fromLabel=@(SDQ-Salient $label)
    $hints=@(SDQ-Salient $body)
    $terms=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($value in $fromLabel){
        if($seen.Add($value)){$terms.Add([pscustomobject]@{Value=$value;Weight=8})}
        if($terms.Count -ge 5){break}
    }
    # Generic body words must corroborate a heading/body term, not qualify by themselves.
    foreach($value in $hints){
        if($terms.Count -ge 7){break}
        if($seen.Add($value)){$terms.Add([pscustomobject]@{Value=$value;Weight=5})}
    }
    $score=[Collections.Generic.List[string]]::new()
    foreach($id in $ids){$score.Add((SDQ-Indicator 'identifiers' ('|'+$id+'|') 110))}
    foreach($a in $aliases){$score.Add((SDQ-Indicator 'alias_ids' ('|'+$a+'|') 36))}
    $phrase=SDQ-ScanPlain $label
    # Long boilerplate headings, punctuation-only rows, and broad terms never become exact phrase fallbacks.
    if($fromLabel.Count -gt 0 -and $phrase.Length -ge 4 -and $phrase.Length -le 32 -and $label -notmatch '[\r\n]'){
        $score.Add((SDQ-Indicator 'search_text' $phrase 55))
    }
    foreach($t in $terms){
        if($t.Value -match '^[a-z][a-z0-9]+$'){
            $score.Add((SDQ-Indicator 'latin_tokens' ('|'+$t.Value+'|') $t.Weight))
        }else{
            $score.Add((SDQ-Indicator 'search_text' $t.Value $t.Weight))
        }
    }
    if(!$score.Count){return 'SELECT stable_key FROM drawings WHERE 0'}
    'SELECT stable_key FROM (SELECT stable_key, '+($score -join '+')+' AS candidate_score FROM drawings) WHERE candidate_score >= 13 ORDER BY candidate_score DESC, stable_key'
}

function SDQ-Validate([string]$Sql){
    $s=$Sql.Trim()
    if(!$s -or $s.Length -gt 3000 -or $s -notmatch '^(?i:SELECT)\b' -or $s -match '[\x00-\x08\x0b\x0c\x0e-\x1f]'){throw 'SELECT 한 문장만 입력하세요.'}
    if($s.EndsWith(';')){$s=$s.Substring(0,$s.Length-1).TrimEnd()}
    $tokens=[regex]::Replace($s, '''(?:[^'']|'''')*''|"(?:[^"]|"")*"|\x60(?:[^\x60]|\x60\x60)*\x60|\[[^]\r\n]*\]', ' ')
    if($tokens -match '[;''"\x60\[\]]|--|/\*|\*/|(?m)^\s*\.' -or
       $tokens -match '(?i)\b(?:attach|detach|pragma|vacuum|delete|insert|update|replace|drop|alter|create|reindex|analyze|load_extension|readfile|writefile|edit|eval|fts3_tokenizer|printf|format|zeroblob|randomblob)\b\s*(?:\(|\s|$)'){
        throw 'SELECT 한 문장만 사용할 수 있어요. 외부 파일·확장 기능은 지원하지 않습니다.'
    }
    $s
}
function SDQ-Literal([string]$Text){
    if($Text.Length -gt 2500){$Text=$Text.Substring(0,2500)}
    AD-Literal ($Text.Replace([string][char]0,''))
}
function SDQ-Projection($Snapshot){
    $init=[Text.StringBuilder]::new()
    [void]$init.AppendLine('CREATE TABLE drawings(stable_key TEXT PRIMARY KEY, drawing TEXT, floor TEXT, layout TEXT, category TEXT, label TEXT, source_text TEXT, legend TEXT, handle TEXT, identifiers TEXT, search_text TEXT, layer TEXT, alias_ids TEXT, latin_tokens TEXT);')
    [void]$init.AppendLine('BEGIN;')
    $lookup=@{}
    $aliasCache=@{}
    foreach($e in @($Snapshot.Entries)){
        if($e.StableKey -cnotmatch '^AT[a-f0-9]{64}$' -or $lookup.ContainsKey([string]$e.StableKey)){continue}
        $lookup[[string]$e.StableKey]=$e
        $match=ADL-Placement $e
        $legendLabel=if($match){$match.Caption}else{$e.LegendLabel}
        $h=([string]$e.SourceText+' '+[string]$e.Label+' '+[string]$legendLabel).Normalize([Text.NormalizationForm]::FormKC)
        $h=[string]$e.SourceText
        if($e.Label -and [string]$e.Label -cne $h){$h+=' '+[string]$e.Label}
        if($e.LegendLabel -and [string]$e.LegendLabel -cne $h){$h+=' '+[string]$e.LegendLabel}
        $h=$h.Normalize([Text.NormalizationForm]::FormKC)
        $id='|'+(@(SDQ-Ids $h) -join '|')+'|'
        $plain=SDQ-ScanPlain $h
        # Include visible text and explicit drawing metadata, but not the drawing name or neighboring objects.
        $aliash=$h+' '+[string]$e.Layer
        if($aliasCache.ContainsKey($aliash)){$aliases=$aliasCache[$aliash]}else{
            $aliases='|'+(@(SDQ-AliasIds $aliash) -join '|')+'|'
            if($aliasCache.Count -lt 4096){$aliasCache[$aliash]=$aliases}
        }
        $latin='|'+((@([regex]::Matches($h,'(?i)[A-Z][A-Z0-9]{1,21}') | ForEach-Object {$_.Value.ToLowerInvariant()})|Select-Object -Unique) -join '|')+'|'
        $cols=@($e.StableKey,$e.DrawingName,(DT-FloorGroup $e),$e.Layout,$e.Category,$e.Label,$e.SourceText,$legendLabel,$e.Handle,$id,$plain,$e.Layer,$aliases,$latin)
        [void]$init.AppendLine('INSERT INTO drawings VALUES('+(@($cols|ForEach-Object {SDQ-Literal ([string]$_)}) -join ',')+');')
    }
    [void]$init.AppendLine('COMMIT;')
    [pscustomobject]@{Sql=$init.ToString();Lookup=$lookup;Count=$lookup.Count}
}
function SDQ-Run($Projection,[string]$Query) {
    $sql=SDQ-Validate $Query
    $db=Join-Path $script:ADBase $(if($script:ADWindows){'sqlite3.exe'}else{'sqlite3'})
    if($script:ADWindows -and !(Test-ArtCraftPublicPe $db)){throw '공식 SQLite CLI를 받아 database/sqlite3.exe에 넣어 주세요.'}
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$db;$psi.Arguments='-batch -bail -json -safe -init '+$(if($script:ADWindows){'NUL'}else{'/dev/null'})+' :memory:'
    $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.RedirectStandardInput=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    $psi.StandardOutputEncoding=$script:ADUtf8;$psi.StandardErrorEncoding=[Text.Encoding]::UTF8
    $p=[Diagnostics.Process]::new();$p.StartInfo=$psi
    try{
        if(!$p.Start()){throw 'SQLite를 실행하지 못했어요.'}
        $out=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
        $w=[IO.StreamWriter]::new($p.StandardInput.BaseStream,$script:ADUtf8,65536,$true)
        $w.WriteLine('.limit length 65536');$w.WriteLine('.limit column 64');$w.WriteLine('.limit expr_depth 80')
        $w.WriteLine($Projection.Sql)
        $w.WriteLine('PRAGMA query_only=ON;')
        # Return just validated keys, not every cell a custom SELECT might produce.
        # The DISTINCT + membership check bound output to this local snapshot, without a 101-row cutoff.
        $w.WriteLine('.mode list')
        $w.WriteLine('.print __DRAWINGS_KEYS__')
        $w.WriteLine("SELECT DISTINCT q.stable_key FROM ("+$sql+") AS q WHERE EXISTS (SELECT 1 FROM drawings AS d WHERE d.stable_key=q.stable_key);")
        $w.Close();$p.StandardInput.Close()
        if(!$p.WaitForExit(3500)){throw '검색 시간이 초과됐어요. 조건을 줄여 주세요.'}
        if(!$out.Wait(2000) -or !$err.Wait(2000)){throw 'SQLite 결과를 읽지 못했어요.'}
        if($p.ExitCode){
            if([string]$err.Result -match 'no such column: q\.stable_key'){
                throw '트리에 표시하려면 SELECT 결과에 stable_key 열을 포함하세요.'
            }
            throw '실행할 수 없는 SELECT예요. drawings 테이블과 열 이름, 문법을 확인해 주세요.'
        }
        $value=[string]$out.Result
        $anchor='__DRAWINGS_KEYS__'
        $at=$value.IndexOf($anchor,[StringComparison]::Ordinal)
        $max=[Math]::Max(1024L,[long]$Projection.Count*70L+256L)
        if($at -lt 0 -or $value.Length -gt $max){throw '쿼리 결과가 올바르지 않아요.'}
        $keys=New-Object IO.StringReader($value.Substring($at+$anchor.Length))
        try {
            while($null -ne ($line=$keys.ReadLine())){
                if(!$line){continue}
                if($line -cnotmatch '^AT[a-f0-9]{64}$' -or !$Projection.Lookup.ContainsKey($line)){throw '도면 색인에 없는 검색 결과입니다.'}
                [pscustomobject]@{stable_key=$line}
            }
        }finally{$keys.Dispose()}
    }finally{
        try{if(!$p.HasExited){$p.Kill();[void]$p.WaitForExit(1000)}}catch{}
        $p.Dispose()
    }
}
