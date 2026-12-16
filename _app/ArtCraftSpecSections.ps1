#Requires -Version 5.1
# Shared section scope: persisted requirement IDs and precise source positions stay unchanged.
function SG-Plain([string]$s){
    (($s -replace '^\s*(?:(?:제\s*)?\d+\s*(?:편|장|절)\s*[:.]?\s*|\d+(?:\.\d+)*[.)]?\s+|[ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]+\s*[.)]?\s*|[가-하][.)]\s+|[IVX]+[.)]\s+|제\s*\d+\s*조(?:\s*의\s*\d+)?\s*)','') -replace '\s+',' ').Trim()
}
function SG-Named([string]$s){
    $plain=SG-Plain $s
    ($plain.Length -ge 2 -and $plain.Length -le 34 -and $plain -match '^(?:(?:일반\s*)?공통\s*사항|일반\s*사항|총칙|특기\s*사항|공사\s*개요|.+(?:공사|설비))$')
}
function SG-Seed($r){
    $path=[string]$r.HeadingPath
    if(!$path -and $r.Title -and !([string]$r.Quote).StartsWith([string]$r.Title,[StringComparison]::Ordinal)){$path=[string]$r.Title}
    $pieces=@($path -split '\s+>\s+'|Where-Object {$_ -and (SG-Plain $_)})
    $pick=-1
    for($i=0;$i -lt [Math]::Min(3,$pieces.Count);$i++){
        if(!(SG-Named $pieces[$i])){continue}
        $caption=SG-Plain $pieces[$i]
        if($pick -lt 0){$pick=$i}
        if($caption -notmatch '^(?:정보통신|통신|전기|건축|기계설비|기계|소방|토목|설비)\s*공사$'){$pick=$i;break}
    }
    $sheetLabel=if($r.Sheet -and (SG-Named ([string]$r.Sheet))){([string]$r.Sheet).Trim()}else{''}
    # A named trade sheet (e.g. 배관공사) is already a broad section; do not split it by every heading inside.
    if($sheetLabel -and $sheetLabel -notmatch '^(?:정보통신|통신|전기|건축|기계설비|기계|소방|토목|설비)\s*공사$'){$pick=-1}
    elseif($pick -lt 0 -and !$sheetLabel -and $pieces.Count -and (SG-Plain $pieces[0]).Length -le 34){$pick=0}
    $label=if($pick -ge 0){SG-Plain $pieces[$pick]}elseif($sheetLabel){$sheetLabel}else{'본문 · 대항목 미확인'}
    $anchor=if($pick -ge 0){$pieces[0..$pick] -join ' > '}elseif($sheetLabel){'-sheet'}else{'-'}
    [pscustomobject]@{Key=(@($r.DocId,$r.DocSha,$r.Sheet,$anchor) -join [char]31);Label=$label;Path=$anchor}
}
function SG-Groups($Rows){
    $buckets=[Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
    foreach($r in @($Rows)){
        if(!$r -or !$r.Id){continue}
        $b=SG-Seed $r
        if(!$buckets.Contains($b.Key)){$buckets[$b.Key]=[pscustomobject]@{Seed=$b;Members=[Collections.Generic.List[object]]::new()}}
        $buckets[$b.Key].Members.Add($r)
    }
    foreach($b in $buckets.Values){
        $members=$b.Members.ToArray();$r=$members[0]
        # Non-XLSX rows already follow source order; XLSX collection interleaves sheets, not rows within each sheet.
        $last=$members[-1]
        $location=[string]$r.Location
        if($last.Location -cne $r.Location){$location+=' ~ '+[string]$last.Location}
        $lines=@($members|Select-Object -First 8|ForEach-Object {'['+$_.Location+'] '+[string]$_.Quote})
        [pscustomobject]@{Id=('SG'+(SR-Hash $b.Seed.Key).Substring(0,28));DocId=$r.DocId;DocSha=$r.DocSha;DocName=$r.DocName;Case=$r.Case
            Title=$b.Seed.Label;HeadingPath=$b.Seed.Path;Location=$location;Page=$r.Page;Sheet=$r.Sheet;Cell=$r.Cell
            Quote=($lines -join [Environment]::NewLine);Summary=($members.Count.ToString()+'개 검토 항목 · 조회는 대항목 공통');Detail=''
            Members=$members;OfficialLaws=@();Laws=@();SectionScope=$true}
    }
}
function SG-Candidates($Scope){
    if(!$Scope.SectionScope){SDT-Candidates $Scope;return}
    $byKey=[ordered]@{}
    foreach($r in $Scope.Members){
        foreach($c in @(SDT-Candidates $r)){
            $key=SDT-Key $c
            $rank=if($c.Reason -eq '시방서 원문의 명시 인용'){if($c.Article){0}else{1}}elseif($c.Reason -eq '원문에 직접 나타난 법령명·관련 주제'){2}else{3}
            if(!$byKey.Contains($key) -or $rank -lt $byKey[$key].Rank){
                $c.Reason=$c.Reason+' · '+$r.Location
                $byKey[$key]=[pscustomobject]@{Value=$c;Rank=$rank;Order=$byKey.Count}
            }
        }
    }
    # Headings alone can supply a legal topic only when the existing canonical matcher recognizes it.
    $head=[pscustomobject]@{Quote=$Scope.Title;Laws=@()}
    foreach($c in @(SDT-Candidates $head)){
        $key=SDT-Key $c
        if(!$byKey.Contains($key)){$c.Reason='대항목 제목에서 찾은 관련 주제';$byKey[$key]=[pscustomobject]@{Value=$c;Rank=4;Order=$byKey.Count}}
    }
    # Prefer an actual article over a title-only duplicate for the same law.
    $values=@($byKey.Values)
    $articles=@($values|Where-Object {$_.Value.Article -and [string]$_.Value.Article -ne '0'}|ForEach-Object {$_.Value.Title -replace '\s',''})
    $values|Where-Object {($_.Value.Article -and [string]$_.Value.Article -ne '0') -or ($_.Value.Title -replace '\s','') -cnotin $articles}|Sort-Object Rank,Order|Select-Object -First 3|ForEach-Object Value
}
function SG-Existing($Group){
    $present=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($r in @($Group.Members)){
        foreach($l in @(SL-CacheRows $r.OfficialLaws)){
            if($l.Url -and $present.Add((SDT-Key $l))){$l}
        }
    }
}


function SG-OutlineScopes($Doc,$Outlines,$Requirements){
    $anc=@{}
    $rows=[Collections.Generic.List[object]]::new()
    $members=@($Requirements|Where-Object {$_.DocId -ceq $Doc.Id -and $_.DocSha -ceq $Doc.Sha -and $_.HeadingPath -and $_.Quote})
    foreach($row in @($Outlines)){
        $d=[int]$row.Depth
        if($d -lt 1 -or $d -gt 2){continue}
        foreach($k in @($anc.Keys)){if([int]$k -ge $d){$anc.Remove($k)}}
        $anc[$d]=[string]$row.Label
        $path=@(1..$d|ForEach-Object {$anc[$_]}|Where-Object {$_})
        $normal=@($path|ForEach-Object {SG-Plain $_})
        # XLSX sheet headings are transport containers; requirement paths start with headings inside the sheet.
        if($row.Sheet -and $d -ge 2 -and $normal.Count -ge 2){$normal=@($normal[1])}
        $key=@($Doc.Id,$Doc.Sha,[string]$row.DerivedSha,[string]$row.Sheet,[string]$row.Location,[string]$rows.Count,($path -join ' > ')) -join [char]31
        $rows.Add([pscustomobject]@{Row=$row;Depth=$d;Path=($path -join ' > ');Normal=($normal -join ' > ');Key=$key})
    }
    $multiplicity=@{}
    foreach($o in $rows){
        $k=@($o.Row.Sheet,$o.Depth,$o.Normal) -join [char]31
        $multiplicity[$k]=1+[int]$multiplicity[$k]
    }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($o in $rows){
        $row=$o.Row
        if(!$seen.Add($o.Key)){continue}
        $k=@($row.Sheet,$o.Depth,$o.Normal) -join [char]31
        $pool=@(if($o.Normal -and $multiplicity[$k] -eq 1){
            foreach($r in $members){
                if([string]$r.Sheet -cne [string]$row.Sheet){continue}
                $path=(@($r.HeadingPath -split '\s+>\s+'|ForEach-Object {SG-Plain $_}) -join ' > ')
                if(($row.Sheet -and $o.Depth -eq 1) -or $path -ceq $o.Normal -or $path.StartsWith(($o.Normal+' > '),[StringComparison]::Ordinal)){$r}
            }
        })
        $id='SG'+(SR-Hash $o.Key).Substring(0,28)
        $loc=[string]$row.SourceQuoteLocation;$quote=[string]$row.SourceQuote
        if(!$quote -and $pool.Count){$quote=[string]$pool[0].Quote;$loc=[string]$pool[0].Location}
        $anchors=@(if($quote -and $loc){
            [pscustomobject]@{Id=('SR'+(SR-Hash (@($id,$loc,$quote) -join [char]31)).Substring(0,28));DocId=$Doc.Id;DocSha=$Doc.Sha;
                DocName=$Doc.Name;Case=$Doc.Case;Title=[string]$row.Label;HeadingPath=$o.Path;Location=$loc;Quote=$quote;Page=$row.SourceQuotePage;
                Sheet=[string]$row.Sheet;Cell=[string]$row.SourceQuoteCell;DerivedSha=[string]$row.DerivedSha;Laws=@();OfficialLaws=@()}
        })
        [pscustomobject]@{Id=$id;DocId=$Doc.Id;DocSha=$Doc.Sha;DocName=$Doc.Name;Case=$Doc.Case;Title=[string]$row.Label;HeadingPath=$o.Path;
            Location=[string]$row.Location;Page=$row.Page;Sheet=[string]$row.Sheet;Cell=[string]$row.Cell;Members=$pool;
            Anchors=@($anchors)+@($pool|Select-Object -First 3);SourceQuote=$quote;SourceQuoteLocation=$loc;Quote=$quote;
            OutlineRow=$row;OutlineDepth=$o.Depth;OfficialLaws=@();Laws=@();SectionScope=$true}
    }
}
function SG-ResolveOutlineScope($Scopes,$Group){
    $found=@(foreach($s in $Scopes){if([string]$s.Sheet -ceq [string]$Group.Sheet -and @($s.Members|Where-Object Id -CEQ $Group.Members[0].Id|Select-Object -First 1).Count){$s}})
    if(!$found.Count){return}
    $max=($found|Measure-Object OutlineDepth -Maximum).Maximum
    $best=@($found|Where-Object OutlineDepth -EQ $max)
    if($best.Count -eq 1){$best[0]}
}
