
#Requires -Version 5.1
# Requirement candidates preserve quotes from a verified project source, never model output.
function SR-IsSpec($Project,$Doc,$TagMap=$null){
    if($null -eq $TagMap){$TagMap=Get-ArtCraftIntakeTagMap $Project}
    [bool]($Project -and $Doc -and $Doc.Case -ceq $Project.Case -and !$Doc.VerifiedLaw -and !$Doc.GeneratedSpecOpinion -and
        $Doc.Id -cmatch '^[a-f0-9]{24}$' -and $Doc.Sha -cmatch '^[a-f0-9]{64}$' -and
        $Doc.Ext -cin '.pdf','.hwp','.hwpx','.docx','.xlsx','.txt','.md' -and
        ((Get-ArtCraftDocumentIntakeRole $Doc $TagMap) -ceq '시방서'))
}
function SR-Hash([string]$Text){
    $algo=[Security.Cryptography.SHA256]::Create()
    try{[BitConverter]::ToString($algo.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-','').ToLowerInvariant()}
    finally{$algo.Dispose()}
}
function SR-SourceLines($Doc,$Parts){
    foreach($p in @($Parts)){
        $loc=[string]$p.Location
        if(!$loc -or $loc.Length -gt 220 -or $loc -match '[\x00-\x1f]'){continue}
        $txt=[string]$p.Text
        if(!$txt -or $txt.Length -gt 18000){continue}
        $sheet='';$page=0
        if($Doc.Ext -ceq '.pdf' -or ((HPAR-IsHancom $Doc) -and $loc -match '^PDF ')){
            if($loc -notmatch '^PDF ([1-9]\d{0,8})쪽(?:$|\s)'){continue}
            $page=[int]$Matches[1]
        }
        if($Doc.Ext -ceq '.xlsx'){
            if($loc -notmatch '^(?<sheet>.{1,31}) · (?<num>[1-9]\d{0,6})행$'){continue}
            $sheet=$Matches.sheet;$row=[int]$Matches.num
            if($row -gt 1048576){continue}
            $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $n=0
            foreach($item in @($txt -split '\s+\|\s+(?=[A-Z]{1,3}[1-9]\d{0,6}=)')){
                if(++$n -gt 40){break}
                if($item -cnotmatch '^(?<col>[A-Z]{1,3})(?<row>[1-9]\d{0,6})=(?<clause>.+)$' -or [int]$Matches.row -ne $row){continue}
                $col=$Matches.col;$quote=$Matches.clause.Trim()
                if(!$quote -or !$seen.Add($quote)){continue}
                $c=0;foreach($ch in $col.ToCharArray()){$c=26*$c+[int]$ch-64}
                if($c -gt 16384){continue}
                $cell=$col+[string]$row
                [pscustomobject]@{Location=($sheet+'!'+$cell);Page=0;Sheet=$sheet;Cell=$cell;Line=$quote;Offset=0}
            }
        }else{
            $i=0
            foreach($item in @($txt -split '\r?\n'|Select-Object -First 80)){
                $i++;$line=$item.Trim()
                if($line){[pscustomobject]@{Location=$loc;Page=$page;Sheet='';Cell='';Line=$line;Offset=$i}}
            }
        }
    }
}
function SR-Article([string]$Number,[string]$Suffix=''){
    if(!$Number -or $Number -notmatch '^[1-9]\d{0,3}$'){return ''}
    if($Suffix -and $Suffix -notmatch '^[1-9]\d{0,2}$'){return ''}
    '제'+$Number+'조'+$(if($Suffix){'의'+$Suffix})
}

# One candidate per source item; reconnect only bounded, unambiguous line wraps.
function SR-XlsxNormative([string]$Text){
    $Text -match '(?:하여야|해야\s*한[다며]|해선\s*안|해서는\s*안|하여서는\s*안|하지\s*(?:않아야|말아야)|할\s*것(?:이다)?|일\s*것(?:이다)?|하여\s*주십시오|준수|필수|의무|제출(?:한[다며]|할|하되)|승인(?:을\s*받|받)|시행한[다며]|검사한[다며]|설치한[다며]|적용한[다며]|확보한[다며]|사용한[다며]|금지|(?:이상|이하|초과|미만)[.。\s]|(?:shall|must)\b)'
}
function SR-XlsxComplete([string]$Text){
    $Text -match '(?:[.!?。！？]|(?:한다|있다|없다|된다|바란다|않는다|따른다|할\s*것|일\s*것))\s*["\u201d\u2019」』)]*$'
}
function SR-XlsxCanContinue($Pending,$Next){
    if(!$Pending -or $Pending.Sheet -cne $Next.Sheet -or $Pending.LastRow+1 -ne $Next.Row -or
       $Pending.Column -cne $Next.Column -or $Pending.MultiColumn -or $Next.MultiColumn -or $Next.Marker -or
       $Pending.Cells.Count -ge 8 -or $Pending.Size+$Next.Line.Length+1 -gt 1200){return $false}
    if($Next.Line -match '^(?i:비고|합계|소계|수량|단가|공종|규격)\s*[:：]?$' -or $Next.Line -match '^[\d\s.,%×/-]+$'){return $false}
    if(!(SR-XlsxComplete $Pending.LastLine)){return $true}
    # Two complete, unnumbered adjacent rows are distinct unless the second explicitly continues the first.
    [bool]($Next.Line -match '^(?:다만|또한|이\s*경우|아울러|이를|이에\s*따라)[,\s]')
}
function SR-XlsxFinish($Block){
    if(!$Block){return}
    $text=$Block.Lines.ToArray() -join ' '
    if(!$text){return}
    $cells=$Block.Cells.ToArray()
    $head=[string]$Block.Heading
    $title=if($head){$head}else{$text.Substring(0,[Math]::Min(86,$text.Length))}
    [pscustomobject]@{Sheet=$Block.Sheet;Cell=[string]$cells[0];Cells=$cells;Text=$text;Anchor=$Block.Anchor;
        Location=($Block.Sheet+'!'+$cells[0]+$(if($cells.Count -gt 1){':'+$cells[-1]}else{''}));Title=$title;HeadingPath=$head}
}
function SR-XlsxBlocks($Doc,$Parts){
    $inputRows=@(SR-SourceLines $Doc $Parts | Select-Object -First 16000)
    $pending=$null;$section='';$sheet='';$heads=[Collections.Generic.List[string]]::new()
    # Group only actual source rows, preserving their order and the original cell IDs.
    $rows=@($inputRows|Group-Object -Property { $_.Sheet+[char]31+([regex]::Match($_.Cell,'\d+$').Value) })
    foreach($group in $rows){
        $cells=@($group.Group)
        if(!$cells.Count){continue}
        $first=$cells[0]
        if($first.Sheet -cne $sheet){
            SR-XlsxFinish $pending
            $pending=$null;$section='';$sheet=$first.Sheet;$heads.Clear()
        }
        $rowNum=[int]([regex]::Match($first.Cell,'\d+$').Value)
        foreach($orig in $cells){
            $line=[string]$orig.Line
            if(!$line -or $line.Length -gt 1200 -or $line -match '[\x00-\x1f]'){continue}
            if($line -match '^(?:목\s*차|(?:table of )?contents)$' -or $line -match '(?:[.·…．]\s*){3,}\s*(?:[ivx]+|[\d-]+)\s*$'){
                SR-XlsxFinish $pending;$pending=$null;continue
            }
            $norm=SR-XlsxNormative $line
            $h=$null
            if(!$norm -and ($orig -eq $first -or $cells.Count -eq 1)){
                $h=ST-Title $line
                if(!$h -and (SG-Named $line) -and $line -notmatch '(?:하여야|해야|한다|있다|없다|준수|제출)'){$h=[pscustomobject]@{Label=$line;Depth=1;Toc=$false}}
            }
            if($h -and !$h.Toc){
                SR-XlsxFinish $pending;$pending=$null
                $depth=[int]$h.Depth
                while($heads.Count -ge $depth){$heads.RemoveAt($heads.Count-1)}
                while($heads.Count -lt $depth-1){$heads.Add('')}
                $heads.Add([string]$h.Label)
                $section=(@($heads|Where-Object {$_}) -join ' > ')
                if($section.Length -gt 180){$section=[string]$h.Label}
                continue
            }
            $next=[pscustomobject]@{Sheet=$sheet;Row=$rowNum;Column=([regex]::Match($orig.Cell,'^[A-Z]+').Value);Line=$line;
                MultiColumn=($cells.Count -gt 1);Marker=($line -match '^(?:제\s*\d+\s*(?:조|항)|[①-⑳]|\(\s*(?:\d+|[가-하])\s*\)|(?:\d+|[가-하])[.)]\s+|[•▪●]\s*)')}
            if(!(SR-XlsxCanContinue $pending $next)){
                SR-XlsxFinish $pending
                $pending=[pscustomobject]@{Sheet=$sheet;Column=$next.Column;MultiColumn=$next.MultiColumn;LastRow=$rowNum;LastLine='';
                    Heading=$section;Size=0;Cells=[Collections.Generic.List[string]]::new();Lines=[Collections.Generic.List[string]]::new();Anchor=$null}
            }
            $pending.Cells.Add([string]$orig.Cell);$pending.Lines.Add($line)
            $pending.LastRow=$rowNum;$pending.LastLine=$line;$pending.Size+=$line.Length+1
            if($norm -and $line.Length -ge 10 -and !$pending.Anchor){$pending.Anchor=$orig}
        }
    }
    SR-XlsxFinish $pending
}
function SR-XlsxRequirements($Project,$Doc,$Parts,[int]$Limit){
    if($Limit -le 0){return}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($block in SR-XlsxBlocks $Doc $Parts){
        if(!$block.Anchor -or $block.Text.Length -lt 10 -or !(SR-XlsxNormative $block.Text)){continue}
        $l=$block.Anchor
        # Keep the previous normative cell's ID for stable review notes; a changed combined quote still requires re-analysis.
        $seed=@($Project.Id,$Project.Case,$Doc.Id,$Doc.Sha,$l.Location,[string]$l.Offset,[string]$l.Line) -join [char]31
        $id='SR'+(SR-Hash $seed).Substring(0,28)
        if(!$seen.Add($id)){continue}
        $article='';$paragraph=''
        if($block.Text -match '^제\s*(?<a>[1-9]\d{0,3})\s*조(?:\s*의\s*(?<s>[1-9]\d{0,2}))?(?=\s|[（(①-⑳]|$)'){$article=SR-Article $Matches.a $Matches.s}
        if($block.Text -match '^(?:제\s*)?(?<p>[1-9]\d{0,2})\s*항(?=\s|[（(]|$)'){$paragraph='제'+$Matches.p+'항'}
        elseif($block.Text -match '^[①-⑳]'){$paragraph='제'+([int]$block.Text[0]-0x2460+1)+'항'}
        [pscustomobject]@{Id=$id;DocId=[string]$Doc.Id;DocSha=[string]$Doc.Sha;DocName=[string]$Doc.Name;Case=[string]$Project.Case;
            Location=$block.Location;Page=0;Sheet=$block.Sheet;Cell=$block.Cell;SourceCells=@($block.Cells);
            Article=$article;Paragraph=$paragraph;Quote=$block.Text;Title=$block.Title;HeadingPath=$block.HeadingPath}
        if(--$Limit -le 0){return}
    }
}
function SR-SourceRequirements($Project,$Doc,$Parts,[int]$Limit=36){
    if($Doc.Ext -ceq '.xlsx'){SR-XlsxRequirements $Project $Doc $Parts $Limit;return}
    $visible=0;$heading='';$article='';$paragraph='';$previousScope='';$headingPath=[Collections.Generic.List[string]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($l in SR-SourceLines $Doc $Parts){
        $line=[string]$l.Line
        if(++$visible -gt 16000){return}
        if($line.Length -gt 1800 -or $line -match '[\x00-\x08\x0b\x0c\x0e-\x1f]'){continue}
        $scope=if($l.Sheet){[string]$l.Sheet}else{''}
        if($scope -cne $previousScope){$article='';$paragraph='';$heading='';$headingPath.Clear();$previousScope=$scope}
        if($line -match '^(?:목\s*차|(?:table of )?contents)$' -or $line -match '(?:[.·…．]\s*){3,}\s*(?:[ivx]+|[\d-]+)\s*$'){continue}
        $explicitArticle=$false
        if($line -match '^제\s*(?<a>[1-9]\d{0,3})\s*조(?:\s*의\s*(?<s>[1-9]\d{0,2}))?(?=\s|[（(①-⑳]|$)'){
            $article=SR-Article $Matches.a $Matches.s
            $paragraph='';$explicitArticle=$true
            if($line.Length -le 105){$heading=$line}
        }
        if($line -match '^(?:제\s*)?(?<p>[1-9]\d{0,2})\s*항(?=\s|[（(]|$)'){
            $paragraph='제'+$Matches.p+'항'
        }elseif($line -match '^[①-⑳]'){
            $paragraph='제'+([int]$line[0]-0x2460+1)+'항'
        }elseif(!$explicitArticle -and $article -and $line -match '^\((?<p>[1-9]\d{0,2})\)\s+'){
            # Numbered list marker is not a verified statute paragraph. Preserve its printed form.
            $paragraph='('+$Matches.p+')'
        }
        $normative=$line -match '(?:하여야|해야\s*한[다며]|해선\s*안|해서는\s*안|하여서는\s*안|하지\s*(?:않아야|말아야)|할\s*것(?:이다)?|일\s*것(?:이다)?|하여\s*주십시오|준수|필수|의무|제출(?:한[다며]|할)|승인(?:을\s*받|받)|시행한[다며]|검사한[다며]|설치한[다며]|적용한[다며]|확보한[다며]|사용한[다며]|금지|(?:이상|이하|초과|미만)[.。\s]|(?:shall|must)\b)'
        if(!$normative){
            $namedHeading=if(!$explicitArticle -and (SG-Named $line)){ST-Title $line}else{$null}
            if(!$explicitArticle -and !$namedHeading -and (SG-Named $line) -and $line -match '^(?:[IVXⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]+[.)]?\s*)?(?:공통\s*사항|일반\s*사항|총칙|특기\s*사항|공사\s*개요|.{1,24}(?:공사|설비))$'){$namedHeading=[pscustomobject]@{Label=$line;Depth=1}}
            if($namedHeading){
                $d=[Math]::Max(1,[int]$namedHeading.Depth)
                while($headingPath.Count -ge $d){$headingPath.RemoveAt($headingPath.Count-1)}
                while($headingPath.Count -lt ($d-1)){$headingPath.Add('')}
                $headingPath.Add($line);$heading=(@($headingPath|Where-Object {$_}) -join ' > ')
                $article='';$paragraph='';continue
            }
            if(!$explicitArticle -and $line.Length -le 95 -and $line -match '^(?:(?<top>제\s*\d+\s*(?:편|장))|(?<sec>제\s*\d+\s*절)|(?<numeric>\d{1,3}(?:\.\d{1,3}){0,4})[.\s]|(?<letter>[가-하])[.])\s*\S+') {
                $depth=if($Matches.top){1}elseif($Matches.sec){2}elseif($Matches.numeric){@($Matches.numeric.Split('.')).Count}else{3}
                while($headingPath.Count -ge $depth){$headingPath.RemoveAt($headingPath.Count-1)}
                while($headingPath.Count -lt ($depth-1)){$headingPath.Add('')}
                $headingPath.Add($line)
                $heading=(@($headingPath|Where-Object {$_}) -join ' > ')
                if($heading.Length -gt 180){$heading=$line}
                $article='';$paragraph=''
            }
            continue
        }
        if($line.Length -lt 10 -or $line.Length -gt 1200){continue}
        # Include location and the immutable quote so repeated wording at different source positions stays distinct.
        $seed=@($Project.Id,$Project.Case,$Doc.Id,$Doc.Sha,$l.Location,[string]$l.Offset,$line) -join [char]31
        $id='SR'+(SR-Hash $seed).Substring(0,28)
        if(!$seen.Add($id)){continue}
        $title=if($heading){$heading}else{$line.Substring(0,[Math]::Min(86,$line.Length))}
        [pscustomobject]@{Id=$id;DocId=[string]$Doc.Id;DocSha=[string]$Doc.Sha;DocName=[string]$Doc.Name;Case=[string]$Project.Case;
            Location=[string]$l.Location;Page=[int]$l.Page;Sheet=[string]$l.Sheet;Cell=[string]$l.Cell;
            Article=$article;Paragraph=$paragraph;Quote=$line;Title=$title;HeadingPath=(@($headingPath|Where-Object {$_}) -join ' > ')}
        if(--$Limit -le 0){return}
    }
}
function SR-Collect($Project,$Catalog){
    if(!$Project -or $Project.Id -cnotmatch '^[a-f0-9]{32}$' -or !$Project.Path){return}
    $tags=Get-ArtCraftIntakeTagMap $Project
    $docs=@($Catalog|Where-Object {SR-IsSpec $Project $_ $tags}|Select-Object -First 24)
    $groups=@{}
    $pdf=@($docs|Where-Object {$_.Ext -eq '.pdf' -or (HPAR-IsHancom $_)})
    if($pdf.Count -and (Get-Command ADT-CollectPdfRows -ErrorAction SilentlyContinue)){
        try{foreach($entry in @(ADT-CollectPdfRows $Project $pdf)){
            if(!$groups.ContainsKey($entry.DocId)){$groups[$entry.DocId]=[Collections.Generic.List[object]]::new()}
            $num=0
            foreach($s in $entry.Lines){$num++;$groups[$entry.DocId].Add([pscustomobject]@{Location=('PDF '+$entry.Page+'쪽 · 추출 '+$num+'줄');Text=[string]$s})}
        }}catch{}
    }
    $n=0
    foreach($doc in $docs){
        try{
            $null=E-OriginalPath $Project.Path $doc
            $parts=if($groups.ContainsKey($doc.Id)){$groups[$doc.Id]|Sort-Object @{Expression={[int]([regex]::Match($_.Location,'^\D*(\d+)').Groups[1].Value)}},@{Expression={[int]([regex]::Match($_.Location,'(\d+)줄$').Groups[1].Value)}}}
                elseif($doc.CacheSha -cmatch '^[a-f0-9]{64}$'){E-Parts $Project.Path $doc}
                else{@()}
            $candidates=@(SR-SourceRequirements $Project $doc $parts 700)
            if($doc.Ext -ceq '.xlsx'){
                $groupsBySheet=@($candidates|Group-Object Sheet)
                $candidates=@(for($i=0;$i -lt 72;$i++){
                    foreach($set in $groupsBySheet){if($set.Count -gt $i){$set.Group[$i]}}
                })
            }
            foreach($r in @($candidates|Select-Object -First ([Math]::Min(72,240-$n)))){$r;$n++}
            if($n -ge 240){return}
        }catch{}
    }
}
function SR-Packet($Rows){
    $keep=[Collections.Generic.List[object]]::new()
    $encoded=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $bytes=0
    $byDocument=@(SG-Groups $Rows|Group-Object DocId)
    $sets=@(for($i=0;$i -lt $Rows.Count;$i++){
        $more=$false
        foreach($d in $byDocument){if($d.Count -gt $i){$d.Group[$i];$more=$true}}
        if(!$more){break}
    })
    $pool=@(for($round=0;$round -lt 6;$round++){
        foreach($group in $sets){
            if($group.Members.Count -gt $round){[pscustomobject]@{Row=$group.Members[$round];Group=$group}}
        }
    })
    foreach($pair in $pool){
        $doc=$pair.Row
        if($keep.Count -ge 18){break}
        if($doc.Id -cnotmatch '^SR[a-f0-9]{28}$' -or !$doc.Quote -or $doc.Quote.Length -gt 1200 -or !$seen.Add($doc.Id)){continue}
        $record=[ordered]@{id=$doc.Id;file=$doc.DocName;location=$doc.Location;heading=$doc.Title;section=$pair.Group.Title;section_id=$pair.Group.Id;article=$doc.Article;paragraph=$doc.Paragraph;quote=$doc.Quote}
        $one=ConvertTo-Json -InputObject $record -Depth 4 -Compress
        $cost=[Text.Encoding]::UTF8.GetByteCount($one)+1
        if($bytes+$cost -gt 8500){continue}
        $bytes+=$cost;$keep.Add($doc);$encoded.Add($record)
    }
    [pscustomobject]@{Rows=$keep.ToArray();Json=(ConvertTo-Json -InputObject ([ordered]@{requirements=$encoded.ToArray()}) -Depth 5 -Compress)}
}
function SR-ShortText($Value,[int]$Max){
    if($Value -isnot [string]){return ''}
    $s=$Value.Trim()
    if(!$s -or $s.Length -gt $Max -or $s -match '[\x00-\x1f<>]|\[\[|(?i:https?://)'){return ''}
    $s
}
function SR-ParseEnrichment([string]$Response,$AllowedRows){
    $box='(?ms)^[ \t]*\x60{3}spec_analysis[ \t]*\r?\n(?<json>.*?)^[ \t]*\x60{3}[ \t]*(?:\r?\n|$)'
    $fences=[regex]::Matches($Response,$box)
    $rest=[regex]::Replace($Response,$box,'').TrimEnd()
    $items=[Collections.Generic.List[object]]::new()
    if($fences.Count -ne 1){return [pscustomobject]@{Text=$rest;Items=$items.ToArray()}}
    $body=$fences[0].Groups['json'].Value
    if(!$body -or [Text.Encoding]::UTF8.GetByteCount($body) -gt 22000){return [pscustomobject]@{Text=$rest;Items=$items.ToArray()}}
    try{$decoded=ConvertFrom-Json -InputObject $body -ErrorAction Stop}catch{return [pscustomobject]@{Text=$rest;Items=$items.ToArray()}}
    if(!$decoded -or $decoded -is [Array] -or @($decoded.items).Count -gt 18){return [pscustomobject]@{Text=$rest;Items=$items.ToArray()}}
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($row in @($AllowedRows)){if($row.Id -cmatch '^SR[a-f0-9]{28}$'){[void]$known.Add($row.Id)}}
    $data=@($decoded.items|Where-Object {$_ -and $_.id -is [string] -and $_.id -cmatch '^SR[a-f0-9]{28}$' -and $known.Contains($_.id)})
    $copies=@{};foreach($row in $data){$copies[$row.id]=[int]$copies[$row.id]+1}
    foreach($row in $data){
        if($copies[$row.id] -ne 1){continue}
        $summary=SR-ShortText $row.summary 260
        $detail=SR-ShortText $row.detail 520
        $laws=[Collections.Generic.List[object]]::new()
        $seenLaw=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($cand in @($row.laws|Select-Object -First 4)){
            $name=SR-ShortText $cand.name 90
            if(!$name -or $name -notmatch '^[\p{L}\p{N} .ㆍ·()\-]+$'){continue}
            $strArticle=SR-ShortText $cand.article 30
            if($strArticle -notmatch '^제\s*([1-9]\d{0,3})\s*조(?:\s*의\s*([1-9]\d{0,2}))?$'){continue}
            $a=SR-Article $Matches[1] $Matches[2]
            $p=0
            if($null -ne $cand.paragraph -and [string]$cand.paragraph -ne '0'){
                if([string]$cand.paragraph -notmatch '^(?:제\s*)?([1-9]\d{0,2})(?:\s*항)?$'){continue}
                $p=[int]$Matches[1]
            }
            if($seenLaw.Add($name+'|'+$a+'|'+$p)){$laws.Add([pscustomobject]@{Name=$name;Article=$a;Paragraph=$p})}
        }
        if($summary -or $detail -or $laws.Count){$items.Add([pscustomobject]@{Id=$row.id;Summary=$summary;Detail=$detail;Laws=$laws.ToArray()})}
    }
    [pscustomobject]@{Text=$rest;Items=$items.ToArray()}
}
