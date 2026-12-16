#Requires -Version 5.1
# The board is a local, read-only preview. Loading a row never starts law/AI calls.
function STB-HeadingToken([string]$Text){
    ((SG-Plain ([string]$Text) -replace '[\s:：.]','').ToUpperInvariant())
}
function STB-Needle([string]$Text){
    (($Text -replace '\s','').ToUpperInvariant())
}
function STB-SourceRank($Row){
    if([int]$Row.Page -gt 0){return [int]$Row.Page}
    if([string]$Row.Cell -cmatch '^[A-Z]{1,3}([1-9]\d{0,6})$'){return [int]$Matches[1]}
    if([string]$Row.Location -match '(?:문단|줄)\s*([1-9]\d{0,6})'){return [int]$Matches[1]}
    0
}
function STB-ScopeNodes($Node,$Scope){
    foreach($ch in $Node.Nodes){
        if(!$ch.Tag.LawScope){
            $ch.Tag.LawScope=$Scope
            STB-ScopeNodes $ch $Scope
        }
    }
}
function STB-GroupAnchor($TocNodes,$Scope){
    $labels=@(STB-HeadingToken $Scope.Title)
    if($Scope.HeadingPath -and $Scope.HeadingPath -ne '-sheet' -and $Scope.HeadingPath -ne '-'){
        $segments=@($Scope.HeadingPath -split '\s+>\s+')
        if($segments.Count){$labels+=@(STB-HeadingToken $segments[-1])}
    }
    $labels=@($labels|Where-Object {$_}|Select-Object -Unique)
    if(!$labels.Count){return}
    $matches=@($TocNodes|Where-Object {
        $_ -and !$_.Tag.SectionAnchor -and
        (![string]$Scope.Sheet -or [string]$_.Tag.Row.Sheet -ceq [string]$Scope.Sheet) -and
        $labels -ccontains (STB-HeadingToken $_.Tag.Row.Label)
    })
    if(!$matches.Count){return}
    # A dedicated Excel trade sheet is its own top-level work scope.
    if([string]$Scope.HeadingPath -ceq '-sheet'){
        $sheet=@($matches|Where-Object {$_.Tag.Row.Depth -eq 1 -and $_.Tag.Row.Label -ceq $Scope.Sheet})
        if($sheet.Count -eq 1){return $sheet[0]}
    }
    if($matches.Count -eq 1){return $matches[0]}
    # Prefer an exact heading in its original parent hierarchy, then an unambiguous prior source position.
    $pathTokens=@(($Scope.HeadingPath -split '\s+>\s+')|ForEach-Object {STB-HeadingToken $_}|Where-Object {$_})
    if($pathTokens.Count -gt 1){
        $aim=$pathTokens -join [char]31
        $strict=@($matches|Where-Object {$_.Tag.OutlinePath.EndsWith($aim,[StringComparison]::Ordinal)})
        if($strict.Count -eq 1){return $strict[0]}
        if($strict.Count -gt 1){$matches=$strict}
    }
    $at=STB-SourceRank $Scope
    if($at -gt 0){
        $ranks=@(foreach($n in $matches){
            $v=STB-SourceRank $n.Tag.Row
            if($v -gt 0 -and $v -le $at){[pscustomobject]@{At=$v;Depth=$n.Tag.Row.Depth;Node=$n}}
        })
        if($ranks.Count){
            $best=@($ranks|Sort-Object @{Expression='At';Descending=$true},Depth)
            if($best.Count -eq 1 -or $best[0].At -ne $best[1].At -or $best[0].Depth -ne $best[1].Depth){return $best[0].Node}
        }
    }
}

