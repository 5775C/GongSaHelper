#Requires -Version 5.1
# Revision-pinned view targets independent of the object-search filter.
function DN-Bounds($Values){
    if(@($Values).Count -ne 4){return}
    $b=@(foreach($v in $Values){$n=ADT-Number $v;if($null -eq $n -or [Math]::Abs($n) -gt 1e12){return};[double]$n})
    if($b.Count -ne 4 -or ($b[2]-$b[0]) -lt 1e-6 -or ($b[3]-$b[1]) -lt 1e-6){return}
    $b
}
function DN-SheetCode([string]$Name){
    if($Name -match '^(?<id>[A-Z]{1,5}[-_]?\d{2,5}[A-Z]?)(?=$|[ ._])'){
        $Matches.id.ToUpperInvariant()
    }
}
function DN-Candidate($Drawing,[string]$Kind,[string]$Caption,[string]$Layout,$Anchor,$Bounds,[string]$Basis){
    [pscustomobject]@{Key=$Drawing.Id+'|'+$Layout+'|'+$Kind+'|'+$Caption;Drawing=$Drawing;Kind=$Kind;Caption=$Caption;Layout=$Layout;Anchor=$Anchor;Bounds=@($Bounds);Basis=$Basis;Member=$null}
}
function DN-DrawingTargets($Drawing,$Entries){
    $label='모형 공간'
    DN-Candidate $Drawing '모형' $label 'Model' $null @() '등록 도면의 모형 공간'
    $valid=@($Entries|Where-Object {$_.DrawingId -ceq $Drawing.Id -and $_.DrawingSha -ceq $Drawing.Sha -and $_.Layout -cmatch '^[^\x00-\x1f]{1,170}$' -and $_.StableKey -cmatch '^AT[a-f0-9]{64}$' -and $_.CanFocus})
    if(!$valid.Count){return}
    foreach($p in @($valid|Where-Object Layout -CNE 'Model'|Group-Object Layout -CaseSensitive|Sort-Object Name)){
        DN-Candidate $Drawing '종이 배치' $p.Name $p.Name $null @() '추출된 종이 배치 이름'
    }
    $model=@($valid|Where-Object {$_.Layout -ceq 'Model' -and $null -ne (ADT-Number $_.X) -and $null -ne (ADT-Number $_.Y)})
    $frames=@($model|Where-Object {$_.ViewId -cmatch '^FAT[a-f0-9]{64}$' -and $_.ViewBasis -ceq '도곽과 제목이 확인된 구획' -and $_.ViewTitle}|Group-Object ViewId -CaseSensitive)
    $duplicate=@{}
    foreach($v in $frames){
        $entry=@($v.Group|Where-Object StableKey -CEQ $v.Name.Substring(1)|Select-Object -First 1)[0]
        if(!$entry){continue} # A frame without a matching anchored source title is not offered.
        $bounds=@(DN-Bounds $entry.ViewBounds)
        $caption=[string]$entry.ViewTitle
        $title=ADTV-Title $entry.SourceText
        if(!$title -and ($entry.SourceText -replace '\s','') -cne ($caption -replace '\s','')){continue}
        $code=''
        $ids=@($v.Group|Where-Object {$_.Kind -ceq 'Attribute' -and $_.Tag -match '^(?:DRAWING[_ -]?(?:NO|NUMBER)|SHEET[_ -]?(?:NO|NUMBER)|도면번호)$'}|ForEach-Object {DN-SheetCode ([string]$_.SourceText).Trim()}|Sort-Object -Unique)
        if($ids.Count -eq 1){$code=$ids[0]}elseif(!$ids.Count -and $frames.Count -eq 1){$code=DN-SheetCode $Drawing.Name}
        if($code -and $caption -notmatch ('^'+[regex]::Escape($code)+'\b')){$caption=$code+' · '+$caption}
        if(@($frames|Where-Object {$_.Group[0].ViewTitle -ceq $entry.ViewTitle}).Count -gt 1){$caption+=' · 표제 '+$entry.Handle}
        $basis=if($bounds.Count -eq 4){'확인된 도곽 범위'}else{'구버전 색인 · 도곽 제목 위치'}
        DN-Candidate $Drawing '도면' $caption 'Model' $entry $bounds $basis
        if($title -and $title.Floor -and $entry.Floor -and $entry.Floor -ceq $title.Floor){
            DN-Candidate $Drawing '층' ($title.Floor+' · '+$caption) 'Model' $entry $bounds $basis
        }
        $duplicate[$entry.StableKey]=$true
    }
    # Estimated grid positions are not frame bounds. When the primary source title
    # is grounded by its own entity, offer only that exact label as a fallback.
    foreach($group in @($model|Where-Object {$_.ViewId -cmatch '^GAT[a-f0-9]{64}$' -and $_.ViewBasis -ceq '반복 도곽과 제목으로 추정한 구획'}|Group-Object ViewId -CaseSensitive)){
        $anchor=@($group.Group|Where-Object StableKey -CEQ $group.Name.Substring(1)|Select-Object -First 1)[0]
        if(!$anchor){continue}
        $title=ADTV-Title $anchor.SourceText
        if(!$title -or $title.Caption -cne $anchor.ViewTitle){continue}
        $label=$title.Caption+' · 표제 '+$anchor.Handle
        DN-Candidate $Drawing '도면' $label 'Model' $anchor @() '도곽 추정 · 원문 제목 위치'
        if($title.Floor){DN-Candidate $Drawing '층' ($title.Floor+' · '+$label) 'Model' $anchor @() '층이 명시된 제목 위치'}
        $duplicate[$anchor.StableKey]=$true
    }
    # A title-block text in a printed inventory is just a reference to another
    # drawing. Without a verified frame, do not navigate that row as a sheet.
    $isIndex=$Drawing.Name -match '도면\s*(?:목록|일람)|(?:drawing|sheet)[ _-]?(?:list|index)'
    if(!$isIndex){
        foreach($x in $model){if((RFP-Type $x.SourceText) -ceq '도면 목록'){$isIndex=$true;break}}
    }
    if(!$isIndex){
        $labels=@(foreach($r in $model){
            if($r.Kind -cne 'Text' -or $r.IsLegend){continue}
            $t=ADTV-Title $r.SourceText
            if($t){[pscustomobject]@{Entry=$r;Title=$t}}
        })
        $byTitle=@($labels|Group-Object {$_.Title.Caption} -CaseSensitive)
        $oneFileCode=if($byTitle.Count -eq 1){DN-SheetCode $Drawing.Name}else{''}
        foreach($g in $byTitle){
            if($g.Count -ne 1){continue}
            $pick=$g.Group[0];$e=$pick.Entry
            if($duplicate.ContainsKey($e.StableKey) -or $e.ViewId -or (!$oneFileCode -and $e.Layer -notmatch '(?i)^(?:TEXT[-_ .]?T|(?:SHEET[-_ .]?)?TITLE(?:[-_ .]?TEXT)?|도면[-_ .]?제목|표제(?:란)?)$')){continue}
            $c=$(if($oneFileCode){$oneFileCode+' · '})+$pick.Title.Caption
            DN-Candidate $Drawing '도면' $c 'Model' $e @() '도곽 미확인 · 원문 제목 위치'
            if($pick.Title.Floor){DN-Candidate $Drawing '층' ($pick.Title.Floor+' · '+$c) 'Model' $e @() '층이 명시된 평면도 제목 위치'}
        }
    }
    $rooms=@($model|Where-Object {$_.ViewId -cmatch '^[FG]AT[a-f0-9]{64}$' -and $_.Room -and $_.RoomBasis -ceq '실명과 설비가 같은 닫힌 실 경계 안' -and
        $_.RoomEvidence -cmatch '^[A-Fa-f0-9]{1,16},[A-Fa-f0-9]{1,16}$'}|Group-Object { $_.ViewId+'|'+$_.RoomEvidence.Split(',')[0] } -CaseSensitive)
    $byHandle=@{}
    foreach($r in $model){
        if($r.Kind -cnotin 'Text','Attribute'){continue}
        if($byHandle.ContainsKey($r.Handle)){$byHandle[$r.Handle]=$false}else{$byHandle[$r.Handle]=$r}
    }
    foreach($room in $rooms){
        if(@($room.Group.Room|Sort-Object -Unique).Count -ne 1){continue}
        $r=$room.Group[0]
        $anchor=$byHandle[$r.RoomEvidence.Split(',')[1]]
        if(!$anchor -or $anchor.ViewId -cne $r.ViewId -or (ADTV-RoomLabel $anchor) -cne $r.Room){continue}
        $bounds=@(DN-Bounds $r.RoomBounds)
        if($bounds.Count -and !($anchor.X -gt $bounds[0] -and $anchor.Y -gt $bounds[1] -and $anchor.X -lt $bounds[2] -and $anchor.Y -lt $bounds[3])){continue}
        $c=$r.Room+' · '+$(if($r.Floor){$r.Floor}else{$r.ViewTitle})+' · 경계 '+$r.RoomEvidence.Split(',')[0]
        $target=DN-Candidate $Drawing '구역' $c 'Model' $anchor $bounds $(if($bounds.Count -eq 4){'닫힌 실 경계 범위'}else{'구버전 색인 · 실명 위치'})
        $target.Member=$r
        $target
    }
}
function DN-PdfFiles($Project,$Catalog){
    $tags=Get-ArtCraftIntakeTagMap $Project
    foreach($d in @($Catalog)){
        if($d -and $d.Case -ceq $Project.Case -and (Test-ArtCraftPdfDrawing $d $tags)){$d}
    }
}
function DN-PdfCount($Project,$Doc){
    DN-PdfCountFile (E-OriginalPath $Project.Path $Doc)
}
function DN-PdfCountFile([string]$Path){
    # Count the verified PDF, not its highest indexed physical page.
    EP-PdfiumPageCount $PSScriptRoot $Path
}



