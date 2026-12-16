
#Requires -Version 5.1

function ST-HeadingCaption([string]$Text,[bool]$Toc=$false){
    if(!$Text){return $false}
    $s=$Text.Trim()
    # An explicitly printed article caption is structural even when the following article begins on this line.
    if($s -match '^(?:제\s*)?\d+\s*조(?:의\s*\d+)?\s*(?:[（(][^）)]{1,46}[）)]|$)'){return $true}
    $caption=($s -replace '^\s*(?:(?:제\s*)?\d+\s*(?:편|장|절|조(?:의\s*\d+)?|항)|\d{1,3}(?:\.\d{1,3})*\.?|[ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫ]+\.?|[가-하][.)]|[①-⑳])[\s.:：]*','').Trim()
    if(!$caption){return $false}
    if($caption -match '[。.!?;；,，]$'){return $false}
    if($caption -match '(?:하여야|해야\s*(?:한다|된다|함|할)|하여서는|해서는|하지\s*(?:않|말)|(?:할|일|것일)\s*것$|(?:한다|없다|있다|된다|않는다|드립니다|합니다|됩니다|있습니다|없습니다|하십시오|주시기\s*바랍니다|바란다|하였음|되었음|하고|하며|하되|및|또는|따라서|때에는|경우에는|다음과\s*같다|다음과\s*같이)\s*[:：]?$)'){return $false}
    if($caption -match '(?i)\b(?:shall|must|are required to|is required to)\b'){return $false}
    if($caption -match '^[\d\s._-]+$'){return $false}
    if($Toc){return ($caption.Length -le 90)}
    $words=@($caption -split '\s+'|Where-Object {$_})
    if($caption.Length -gt 46 -or $words.Count -gt 8){return $false}
    # A sentence fragment can end in a noun. Shallow ordinal prefixes are common in body lists too.
    if($words.Count -ge 4 -and $caption -match '(?:을|를|에서|에게|으로|하여|대한)\s' -and $caption -match '(?:정한다|정함|설치|시공|제출|검사|확인|사용|준수|적용|따른다|해야)'){return $false}
    $true
}
function ST-Title([string]$Text){
    $s=($Text.Trim() -replace '\s+',' ')
    if(!$s -or $s.Length -gt 165 -or $s -match '^(?:목\s*차|contents|table of contents)$'){return}
    $toc=$s -match '(?:[.·…．]\s*){3,}\s*(?:[ivx]+|[0-9-]+)\s*$'
    if($toc){$s=($s -replace '(?:[.·…．]\s*){3,}\s*(?:[ivx]+|[0-9-]+)\s*$','').Trim()}
    if(!$s -or $s.Length -gt 120 -or !(ST-HeadingCaption $s $toc)){return}
    $level=0
    if($s -match '^(?:제\s*)?\d+\s*(?:편|장)\s*[:.\s]\s*\S+'){$level=1}
    elseif($s -match '^(?:제\s*)?\d+\s*절\s*[:.\s]\s*\S+'){$level=2}
    elseif($s -match '^(?<caption>제\s*\d+\s*조(?:의\s*\d+)?\s*[（(][^）)]{1,46}[）)])'){$s=$Matches.caption;$level=2}
    elseif($s -match '^제\s*\d+\s*조(?:의\s*\d+)?(?:\s|$)'){$level=2}
    elseif($s -match '^제\s*\d+\s*항(?:\s|\(|$)|^[①-⑳]'){$level=3}
    elseif($s -match '^\d{1,3}(?:\.\d{1,3}){1,3}\.?\s+[\p{L}]'){
        $level=[Math]::Min(4,($s.Split(' ')[0].TrimEnd('.').Split('.').Count))
    }
    elseif($s -match '^\d{1,3}[.]\s+[\p{L}]' -or $s -match '^[ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]+\s*[.]\s*[\p{L}]'){$level=1}
    elseif($s -match '^[가나다라마바사아자차카타파하][.]\s+[\p{L}]'){$level=3}
    elseif($s -match '^(일반\s*사항|공통\s*사항|특기\s*사항|총칙|공사\s*개요|적용\s*범위|관련\s*기준|자재|시공|품질\s*관리|제출물|시험\s*(및|·)\s*검사)$'){$level=1}
    if(!$level -and $s -match '^(?:IDF|MDF|TPS|EPS|CAM|RACK)[-_ ]\d{1,5}(?:[-_][A-Z0-9]{1,6})*$'){$level=3}
    if(!$level -and $toc){$level=1}
    if($level){
        [pscustomobject]@{Label=$s;Depth=$level;Toc=$toc;Key=(($s -replace '[\s.]','').ToUpperInvariant())}
    }
}
function ST-Row([string]$Label,[string]$Level,[string]$Location,[string]$Body,[int]$Page=0,[string]$Sheet='',[string]$Cell=''){
    [pscustomobject]@{Label=$Label;Depth=[int]$Level;Location=$Location;Body=$Body;Page=$Page;Sheet=$Sheet;Cell=$Cell}
}
function ST-SetSourceQuote($Node,[string]$Text,[string]$Location,[int]$Page=0,[string]$Cell=''){
    $q=($Text -replace '\s+',' ').Trim()
    if(!$Node -or $Node.SourceQuote -or $q.Length -lt 12 -or !$Location){return}
    $Node|Add-Member NoteProperty SourceQuote $q.Substring(0,[Math]::Min(240,$q.Length)) -Force
    $Node|Add-Member NoteProperty SourceQuoteLocation $Location -Force
    $Node|Add-Member NoteProperty SourceQuotePage $Page -Force
    $Node|Add-Member NoteProperty SourceQuoteCell $Cell -Force
}