# Requirement records are source evidence, not navigation headings.
function STB-RenderCollapsedQuotes($Box,$Tag,$Members){
    STB-Paragraph $Box '확인된 원문 발췌입니다. 연속된 전체 본문이나 누락 없는 목록으로 간주하지 마세요.'
    $total=0
    foreach($r in @($Members)){
        $quote=[string]$r.Quote
        if(!$quote){continue}
        $total+=$quote.Length+([string]$r.Location).Length
        if($total -gt 40KB){
            STB-Paragraph $Box '이 화면에 더 표시할 원문이 있습니다. 등록 원본에서 나머지를 확인해 주세요.'
            break
        }
        $t=$null
        if([int]$r.Page -gt 0){$t=SVR-DocTarget $Tag.Doc 'pdf' ([int]$r.Page) '' '' ([string]$r.DerivedSha)}
        elseif($r.Sheet -and $r.Cell){$t=SVR-DocTarget $Tag.Doc 'xlsx' 0 ([string]$r.Sheet) ([string]$r.Cell)}
        if($t){STB-Link $Box ([string]$t.Label) $t}
        elseif($r.Location){STB-Paragraph $Box ([string]$r.Location)}
        STB-Paragraph $Box $quote
    }
}
function STB-AddDocument($Tree,$Doc,$Outlines,$Requirements){
    $root=$Tree.Nodes.Add([string]$Doc.Name)
    $root.Tag=[pscustomobject]@{Doc=$Doc;Row=(ST-Row $Doc.Name 0 '' ([string]$Outlines.Message));LawScope=$null;SectionAnchor=$false;OutlinePath=''}
    $anc=@{}
    $toc=[Collections.Generic.List[object]]::new()
    foreach($row in @($Outlines.Items)){
        $depth=[int]$row.Depth
        $parent=$root
        for($k=$depth-1;$k -ge 1;$k--){if($anc[$k]){$parent=$anc[$k];break}}
        $node=$parent.Nodes.Add([string]$row.Label)
        $path=(@([string]$parent.Tag.OutlinePath,(STB-HeadingToken $row.Label))|Where-Object {$_}) -join [char]31
        $node.Tag=[pscustomobject]@{Doc=$Doc;Row=$row;LawScope=$null;SectionAnchor=$false;OutlinePath=$path}
        $node.ToolTipText=(Format-ArtCraftToolTip $([string]$row.Location))
        foreach($k in @($anc.Keys)){if([int]$k -ge $depth){$anc.Remove($k)}}
        $anc[$depth]=$node
        $toc.Add($node)
    }
    $outlineScopes=@(SG-OutlineScopes $Doc $Outlines.Items $Requirements)
    foreach($scope in $outlineScopes){
        foreach($n in $toc){
            if(![object]::ReferenceEquals($n.Tag.Row,$scope.OutlineRow)){continue}
            $n.Tag.LawScope=$scope
            $n.Tag.SectionAnchor=$true
            $n.ForeColor=[Drawing.Color]::FromArgb(99,45,140)
            $n.ToolTipText=(Format-ArtCraftToolTip $((@($n.Tag.Row.Location,'자료 분석 · '+$scope.Title)|Where-Object {$_}) -join ' / '))
            break
        }
    }
    $sections=@(SG-Groups $Requirements)
    $unresolved=[Collections.Generic.List[object]]::new()
    $assigned=[Collections.Generic.List[object]]::new()
    foreach($s in $sections){
        $mapped=SG-ResolveOutlineScope $outlineScopes $s
        if($mapped){
            $parent=$null
            foreach($n in $toc){
                if([object]::ReferenceEquals($n.Tag.Row,$mapped.OutlineRow)){$parent=$n;break}
            }
            if($parent){$assigned.Add([pscustomobject]@{Node=$parent;Scope=$mapped;Group=$s});continue}
        }
        $parent=$null
        if(!$parent){
            if(![string]$s.Title -or !(ST-HeadingCaption ([string]$s.Title)) -or
                !( (SG-Named ([string]$s.Title)) -or (ST-Title ([string]$s.Title)) )){
                foreach($member in $s.Members){$unresolved.Add($member)}
                continue
            }
            $n=if($s.Sheet -and $s.Sheet -cne $s.Title){$s.Sheet+' · '+$s.Title}else{$s.Title}
            $parent=$root.Nodes.Add($n)
            $first=@($s.Members)[0]
            $anchor=ST-Row $s.Title 1 $s.Location $s.Quote ([int]$first.Page) ([string]$first.Sheet) ([string]$first.Cell)
            $parent.Tag=[pscustomobject]@{Doc=$Doc;Row=$anchor;LawScope=$null;SectionAnchor=$false;OutlinePath='';FallbackSection=$true;SourceMembers=@($s.Members)}
        }
        $parent.Tag.LawScope=$s
        $parent.Tag.SectionAnchor=$true
        $parent.ForeColor=[Drawing.Color]::FromArgb(99,45,140)
        $parent.ToolTipText=(Format-ArtCraftToolTip $((@($parent.Tag.Row.Location,'저장 검토 범위 · '+$s.Title)|Where-Object {$_}) -join ' / '))
        $assigned.Add([pscustomobject]@{Node=$parent;Scope=$s;Group=$s})
    }
    # Each lower item inherits the nearest original heading, not a fallback from a different scope.
    foreach($t in @($toc|Sort-Object {$_.Tag.Row.Depth} -Descending)){
        if($t.Tag.SectionAnchor){STB-ScopeNodes $t $t.Tag.LawScope}
    }
    foreach($a in $assigned){STB-ScopeNodes $a.Node $a.Scope}
    $ranges=@(foreach($a in $assigned){
        $rank=@($a.Scope.Members|ForEach-Object {STB-SourceRank $_}|Where-Object {$_ -gt 0})
        if($rank.Count){[pscustomobject]@{Min=($rank|Measure-Object -Minimum).Minimum;Max=($rank|Measure-Object -Maximum).Maximum;Scope=$a.Scope}}
    })
    foreach($t in $toc){
        if($t.Tag.LawScope){continue}
        $pos=STB-SourceRank $t.Tag.Row
        if($pos -le 0){continue}
        $r=@($ranges|Where-Object {[string]$_.Scope.Sheet -ceq [string]$t.Tag.Row.Sheet -and $_.Min -le $pos -and $_.Max -ge $pos})
        if($r.Count -eq 1){$t.Tag.LawScope=$r[0].Scope}
    }
    # Requirements belong to the source pane. They are never promoted to fake outline nodes.
    if($unresolved.Count){
        $caption='본문 · 목차 미확인'
        if(!$toc.Count -and !$assigned.Count){$r=$root}else{$r=$root.Nodes.Add($caption)}
        $r.Tag=[pscustomobject]@{Doc=$Doc;Row=(ST-Row $caption 1 '' '');LawScope=$null;SectionAnchor=$false;
            OutlinePath='';FallbackSection=$true;SourceMembers=$unresolved.ToArray()}
    }
    $root
}
function SVB-RefreshActive {
    $u=$script:stUi
    if(!$u -or !$u.ReviewBoard){return}
    $node=STQ-ActiveNode $u
    if($node){STB-Select $u $node.Tag}
}
function STB-Prune($Node,[string]$Needle){
    if(!$Needle){return $true}
    $r=$Node.Tag.Row
    $text=(@($Node.Text,$r.Sheet,$r.Body,$Node.Tag.Requirement.Summary,$Node.Tag.Requirement.Detail)|Where-Object {$_}) -join ' '
    if((STB-Needle $text).Contains($Needle)){return $true}
    for($i=$Node.Nodes.Count-1;$i -ge 0;$i--){
        if(!(STB-Prune $Node.Nodes[$i] $Needle)){$Node.Nodes[$i].Remove()}
    }
    [bool]$Node.Nodes.Count
}

