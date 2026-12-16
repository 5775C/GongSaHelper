#Requires -Version 5.1
# A legend association is an evidence overlay, not a rewrite of the source object.
function ADL-Key($Entry){
    if(!$Entry -or !$Entry.CanFocus -or [string]$Entry.StableKey -cnotmatch '^AT[a-f0-9]{64}$' -or
        [string]$Entry.DrawingId -cnotmatch '^G[a-f0-9]{32}$' -or [string]$Entry.DrawingSha -cnotmatch '^[a-f0-9]{64}$' -or
        !$Entry.Layout -or $null -eq $Entry.X -or $null -eq $Entry.Y){return}
    $x=ADT-Number $Entry.X;$y=ADT-Number $Entry.Y
    if($null -eq $x -or $null -eq $y -or [Math]::Abs($x) -gt 1e12 -or [Math]::Abs($y) -gt 1e12){return}
    $Entry.DrawingId+'|'+$Entry.DrawingSha+'|'+$Entry.Layout
}
function ADL-BlockKey($Entry){
    if($Entry.Kind -cne 'Block'){return}
    $v=([string]$Entry.Block).Trim()
    # Anonymous/dynamic variants and xref dependent definitions have no verified native identity here.
    if($v.Length -lt 2 -or $v.Length -gt 140 -or $v -match '(?:^\*|^A\$C[0-9A-F]+$|[|\p{Cc}\p{Cf}])' -or
       $v -notmatch '[\p{L}]'){return}
    $v.ToUpperInvariant()
}
function ADL-Clean([string]$Value){
    $v=ADT-Normal $Value
    $v -replace '(?i)%%[UOW]|\\[lLoO]',''
}
function ADL-Header([string]$Text){
    $t=(ADL-Clean $Text) -replace '[\s:：·.]',''
    if($t -match '^(?:기호|약호|기호표시|심벌|SYMBOLS?|MARK)$'){return 'symbol'}
    if($t -match '^(?:명칭(?:(?:및)?규격)?|품명(?:(?:및)?규격)?|명칭및설명|규격및명칭|내용|설명|적요|DESCRIPTION(?:[&+](?:CABLE)?(?:SCHEDULE|SCHDULE))?|NAME|ITEMNAME)$'){return 'description'}
    if($t -match '^(?:비고|REMARKS?|NOTES?)$'){return 'remarks'}
    ''
}
function ADL-Heading($Entry){
    if($Entry.Kind -cne 'Text' -or (ADL-Header $Entry.SourceText)){return $false}
    $text=(ADL-Clean $Entry.SourceText).Trim()
    if(!$text -or $text.Length -gt 90){return $false}
    return [bool]($Entry.IsLegendHeading -or $text -match '(?i)^(?:[\p{L}\p{N} ()·&-]{0,28})?(?:범\s*례(?:\s*표)?|기\s*호\s*표|LEGEND)(?:\s*(?:및|&)\s*(?:일반\s*사항|주기\s*사항|NOTES))?\s*$')
}
function ADL-Desc($Entry){
    if($Entry.Kind -cne 'Text' -or !$Entry.SourceText -or $Entry.IsLegendHeading){return}
    $txt=((ADL-Clean $Entry.SourceText) -replace '\s+',' ').Trim()
    if($txt.Length -lt 2 -or $txt.Length -gt 140 -or $txt -notmatch '\p{L}' -or
       $txt -match '^(?:[■□●○◇◈※*]|[0-9]+\s*[).]\s+)' -or
       $txt -match '(?:도면\s*참조|현장\s*여건|하여야|할\s*것|준수한다|시공한다)\s*[.]?$'){return}
    $txt
}
function ADL-CollectColumn($Legend,$SymbolHead,$DescHead,$HeadingPool,$Blocks,$TextRows){
    $h=[Math]::Max([double]$SymbolHead.Entry.TextHeight,[double]$DescHead.Entry.TextHeight)
    $hh=[double]$Legend.TextHeight
    $sx=[double]$SymbolHead.Entry.X;$sy=[double]$SymbolHead.Entry.Y
    $dx=[double]$DescHead.Entry.X;$gap=$dx-$sx
    if($h -le 0 -or $hh -le 0 -or $gap -lt 3*$h -or $gap -gt 55*$h -or
      [Math]::Abs($sy-[double]$DescHead.Entry.Y) -gt 0.75*$h){return}
    $floor=$sy-90*[Math]::Max($h,$hh)
    $right=$dx+0.40*$gap
    foreach($a in $HeadingPool){
        if($a.Entry.X -gt $dx+2*$h -and $a.Entry.X -lt $right){$right=[double]$a.Entry.X-0.5*$h}
    }
    $xmin=$sx-0.45*$gap;$split=$sx+0.26*$gap
    $localText=@(foreach($t in $TextRows){
        $r=$t.Entry
        if($r.X -ge $split -and $r.X -lt $right -and $r.Y -lt ($sy-$h) -and $r.Y -gt $floor -and
            $r.TextHeight -ge 0.20*$h -and $r.TextHeight -le 1.3*$h){$t}
    })
    # A repeated left edge describes the row's main label; optional specification/notes columns
    # start farther right. Do not infer which of several plausible text columns is the label
    # unless the first credible alignment repeats at least three distinct y positions.
    $anchor=$null;$leftBand=$null
    foreach($t in @($localText|Sort-Object {$_.Entry.X})){
        if($null -ne $anchor -and [Math]::Abs([double]$t.Entry.X-$anchor) -lt 0.5*$h){continue}
        $anchor=[double]$t.Entry.X
        $strip=@($localText|Where-Object {[Math]::Abs([double]$_.Entry.X-$anchor) -le 0.55*$h})
        if(@($strip.Entry.Y|Sort-Object -Unique).Count -ge 3){$leftBand=$strip;break}
    }
    if(!$leftBand){return}
    $localText=$leftBand
    $localBlocks=@(foreach($b in $Blocks){
        $r=$b.Entry
        if($r.X -ge $xmin -and $r.X -lt $split -and $r.Y -lt ($sy-$h) -and $r.Y -gt $floor){$b}
    })
    if($localBlocks.Count -lt 3 -or $localText.Count -lt 3 -or $localBlocks.Count -gt 180 -or $localText.Count -gt 360){return}
    $paired=@(foreach($b in $localBlocks){
        $row=@(foreach($t in $localText){
            $y=[double]$b.Entry.Y-[double]$t.Entry.Y
            if($y -ge (-0.22*[double]$t.Entry.TextHeight) -and $y -le (0.90*[double]$t.Entry.TextHeight)){$t}
        })
        if($row.Count -eq 1){[pscustomobject]@{Block=$b.Entry;Key=$b.Key;Text=$row[0].Entry;Label=$row[0].Label}}
    })
    # Never guess who owns a row shared by two different inserts.
    $one=@($paired|Group-Object {$_.Text.StableKey}|Where-Object Count -EQ 1|ForEach-Object {$_.Group[0]}|Sort-Object {$_.Block.Y} -Descending)
    if($one.Count -lt 3 -or ($sy-[double]$one[0].Block.Y) -gt 8*$h){return}
    $accepted=[Collections.Generic.List[object]]::new()
    $last=$sy
    foreach($o in $one){
        if(($last-[double]$o.Block.Y) -gt 5.5*$h){break}
        $last=[double]$o.Block.Y
        $accepted.Add($o)
    }
    $typeSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $nameSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($o in $accepted){[void]$typeSet.Add($o.Key);[void]$nameSet.Add($o.Label)}
    if($typeSet.Count -lt 3 -or $nameSet.Count -lt 3){return}
    [pscustomobject]@{X1=$xmin;X2=$right;Y1=($last-1.5*$h);Y2=([double]$Legend.Y+0.6*$hh);Rows=$accepted.ToArray();Heading=$Legend;SymbolHead=$SymbolHead.Entry;DescHead=$DescHead.Entry}
}
function ADL-Build($Rows){
    if(!$Rows -or !$Rows.Count){return}
    $spaces=@{}
    foreach($r in $Rows){
        $key=ADL-Key $r
        if(!$key){continue}
        if(!$spaces.ContainsKey($key)){$spaces[$key]=[Collections.Generic.List[object]]::new()}
        $spaces[$key].Add($r)
    }
    $found=@{};$bounds=@{};$placement=@{}
    foreach($scope in $spaces.Keys){
        $group=$spaces[$scope]
        $allHeads=[Collections.Generic.List[object]]::new()
        $titles=[Collections.Generic.List[object]]::new()
        $texts=[Collections.Generic.List[object]]::new()
        $blocks=[Collections.Generic.List[object]]::new()
        foreach($r in $group){
            if($r.Kind -ceq 'Block'){
                $b=ADL-BlockKey $r
                if($b){$blocks.Add([pscustomobject]@{Key=$b;Entry=$r})}
            }elseif($r.Kind -ceq 'Text'){
                $h=ADT-Number $r.TextHeight
                if($null -eq $h -or $h -lt 0.001 -or $h -gt 1e8){continue}
                $p=ADL-Header $r.SourceText
                if($p){$allHeads.Add([pscustomobject]@{Role=$p;Entry=$r})}
                elseif(ADL-Heading $r){$titles.Add($r)}
                else{$t=ADL-Desc $r;if($t){$texts.Add([pscustomobject]@{Label=$t;Entry=$r})}}
            }
        }
        if($blocks.Count){$placement[$scope]=$blocks}
        if(!$titles.Count -or $titles.Count -gt 80 -or !$allHeads.Count -or $allHeads.Count -gt 640 -or $blocks.Count -lt 3){continue}
        $boxes=[Collections.Generic.List[object]]::new()
        foreach($title in $titles){
            $tx=[double]$title.X;$ty=[double]$title.Y;$th=[double]$title.TextHeight
            $headerPool=@(foreach($k in $allHeads){
                $o=$k.Entry;$max=[Math]::Max($th,[double]$o.TextHeight)
                $offY=$ty-[double]$o.Y
                if([Math]::Abs($tx-[double]$o.X) -le 50*$max -and $offY -ge $max*.5 -and $offY -le (17*$max)){$k}
            })
            if(!$headerPool.Count -or $headerPool.Count -gt 30){continue}
            foreach($symbol in @($headerPool|Where-Object Role -CEQ 'symbol')){
                $x=[double]$symbol.Entry.X;$y=[double]$symbol.Entry.Y;$h=[double]$symbol.Entry.TextHeight
                $same=@($headerPool|Where-Object {[Math]::Abs([double]$_.Entry.Y-$y) -le .80*$h -and $_.Entry.X -gt $x+2*$h}|Sort-Object {$_.Entry.X})
                if(!$same.Count -or $same[0].Role -cne 'description'){continue}
                $box=ADL-CollectColumn $title $symbol $same[0] $same $blocks $texts
                if(!$box){continue}
                $boxes.Add($box)
                foreach($pair in $box.Rows){
                    $d=$pair.Block
                    $identity=$d.DrawingId+'|'+$d.DrawingSha+'|'+$pair.Key
                    $proof=[pscustomobject]@{Caption=$pair.Label;Heading=$title;SourceBlock=$d;SourceText=$pair.Text;SymbolHead=$box.SymbolHead;DescriptionHead=$box.DescHead}
                    if(!$found.ContainsKey($identity)){$found[$identity]=$proof}
                    elseif($found[$identity] -and
                       (([string]$found[$identity].Caption -replace '\s','') -ine ([string]$pair.Label -replace '\s',''))){
                        # Contradictory meanings for one block definition are unresolved.
                        $found[$identity]=$false
                    }
                }
            }
        }
        if($boxes.Count){
            $bounds[$scope]=$boxes
            foreach($e in $group){
                if($e.Kind -cnotin 'Block','Text','Attribute'){continue}
                foreach($box in $boxes){
                    if($e.X -ge $box.X1 -and $e.X -le $box.X2 -and $e.Y -ge $box.Y1 -and $e.Y -le $box.Y2){
                        [pscustomobject]@{Entry=$e;Table=[pscustomobject]@{Schema=1;HeadingKey=$box.Heading.StableKey;DrawingId=$e.DrawingId;DrawingSha=$e.DrawingSha;Layout=$e.Layout}}
                        break
                    }
                }
            }
        }
    }
    foreach($scope in $placement.Keys){
        foreach($item in $placement[$scope]){
            $entry=$item.Entry
            $id=$entry.DrawingId+'|'+$entry.DrawingSha+'|'+$item.Key
            $proof=$found[$id]
            if(!$proof -or $entry.IsLegend -or $entry.IsLegendHeading){continue}
            $inside=$false
            # An example inside a detected legend is never counted as a placement, even with the same native name.
            foreach($eligible in @($bounds[$scope])){
                if($eligible -and $entry.X -ge $eligible.X1 -and $entry.X -le $eligible.X2 -and $entry.Y -ge $eligible.Y1 -and $entry.Y -le $eligible.Y2){$inside=$true;break}
            }
            if($inside){continue}
            [pscustomobject]@{
                Entry=$entry
                Link=[pscustomobject]@{Schema=1;Kind='same-dwg-block';Caption=$proof.Caption;
                    SourceDrawingId=$proof.SourceBlock.DrawingId;SourceSha=$proof.SourceBlock.DrawingSha;SourceLayout=$proof.SourceBlock.Layout;
                    HeadingKey=$proof.Heading.StableKey;BlockKey=$proof.SourceBlock.StableKey;LabelKey=$proof.SourceText.StableKey;
                    SymbolHeaderKey=$proof.SymbolHead.StableKey;DescriptionHeaderKey=$proof.DescriptionHead.StableKey;
                    SourceX=$proof.SourceBlock.X;SourceY=$proof.SourceBlock.Y;SourceLabelX=$proof.SourceText.X;SourceLabelY=$proof.SourceText.Y;
                    SourceHandle=$proof.SourceBlock.Handle;PlacedHandle=$entry.Handle;PlacedX=$entry.X;PlacedY=$entry.Y;BlockName=$entry.Block;
                    Basis='같은 DWG 개정본 · 범례 열·행의 원본 블록과 동일한 블록 정의'}
            }
        }
    }
}
function ADL-Attach($Rows){
    foreach($one in @(ADL-Build $Rows)){
        if($one.Link){$one.Entry | Add-Member -NotePropertyName LegendPlacement -NotePropertyValue $one.Link -Force}
        elseif($one.Table){$one.Entry | Add-Member -NotePropertyName LegendTableContext -NotePropertyValue $one.Table -Force}
    }
}
function ADL-TableOriginal($Entry){
    $m=$Entry.LegendTableContext
    [bool]($m -and $m.Schema -eq 1 -and $m.HeadingKey -cmatch '^AT[a-f0-9]{64}$' -and $m.DrawingId -ceq $Entry.DrawingId -and $m.DrawingSha -ceq $Entry.DrawingSha -and $m.Layout -ceq $Entry.Layout)
}
function ADL-Placement($Entry){
    if(!$Entry -or $Entry.Kind -cne 'Block' -or $Entry.IsLegend -or $Entry.IsLegendHeading -or (ADL-TableOriginal $Entry)){return}
    $p=$Entry.LegendPlacement
    if($p -and $p.Schema -eq 1 -and $p.Kind -ceq 'same-dwg-block' -and $p.Caption -and
       $p.SourceDrawingId -ceq $Entry.DrawingId -and $p.SourceSha -ceq $Entry.DrawingSha -and
       $p.BlockKey -cmatch '^AT[a-f0-9]{64}$' -and $p.LabelKey -cmatch '^AT[a-f0-9]{64}$' -and
       $p.BlockKey -cne $Entry.StableKey -and $p.BlockName -ceq $Entry.Block -and $p.PlacedHandle -ceq $Entry.Handle){$p}
}
function ADL-OpenSource($Project,$Entry){
    $p=ADL-Placement $Entry
    if(!$p){throw '범례 근거가 없거나 이 도면 개정과 맞지 않아요.'}
    $anchor=[pscustomobject]@{StableKey=$p.BlockKey;DrawingId=$p.SourceDrawingId;DrawingSha=$p.SourceSha}
    $source=Resolve-ArtCraftDrawingTreeEntry $Project $anchor
    if($source.Kind -cne 'Block' -or (ADL-BlockKey $source) -cne (ADL-BlockKey $Entry) -or
       $source.Layout -cne $p.SourceLayout -or $source.Handle -cne $p.SourceHandle -or
       $source.X -ne $p.SourceX -or $source.Y -ne $p.SourceY){throw '범례 원본 블록을 현재 데이터에서 확인하지 못했어요.'}
    DT-Focus $Project $source -SkipSourceIcon
}