# Prefer explicit title fields; find only defensible headings among loose PDF text.
function DN-PdfClean([string]$Text){
    ($Text -replace '[\s\p{Cc}\p{Cf}]+',' ').Trim()
}
function DN-PdfHeading([string]$Text){
    $s=DN-PdfClean $Text
    if(!$s -or $s.Length -gt 96 -or $s -match '[;!?。]|(?:참조|확인|적용|따름|보기)\s*[.]?$'){return}
    $compact=$s -replace '\s+',''
    if($compact -match '^(?:통신|전기|기계|소방|건축|토목)?(?:범례(?:및주기사항)?|기호표|도면목록(?:표)?)(?:\([가-힣A-Za-z]+\))?$' -or
       $s -match '(?i)^(?:cable|equipment|panel|fixture)\s+schedule$'){return $s}
    if($s -match '(?i)^(?:\d+[.)]\s*)?(?:범\s*례|기호\s*표|일반\s*사항|특기\s*사항|공통\s*사항|주기\s*사항|도면\s*목록(?:\s*표)?|legend|general notes|drawing list)$' -or
       ($s -replace '\s+','') -match '(?:평면도|배치도|상세도|단면도|입면도|계통도|구성도|결선도|배선도|전개도)(?:[-–]\d+)?$' -or
       $s -match '(?i)(?:floor\s+plan|site\s+plan|block\s+diagram|wiring\s+diagram)\s*(?:[-–]\s*\d+)?$'){
        return $s
    }
}
function DN-PdfSheetFields($Lines){
    $codeRx='(?i)^\s*(?:DRAWING\s*(?:NO\.?|NUMBER)|도\s*면\s*번\s*호)\s*[:：]?\s*(?<v>.*)$'
    $titleRx='(?i)^\s*(?:DRAWING\s*TITLE|도\s*면\s*(?:제\s*목|명))\s*[:：]?\s*(?<v>.*)$'
    $codeValue='(?i)^[A-Z]{1,5}\s*[-.]?\s*[0-9](?:\s*[0-9]){1,4}[A-Z]?$'
    $codes=[Collections.Generic.List[string]]::new();$looseCodes=[Collections.Generic.List[string]]::new()
    $titles=[Collections.Generic.List[string]]::new();$headings=[Collections.Generic.List[string]]::new()
    $hasLegend=$false
    if($Lines.Count -ge 8){
        $fragment=[Text.StringBuilder]::new()
        foreach($line in $Lines){
            $frag=(DN-PdfClean $line) -replace '\s+',''
            if($frag -cmatch '^[가-힣]$'){
                [void]$fragment.Append($frag)
                if($fragment.Length -gt 14){[void]$fragment.Remove(0,1)}
                if($fragment.ToString().EndsWith('범례및주기사항',[StringComparison]::Ordinal)){$hasLegend=$true;break}
            }else{[void]$fragment.Clear()}
        }
    }
    for($i=0;$i -lt $Lines.Count;$i++){
        $s=DN-PdfClean $Lines[$i]
        if($s -match $codeRx){
            $v=$Matches.v
            if(!$v -and $i+1 -lt $Lines.Count){$v=DN-PdfClean $Lines[$i+1]}
            if($v -match $codeValue){$codes.Add(($v -replace '\s+','').ToUpperInvariant())}
        }
        if($s -match $titleRx){
            $v=$Matches.v
            if(!$v -and $i+1 -lt $Lines.Count){$v=DN-PdfHeading $Lines[$i+1]}
            if($v -and $v.Length -le 105 -and $v -notmatch $codeValue){$titles.Add($v)}
        }
        if($s -match '(?i)^[A-Z]{1,5}\s*[-.]\s*[0-9](?:\s*[0-9]){1,4}[A-Z]?$'){$looseCodes.Add(($s -replace '\s+','').ToUpperInvariant())}
        if($s -match '(?:축\s*척|(?i:\bscale\b))' -and $s -match '(?i)(?<![A-Z0-9])(?<n>[A-Z]{1,5}\s*[-]\s*[0-9]\s*[0-9]\s*[0-9][A-Z]?)(?![A-Z0-9])'){
            $looseCodes.Add(($Matches.n -replace '\s+','').ToUpperInvariant())
        }
        $h=DN-PdfHeading $s
        if(!$h -and $s -match '축\s*척\s*[:：]\s*(?:NONE|1\s*/\s*\d+)\s*(?<legend>(?:통\s*신|전\s*기|소\s*방)?\s*범\s*례\s*및\s*주\s*기\s*사\s*항)$'){$h=$Matches.legend}
        if($h){$headings.Add($h)}
    }
    if($hasLegend -and !@($headings|Where-Object {($_ -replace '\s+','') -match '범례및주기사항'}).Count){$headings.Add('범례 및 주기사항')}
    $titles=@($titles|Select-Object -Unique);$codes=@($codes|Select-Object -Unique)
    $headings=@($headings|Select-Object -Unique);$looseCodes=@($looseCodes|Select-Object -Unique)
    $isIndex=@($headings|Where-Object {($_ -replace '\s+','') -match '도면목록|(?i:drawinglist)'}).Count -gt 0
    $title=if($titles.Count -eq 1){$titles[0]}elseif(!$isIndex -and !$titles.Count -and $headings.Count -eq 1){$headings[0]}
    $code=if($codes.Count -eq 1){$codes[0]}elseif(!$codes.Count -and !$isIndex -and $title -and $looseCodes.Count -eq 1){$looseCodes[0]}
    [pscustomobject]@{Code=$code;Title=$title;ExplicitTitle=($titles.Count -eq 1);Headings=@($titles+$headings|Select-Object -Unique)}
}
# AI reads the physical page, but its transcription is not native PDF text.
# Only an explicit field with a matching visible quote can label a page.
function DN-PdfVisualSheet($Items){
    $titles=[Collections.Generic.List[string]]::new();$codes=[Collections.Generic.List[string]]::new()
    foreach($item in $Items){
        $label=(DN-PdfClean ([string]$item.label)) -replace '[\s:：._-]+',''
        $v=DN-PdfClean ([string]$item.value)
        $q=DN-PdfClean ([string]$item.verbatim)
        if(!$v -or !$q -or $v.Length -gt 105 -or (($q -replace '\s+','').IndexOf(($v -replace '\s+',''),[StringComparison]::OrdinalIgnoreCase) -lt 0)){continue}
        if($label -match '^(?:도면명|도면제목|drawingtitle|drawingname|sheettitle)$' -and
           $v -notmatch '^(?:도면명|도면제목|drawing title|미확인|판독 불가|불명|unknown|unreadable|n/?a)$' -and
           $v -match '[\p{L}]' -and $v -notmatch '^[A-Z]{1,6}\s*[-._ ]?\s*\d+[A-Z]?$'){
            $titles.Add($v)
        }elseif($label -match '^(?:도면번호|drawingno|drawingnumber|sheetno|sheetnumber)$' -and
           $v -match '^[A-Z0-9]{1,6}(?:\s*[-._]\s*[A-Z0-9]{1,8}){0,3}$' -and $v -match '\d'){
            $codes.Add(($v -replace '\s+','').ToUpperInvariant())
        }
    }
    $tt=@($titles|Sort-Object -Unique);$cc=@($codes|Sort-Object -Unique)
    [pscustomobject]@{Title=$(if($tt.Count -eq 1){$tt[0]});Code=$(if($cc.Count -eq 1){$cc[0]})}
}

