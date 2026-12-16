
#Requires -Version 5.1
# Only evidence already extracted from current project drawings is searched.
function SD-Rule($Selection) {
    if(!$Selection -or !$Selection.Row){return}
    $r=$Selection.Row
    if($r.Depth -le 0){return}
    $text=([string]$r.Label+' '+[string]$r.Body).Normalize([Text.NormalizationForm]::FormKC)
    $specific=[Collections.Generic.List[string]]::new()
    foreach($m in [regex]::Matches($text,'(?i)(?<![A-Z0-9])(?:[A-Z]{1,9}[-_][0-9]{1,5}(?:[-_][A-Z0-9]{1,6})*|(?:MDF|IDF|TPS|EPS|CAM|RACK)[ ]?[0-9]{1,5})(?![A-Z0-9])')){
        $id=$m.Value.ToUpperInvariant()
        if($id -notmatch '^(?:KCS|KS)[-_]' -and !$specific.Contains($id) -and $specific.Count -lt 10){$specific.Add($id)}
    }
    if($specific.Count){
        $rx=@(foreach($id in $specific){
            $p=@($id -split '[-_\s]+'|ForEach-Object {[regex]::Escape($_)}) -join '[-_ ]?'
            '(?<![A-Z0-9-])'+$p+'(?![A-Z0-9-])'
        }) -join '|'
        return [pscustomobject]@{Reason=('같은 식별자 · '+($specific.ToArray() -join ', '));Pattern=$rx}
    }
    $term=$null
    foreach($row in @(
        @('영상 녹화장비','녹화\s*(?:장비|장치|기)|(?<![A-Z0-9])(?:NVR|DVR)(?![A-Z0-9])'),
        @('CCTV','(?<![A-Z0-9])CCTV(?![A-Z0-9])|감시\s*카메라'),
        @('주배선반','(?<![A-Z0-9])MDF(?![A-Z0-9])|주\s*배선반'),
        @('중간배선반','(?<![A-Z0-9])IDF(?![A-Z0-9])|중간\s*배선반'),
        @('패치 패널','\bpatch\s*panel\b|패치\s*(?:패널|판넬)'),
        @('광케이블','광\s*(?:섬유\s*)?케이블|(?:optical|fiber)\s*cable'),
        @('케이블 트레이','케이블\s*트레이|\bcable\s*tray\b'),
        @('주차관제','주차\s*관제'),
        @('출입통제','출입\s*통제|출입\s*제어'),
        @('접지','접지\s*(?:단자|설비|함)|\bgrounding\b'),
        @('배수펌프','배수\s*펌프'),
        @('방화댐퍼','방화\s*댐퍼|\bfire\s*damper\b')
    )){
        if($text -match $row[1]){$term=$row;break}
    }
    if($term){return [pscustomobject]@{Reason=('관련 설비 · '+$term[0]);Pattern=$term[1]}}
    $label=(([string]$r.Label -replace '^(?:(?:제\s*)?\d+\s*[장절]|\d+(?:\.\d+)*\.?|[가나다라마바사아자차카타파하]\.)\s*','') -replace '\s+',' ').Trim()
    if($label.Length -ge 5 -and $label.Length -le 45 -and $label -notmatch '^(일반|공사|공통|적용|관련|정의|참조|자재|시공|시험|검사|품질|안전|목차|제출|승인|검토)\s*(?:사항|범위|기준|방법|관리|서류|절차|및.*)?$'){
        return [pscustomobject]@{Reason='같은 제목 문구';Pattern=[regex]::Escape($label)}
    }
}
function SD-Candidates($Selection,$Snapshot){
    $rule=SD-Rule $Selection
    if(!$rule -or !$Snapshot){return}
    $re=[regex]::new($rule.Pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant)
    foreach($item in @($Snapshot.Entries)){
        $hay=([string]$item.SourceText+' '+[string]$item.Label+' '+[string]$item.LegendLabel).Normalize([Text.NormalizationForm]::FormKC)
        if(!$re.IsMatch($hay)){continue}
        [pscustomobject]@{Entry=$item;Reason=$rule.Reason}
    }
}
function SD-ApplyDrawingQuery {
    SD-Select
}
function SD-IsLawMode($u){
    [bool]($u -and $u.LawSelection)
}
function SD-RefreshRightAction($u,$Tag){
    if(!$u -or !$u.CadGo){return}
    if(SD-IsLawMode $u){
        $u.CadGo.Text='법령 원문 열기'
        $u.CadGo.Enabled=[bool]($Tag -and $Tag.LawCandidate -and $Tag.LawCandidate.CanOpen -and (SL-IsOfficialLink ([string]$Tag.LawCandidate.Url)))
    }else{
        $u.CadGo.Text='도면 위치로 이동'
        $u.CadGo.Enabled=[bool]($Tag -and $Tag.Entry -and $Tag.Entry.CanFocus)
    }
}
function SD-OpenLawCandidate($Candidate,$u){
    if(!$Candidate -or !$u -or !(DT-SameProject $u.Project)){return}
    if(!$Candidate.CanOpen -or !(SL-IsOfficialLink ([string]$Candidate.Url))){
        $u.CadInfo.Text='법제처 원문을 확인하지 못한 후보입니다.';return
    }
    if([string]$Candidate.Case -cne (Current-Case) -or @($script:catalog|Where-Object {$_.Case -ceq $Candidate.Case -and $_.Id -ceq $Candidate.DocId -and $_.Sha -ceq $Candidate.DocSha}).Count -ne 1){
        $u.CadInfo.Text='시방서의 개정이 바뀌었어요. 목차를 다시 읽어 주세요.';return
    }
    try{Open-LawBrowser ([string]$Candidate.Url)}catch{$u.CadInfo.Text='법제처 페이지를 열지 못했어요.'}
}
function SD-ShowLawCandidates($u){
    $t=$u.LawSelection
    $rows=@($t.LawCandidates | Where-Object {$_})
    $n=0;$preferred=$null
    foreach($c in $rows){
        $verified=($c.CanOpen -and (SL-IsOfficialLink ([string]$c.Url)))
        if($verified){$n++}
        $title=[string]$c.Label+$(if(!$verified){' · 미확인'}elseif(!$c.Verified){' · 판본만 확인'})
        $node=$u.CadTree.Nodes.Add($title)
        $node.Tag=[pscustomobject]@{LawCandidate=$c}
        $node.ForeColor=if($verified){[Drawing.Color]::RoyalBlue}else{[Drawing.Color]::DimGray}
        $node.ToolTipText=(Format-ArtCraftToolTip $((@($c.Notice,$c.Reason)|Where-Object {$_}) -join ' · '))
        if([object]::ReferenceEquals($t.LawCandidate,$c) -or (!$preferred -and $verified)){$preferred=$node}
    }
    $u.CadInfo.Text=if($rows.Count){'법령 후보 '+$rows.Count+'개 · 원문 열기 '+$n+'개'+$(if(!$n){' (미확인)'}else{''})}else{'이 요구사항의 관련 법령 후보가 없어요.'}
    if($preferred){$u.CadTree.SelectedNode=$preferred}
    SD-RefreshRightAction $u $u.CadTree.SelectedNode.Tag
}
function SD-FollowSpecSelection($Node=$null){
    $u=$script:stUi
    if(!$u -or !$u.CadQuery){return}
    if(!$Node){$Node=STQ-ActiveNode $u}
    $t=if($Node){$Node.Tag}
    if($u.ReviewBoard){STB-Select $u $t}
    $u.LawSelection=$null
    if($u.RightGuide){$u.RightGuide.Text='관련 도면 · 더블클릭 이동'}
    $u.AutoQuery=$true
    try{
        $r=if($t.Requirement){$t.Requirement}elseif($t.SectionAnchor){$t.LawScope}
        if($r){$t=[pscustomobject]@{Row=(ST-Row $r.Title 3 $r.Location $r.Quote)}}
        $u.CadQuery.Text=[string](SDQ-Auto $t)
    }finally{$u.AutoQuery=$false}
    SD-Select
}
function SD-ClassLabel([string]$Name){
    if(!$Name -or $Name.Length -gt 48 -or $Name -match '[\p{Cc}\p{Cf}<>\\/@]|://'){return}
    $value=$Name.Normalize([Text.NormalizationForm]::FormC).Trim() -replace '\s+',' '
    if($value -and $value -match '[\p{L}\p{N}]' -and $value -notin '미분류','분류 미확인','unknown','unclassified'){$value}
}
function SD-ReadAiClass($Project,$Snapshot){
    $map=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $r=[pscustomobject]@{Lookup=$map;State='empty'}
    if(!$Project -or !$Snapshot -or !$Snapshot.Entries.Count){return $r}
    try{
        $db=AD-ProjectDb $Project
        if(![IO.File]::Exists($db)){return $r}
        $null=AP-AssertPlain $db
        if(!@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_ai_cad_class' AND EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_tree_entry');" -ReadOnly).Count){return $r}
        # The classification table is only a projection: the current indexed row and
        # its verified drawing revision remain the authority for navigation targets.
        $cursor=''
        do{
            $sql="SELECT e.stable_key AS stable_key, e.ordinal AS ordinal, c.drawing_id AS drawing_id,
 c.source_sha AS source_sha, c.major AS major, c.middle AS middle, c.minor AS minor
 FROM ac_ai_cad_class AS c
 JOIN ac_tree_entry AS e ON e.stable_key=c.stable_key AND json_valid(e.content)
   AND c.drawing_id=json_extract(e.content,'$.DrawingId')
   AND c.source_sha=json_extract(e.content,'$.DrawingSha')
 WHERE e.stable_key > $(AD-Literal $cursor)
 ORDER BY e.stable_key LIMIT 600;"
            $rows=@(AD-Query $db $sql -ReadOnly)
            foreach($row in $rows){
                $key=[string]$row.stable_key
                if($key -cnotmatch '^AT[a-f0-9]{64}$' -or [string]$row.drawing_id -cnotmatch '^G[a-f0-9]{32}$' -or [string]$row.source_sha -cnotmatch '^[a-f0-9]{64}$'){continue}
                if($map.ContainsKey($key)){continue}
                $a=SD-ClassLabel $row.major;$b=SD-ClassLabel $row.middle;$c=SD-ClassLabel $row.minor
                if(!$a -or !$b -or !$c){continue}
                $map.Add($key,[pscustomobject]@{Major=$a;Middle=$b;Minor=$c;DrawingId=[string]$row.drawing_id;DrawingSha=[string]$row.source_sha})
            }
            if($rows.Count -lt 600){break}
            $next=[string]$rows[-1].stable_key
            if([string]::CompareOrdinal($next,$cursor) -le 0){throw 'AI_CLASS_PAGE_ORDER'}
            $cursor=$next
        }while($true)
        if($map.Count){$r.State='ready'}
    }catch{
        $map.Clear()
        $r.State='failed'
        Write-ArtCraftDiagnosticFailure Extract cad_ai_class_read_failed '-' $_
    }
    $r
}
function SD-AiClass($u){
    if(!$u -or !$u.Project -or !$u.CadSnapshot){return}
    $now=$script:sdAiClassCache
    if(!$now -or $now.ProjectId -cne $u.Project.Id -or $now.ProjectPath -ine $u.Project.Path -or
       ![object]::ReferenceEquals($now.Snapshot,$u.CadSnapshot)){
        $now=[pscustomobject]@{ProjectId=$u.Project.Id;ProjectPath=$u.Project.Path;Snapshot=$u.CadSnapshot;Data=(SD-ReadAiClass $u.Project $u.CadSnapshot)}
        $script:sdAiClassCache=$now
    }
    $now.Data
}
function SD-InvalidateAiClass {
    $script:sdAiClassCache=$null
    $u=$script:stUi
    if($u -and $tabs.SelectedTab -eq $u.Page -and (DT-SameProject $u.Project) -and !(SD-IsLawMode $u)){SD-Select}
}
function SD-ClassForHit($Hit,$Lookup){
    $e=$Hit.Entry
    if(!$e -or !$e.CanFocus -or $e.IsLegend -or $e.IsLegendHeading -or !$Lookup -or !$Lookup.ContainsKey([string]$e.StableKey)){return}
    $class=$Lookup[[string]$e.StableKey]
    if($class.DrawingId -ceq $e.DrawingId -and $class.DrawingSha -ceq $e.DrawingSha){$class}
}
function SD-AddAiLevel($Nodes,$Rows,[string]$Property,[string]$Kind){
    foreach($group in @($Rows|Group-Object {$_.AiClass.$Property}|Sort-Object Name)){
        SD-AddDrawingBranch $Nodes ($group.Name+' ('+$group.Count+')') $Kind $group.Group 0 $group.Count
    }
}
function SD-AddByDrawing($Nodes,$Rows){
    $byDrawing=[ordered]@{}
    foreach($hit in $Rows){
        $key=[string]$hit.Entry.DrawingId
        if(!$byDrawing.Contains($key)){$byDrawing[$key]=[Collections.Generic.List[object]]::new()}
        $byDrawing[$key].Add($hit)
    }
    foreach($group in $byDrawing.Values){
        SD-AddDrawingBranch $Nodes ([string]$group[0].Entry.DrawingName+' ('+$group.Count+')') 'drawing' $group 0 $group.Count
    }
}
function SD-AddBoundedDrawingLeaves($Nodes,$Tag){
    if($Tag.Count -gt 250){
        for($start=0;$start -lt $Tag.Count;$start+=250){
            $count=[Math]::Min(250,($Tag.Count-$start))
            SD-AddDrawingBranch $Nodes ('항목 '+($start+1)+'–'+($start+$count)+' / '+$Tag.Count) 'range' $Tag.Rows $start $count
        }
    }else{SD-AddDrawingLeaves $Nodes $Tag}
}
# These are display buckets only. They are not AI verdicts and never delete index rows.
$script:sdMetaCadType='(?i)(?:^|[^A-Z])(?:DIMENSION|DIM(?:ENSION)?[ _-]*(?:ALIGNED|LINEAR|RADIAL|DIAMETER|ANGULAR|ORDINATE)|LEADER|MLEADER|MULTILEADER|TABLE)(?:$|[^A-Z])'
$script:sdMetaTag='(?i)^(?:[ _-]*(?:TITLE|TITLE[ _-]*BLOCK|PROJECT(?:[ _-]*(?:NAME|NO|NUMBER|TITLE))?|SHEET(?:[ _-]*(?:NO|NUMBER|NAME|TITLE))?|DRAWING(?:[ _-]*(?:NO|NUMBER|NAME|TITLE))?|CHECKED[ _-]*BY|DRAWN[ _-]*BY|APPROVED[ _-]*BY|SCALE|DATE|REV(?:ISION)?|FLOOR(?:[ _-]*(?:NO|NAME|COUNT))?|LEVEL(?:[ _-]*(?:NO|NAME))?|층(?:번호|명|수)?|도면(?:명|번호)?|공사명|사업명|축척|날짜|개정(?:번호|일)?|작성자|감리자|설계자|승인자)[ _-]*)$'
$script:sdMetaBlock='(?i)(?:^|[ _./-])(?:TITLE[ _-]*(?:BLOCK)?|BORDER|FRAME|SCALE[ _-]*BAR|GRID(?:[ _-]*(?:LINE|TAG|MARK))?|NORTH[ _-]*(?:ARROW)?|REVISION(?:[ _-]*CLOUD)?|DIMENSION)(?:$|[ _./-])|도면틀|도곽|표제란|축척바|지시선'
$script:sdMetaText='(?i)^(?:%%[UO])?\s*(?:[0-9]+(?:[.,/ -][0-9]+)*(?:\s*(?:mm|cm|m|M2|㎡|Ø|ø|°))?|[Øø±]\s*[0-9]+(?:[.,][0-9]+)?|(?:지상|지하|B)?\s*\d{1,3}\s*(?:층|F)|RF|ROOF|옥상|(?:SCALE\s*[:=]?\s*)?1\s*:\s*\d+|[A-Z]{1,4}\s*[-_.]\s*\d{3,4}(?:\s*[-_.]\s*\d{1,3})?|(?:도면|공사|사업|설계)\s*(?:명|번호)\s*[:：]?.*|(?:축\s*척|도\s*면\s*(?:목록|일람)\s*표|범\s*례|기호\s*표|주기\s*사항|일반\s*사항|참고\s*사항|유의\s*사항|특기\s*사항|NOTE[S]?)\s*[:：]?.*)\s*$'
$script:sdMetaSection='(?i)(?:평\s*면\s*도|배\s*치\s*도|계\s*통\s*도|상\s*세\s*도|입\s*면\s*도|단\s*면\s*도|결\s*선\s*도|전\s*개\s*도|(?:FLOOR|SITE)\s+PLAN|(?:WIRING|BLOCK)\s+DIAGRAM|ELEVATION|SECTION\s+DETAIL)\s*[.)]?(?:%%[UO])?\s*$'
$script:sdObjectTag='(?i)(?:^|[ _-])(?:EQUIP(?:MENT)?|DEVICE|FIXTURE|ASSET|ROOM|PANEL|CIRCUIT|OUTLET|TERMINAL|UNIT|PART|MODEL|VALVE)(?:$|[ _-])|설비|기기|기구|장비|실번호|실명|단말|단자|회로|밸브|부품|모델'
$script:sdObjectText='(?i)(?<![a-z0-9])(?:IDF|MDF|FDF|ODF|CCTV|EPS|TPS|AP|WAP|LAN|CATV|UPS|PDU|AHU|FCU|VAV|MCC|VFD|PUMP|VALVE|HVAC|SPEAKER|DETECTOR|SENSOR|OUTLET|FIRE\s+ALARM)(?![a-z0-9])|(?:접속함|단자함|배선반|분전반|배전반|제어반|감시반|수신반|분배기|증폭기|랙|카메라|스피커|감지기|수신기|송신기|전등|조명기구|콘센트|스위치|밸브|펌프|공조기|환기팬|소화전|열교환기|덕트|트레이|배관|헤드|소화기|방화문|피난구|통신실|전기실|기계실|서버실|방재실|회의실|사무실|화장실|창고)'
function SD-RawCadMetadata($Entry){
    if(ADL-TableOriginal $Entry){return $true}
    if(!$Entry -or !$Entry.CanFocus -or $Entry.IsLegend -or $Entry.IsLegendHeading){return $true}
    if([string]$Entry.CadType -match $script:sdMetaCadType -or
       [string]$Entry.Tag -match $script:sdMetaTag -or
       [string]$Entry.Block -match $script:sdMetaBlock){return $true}
    if($Entry.Kind -ceq 'Block'){return $false}
    $label=[string]$Entry.SourceText
    if(!$label){$label=[string]$Entry.Label}
    $label=$label.Trim()
    if(!$label){return $true}
    if($label -match $script:sdMetaText -or $label -match $script:sdMetaSection){return $true}
    if($Entry.ViewTitle -and $label.Equals(([string]$Entry.ViewTitle).Trim(),[StringComparison]::OrdinalIgnoreCase)){return $true}
    return $false
}
function SD-HasObjectSignal($Entry){
    # A candidate is a locator for human review, not a statement that the text is a modelled object.
    if($Entry.LegendKey -and $Entry.LegendLabel){return $true}
    if($Entry.Kind -ceq 'Block'){
        $block=([string]$Entry.Block).Trim()
        return [bool]($block -and $block -notmatch '^\*|^[\d_.-]+$' -and $block -match '[\p{L}]')
    }
    if($Entry.Kind -ceq 'Attribute' -and [string]$Entry.Tag -match $script:sdObjectTag){return $true}
    if($Entry.Kind -cnotin 'Text','Attribute'){return $false}
    $label=([string]$Entry.SourceText).Trim()
    if(!$label){$label=([string]$Entry.Label).Trim()}
    # Reject notes, drawing references and values even if they mention equipment.
    if($label.Length -lt 2 -or $label.Length -gt 56 -or $label -match '[\r\n]|^\s*(?:[0-9]+[.)]|[*※])\s*|[.。;；]\s*$|(?:하여야|할\s*것|참조|현장\s*여건|적용\s*기준|설치\s*한다)'){return $false}
    return [bool]($label -match $script:sdObjectText)
}
function SD-PaintClassified($u,$Hits,[bool]$All,[string]$Tail){
    $classes=SD-AiClass $u
    $known=[Collections.Generic.List[object]]::new()
    $grounded=[Collections.Generic.List[object]]::new()
    $unclassified=[Collections.Generic.List[object]]::new()
    $raw=[Collections.Generic.List[object]]::new()
    foreach($hit in $Hits){
        $e=$hit.Entry
        $legend=ADL-Placement $e
        if($legend){$grounded.Add([pscustomobject]@{Entry=$e;Reason=$hit.Reason;Legend=$legend});continue}
        if(SD-RawCadMetadata $e){$raw.Add($hit);continue}
        $class=SD-ClassForHit $hit $classes.Lookup
        if($class){$known.Add([pscustomobject]@{Entry=$e;Reason=$hit.Reason;AiClass=$class})}
        elseif(SD-HasObjectSignal $e){$unclassified.Add($hit)}
        else{$raw.Add($hit)}
    }
    if($grounded.Count){
        SD-AddDrawingBranch $u.CadTree.Nodes ('범례 대응 기호 ({0:N0})' -f $grounded.Count) 'legend' $grounded 0 $grounded.Count
        $u.CadTree.Nodes[$u.CadTree.Nodes.Count-1].ToolTipText=(Format-ArtCraftToolTip $('같은 도면 개정본의 범례 표에 있는 동일 블록입니다. 도면상의 객체이며 실제 시공 확인은 아니에요.'))
    }
    if($known.Count){SD-AddAiLevel $u.CadTree.Nodes $known 'Major' 'ai-major'}
    if($unclassified.Count){
        SD-AddDrawingBranch $u.CadTree.Nodes ('분류 없는 객체 후보 ({0:N0})' -f $unclassified.Count) 'unclassified' $unclassified 0 $unclassified.Count
        $u.CadTree.Nodes[$u.CadTree.Nodes.Count-1].ToolTipText=(Format-ArtCraftToolTip $('기기 표기, 블록, 속성 등에서 찾은 후보예요. 실제 설비인지와 원본 위치는 항목을 열어 확인하세요.'))
    }
    if($raw.Count){
        $rawTitle=if($All){'기타 원본 펼치기 ({0:N0})'}else{'기타 원본 검색 결과 ({0:N0})'}
        SD-AddDrawingBranch $u.CadTree.Nodes ($rawTitle -f $raw.Count) 'raw' $raw 0 $raw.Count
        $u.CadTree.Nodes[$u.CadTree.Nodes.Count-1].ToolTipText=(Format-ArtCraftToolTip $('도면 제목, 범례, 주기, 치수, 그 외 원본 항목이에요. 분류 실패 건수에 넣지 않았어요. 펼치면 검색 범위 내 원본 항목을 도면별로 볼 수 있어요.'))
    }
    $scope=if($All){''}else{'검색 · '}
    $message='AI 분류 {0:N0} · 미분류 후보 {1:N0}' -f $known.Count,$unclassified.Count
    if($classes.State -ceq 'failed'){$message='AI 분류 읽기 실패 · 후보 {0:N0}' -f $unclassified.Count}
    if($grounded.Count){$message=('범례 {0:N0} · ' -f $grounded.Count)+$message}
    $u.CadInfo.Text=$scope+$message+$Tail
}
function SD-AddDrawingBranch($Nodes,[string]$Title,[string]$Kind,$Rows,[int]$Start,[int]$Count){
    $branch=$Nodes.Add($Title)
    $branch.Tag=[pscustomobject]@{SDGroup=$Kind;Rows=$Rows;Start=$Start;Count=$Count;Loaded=$false}
    # A placeholder supplies the native expansion affordance without creating detail nodes.
    [void]$branch.Nodes.Add('…')
}
function SD-ExpandDrawingBranch($Tree,$Node){
    $u=$script:stUi
    $tag=if($Node){$Node.Tag}
    if(!$u -or ![object]::ReferenceEquals($u.CadTree,$Tree) -or !(DT-SameProject $u.Project) -or
       (SD-IsLawMode $u) -or !$tag -or !$tag.SDGroup -or $tag.Loaded){return}
    $Tree.BeginUpdate()
    try{
        $Node.Nodes.Clear()
        switch -CaseSensitive ($tag.SDGroup){
            'ai-major' {SD-AddAiLevel $Node.Nodes $tag.Rows 'Middle' 'ai-middle'}
            'ai-middle' {SD-AddAiLevel $Node.Nodes $tag.Rows 'Minor' 'ai-minor'}
            'ai-minor' {SD-AddBoundedDrawingLeaves $Node.Nodes $tag}
            'legend' {
                foreach($g in @($tag.Rows|Group-Object {$_.Legend.Caption}|Sort-Object Name)){
                    SD-AddDrawingBranch $Node.Nodes ($g.Name+' ('+$g.Count+')') 'legend-label' $g.Group 0 $g.Count
                }
            }
            'legend-label' {SD-AddByDrawing $Node.Nodes $tag.Rows}
            'unclassified' {SD-AddByDrawing $Node.Nodes $tag.Rows}
            'raw' {SD-AddByDrawing $Node.Nodes $tag.Rows}
            'drawing' {
                $floorGroups=@($tag.Rows|Group-Object {DT-FloorGroup $_.Entry}|
                    Sort-Object @{Expression={DT-FloorOrder $_.Name}},Name)
                foreach($level in $floorGroups){
                    SD-AddDrawingBranch $Node.Nodes ($level.Name+' ('+$level.Count+')') 'floor' $level.Group 0 $level.Count
                }
            }
            'floor' {SD-AddBoundedDrawingLeaves $Node.Nodes $tag}
            'range' {SD-AddDrawingLeaves $Node.Nodes $tag}
        }
        $tag.Loaded=$true
    }finally{$Tree.EndUpdate()}
}
function SD-AddDrawingLeaves($Nodes,$Tag){
    $last=$Tag.Start+$Tag.Count
    for($i=$Tag.Start;$i -lt $last;$i++){
        $hit=$Tag.Rows[$i]
        $label=DT-EntryTitle $hit.Entry
        if($hit.AiClass){$label+=' · '+[string]$hit.Entry.DrawingName}
        $node=$Nodes.Add($label)
        $node.Tag=$hit
        $node.ToolTipText=(Format-ArtCraftToolTip $(if($hit.AiClass){
            ('AI 분류: '+$hit.AiClass.Major+' > '+$hit.AiClass.Middle+' > '+$hit.AiClass.Minor+' · '+$hit.Reason)
        }elseif($hit.Legend){'범례 대응: '+$hit.Legend.Caption+' · '+$hit.Legend.Basis}else{$hit.Reason}))
    }
}
function SD-Select {
    $u=$script:stUi
    if(!$u -or !$u.CadTree){return}
    $u.CadTree.BeginUpdate()
    try{
        $u.CadTree.Nodes.Clear();SD-RefreshRightAction $u $null
        if(!(DT-SameProject $u.Project)){$u.CadInfo.Text='공사를 다시 열어주세요.';return}
        if(SD-IsLawMode $u){SD-ShowLawCandidates $u;return}
        if($u.DetailState -and !$u.DetailState.Requirement){$u.CadInfo.Text='개별 검토 요구사항을 고르면 관련 도면을 표시합니다.';return}
        if(!$u.CadSnapshot -or !$u.CadSnapshot.Prepared){$u.CadInfo.Text='도면 전처리를 먼저 실행하거나 목록을 갱신하세요.';return}
        $query=$u.CadQuery.Text.Trim()
        $all=!$query
        $limited=$u.CadSnapshot.Partial -or @($u.CadSnapshot.MissingDrawings).Count
        $tail=if($limited){' · 일부 미처리 도면 있음'}else{''}
        if($all){
            $r=@($u.CadSnapshot.Entries|ForEach-Object {[pscustomobject]@{Entry=$_;Reason='전체 목록'}})
        }else{
            try{
                if(!$u.Projection -or ![object]::ReferenceEquals($u.ProjectionSource,$u.CadSnapshot)){
                    $u.Projection=SDQ-Projection $u.CadSnapshot
                    $u.ProjectionSource=$u.CadSnapshot
                }
                $keys=@(SDQ-Run $u.Projection $query)
                if($keys.Count -and !$keys[0].PSObject.Properties['stable_key']){
                    $u.CadInfo.Text='SELECT 결과 '+$keys.Count+'행 · 트리에 표시하려면 stable_key 열을 포함하세요.';return
                }
                $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                $r=@(foreach($row in $keys){
                    $key=[string]$row.stable_key
                    if($u.Projection.Lookup.ContainsKey($key) -and $seen.Add($key)){
                        [pscustomobject]@{Entry=$u.Projection.Lookup[$key];Reason='SELECT 검색 결과'}
                    }
                })
            }catch{$u.CadInfo.Text=$_.Exception.Message;return}
        }
        if(!$r.Count){$u.CadInfo.Text='미확인 · 추출된 도면에서 연결 후보를 찾지 못했어요.'+$tail;return}
        SD-PaintClassified $u $r $all $tail
    }finally{$u.CadTree.EndUpdate()}
}
function SD-UseDrawingSnapshot($Project,$Snapshot) {
    $u=$script:stUi
    if(!$u -or !$u.CadTree -or !(DT-SameProject $Project) -or !(DT-SameProject $u.Project)){return}
    $u.CadSnapshot=$Snapshot
    if($tabs.SelectedTab -eq $u.Page){SD-Select}
}
function SD-LoadDrawingSnapshot {
    $u=$script:stUi
    if(!$u -or !$u.CadTree){return}
    $p=$script:managedProject
    $u.CadSnapshot=$null
    try{
        if($p){
            $u.CadSnapshot=if($script:dtUi -and (DT-SameProject $script:dtUi.Project) -and $script:dtUi.Snapshot -and $script:dtUi.Snapshot.Prepared){$script:dtUi.Snapshot}else{Get-ArtCraftDrawingTreeSnapshot $p}
        }
    }catch{}
    SD-Select
}
function SD-OpenDrawingCandidate {
    $u=$script:stUi
    if(!$u -or !(DT-SameProject $u.Project) -or !$u.CadTree.SelectedNode){return}
    $h=$u.CadTree.SelectedNode.Tag
    if(SD-IsLawMode $u){SD-OpenLawCandidate $h.LawCandidate $u;return}
    if(!$h -or !$h.Entry.CanFocus){return}
    try{DT-Focus $u.Project $h.Entry -SkipSourceIcon}catch{$u.CadInfo.Text='도면 위치를 열지 못했어요. 현재 등록된 개정본과 CADCraft 연결을 확인해 주세요.'}
}