function STB-Pane([string]$Name,[string]$Accessible){
    $scroll=[Windows.Forms.Panel]::new();$scroll.Dock='Fill';$scroll.BackColor=[Drawing.Color]::White
    $scroll.AutoScroll=$true;$scroll.Name='ArtCraftSpecReviewBoard'+$Name+'Scroll';$scroll.AccessibleName=$Accessible
    $body=[Windows.Forms.FlowLayoutPanel]::new();$body.Name='ArtCraftSpecReviewBoard'+$Name+'Text'
    $body.FlowDirection='TopDown';$body.WrapContents=$false;$body.AutoSize=$true;$body.AutoSizeMode='GrowAndShrink';$body.Padding=[Windows.Forms.Padding]::new(5)
    $scroll.Controls.Add($body)
    $scroll.Add_Resize({param($sender,$e) STB-FitBody $sender.Controls[0]})
    [pscustomobject]@{Scroll=$scroll;Text=$body}
}
function STB-SourceTarget($Tag,[switch]$AtQuote){
    $row=$Tag.Row;$d=$Tag.Doc
    $page=if($AtQuote){[int]$row.SourceQuotePage}else{[int]$row.Page}
    $cell=if($AtQuote){[string]$row.SourceQuoteCell}else{[string]$row.Cell}
    $locator=$null
    if($page -gt 0){$locator=SVR-DocTarget $d 'pdf' $page '' '' ([string]$row.DerivedSha)}
    if(!$locator -and $row.Sheet -and $cell){$locator=SVR-DocTarget $d 'xlsx' 0 ([string]$row.Sheet) $cell}
    if($locator){return $locator}
    SVR-DocTarget $d
}
function STB-RenderSource($Board,$Tag){
    $box=$Board.Source;$row=$Tag.Row;$depth=[int]$row.Depth
    $sourceMembers=@($Tag.SourceMembers | Where-Object {$null -ne $_})
    $lawMembers=@($Tag.LawScope.Members | Where-Object {$null -ne $_})
    $title=if($depth -ge 3){'원문 · 선택한 세부 항목'}elseif($row.ExactSourceText -or $sourceMembers.Count -or $lawMembers.Count){'원문 · 선택한 목차'}else{'시방서 요지 · 원문 기준'}
    STB-Paragraph $box $title -Heading
    STB-Paragraph $box ([string]$row.Label)
    $target=STB-SourceTarget $Tag
    if($target){STB-Link $box ('원본: '+[string]$target.Label) $target}
    # Keep a single verified excerpt as an array before checking Count.
    $members=$sourceMembers
    if(!$members.Count -and $Tag.SectionAnchor){$members=$lawMembers}
    if(!$row.ExactSourceText -and $members.Count){
        STB-RenderCollapsedQuotes $box $Tag $members
        return
    }
    if($depth -ge 3 -or $row.ExactSourceText){
        if(!$row.ExactSourceText){
            if($Tag.Requirement -and $Tag.Requirement.Quote){
                STB-Paragraph $box '등록된 요구사항 발췌입니다. 연결된 원문 문단 전체의 범위는 확인하지 못했어요.'
                STB-Paragraph $box ([string]$Tag.Requirement.Quote)
            }else{STB-Paragraph $box '이 항목의 원문 범위를 확인하지 못했어요. 위 링크에서 등록 자료를 직접 확인해 주세요.'}
            return
        }
        if($row.Page -gt 0 -and (HPAR-IsHancom $Tag.Doc)){
            if(!$target -or $target.Kind -cne 'pdf' -or $row.ExactSourceOrigin -cne ('hancom:'+ [string]$row.DerivedSha)){
                STB-Paragraph $box '이 항목과 연결된 한글 PDF 사본의 개정을 확인하지 못했어요.'
                return
            }
        }
        $range=if($row.Page -gt 0){
            if([int]$row.ExactSourceLastPage -gt [int]$row.Page){'PDF '+$row.Page+'~'+$row.ExactSourceLastPage+'쪽'}else{'PDF '+$row.Page+'쪽'}
        }else{[string]$row.Location}
        if($range){STB-Paragraph $box $range}
        if($row.ExactSourcePartial){STB-Paragraph $box '일부만 표시합니다. 다음 항목의 경계 또는 원문 추출 범위가 확인되지 않았으니 원본을 확인해 주세요.'}
        elseif($row.Sheet){STB-Paragraph $box '추출된 셀 값입니다. 원본 서식이나 수식은 Excel에서 확인하세요.'}
        else{STB-Paragraph $box '추출된 원문 텍스트입니다. 그림·표 배치 등은 원본과 대조하세요.'}
        # Render in modest chunks to avoid a single oversized WinForms label.
        $lines=@([string]$row.ExactSourceText -split '\r?\n')
        for($i=0;$i -lt $lines.Count;$i+=12){
            STB-Paragraph $box ($lines[$i..([Math]::Min($i+11,$lines.Count-1))] -join [Environment]::NewLine)
        }
        return
    }
    $scope=$Tag.LawScope
    $qtext=if($row.SourceQuote){[string]$row.SourceQuote}else{[string]$scope.SourceQuote}
    if($qtext){
        STB-Paragraph $box '시방서 발췌 · AI 검토 결과가 아닙니다.'
        $where=if($row.SourceQuoteLocation){[string]$row.SourceQuoteLocation}else{[string]$scope.SourceQuoteLocation}
        if($where){
            $loc=STB-SourceTarget $Tag -AtQuote
            if($loc -and $loc.Kind -cne 'doc'){STB-Link $box $where $loc}else{STB-Paragraph $box $where}
        }
        STB-Paragraph $box $qtext
    }else{STB-Paragraph $box '이 목차를 요약할 본문 근거를 아직 확인하지 못했어요.'}
}
function STB-ReviewDraft($Tag){
    if(!(STB-LawDepth $Tag)){return ''}
    $r=$Tag.Row
    $name=([string]$Tag.Doc.Name -replace '[\r\n]',' ').Trim()
    $title=SL-SafeText ([string]$r.Label) 200
    $location=SL-SafeText ([string]$r.Location) 180
    if($r.Page -gt 0 -and !$r.Sheet){
        $last=[int]$r.ExactSourceLastPage
        if($last -gt [int]$r.Page){$location='PDF '+$r.Page+'~'+$last+'쪽'}else{$location='PDF '+$r.Page+'쪽'}
    }
    if(!$name -or !$title){return ''}
    $where=@($name,$location|Where-Object {$_}) -join ' · '
    @('다음 시방서의 선택한 세부 항목만 검토해 주세요.',
      '자료와 위치: '+$where,
      '세부 항목: '+$title,
      '원문에서 이 항목의 기준을 확인하고, 연결된 도면·문서와 대조해 주세요. 확인한 근거 위치를 표시하고, 자료로 확인할 수 없는 사항은 따로 남겨 주세요.') -join [Environment]::NewLine
}
function STB-OpenReviewDraft {
    $u=$script:stUi
    if(!$u -or !$u.ReviewBoard -or !$q){return}
    $tag=$u.ReviewBoard.SelectedTag
    if(!(STB-Current $u $tag)){return}
    $draft=STB-ReviewDraft $tag
    if(!$draft -or $draft.Length -gt $q.MaxLength){return}
    if($q.Text.Trim() -and $q.Text -cne $draft -and [Windows.Forms.MessageBox]::Show((CD-Owner),'작성 중인 질문을 이 시방서 항목의 검토 질문으로 바꿀까요?','세부 항목 검토','YesNo','Question',[Windows.Forms.MessageBoxDefaultButton]::Button2) -ne 'Yes'){return}
    if(!(STB-Current $u $tag)){return}
    $q.Text=$draft
    STN-Arm $tag $draft
    if($workMode){$workMode.Checked=$false}
    CD-Present
    Set-Status '선택한 항목을 질문에 넣었어요. 확인 후 전송하세요. 아직 AI에 보내지 않았습니다.'
}
function STB-Create($Page){
    $topBottom=STQ-InitSplit 'ArtCraftSpecReviewBoardSplit' 'Horizontal' 0.64
    $pane=[Windows.Forms.TableLayoutPanel]::new()
    $pane.Dock='Fill';$pane.ColumnCount=1;$pane.RowCount=3;$pane.Padding=[Windows.Forms.Padding]::new(10,4,10,6)
    foreach($h in 30,-1,0){[void]$pane.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $head=Make-Label '저장된 검토 결과';$head.Name='ArtCraftSpecReviewBoardTitle';$head.Dock='Fill';$head.AutoEllipsis=$true
    $head.Font=[Drawing.Font]::new($Page.Font,[Drawing.FontStyle]::Bold)
    $pair=STQ-InitSplit 'ArtCraftSpecReviewDetailSplit' 'Vertical'
    $source=STB-Pane 'Source' '선택한 시방서 항목의 원문과 출처'
    $analysis=STB-Pane '' '선택한 목차에서 미리 저장한 AI 답변과 근거 링크'
    $pair.Panel1.Controls.Add($source.Scroll);$pair.Panel2.Controls.Add($analysis.Scroll)
    $scroll=$analysis.Scroll;$body=$analysis.Text
    $tools=[Windows.Forms.FlowLayoutPanel]::new();$tools.Dock='Fill';$tools.WrapContents=$false;$tools.Visible=$false
    $hint=Make-Label '검색어';$hint.AutoSize=$true;$hint.Margin=[Windows.Forms.Padding]::new(0,6,3,0);$tools.Controls.Add($hint)
    $terms=[Windows.Forms.TextBox]::new();$terms.Name='ArtCraftSpecLawSearchTerm';$terms.Width=292;$terms.MaxLength=80; $terms.AccessibleName='법제처에 보낼 검색어';$tools.Controls.Add($terms)
    $search=Add-Button $tools '법제처 검색';$search.Name='ArtCraftSpecLawSearch';$search.Add_Click({STB-StartLawSearch})
    $web=Add-Button $tools '웹에서 검색';$web.Name='ArtCraftSpecLawWebSearch';$web.ForeColor=[Drawing.Color]::RoyalBlue;$web.Add_Click({STB-OpenLawSearch})
    $terms.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;STB-StartLawSearch}})
    $pane.Controls.Add($head,0,0);$pane.Controls.Add($pair,0,1);$pane.Controls.Add($tools,0,2)
    $topBottom.Panel2.Controls.Add($pane)
    $head.Add_Disposed({param($sender,$e) if($sender.Font){$sender.Font.Dispose()}})
    [pscustomobject]@{Split=$topBottom;DetailSplit=$pair;Head=$head;Source=$source.Text;SourceScroll=$source.Scroll;Text=$body;Scroll=$scroll;Tools=$tools;Slot=$pane.RowStyles[2];Term=$terms;Search=$search;Web=$web;SelectedTag=$null;SearchTag=$null;SearchResult=$null}
}
function STB-Current($u,$Tag){
    if(!$u -or !$Tag -or !$Tag.Doc -or !(DT-SameProject $u.Project)){return $false}
    [bool](@($script:catalog|Where-Object {$_.Case -ceq $u.Project.Case -and $_.Id -ceq $Tag.Doc.Id -and $_.Sha -ceq $Tag.Doc.Sha}).Count -eq 1)
}
function STB-FitBody($Body){
    if(!$Body -or !$Body.Parent){return}
    $max=[Math]::Max(50,$Body.Parent.ClientSize.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 16)
    foreach($c in $Body.Controls){$c.MaximumSize=[Drawing.Size]::new($max,0)}
}
function STB-Paragraph($Box,[string]$Text,[switch]$Heading){
    if(!$Text){return}
    $line=[Windows.Forms.Label]::new()
    $line.AutoSize=$true;$line.UseMnemonic=$false;$line.Text=$Text
    $line.ForeColor=if($Heading){[Drawing.Color]::FromArgb(30,82,148)}else{[Drawing.Color]::FromArgb(28,32,43)}
    $line.MaximumSize=[Drawing.Size]::new([Math]::Max(50,$Box.Parent.ClientSize.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 16),0)
    $line.Margin=[Windows.Forms.Padding]::new(2,2,2,3)
    $Box.Controls.Add($line)
}
function STB-Link($Box,[string]$Text,$Target){
    if(!$Text -or !$Target){return}
    $line=[Windows.Forms.LinkLabel]::new()
    $line.AutoSize=$true;$line.UseMnemonic=$false;$line.Text=$Text;$line.LinkColor=[Drawing.Color]::RoyalBlue;$line.ActiveLinkColor=[Drawing.Color]::MidnightBlue
    $line.MaximumSize=[Drawing.Size]::new([Math]::Max(50,$Box.Parent.ClientSize.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 16),0)
    $line.Margin=[Windows.Forms.Padding]::new(4,3,2,4)
    $null=$line.Links.Add(0,$Text.Length,$Target)
    $line.Add_LinkClicked({param($sender,$e) STB-OpenEvidence $e.Link.LinkData})
    $Box.Controls.Add($line)
}
function STB-OpenEvidence($Target){
    $u=$script:stUi
    if(!$u -or !$u.ReviewBoard -or !$Target -or !(STB-Current $u $u.ReviewBoard.SelectedTag)){return}
    try{
        if($Target.Kind -ceq 'law'){
            if(!(SL-IsOfficialLink ([string]$Target.Url)) -or !(E-LawUrl ([string]$Target.Url))){throw '법제처 원문 주소가 올바르지 않습니다.'}
            Open-LawBrowser ([string]$Target.Url);return
        }
        if($Target.Kind -cin 'tree-object','cad-hit'){
            $project=$u.Project
            $reg=Get-ArtCraftVerifiedDrawingRegistration $project ([pscustomobject]@{ProjectId=$project.Id;DrawingId=$Target.DrawingId;Sha=$Target.Sha})
            if($Target.Kind -ceq 'cad-hit'){$null=CVX-RequireForOpen}
            if($Target.Kind -ceq 'tree-object'){
                $entry=Resolve-ArtCraftDrawingTreeEntry $project ([pscustomobject]@{StableKey=$Target.StableKey;DrawingId=$Target.DrawingId;DrawingSha=$Target.Sha})
                DT-Focus $project $entry
            }elseif(CVX-IsCustom){
                $hit=@(Find-ArtCraftRegisteredDrawingText $project $reg (Get-ArtCraftProjectDrawingCli) ([string]$Target.Query))
                if($hit.Count -ne 1){throw '도면 위치를 다시 확인하지 못했습니다.'}
                $key=Get-ArtCraftCadRowKey $Target.Row
                $matches=@($hit[0].references.Values|Where-Object {(Get-ArtCraftCadRowKey $_.row) -ceq $key})
                if(!$key -or $matches.Count -ne 1){throw '도면 위치를 다시 확인하지 못했습니다.'}
                CVX-DisplayRegistered $project $reg (CVX-HitTarget $matches[0]) ([int]$cadLinkZoom.Value)
            }else{
                $port=Get-CadUiPort
                $hit=[pscustomobject]@{registration=[pscustomobject]@{ProjectId=$project.Id;DrawingId=$reg.Id;Sha=$reg.Sha};query=[string]$Target.Query;row=$Target.Row}
                $identity=Show-ArtCraftRegisteredDrawingHit $project $hit $port ([int]$cadLinkZoom.Value)
                Set-ArtCraftDrawingBinding $port $identity
                if($script:leftWorkspace){$null=Show-ArtCraftCadSurface $port $identity}
                try{$active=AZ-CadTarget;[void][ArtCraftCadDock]::RaiseVerified($active.Port,$active.Exe,$active.Handle)}catch{}
            }
            $u.Info.Text='확인한 등록 도면의 위치를 열었어요.'
            return
        }
        if($Target.Kind -cnotin 'doc','pdf','xlsx' -or [string]$Target.Case -cne (Current-Case)){throw '답변을 만든 공사의 근거를 다시 확인하세요.'}
        $d=@($script:catalog|Where-Object {$_.Id -ceq $Target.DocId -and $_.Sha -ceq $Target.Sha -and $_.Case -ceq $Target.Case})
        if($d.Count -ne 1){throw '등록 자료 또는 개정이 달라졌어요.'}
        $doc=$d[0]
        if($Target.Kind -ceq 'doc'){
            if($doc.GeneratedSpecOpinion){OI-Open $doc $f}else{MR-OpenRegisteredOriginal $doc}
            return
        }
        $loc=[pscustomobject]@{Doc=$doc;Sha=$doc.Sha;Case=$doc.Case;Kind=$Target.Kind;Page=$Target.Page;Sheet=$Target.Sheet;Cell=$Target.Cell;DerivedSha=$Target.DerivedSha}
        $verified=Get-ArtCraftLocationEvidence $script:root (Current-Case) $script:catalog $loc
        Show-ArtCraftVerifiedLocation $verified $f $null
    }catch{
        Write-ArtCraftDiagnosticFailure Evidence spec_review_link_failed '-' $_
        $u.Info.Text='근거를 열지 못했어요. 현재 공사의 파일·개정이나 뷰어 연결을 확인해 주세요.'
    }
}
function STB-LawDepth($Tag){
    [bool]($Tag -and $Tag.Doc -and [int]$Tag.Row.Depth -ge 3 -and !$Tag.Law -and !$Tag.HintOnly)
}
function STB-SearchTerm([string]$Value){
    $s=SG-Plain (SL-SafeText $Value 80)
    if($s.Length -ge 2 -and $s -match '[\p{L}]' -and $s -notmatch '(?i)https?://|[\\/@<>|;?&=]'){return $s}
}
function STB-DefaultLawTerm($Tag){
    $raw=if($Tag.Requirement){[string]$Tag.Requirement.Title}else{[string]$Tag.Row.Label}
    $law=(Get-ArtCraftReviewIntent $raw).Title
    if($law){return (STB-SearchTerm $law)}
    if($raw -notmatch '\.([a-z0-9]{2,5})$'){STB-SearchTerm $raw}
}
function STB-LawWebUrl([string]$Term){
    $valid=STB-SearchTerm $Term
    if(!$valid){return}
    'https://www.law.go.kr/lsSc.do?menuId=1&query='+[uri]::EscapeDataString($valid)
}
function STB-OpenLawSearch {
    $u=$script:stUi
    if(!$u -or !$u.ReviewBoard){return}
    $b=$u.ReviewBoard
    if(!(STB-LawDepth $b.SelectedTag) -or !(STB-Current $u $b.SelectedTag)){return}
    $url=STB-LawWebUrl $b.Term.Text
    if(!$url){$u.Info.Text='법제처에 보낼 검색어를 입력하세요.';$b.Term.Focus();return}
    if($url -cmatch '^https://www\.law\.go\.kr/lsSc\.do\?menuId=1&query=(?:[A-Za-z0-9._~-]|%[0-9A-F]{2})+$'){
        try{Start-Process -FilePath $url -ErrorAction Stop}catch{$u.Info.Text='국가법령정보센터 검색 페이지를 열지 못했어요.'}
    }
}
function STB-StartLawSearch {
    $u=$script:stUi
    if(!$u -or !$u.ReviewBoard){return}
    $b=$u.ReviewBoard
    if(!(STB-LawDepth $b.SelectedTag) -or !(STB-Current $u $b.SelectedTag)){return}
    $term=STB-SearchTerm $b.Term.Text
    if(!$term){$u.Info.Text='법제처에 보낼 검색어를 입력하세요.';$b.Term.Focus();return}
    if($script:stbLawSearchJob){$u.Info.Text='이전 법제처 검색이 끝난 뒤 다시 눌러 주세요.';return}
    $oc=Get-ArtCraftActiveLawOc
    $state=[pscustomobject]@{Tag=$b.SelectedTag;Term=$term;Rows=@();Message='검색 중…'}
    $b.SearchResult=$state
    if($oc -cnotmatch '^[A-Za-z0-9._-]{1,80}$'){
        $state.Message='API OC가 설정되지 않았어요. 위의 「웹에서 검색」을 선택하면 검색어로 공식 사이트를 엽니다.'
        STB-Select $u $b.SelectedTag
        return
    }
    $pipe=[PowerShell]::Create()
    $timer=$null
    try{
        $run={param($Main,$Term,$Oc) $ErrorActionPreference='Stop';. $Main -CoreOnly;STB-LawSearchResults $Term $Oc}
        [void]$pipe.AddScript($run.ToString()).AddArgument($script:scriptFile).AddArgument($term).AddArgument($oc)
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=200;$timer.Add_Tick({STB-LawSearchTick})
        $script:stbLawSearchJob=[pscustomobject]@{Pipe=$pipe;Handle=$pipe.BeginInvoke();Timer=$timer;State=$state;Board=$b}
        $timer.Start()
    }catch{
        if($timer){$timer.Dispose()}
        $pipe.Dispose();$script:stbLawSearchJob=$null
        $state.Message='법제처 API 검색을 시작하지 못했어요. 「웹에서 검색」을 이용해 주세요.'
    }
    STB-Select $u $state.Tag
}
function STB-LawSearchTick {
    $job=$script:stbLawSearchJob
    if(!$job -or !$job.Handle.IsCompleted){return}
    $script:stbLawSearchJob=$null
    $job.Timer.Stop();$job.Timer.Dispose()
    $state=$job.State
    try{
        $state.Rows=@($job.Pipe.EndInvoke($job.Handle)|Where-Object {$_ -and (SL-IsOfficialLink ([string]$_.Url))})
        $state.Message=if($state.Rows.Count){'검색 후보입니다. 적용 법령이나 해당 조문을 확인했다는 뜻은 아닙니다.'}else{'검색 후보를 찾지 못했어요. 검색어를 바꾸거나 웹에서 검색해 보세요.'}
    }catch{$state.Message='법제처 API 응답을 확인하지 못했어요. OC·연결을 확인하거나 「웹에서 검색」을 이용해 주세요.'}
    finally{$job.Pipe.Dispose()}
    $u=$script:stUi
    if($u -and [object]::ReferenceEquals($u.ReviewBoard,$job.Board) -and !$u.Page.IsDisposed -and (STB-Current $u $u.ReviewBoard.SelectedTag)){
        STB-Select $u $u.ReviewBoard.SelectedTag
    }
}
function STB-ShowLawSearch($Board){
    $state=$Board.SearchResult
    if(!$state -or ![object]::ReferenceEquals($state.Tag,$Board.SelectedTag)){return}
    STB-Paragraph $Board.Text ('법제처 검색 · '+$state.Term) -Heading
    STB-Paragraph $Board.Text $state.Message
    foreach($row in @($state.Rows)){
        if(SL-IsOfficialLink ([string]$row.Url)){
            STB-Link $Board.Text ('• '+[string]$row.Title+' · 시행 '+[string]$row.Effective) ([pscustomobject]@{Kind='law';Url=[string]$row.Url})
        }
    }
}
function STB-DocumentLaw($u,$Tag){
    if(!(Get-Command SDLC-Read -ErrorAction SilentlyContinue)){return $false}
    try{$cache=SDLC-Read $u.Project ([string]$Tag.Doc.Id) ([string]$Tag.Doc.Sha)}
    catch{$cache=[pscustomobject]@{State='failed';Candidates=@()}}
    if(!$cache -or [string]$cache.State -ceq 'empty'){return $false}
    $box=$u.ReviewBoard.Text
    STB-Paragraph $box '시방서 단위 법제처 후보 · 자료 분석 저장본' -Heading
    $state=switch -Exact ([string]$cache.State){
        'pending' {'이 시방서의 법령 후보를 분석하고 있어요.'}
        'no_oc' {'법제처 API OC가 없어 원문 판본을 확인하지 못했어요.'}
        'no_candidates' {'이 시방서에서 법제처 검색에 사용할 법령 후보를 찾지 못했어요.'}
        'verified_candidates' {'법제처에서 확인한 공식 판본입니다. 이 공사에 적용되는지는 별도 확인이 필요합니다.'}
        'partial' {'일부 후보만 법제처에서 확인했어요. 확인되지 않은 후보나 적용 여부는 별도로 검토해야 합니다.'}
        'failed' {'법제처 응답이나 저장된 후보를 확인하지 못했어요.'}
        'stale' {'시방서의 개정이 바뀌었어요. 현재 개정의 결과는 자료를 다시 분석한 뒤 표시됩니다.'}
        'local_only' {'로컬만 분석해 법제처는 조회하지 않았어요.'}
        default {'저장된 법령 후보를 확인하지 못했어요.'}
    }
    STB-Paragraph $box $state
    if([string]$cache.State -cne 'stale'){
        foreach($candidate in @($cache.Candidates|Where-Object {$_ -and $_.Title}|Select-Object -First 50)){
            $caption='• '+[string]$candidate.Title
            if($candidate.Effective){$caption+=' · 시행 '+[string]$candidate.Effective}
            if([string]$candidate.Status -ceq 'verified_candidate' -and (SL-IsOfficialLink ([string]$candidate.Url))){
                STB-Link $box $caption ([pscustomobject]@{Kind='law';Url=[string]$candidate.Url})
            }else{STB-Paragraph $box ($caption+' · 공식 원문 미확인')}
        }
    }
    $true
}
function STB-Select($u,$Tag){
    if(!$u -or !$u.ReviewBoard){return}
    $b=$u.ReviewBoard
    $b.SelectedTag=$null
    foreach($box in @($b.Text,$b.Source)){
        for($i=$box.Controls.Count-1;$i -ge 0;$i--){$box.Controls[$i].Dispose()}
    }
    $b.Scroll.AutoScrollPosition=[Drawing.Point]::Empty
    $b.SourceScroll.AutoScrollPosition=[Drawing.Point]::Empty
    $b.Tools.Visible=$false;$b.Slot.Height=0
    $b.Head.Text='저장된 검토 결과'
    if(!$Tag -or !$Tag.Doc){
        STB-Paragraph $b.Text '위의 시방서 목차에서 항목을 선택하면 자료 분석 때 저장한 결과를 표시합니다.'
        return
    }
    if(!(STB-Current $u $Tag)){
        STB-Paragraph $b.Text '시방서나 공사 개정이 바뀌었어요. 목차를 다시 읽고 자료 분석을 새로 진행해 주세요.'
        return
    }
    $b.SelectedTag=$Tag
    STB-RenderSource $b $Tag
    $depth=[int]$Tag.Row.Depth
    $b.Head.Text='저장된 검토 결과 · '+[string]$Tag.Row.Label
    if(STB-LawDepth $Tag){
        $b.Slot.Height=[Math]::Max(34,$b.Term.PreferredHeight+10)
        $b.Tools.Visible=$true
        if(![object]::ReferenceEquals($b.SearchTag,$Tag)){
            $b.SearchTag=$Tag;$b.SearchResult=$null
            $b.Term.Text=[string](STB-DefaultLawTerm $Tag)
        }
        $b.Search.Enabled=(!$script:stbLawSearchJob)
        STB-Paragraph $b.Text '이 세부 항목의 AI 검토 답변' -Heading
        STN-Paint $b.Text $Tag
        $follow=Add-Button $b.Text '이 항목을 채팅에서 검토';$follow.Name='ArtCraftSpecDraftReview'
        $follow.ForeColor=[Drawing.Color]::RoyalBlue
        $follow.Add_Click({STB-OpenReviewDraft})
        STB-ShowLawSearch $b
        $null=STB-DocumentLaw $u $Tag
        STB-FitBody $b.Text
        return
    }
    $newLawCache=$false
    $scope=$Tag.LawScope
    if(!$scope){
        $b.Head.Text='저장된 검토 결과 · '+[string]$Tag.Row.Label
        STB-Paragraph $b.Text '이 목차 항목에는 아직 저장된 검토 결과가 없어요. 자료 분석 후 다시 확인해 주세요.'
        $null=STB-DocumentLaw $u $Tag
        return
    }
    $r=$null
    $b.Head.Text='저장된 검토 결과 · '+[string]$scope.Title
    try{
        if(Get-Command SVR-GetSectionReview -ErrorAction SilentlyContinue){
            $r=SVR-GetSectionReview $u.Project $Tag.Doc $scope
        }
    }catch{
        Write-ArtCraftDiagnosticFailure Extract spec_review_board_read_failed '-' $_
        STB-Paragraph $b.Text '로컬 DB에서 검토 결과를 읽지 못했어요. 목차를 다시 읽어 주세요.'
        return
    }
    if(!(STB-Current $u $Tag)){return}
    if($r -and $r.Status -ceq 'stale'){
        STB-Paragraph $b.Text '자료나 분석 조건이 바뀌어 이전 검토를 표시하지 않았어요. 자료 분석을 다시 진행해 주세요.'
        return
    }
    if(!$r -or $r.Status -cnotin 'ready','partial'){
        STB-Paragraph $b.Text '이 목차에 저장된 검토 답변이 아직 없어요. 자료에서 분석을 실행한 뒤 다시 선택해 주세요.'
        $null=STB-DocumentLaw $u $Tag
        return
    }
    $b.SelectedTag=$Tag
    $stage=[string]$r.Stage
    $when=[string]$r.UpdatedAt
    if($when.Length -gt 42){$when=$when.Substring(0,42)}
    $status=if($r.Status -ceq 'partial'){'일부 검토만 저장됨'}else{'저장된 검토'}
    $line=(@($stage,$status,$when)|Where-Object {$_}) -join ' · '
    STB-Paragraph $b.Text $line
    $reviewTitle=if($stage){$stage+' 검토 답변'}else{'작업 단계 검토 답변'}
    STB-Paragraph $b.Text (([Environment]::NewLine)+$reviewTitle) -Heading
    if($r.Summary){STB-Paragraph $b.Text ([string]$r.Summary)}
    $n=0
    foreach($item in @($r.ReviewItems|Where-Object {$_ -and $_.Text}|Select-Object -First 20)){
        $caption='• '+[string]$item.Text
        STB-Paragraph $b.Text $caption
        $targets=@($item.EvidenceTargets|Where-Object {
            $_ -and $_.Label -and ([string]$_.Label).Length -le 180 -and
            [string]$_.Kind -cin 'doc','pdf','xlsx','tree-object','cad-hit'
        }|Select-Object -First 2)
        foreach($target in $targets){STB-Link $b.Text ('근거: '+[string]$target.Label) $target}
        if(!$targets.Count -and $item.Evidence){STB-Paragraph $b.Text ('저장된 근거: '+[string]$item.Evidence+' · 이동 링크는 자료를 다시 분석한 뒤 표시됩니다.')}
        $n++
    }
    if(!$r.Summary -and !$n){
        $aiMsg=switch -Exact ([string]$r.AiStatus){
            'pending' {'작업 단계 답변을 생성하는 중이거나 아직 저장하지 않았어요.';break}
            'failed' {'이번 분석에서 작업 단계 답변을 저장하지 못했어요.';break}
            'not_requested' {'이번 분석에서 AI 작업 단계 검토를 실행하지 않았어요.';break}
            default {'저장된 작업 단계 답변이 없습니다. 작업 단계를 선택한 뒤 AI 자료 분석을 실행하면 이곳에 표시합니다.'}
        }
        STB-Paragraph $b.Text $aiMsg
    }
    $newLawCache=STB-DocumentLaw $u $Tag
    if(!$newLawCache){
    STB-Paragraph $b.Text (([Environment]::NewLine)+'기존 기록 · 법제처 원문 검토') -Heading
    $lawStatus=[string]$r.LawStatus
    $lawNotice=switch -Exact ($lawStatus){
        'not_connected' {'법제처 연결 정보가 없어 확인하지 않았어요.';break}
        'no_candidates' {'확인 가능한 법령 후보를 찾지 못했어요.';break}
        'not_requested' {'이번 분석에서 법령 조회를 실행하지 않았어요.';break}
        'lookup_failed' {'법제처 원문 조회를 완료하지 못했어요.';break}
        'verified' {'법제처 원문을 확인했어요. 이 공사에 해당 법령이 적용되는지는 별도 확인이 필요합니다.';break}
        'partial' {'일부 후보만 확인했어요. 확인되지 않은 후보와 법령 적용 여부는 별도 검토가 필요합니다.';break}
        default {$lawStatus}
    }
    if($lawNotice){STB-Paragraph $b.Text $lawNotice}
    if($r.LawReview -is [string] -and ![string]::IsNullOrWhiteSpace($r.LawReview) -and
        @($r.Laws|Where-Object {$_ -and $_.Text -and (SL-IsOfficialLink ([string]$_.Url))}).Count){
        STB-Paragraph $b.Text '원문 확인 요약 · 이 공사에 대한 적용 판정은 아닙니다.'
        $lawReview=$r.LawReview.Trim()
        if($lawReview.Length -gt 1800){$lawReview=$lawReview.Substring(0,1800)+'…'}
        STB-Paragraph $b.Text $lawReview
    }
    $lawCount=0
    foreach($l in @($r.Laws|Where-Object {$_}|Select-Object -First 8)){
        $label=if($l.Label){[string]$l.Label}elseif($l.Title){[string]$l.Title}else{'법령 후보'}
        $verified=[bool](SL-IsOfficialLink ([string]$l.Url))
        $version=if($l.Effective){' · 시행 '+[string]$l.Effective}else{''}
        $caption='• '+$label+$version
        if(!$verified){$caption+=' · 공식 원문 미확인'}
        if($verified){STB-Link $b.Text $caption ([pscustomobject]@{Kind='law';Url=[string]$l.Url})}
        else{STB-Paragraph $b.Text $caption}
        if($l.Reason){STB-Paragraph $b.Text ('연관 후보로 고른 근거: '+[string]$l.Reason)}
        if($l.Notice){STB-Paragraph $b.Text ([string]$l.Notice)}
        if($verified){
            if($l.Text){
                $excerpt=[string]$l.Text
                if($excerpt.Length -gt 600){$excerpt=$excerpt.Substring(0,600)+'…'}
                STB-Paragraph $b.Text $excerpt
            }
        }
        $lawCount++
    }
    if(!$lawCount -and !$lawNotice){STB-Paragraph $b.Text '저장된 법령 원문 대조 결과가 없습니다.'}
    }
    STB-FitBody $b.Text
}