# Transcribed source lines; never combine conflicting PDF derivatives or invent a section boundary.
function STX-Start($State,$Row,[string]$Line,[int]$Page,[string]$Origin){
    if(!$State -or [int]$Row.Depth -lt 1){return}
    $d=[int]$Row.Depth
    $State.Open[$d]=[pscustomobject]@{Row=$Row;Source=[Text.StringBuilder]::new();StartPage=$Page;EndPage=$Page;Origin=$Origin;Lines=0;Partial=$false;Mixed=$false;Stopped=$false}
    STX-Add $State $State.Open[$d] $Line $Page $Origin
}
function STX-Add($State,$Block,[string]$Line,[int]$Page,[string]$Origin){
    if($Block.Mixed -or $Block.Stopped){return}
    if($Block.Origin -cne $Origin){$Block.Mixed=$true;$Block.Partial=$true;return}
    if(!$Line){return}
    if($Block.Source.Length + $Line.Length + 2 -gt 40KB -or $State.Total + $Line.Length + 2 -gt 4MB){
        $Block.Partial=$true;$Block.Stopped=$true;return
    }
    $null=$Block.Source.AppendLine($Line)
    $Block.Lines++
    $State.Total+=$Line.Length+2
    if($Page -gt 0){$Block.EndPage=$Page}
}
function STX-Append($State,[string]$Line,[int]$Page,[string]$Origin){
    foreach($block in $State.Open.Values){STX-Add $State $block $Line $Page $Origin}
}
function STX-Close($State,[int]$Depth,[bool]$Boundary){
    foreach($key in @($State.Open.Keys)){
        if([int]$key -lt $Depth){continue}
        $block=$State.Open[$key]
        $r=$block.Row
        # One line alone is the heading, not the body.
        if($block.Lines -gt 1){
            $exact=$block.Source.ToString().TrimEnd()
            $r|Add-Member NoteProperty ExactSourceText $exact -Force
            $r|Add-Member NoteProperty ExactSourceLastPage ([int]$block.EndPage) -Force
            $r|Add-Member NoteProperty ExactSourceOrigin ([string]$block.Origin) -Force
        }
        if($block.Partial -or !$Boundary){$r|Add-Member NoteProperty ExactSourcePartial $true -Force}
        $State.Open.Remove($key)
    }
}
function ST-Records($Doc,$Parts,[switch]$Capture){
    $captureState=if($Capture){[pscustomobject]@{Total=0;Open=@{}}}
    $tree=[Collections.Generic.List[object]]::new()
    if($Doc.Ext -ceq '.xlsx'){
        $sheets=[ordered]@{};$current=@{};$captureSheet=$null
        foreach($r in @($Parts)){
            if([string]$r.Location -notmatch '^(.*) · ([1-9]\d{0,6})행$' -or !$Matches[1]){continue}
            $sheet=$Matches[1]
            if($Capture -and $null -ne $captureSheet -and $captureSheet -cne $sheet){STX-Close $captureState 1 $false}
            $captureSheet=$sheet
            $cell=if([string]$r.Text -match '^([A-Z]{1,3}[1-9]\d{0,6})='){$Matches[1]}else{''}
            $location=if($cell){$sheet+'!'+$cell}else{[string]$r.Location}
            if(!$sheets.Contains($sheet)){
                $sheets[$sheet]=[Collections.Generic.List[object]]::new()
                $sheets[$sheet].Add((ST-Row $sheet 1 $location ([string]$r.Text) 0 $sheet $cell))
            }
            $first=(([string]$r.Text -split '\s\|\s',2)[0] -replace '^[A-Z]{1,3}\d+=','')
            $h=ST-Title $first
            if($h){
                $heading=ST-Row $h.Label ([Math]::Min(5,$h.Depth+1)) $location $first 0 $sheet $cell
                if($Capture){STX-Close $captureState $heading.Depth $true}
                $sheets[$sheet].Add($heading)
                if($Capture){
                    STX-Append $captureState ([string]$r.Text) 0 ''
                    STX-Start $captureState $heading ([string]$r.Text) 0 ''
                }
                if($h.Depth -eq 1){$current[$sheet]=$heading}
            }else{
                $value=(([string]$r.Text -replace '(?:^|\s\|\s)[A-Z]{1,3}\d+=',' ') -replace '\s+',' ').Trim()
                if($Capture){STX-Append $captureState ([string]$r.Text) 0 ''}
                ST-SetSourceQuote $sheets[$sheet][0] $value $location 0 $cell
                ST-SetSourceQuote $current[$sheet] $value $location 0 $cell
            }
        }
        if($Capture){STX-Close $captureState 1 $false}
        foreach($s in $sheets.Values){foreach($r in $s){$tree.Add($r)}}
    }else{
        $head=[Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
        $hier=@{};$active=@{};$prevPage=0
        foreach($row in @($Parts)){
            $p=0
            if([string]$row.Location -match '^PDF ([1-9]\d{0,8})쪽'){$p=[int]$Matches[1]}
            if($Capture -and $p -gt 0 -and $prevPage -gt 0 -and $p -gt ($prevPage+1)){
                foreach($block in $captureState.Open.Values){$block.Partial=$true}
            }
            if($p -gt 0){$prevPage=$p}
            $sourceLines=@([string]$row.Text -split '\r?\n')
            if($Capture -and $sourceLines.Count -gt 80){foreach($block in $captureState.Open.Values){$block.Partial=$true}}
            foreach($line in @($sourceLines|Select-Object -First 80)){
                $h=ST-Title $line
                if(!$h){
                    if($Capture){STX-Append $captureState $line $p ([string]$row.Origin)}
                    # Ignore page markers and metadata noise; only record actual body lines following a body heading.
                    if($line -match '\p{L}' -and $line -notmatch '^\s*(?:목\s*차|표\s*지|페이지|Page)\s*[:\d -]*$'){
                        $loc=if($p){'PDF '+$p+'쪽'}else{[string]$row.Location}
                        foreach($n in @($active.Values)){ST-SetSourceQuote $n $line $loc $p}
                    }
                    continue
                }
                $d=[int]$h.Depth
                if($Capture){
                    if($h.Toc){STX-Close $captureState 1 $false}
                    else{STX-Close $captureState $d $true;STX-Append $captureState $line $p ([string]$row.Origin)}
                }
                foreach($k in @($hier.Keys)){if([int]$k -ge $d){$hier.Remove($k)}}
                $hier[$d]=[string]$h.Key
                $key=(@(1..$d|ForEach-Object {$hier[$_]}|Where-Object {$_}) -join [char]31)
                foreach($k in @($active.Keys)){if([int]$k -ge $d){$active.Remove($k)}}
                if($h.Toc){
                    $r=ST-Row $h.Label $d '목차 표기 · 본문 위치 미확인' $h.Label
                    $active.Clear()
                }else{
                    $loc=if($p){'PDF '+$p+'쪽 · 추출 본문'}else{'원문에서 항목 제목으로 찾기'}
                    $r=ST-Row $h.Label $d $loc $h.Label $p
                }
                if(!$head.Contains($key) -or ($head[$key].Toc -and !$h.Toc)){$head[$key]=[pscustomobject]@{Toc=$h.Toc;Row=$r}}
                if($Capture -and !$h.Toc -and [object]::ReferenceEquals($head[$key].Row,$r)){
                    STX-Start $captureState $r $line $p ([string]$row.Origin)
                }
                if(!$h.Toc -and $d -le 2 -and [object]::ReferenceEquals($head[$key].Row,$r)){$active[$d]=$r}
            }
        }
        if($Capture){STX-Close $captureState 1 $false}
        foreach($x in $head.Values){$tree.Add($x.Row)}
    }
    $tree.ToArray()
}

function ST-Build($Project,$Catalog,[switch]$IncludeBodies,[switch]$AllDocuments){
    $tags=Get-ArtCraftIntakeTagMap $Project
    $docs=@(if($AllDocuments){$Catalog}else{$Catalog|Where-Object {SR-IsSpec $Project $_ $tags}|Select-Object -First 24})
    $pdfList=@($docs|Where-Object {$_.Ext -eq '.pdf' -or (HPAR-IsHancom $_)})
    $groups=@{}
    $hancomOrigins=@{}
    if($pdfList.Count){
        try{foreach($entry in @(ADT-CollectPdfRows $Project $pdfList -AllDocuments:$AllDocuments)){
            if([string]$entry.Origin -cmatch '^hancom:([a-f0-9]{64})$'){
                $evidenceSha=$Matches[1]
                if($hancomOrigins.ContainsKey($entry.DocId) -and $hancomOrigins[$entry.DocId] -cne $evidenceSha){throw 'HANCOM_TREE_CONFLICT'}
                $hancomOrigins[$entry.DocId]=$evidenceSha
            }
            if(!$groups.ContainsKey($entry.DocId)){$groups[$entry.DocId]=[Collections.Generic.List[object]]::new()}
            foreach($s in @($entry.Lines)){$groups[$entry.DocId].Add([pscustomobject]@{Location=('PDF '+$entry.Page+'쪽');Text=[string]$s;Page=[int]$entry.Page;Sequence=$groups[$entry.DocId].Count;Origin=[string]$entry.Origin})}
        }}catch{}
    }
    foreach($doc in $docs){
        try{
            $null=E-OriginalPath $Project.Path $doc
            $p=if($groups.ContainsKey($doc.Id)){$groups[$doc.Id]|Sort-Object Page,Sequence}else{E-Parts $Project.Path $doc}
            $headings=@(ST-Records $doc $p -Capture:$IncludeBodies)
            if(HPAR-IsHancom $doc){
                $origin=[string]$hancomOrigins[$doc.Id]
                foreach($heading in $headings){if($heading.Page){$heading|Add-Member NoteProperty DerivedSha $origin -Force}}
            }
            [pscustomobject]@{Doc=$doc;Items=$headings;Message=$(if($headings.Count){''}else{'검출한 목차가 없어요. 원본에서 확인해 주세요.'})}
        }catch{[pscustomobject]@{Doc=$doc;Items=@();Message='본문 추출을 확인하지 못했어요. 자료 상태를 확인해 주세요.'}}
    }
}
function STQ-InitSplit([string]$Name,[Windows.Forms.Orientation]$Orientation,[double]$Fraction=0.50){
    $sp=[Windows.Forms.SplitContainer]::new();$sp.Name=$Name;$sp.Orientation=$Orientation;$sp.Dock='Fill';$sp.SplitterWidth=7
    $sp.Panel1MinSize=0;$sp.Panel2MinSize=0;$sp.FixedPanel='None';$sp.IsSplitterFixed=$false
    $sp.Tag=[pscustomobject]@{Init=$false;Fraction=$Fraction}
    $sp.Add_SizeChanged({param($sender,$e)
        if($sender.Tag.Init){return}
        $size=if($sender.Orientation -eq 'Horizontal'){$sender.ClientSize.Height}else{$sender.ClientSize.Width}
        if($size -lt 275){return}
        $sender.Tag.Init=$true
        $area=$size-$sender.SplitterWidth
        $sender.SplitterDistance=[int][Math]::Max(105,[Math]::Min(($area-105),[Math]::Floor($area*$sender.Tag.Fraction)))
        $sender.Panel1MinSize=105;$sender.Panel2MinSize=105
    })
    $sp
}