function DN-PdfVisualItems($Items){
    foreach($v in $Items){
        $quote=DN-PdfClean ([string]$v.verbatim)
        $label=DN-PdfClean ([string]$v.label)
        $value=DN-PdfClean ([string]$v.value)
        $heading=DN-PdfHeading $quote
        if(!$heading -and $value -and $quote.IndexOf($value,[StringComparison]::OrdinalIgnoreCase) -ge 0){$heading=DN-PdfHeading $value}
        if($heading){$heading;continue}
        # Keep concrete visual annotations, not prose or an uncited model label.
        if(!$quote -or $quote.Length -gt 120 -or !$value){continue}
        if($label -match '(?i)도면\s*(?:번호|명|제목)|drawing\s*(?:no|title)|설비|장비|기호|배관|배선|케이블|치수|축척|equipment|conduit|cable|dimension|scale' -and
           $quote.IndexOf($value,[StringComparison]::OrdinalIgnoreCase) -ge 0){$quote}
    }
}

# The physical page is the ID. Printed identifiers are optional labels, never navigation keys.
function DN-PdfPageIndex($Project,$Doc,[string]$Query='',[int]$Count=0){
    if($Count -lt 1){$Count=DN-PdfCount $Project $Doc}
    $limit=$Count
    $byPage=@{};$visual=@{}
    $db=AD-ProjectDb $Project
    if([IO.File]::Exists($db)){
        $tables=@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name IN ('ac_tree_pdf','ac_pdf_visual_candidate');" -ReadOnly)
        $id=AD-Literal ([string]$Doc.Id);$sha=AD-Literal ([string]$Doc.Sha)
        if($tables.name -contains 'ac_tree_pdf'){
            foreach($r in @(AD-Query $db "SELECT page AS pg,lines FROM ac_tree_pdf WHERE doc_id=$id AND sha=$sha AND page BETWEEN 1 AND $limit ORDER BY page;" -ReadOnly)){$byPage[[int]$r.pg]=$r}
        }
        if($tables.name -contains 'ac_pdf_visual_candidate'){
            $sql=@"
SELECT page AS pg,json_extract(body,'$.items') AS items FROM ac_pdf_visual_candidate
WHERE doc_id=$id AND sha=$sha AND state='candidates' AND page BETWEEN 1 AND $limit
ORDER BY page,updated_utc DESC,model,profile;
"@
            foreach($r in @(AD-Query $db $sql -ReadOnly)){
                if(!$r.items){continue}
                if(!$visual.ContainsKey([int]$r.pg)){$visual[[int]$r.pg]=[Collections.Generic.List[object]]::new()}
                $decoded=ConvertFrom-Json -InputObject ([string]$r.items)
                foreach($item in $decoded){if($item){$visual[[int]$r.pg].Add($item)}}
            }
        }
    }
    $fileMatch=$Query -and $Doc.Name.IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -ge 0
    $wantedPage=0
    if($Query -match '^(?:PDF\s*)?([1-9][0-9]{0,8})\s*(?:쪽|p)$'){$wantedPage=[int]$Matches[1]}
    $rows=@(for($p=1;$p -le $limit;$p++){
        $r=$byPage[$p]
        $lines=@(if($r -and $r.lines){$decoded=ConvertFrom-Json -InputObject ([string]$r.lines);foreach($line in $decoded){if($line -is [string] -and ![string]::IsNullOrWhiteSpace($line)){$line}}})
        $fields=DN-PdfSheetFields $lines
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        
        $items=[Collections.Generic.List[object]]::new()
        foreach($h in $fields.Headings){
            if($seen.Add(($h -replace '\s+',''))){$items.Add([pscustomobject]@{Label=$h;Visual=$false})}
        }
        foreach($h in @(DN-PdfVisualItems $visual[$p])){
            if($seen.Add(($h -replace '\s+',''))){$items.Add([pscustomobject]@{Label=$h;Visual=$true})}
        }
        $ai=DN-PdfVisualSheet $visual[$p]
        $code=$fields.Code;$title=$fields.Title
        if(!$fields.ExplicitTitle -and $ai.Title){
            $title='AI 도면명 후보: '+$ai.Title
            if($seen.Add(($ai.Title -replace '\s+',''))){$items.Add([pscustomobject]@{Label=$ai.Title;Visual=$true})}
        }
        if(!$code -and $ai.Code){
            $code='AI 도면번호 후보: '+$ai.Code
            if($seen.Add(($ai.Code -replace '\s+',''))){$items.Add([pscustomobject]@{Label=$ai.Code;Visual=$true})}
        }
        $caption=(@(('PDF '+$p+'쪽'),$code,$title)|Where-Object {$_}) -join ' · '
        $hit='';$visualHit=$false
        if($Query -and !$fileMatch -and $wantedPage -ne $p){
            foreach($l in $lines){if($l.IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -ge 0){$hit=$l;break}}
            if(!$hit){
                foreach($v in $visual[$p]){
                    $qv=DN-PdfClean ([string]$v.verbatim)
                    if($qv -and (($qv+' '+$v.label+' '+$v.value+' '+$v.unit).IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -ge 0)){$hit=$qv;$visualHit=$true;break}
                }
            }
            if(!$hit -and $caption.IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        }
        if($hit.Length -gt 280){$hit=$hit.Substring(0,280)}
        if($hit -and $seen.Add(($hit -replace '\s+','')) -and $caption.IndexOf($hit,[StringComparison]::OrdinalIgnoreCase) -lt 0){$items.Add([pscustomobject]@{Label=$hit;Visual=$visualHit})}
        [pscustomobject]@{Page=$p;Caption=$caption;Hit=$hit;Indexed=($lines.Count -gt 0);Items=$items.ToArray()}
    })
    [pscustomobject]@{Pages=$rows;Count=$Count;Indexed=$byPage.Count;VisualIndexed=$visual.Count;Limit=$limit;Filtered=[bool]$Query}
}
function DN-OpenRegisteredPdf($Project,[string]$Id,[string]$Sha,[int]$Page,[string]$Term){
    if(!(DT-SameProject $Project)){throw '이 도면이 속한 공사를 먼저 열어주세요.'}
    $current=@(DN-PdfFiles $Project $script:catalog|Where-Object {$_.Id -ceq $Id -and $_.Sha -ceq $Sha})
    if($current.Count -ne 1){throw 'PDF 도면의 분류나 개정이 바뀌었어요. 목록을 새로고침하세요.'}
    if($Page -lt 0){throw 'PDF 이동 쪽이 올바르지 않아요.'}
    MR-OpenRegisteredOriginal $current[0] $Page @($Term)
}

function DN-CadCraftTarget($Project,$Row,[string]$Layout,$Bounds,[int]$Port,$OpenAttempt=$null,[switch]$Reconnect){
    $work=Get-ArtCraftRegisteredDrawingWork $Project $Row
    $opened=if($OpenAttempt){Open-ArtCraftRegisteredDrawingOnce $Project $Row $Port $OpenAttempt -Reconnect:$Reconnect}
        else{Open-ArtCraftRegisteredDrawing $Project $Row $Port}
    if($opened.info.dirty -ne $false -or $opened.info.blockEditor){throw '편집이 끝난 뒤 도면 위치로 이동하세요.'}
    Assert-CraftActivePath $opened.info $work.DrawingPath
    if($Layout -cne 'Model'){
        if($Layout -cnotmatch '^[^\x00-\x1f]{1,170}$'){throw '배치 이름이 올바르지 않아요.'}
        $layouts=@(ADT-ViewCommand $Port 'layout.list' @{})
        if(@($layouts|Where-Object {$_.name -ceq $Layout}).Count -ne 1){throw '원본에 이 종이 배치가 없어요.'}
        if((Get-CraftIdentity $Port).fingerprint -cne $opened.fingerprint){throw '도면이 바뀌었어요.'}
        $null=ADT-ViewCommand $Port 'layout.set' @{name=$Layout}
        # The general object-binding inspector is intentionally Model-only.
        $now=Invoke-Craft -Port $Port -Action Inspect
        Assert-CraftActivePath $now $work.DrawingPath
        if($now.dirty -ne $false -or $now.blockEditor -or (Get-CraftDiskSha $work.DrawingPath) -cne $Row.Sha){throw '종이 배치의 원본 개정을 확인하지 못했어요.'}
        $landed=@(ADT-ViewCommand $Port 'layout.list' @{})
        if(@($landed|Where-Object {$_.current -eq $true -and $_.name -ceq $Layout}).Count -ne 1){throw '요청한 종이 배치에 도착하지 못했어요.'}
        $after=Invoke-Craft -Port $Port -Action Inspect
        Assert-CraftActivePath $after $work.DrawingPath
        if($after.dirty -ne $false -or $after.blockEditor -or $after.space -ceq 'Model' -or (Get-CraftDiskSha $work.DrawingPath) -cne $Row.Sha){throw '이동 중 활성 도면이나 배치가 바뀌었어요.'}
        return [pscustomobject]@{info=$after;Paper=$true}
    }elseif((Get-CraftIdentity $Port).fingerprint -cne $opened.fingerprint){throw '도면이 바뀌었어요.'}
    $active=Get-CraftIdentity $Port
    Assert-CraftActivePath $active.info $work.DrawingPath
    if($active.info.dirty -ne $false -or $active.info.blockEditor -or (Get-CraftDiskSha $work.DrawingPath) -cne $Row.Sha){throw '현재 등록된 도면 개정을 확인하지 못했어요.'}
    if($active.info.space -cne 'Model'){throw '활성 모형 공간이 확인되지 않아요.'}
    if($Bounds.Count -eq 4){
        $null=ADT-ViewCommand $Port 'zoom' @{mode='window';p1=@($Bounds[0],$Bounds[1]);p2=@($Bounds[2],$Bounds[3])}
    }else{$null=ADT-ViewCommand $Port 'zoom' @{mode='extents'}}
    $final=Get-CraftIdentity $Port
    if($final.fingerprint -cne $active.fingerprint){throw '이동 중 활성 도면이나 배치가 바뀌었어요.'}
    if($Bounds.Count -eq 4){
        $center=@($final.info.view.center)
        $ww=$Bounds[2]-$Bounds[0];$hh=$Bounds[3]-$Bounds[1]
        if($center.Count -ne 2 -or $null -eq (ADT-Number $center[0]) -or $null -eq (ADT-Number $center[1]) -or
           [Math]::Abs($center[0]-($Bounds[0]+$Bounds[2])/2) -gt [Math]::Max(0.00001,$ww*.005) -or
           [Math]::Abs($center[1]-($Bounds[1]+$Bounds[3])/2) -gt [Math]::Max(0.00001,$hh*.005) -or
           [double]$final.info.view.height -lt $hh*.99){throw 'CADCraft에서 요청한 범위 중심과 화면 크기를 확인하지 못했어요.'}
    }
    $final
}
function DN-Jump($Project,$Target){
    if(!(DT-SameProject $Project) -or !$Target){throw '이 대상이 속한 공사를 다시 열어주세요.'}
    if($script:job -or $script:agentRun){throw '현재 작업이 끝난 뒤 다시 눌러주세요.'}
    $d=$Target.Drawing
    $row=Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$d.Id;Sha=$d.Sha})
    $bounds=@(DN-Bounds $Target.Bounds)
    if($Target.Anchor){
        $live=Resolve-ArtCraftDrawingTreeEntry $Project $Target.Anchor
        if($live.Layout -cne $Target.Layout -or $live.DrawingId -cne $row.Id -or $live.DrawingSha -cne $row.Sha){throw '도면 위치나 개정이 바뀌었어요.'}
        if(!$bounds.Count){
            DT-Focus $Project $live -SkipSourceIcon
            return ($Target.Caption+' · '+$Target.Basis)
        }
        if($Target.Kind -ceq '구역'){
            # The named label is the jump anchor; the matching contour lives on
            # other indexed members. Re-resolve those against the current revision.
            $member=Resolve-ArtCraftDrawingTreeEntry $Project $Target.Member
            if(!$member -or $member.DrawingId -cne $row.Id -or $member.Layout -cne $live.Layout -or $member.ViewId -cne $live.ViewId -or
               $member.RoomBasis -cne '실명과 설비가 같은 닫힌 실 경계 안' -or
               $member.RoomEvidence -notmatch (','+[regex]::Escape($live.Handle)+'$') -or
               (@(DN-Bounds $member.RoomBounds) -join '|') -cne ($bounds -join '|')){throw '이 개정에서 같은 가시 구역을 확인할 수 없어요.'}
        }elseif((@(DN-Bounds $live.ViewBounds) -join '|') -cne ($bounds -join '|')){throw '도곽 범위가 바뀌었어요.'}
    }elseif($bounds.Count -or $Target.Kind -cnotin '모형','종이 배치'){throw '확인된 이동 근거가 없어요.'}
    $null=CVX-RequireForOpen
    if(CVX-IsCustom){
        CVX-DisplayRegistered $Project $row
        return '사용자 지정 CAD로 도면을 열었어요. 배치나 좌표는 직접 이동해 주세요.'
    }else{
        $port=Get-CadUiPort
        $id=DN-CadCraftTarget $Project $row $Target.Layout $bounds $port
        if(!$id.Paper){
            Set-ArtCraftDrawingBinding $port $id
            if($script:leftWorkspace){[void](Show-ArtCraftCadSurface $port $id)}
        }
        try{$t=AZ-CadTarget;[void][ArtCraftCadDock]::RaiseVerified($t.Port,$t.Exe,$t.Handle)}catch{}
    }
    $Target.Caption+' · '+$Target.Basis
}
function DN-QueuePdfCount($Ui,$Doc){
    # Keep at most one PDF count active per picker. A newer selection is handled when
    # the running count ends; a result for a closed picker or old selection is ignored.
    if($Ui.PdfJob){$Ui.PdfPending=$Doc;return}
    $Ui.PdfPending=$null
    $pipe=[PowerShell]::Create();$timer=[Windows.Forms.Timer]::new();$timer.Interval=120
    try{
        $work={param($Main,$Project,$Source) $ErrorActionPreference='Stop';. $Main -CoreOnly;DN-PdfCount $Project $Source}
        $null=$pipe.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($Ui.Project).AddArgument($Doc)
        $state=[pscustomobject]@{Ui=$Ui;Pipe=$pipe;Call=$pipe.BeginInvoke();Generation=[int]$Ui.SelectionGeneration}
        $timer.Tag=$state;$Ui.PdfJob=$state
        $timer.Add_Tick({
            param($sender,$e)
            $j=$sender.Tag
            if(!$j.Call.IsCompleted){return}
            $sender.Stop()
            $ui=$j.Ui
            try{
                $value=@($j.Pipe.EndInvoke($j.Call))
                if($ui.Window.IsDisposed -or !(DT-SameProject $ui.Project) -or $ui.SelectionGeneration -ne $j.Generation){return}
                if($j.Pipe.Streams.Error.Count -or $value.Count -ne 1 -or [int]$value[0] -lt 1){throw 'PDF page count validation failed'}
                $ui.PageCount=[int]$value[0]
                $ui.Page.Value=1;$ui.Page.Maximum=$ui.PageCount;$ui.Page.Enabled=$true
                $ui.PdfHint.Text='실제 PDF 쪽 / '+$ui.PageCount
                $ui.Info.Text='인쇄된 도면번호가 아닌 PDF 파일의 실제 쪽 번호예요.'
                $ui.Go.Enabled=$true
            }catch{
                if(!$ui.Window.IsDisposed -and (DT-SameProject $ui.Project) -and $ui.SelectionGeneration -eq $j.Generation){
                    $ui.PdfHint.Text='쪽수 확인 실패';$ui.Info.Text='PDF의 실제 쪽을 확인하지 못했어요. 원본을 확인해 주세요.'
                }
            }finally{
                $j.Pipe.Dispose();$sender.Dispose();$ui.PdfJob=$null
                if(!$ui.Window.IsDisposed -and (DT-SameProject $ui.Project) -and $ui.PdfPending){DN-QueuePdfCount $ui $ui.PdfPending}
            }
        })
        $timer.Start()
    }catch{
        $Ui.PdfJob=$null;$timer.Dispose();$pipe.Dispose()
        $Ui.PdfHint.Text='쪽수 확인 실패';$Ui.Info.Text='PDF의 실제 쪽을 확인하지 못했어요. 원본을 확인해 주세요.'
    }
}
function DN-SelectSource($S){
    $r=$S.Source.SelectedItem
    $S.List.Items.Clear()
    $S.PdfHint.Visible=$false;$S.Page.Visible=$false;$S.Go.Enabled=$false
    $S.PageCount=0
    $S.PdfPending=$null
    $S.SelectionGeneration++
    if(!$r){$S.Info.Text='현재 공사에 도면을 먼저 등록하세요.';return}
    if(!(DT-SameProject $S.Project)){$S.Info.Text='공사가 바뀌었어요. 이동 창을 다시 열어주세요.';return}
    if($r.Doc){
        $S.PdfHint.Visible=$true;$S.Page.Visible=$true;$S.Page.Enabled=$false
        $S.PdfHint.Text='쪽수 확인 중…'
        $S.Info.Text='PDF 실제 쪽수를 확인하는 중이에요.'
        DN-QueuePdfCount $S $r.Doc
        return
    }
    $hits=@(DN-DrawingTargets $r.Drawing $S.Snapshot.Entries)
    $S.List.BeginUpdate()
    try{foreach($h in $hits){
        $li=[Windows.Forms.ListViewItem]::new($h.Kind)
        [void]$li.SubItems.Add($h.Caption);[void]$li.SubItems.Add($h.Basis);$li.Tag=$h
        [void]$S.List.Items.Add($li)
    }}finally{$S.List.EndUpdate()}
    $S.Info.Text=if($hits.Count -le 1){'모형 공간만 확인됐어요. 도면 분석 뒤 확인된 도곽·층·구역을 표시합니다.'}else{'도곽 또는 경계가 확인된 범위를 우선 표시해요. 원문 제목 위치는 따로 표시합니다.'}
}
function DN-Run($S){
    try{
        if(!(DT-SameProject $S.Project)){throw '공사가 바뀌었어요. 이동 창을 다시 열어주세요.'}
        if($S.Source.SelectedItem.Doc){
            $d=$S.Source.SelectedItem.Doc
            $current=@(DN-PdfFiles $S.Project $script:catalog|Where-Object {$_.Id -ceq $d.Id -and $_.Sha -ceq $d.Sha})
            $p=[int]$S.Page.Value
            if($current.Count -ne 1 -or !$S.PageCount -or $p -lt 1 -or $p -gt $S.PageCount){throw '등록 도면의 현재 PDF 개정이나 쪽 번호를 다시 확인해 주세요.'}
            $null=E-OriginalPath $S.Project.Path $current[0]
            $result=Open-ArtCraftExternalPdf $S.Project.Path $current[0] $p
            if($result.TrackedProcess){MR-SchedulePdfPosition $result.TrackedProcess}
            $S.Info.Text=[string]$result.Message
            if($result.Message){Set-Status $result.Message}
        }elseif($S.List.SelectedItems.Count -eq 1){$S.Info.Text=DN-Jump $S.Project $S.List.SelectedItems[0].Tag}
    }catch{$S.Info.Text=$_.Exception.Message}
}
function DN-Show {
    $p=$script:managedProject
    if(!$p){Set-Status '공사를 먼저 열어주세요.';return}
    foreach($old in @($f.OwnedForms)){
        if($old.Name -cne 'ArtCraftDrawingNavigation' -or $old.IsDisposed){continue}
        if($old.Tag.Project.Id -ceq $p.Id -and $script:dtUi -and [object]::ReferenceEquals($old.Tag.Snapshot,$script:dtUi.Snapshot) -and [object]::ReferenceEquals($old.Tag.Catalog,$script:catalog)){
            if($old.WindowState -eq 'Minimized'){$old.WindowState='Normal'};$old.Activate();return
        }
        $old.Close()
    }
    $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftDrawingNavigation';$w.Text='도면·층·구역 바로가기'
    $w.Font=$f.Font;$w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(800,610);$w.MinimumSize=[Drawing.Size]::new(560,360)
    $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.Padding=[Windows.Forms.Padding]::new(10);$g.RowCount=3;$g.ColumnCount=1
    foreach($n in 38,-1,46){[void]$g.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($n -lt 0){'Percent'}else{'Absolute'}),$(if($n -lt 0){100}else{$n})))}
    $w.Controls.Add($g)
    $fields=[Windows.Forms.TableLayoutPanel]::new();$fields.Dock='Fill';$fields.ColumnCount=3
    [void]$fields.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$fields.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))
    [void]$fields.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))
    $g.Controls.Add($fields,0,0)
    $source=[Windows.Forms.ComboBox]::new();$source.Name='ArtCraftDrawingNavigationSource';$source.AccessibleName='도면 파일';$source.DisplayMember='Caption';$source.DropDownStyle='DropDownList';$source.Dock='Fill';$fields.Controls.Add($source,0,0)
    $pageHint=Make-Label '';$pageHint.AutoSize=$true;$pageHint.Anchor='Left';$fields.Controls.Add($pageHint,1,0)
    $page=[Windows.Forms.NumericUpDown]::new();$page.Name='ArtCraftDrawingNavigationPdfPage';$page.AccessibleName='PDF 실제 쪽';$page.Minimum=1;$page.Value=1;$page.Width=78;$fields.Controls.Add($page,2,0)
    $list=[Windows.Forms.ListView]::new();$list.Name='ArtCraftDrawingNavigationTargets';$list.Dock='Fill';$list.View='Details';$list.FullRowSelect=$true;$list.HideSelection=$false;$list.MultiSelect=$false
    [void]$list.Columns.Add('구분',95);[void]$list.Columns.Add('이동 위치',380);[void]$list.Columns.Add('확인 근거',220);$g.Controls.Add($list,0,1)
    $foot=[Windows.Forms.TableLayoutPanel]::new();$foot.Dock='Fill';$foot.ColumnCount=2
    [void]$foot.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100));[void]$foot.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))
    $info=Make-Label '';$info.Dock='Fill';$foot.Controls.Add($info,0,0)
    $go=Add-Button $foot '이동';$go.Name='ArtCraftDrawingNavigationGo';$foot.SetColumn($go,1);$go.Enabled=$false
    $g.Controls.Add($foot,0,2)
    $snapshot=if($script:dtUi -and (DT-SameProject $script:dtUi.Project) -and $script:dtUi.Snapshot -and !$script:dtUi.Snapshot.RootOnly){$script:dtUi.Snapshot}else{Get-ArtCraftDrawingTreeSnapshot $p}
    $st=[pscustomobject]@{Window=$w;Project=$p;Snapshot=$snapshot;Catalog=$script:catalog;Info=$info;Source=$source;List=$list;Go=$go;Page=$page;PdfHint=$pageHint;PageCount=0;PdfPending=$null;PdfJob=$null;SelectionGeneration=0}
    foreach($control in $w,$source,$list,$go){$control.Tag=$st}
    $source.Add_SelectedIndexChanged({param($s,$e) DN-SelectSource $s.Tag})
    $list.Add_SelectedIndexChanged({param($s,$e);$s.Tag.Go.Enabled=($s.SelectedItems.Count -eq 1 -or $s.Tag.PageCount -gt 0)})
    $list.Add_DoubleClick({param($s,$e) DN-Run $s.Tag})
    $list.Add_KeyDown({param($s,$e);if($e.KeyCode -eq 'Enter' -and $s.SelectedItems.Count){$e.SuppressKeyPress=$true;DN-Run $s.Tag}})
    $page.Add_KeyDown({param($s,$e);if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;DN-Run $s.FindForm().Tag}})
    Add-ArtCraftWindowAction $go ({param($s,$e) DN-Run $s.Tag})
    $known=@(Get-ArtCraftDrawingRegistry $p|Sort-Object Name,Id)
    $preferredId=if($script:dtUi.Picker.SelectedItem){$script:dtUi.Picker.SelectedItem.Id}else{''}
    $index=0
    foreach($r in $known){
        $name=$r.Name
        if(@($known|Where-Object Name -CEQ $r.Name).Count -gt 1){$name+=' · '+$r.Sha.Substring(0,8)}
        $n=$source.Items.Add([pscustomobject]@{Caption=$name;Drawing=$r;Doc=$null})
        if($r.Id -ceq $preferredId){$index=$n}
    }
    foreach($d in @(DN-PdfFiles $p $script:catalog|Sort-Object Name,Id)){
        [void]$source.Items.Add([pscustomobject]@{Caption=$d.Name+' · PDF';Drawing=$null;Doc=$d})
    }
    if($source.Items.Count){$source.SelectedIndex=$index}else{DN-SelectSource $st}
    try{$w.Show($f)}catch{$w.Dispose();throw}
}
