#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftDrawingNavigation.ps1')
function DT-IconPack {
    if($script:dtIcons){return $script:dtIcons}
    $d=Join-Path $script:appDir 'drawing-icons'
    $list=[Windows.Forms.ImageList]::new()
    $list.ImageSize=[Drawing.Size]::new(20,20);$list.ColorDepth='Depth32Bit'
    $owned=[Collections.Generic.Dictionary[string,Drawing.Bitmap]]::new([StringComparer]::Ordinal)
    $rules=[ordered]@{}
    $m=$null
    try{
        $m=[IO.File]::ReadAllText((Join-Path $d 'manifest.json'),[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop
        if($m.schema -cne 'artcraft-icon-pack-1'){$m=$null}
    }catch{}
    foreach($item in @($m.icons)+@('empty','unknown','drawing','floor','major','minor'|ForEach-Object {[pscustomobject]@{key=$_}})){
        $key=[string]$item.key
        if($key -cnotmatch '^[a-z]{2,18}$' -or $owned.ContainsKey($key)){continue}
        $img=$null;$buffer=$null
        try{
            $img=[Drawing.Image]::FromFile((Join-Path $d ($key+'.png')))
            $buffer=[Drawing.Bitmap]::new($img)
            $list.Images.Add($key,$buffer)
            $owned.Add($key,$buffer)
            $buffer=$null
            if($item.aliases -and @($item.aliases).Count -le 50){
                $pattern='(?:'+(($item.aliases|Where-Object {$_ -and $_.Length -le 120}) -join '|')+')'
                $opts=[Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant
                $rules[$key]=[pscustomobject]@{
                    Exact=[regex]::new(('^'+$pattern+'$'),$opts,[TimeSpan]::FromMilliseconds(100))
                    Token=[regex]::new(('(?<![A-Z0-9가-힣])'+$pattern+'(?![A-Z0-9가-힣])'),$opts,[TimeSpan]::FromMilliseconds(100))
                }
            }
        }catch{}
        finally{if($img){$img.Dispose()};if($buffer){$buffer.Dispose()}}
    }
    # Force realization while every source bitmap is owned; one damaged asset does not hide the rest.
    $null=$list.Handle
    $script:dtIcons=[pscustomobject]@{List=$list;Rules=$rules;Directory=$d;Owned=$owned}
    $script:dtIcons
}
function DT-IconText([string]$Text){
    if(!$Text -or $Text.Length -gt 400){return ''}
    (($Text.Normalize([Text.NormalizationForm]::FormKC) -replace '[‐‑‒–—−]','-' -replace '_+',' ' -replace '\s+',' ').Trim())
}
function DT-IconMatches($Pack,[string]$Value,[bool]$Whole){
    if(!$Value){return}
    foreach($key in $Pack.Rules.Keys){
        $rule=if($Whole){$Pack.Rules[$key].Exact}else{$Pack.Rules[$key].Token}
        if($rule.IsMatch($Value)){[string]$key}
    }
}
function DT-PickIcon($Entry){
    if(!$Entry){return 'unknown'}
    # A row which explicitly says the device is absent/planned is not a device occurrence.
    $caption=DT-IconText ([string]$Entry.Label)
    if($caption -match '예비|미설치|미시공|(?:장비|기기|카메라)\s*없음|설치\s*제외|철거|삭제|제거|미적용'){return 'unknown'}
    try{
        $pack=DT-IconPack
        # Explicit block and legend names have priority over a free-text mention in the same row.
        $typed=@(foreach($v in @($Entry.Block,$Entry.LegendLabel,$Entry.Tag)){
            $s=DT-IconText ([string]$v)
            if($s){DT-IconMatches $pack $s $true}
        })
        $typed=@($typed|Sort-Object -Unique)
        if($typed.Count -eq 1){return $typed[0]}
        if($typed.Count -gt 1){return 'unknown'}
        $matches=@(
            foreach($v in @($Entry.Block,$Entry.LegendLabel,$Entry.Label,$Entry.SourceText)){
                $s=DT-IconText ([string]$v)
                if(!$s){continue}
                DT-IconMatches $pack $s $false
                foreach($chunk in ($s -split '[|:;=·/→()\[\]]'|Where-Object {$_ -and $_.Trim()})){
                    DT-IconMatches $pack $chunk.Trim() $true
                }
            }
        ) | Sort-Object -Unique
        if(@($matches).Count -eq 1){return @($matches)[0]}
    }catch{}
    'unknown'
}
function DT-IconKey($Entry){
    $key=DT-PickIcon $Entry
    $u=$script:dtUi
    if($key -eq 'unknown' -and $u -and $u.SourceIcons.ContainsKey([string]$Entry.StableKey)){return [string]$u.SourceIcons[[string]$Entry.StableKey]}
    $key
}
function DT-ClearSourceIcons($View){
    if(!$View){return}
    $pack=$script:dtIcons
    if($pack){
        foreach($key in @($View.SourceIcons.Values)){
            if($pack.List.Images.ContainsKey($key)){$pack.List.Images.RemoveByKey($key)}
            if($pack.Owned.ContainsKey($key)){$pack.Owned[$key].Dispose();[void]$pack.Owned.Remove($key)}
        }
    }
    $View.SourceIcons.Clear()
    $View.SourceImages.Clear()
}
function DT-ReadSourceSymbol([int]$Port,[string]$Fingerprint,[string]$Handle){
    if(!$Fingerprint -or $Handle -cnotmatch '^[A-Fa-f0-9]{1,16}$'){return}
    $before=Get-CraftIdentity $Port
    if($before.fingerprint -cne $Fingerprint -or @($before.info.selection) -inotcontains $Handle){return}
    $png=Get-CraftOverviewImage $Port $Fingerprint -CurrentView
    if(!$png){return}
    $after=Get-CraftIdentity $Port
    if($after.fingerprint -cne $Fingerprint -or @($after.info.selection) -inotcontains $Handle){return}
    [string]$png
}
function DT-SourceThumb([byte[]]$Bytes){
    $memory=[IO.MemoryStream]::new($Bytes,$false)
    try{
        $img=[Drawing.Image]::FromStream($memory,$true,$true)
        try{
            $thumb=[Drawing.Bitmap]::new(20,20,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $g=[Drawing.Graphics]::FromImage($thumb)
            try{
                # Preserve aspect and context. Do not claim to isolate the original vector symbol.
                $scale=[Math]::Min(20.0/$img.Width,20.0/$img.Height)
                $w=[int][Math]::Round($img.Width*$scale);$h=[int][Math]::Round($img.Height*$scale)
                $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.DrawImage($img,[int][Math]::Floor((20-$w)/2.0),[int][Math]::Floor((20-$h)/2.0),$w,$h)
            }finally{$g.Dispose()}
            return ,$thumb
        }finally{$img.Dispose()}
    }finally{$memory.Dispose()}
}
function DT-StoreSourceIcon($Project,$Entry,[string]$Png){
    $u=$script:dtUi
    if(!$u -or !(DT-SameProject $Project) -or !(DT-SameProject $u.Project) -or !$Png){return}
    if((DT-PickIcon $Entry) -ne 'unknown'){return}
    $stable=[string]$Entry.StableKey
    if(!$stable -or $u.SourceIcons.ContainsKey($stable) -or $u.SourceIcons.Count -ge 48){return}
    $bom=[Convert]::FromBase64String($Png)
    $pack=DT-IconPack
    $key='source-'+[Guid]::NewGuid().ToString('N')
    $thumb=DT-SourceThumb $bom
    try{
        $pack.List.Images.Add($key,$thumb)
        $pack.Owned.Add($key,$thumb)
        $thumb=$null
        $u.SourceIcons[$stable]=$key
        $u.SourceImages[$stable]=$bom
        $detail=$u.DetailController
        if($detail -and !$detail.Symbol.IsDisposed -and $detail.Entry.StableKey -ceq $stable){
            Set-ArtCraftPreviewBitmap $detail.Symbol $bom
            $detail.SymbolTitle.Text='원본 도면 확대 · 주변 표기 포함'
        }
        if($u.LeafNodes.ContainsKey($stable)){
            $node=$u.LeafNodes[$stable]
            $node.ImageKey=$key;$node.SelectedImageKey=$key
            $node.ToolTipText=(Format-ArtCraftToolTip ($node.ToolTipText+$((' · 원본 CAD 확대 미리보기'))))
        }
    }finally{if($thumb){$thumb.Dispose()}}
}
function DT-StartSourceIcon($Project,$Entry,[int]$Port,$Identity){
    $u=$script:dtUi
    if(!$u -or !$script:scriptFile -or !$Identity.fingerprint -or (DT-PickIcon $Entry) -ne 'unknown' -or
       !$Entry.CanFocus -or $u.SourceIcons.ContainsKey([string]$Entry.StableKey) -or $u.SourceIcons.Count -ge 48){return}
    $request=[pscustomobject]@{Project=$Project;Entry=$Entry;Port=$Port;Identity=$Identity}
    if($script:dtSourceJob){$script:dtSourcePending=$request;return}
    $pipe=[PowerShell]::Create()
    try{
        $work={
            param($Main,$AppDir,$Port,$Fingerprint,$SelectedHandle)
            $ErrorActionPreference='Stop'
            . $Main -CoreOnly
            $script:appDir=$AppDir
            DT-ReadSourceSymbol $Port $Fingerprint $SelectedHandle
        }
        [void]$pipe.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($script:appDir).AddArgument($Port).AddArgument($Identity.fingerprint).AddArgument([string]$Entry.Handle)
        $call=$pipe.BeginInvoke()
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=180
        $script:dtSourceJob=[pscustomobject]@{Request=$request;Pipe=$pipe;Call=$call;Timer=$timer}
        $timer.Add_Tick({
            $j=$script:dtSourceJob
            if(!$j -or !$j.Call.IsCompleted){return}
            $j.Timer.Stop();$j.Timer.Dispose()
            $script:dtSourceJob=$null
            try{
                $out=@($j.Pipe.EndInvoke($j.Call))
                if($out.Count -eq 1){DT-StoreSourceIcon $j.Request.Project $j.Request.Entry ([string]$out[0])}
            }catch{}finally{$j.Pipe.Dispose()}
            $next=$script:dtSourcePending;$script:dtSourcePending=$null
            if($next -and (DT-SameProject $next.Project)){DT-StartSourceIcon $next.Project $next.Entry $next.Port $next.Identity}
        })
        $timer.Start()
    }catch{$pipe.Dispose()}
}
function DT-ViewSourceSymbol($Controller){
    if(!$Controller.Entry.CanFocus){$Controller.SymbolTitle.Text='원본에서 이 기호의 위치를 확인하지 못했어요.';return}
    try{
        $identity=DT-Focus $Controller.Project $Controller.Entry -NoRaise -ReturnIdentity -SkipSourceIcon
        $port=Get-CadUiPort
        $png=DT-ReadSourceSymbol $port $identity.fingerprint $Controller.Entry.Handle
        if(!$png){throw '원본 미리보기를 받지 못했어요.'}
        Set-ArtCraftPreviewBitmap $Controller.Symbol ([Convert]::FromBase64String($png))
        $Controller.SymbolTitle.Text='원본 도면 확대 · 주변 표기 포함'
        DT-StoreSourceIcon $Controller.Project $Controller.Entry $png
    }catch{$Controller.SymbolTitle.Text='원본 기호를 표시하지 못했어요. 도면 위치를 확인하세요.'}
}

function DT-SameProject($Project){
    [bool]($Project -and $script:managedProject -and $Project.Id -ceq $script:managedProject.Id -and
      [IO.Path]::GetFullPath($Project.Path) -ieq [IO.Path]::GetFullPath($script:managedProject.Path))
}
function DT-ReadNotes($Project){
    $m=@{}
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return $m}
    if(!@(AD-Query $db "SELECT name FROM sqlite_schema WHERE name='ac_drawing_tree_notes' AND type='table';" -ReadOnly).Count){return $m}
    foreach($r in @(AD-Query $db 'SELECT object_key,note FROM ac_drawing_tree_notes WHERE length(note)<=2000;' -ReadOnly)){$m[[string]$r.object_key]=[string]$r.note}
    $m
}
function DT-WriteNote($Project,$Entry,[string]$Note){
    if(!(DT-SameProject $Project)){throw '메모를 열었던 공사로 돌아가세요.'}
    if(!$Entry.StableKey -or $Entry.StableKey.Length -gt 300 -or $Note.Length -gt 2000){throw '메모는 2,000자까지만 저장할 수 있어요.'}
    $null=Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$Entry.DrawingId;Sha=$Entry.DrawingSha})
    $db=AD-ProjectDb $Project
    AD-Initialize ([pscustomobject]@{Db=$db;Root=$Project.Path;Id=$Project.Id})
    $key=AD-Literal ([string]$Entry.StableKey)
    if([string]::IsNullOrWhiteSpace($Note)){
        if(@(AD-Query $db "SELECT name FROM sqlite_schema WHERE name='ac_drawing_tree_notes' AND type='table';" -ReadOnly).Count){AD-Exec $db "DELETE FROM ac_drawing_tree_notes WHERE object_key=$key;"}
    }else{
        $value=AD-Literal $Note
        AD-Exec $db ("BEGIN IMMEDIATE; CREATE TABLE IF NOT EXISTS ac_drawing_tree_notes(object_key TEXT PRIMARY KEY,note TEXT NOT NULL CHECK(length(note)<=2000),updated_utc TEXT NOT NULL); INSERT INTO ac_drawing_tree_notes VALUES($key,$value,strftime('%Y-%m-%dT%H:%M:%fZ','now')) ON CONFLICT(object_key) DO UPDATE SET note=excluded.note,updated_utc=excluded.updated_utc; COMMIT;")
    }
}
function DT-EntryTitle($Entry){
    $s=([string]$Entry.Label -replace '\s+',' ').Trim()
    if(!$s){$s='이름 없는 항목'}
    if($s.Length -gt 118){$s=$s.Substring(0,117)+'…'}
    $s
}
function DT-ReviewTag($Entry,[string]$Note){
    if($Note -and $Note.Trim()){return '메모한 항목'}
    if(ADL-Placement $Entry){return '범례 대응 기호'}
    if(ADL-TableOriginal $Entry){return '범례'}
    if($Entry.IsLegend -or $Entry.Kind -eq 'Legend' -or $Entry.LegendKey -or $Entry.LegendLabel -or
       (ADT-IsLegendTitle $Entry.SourceText)){return '범례'}
    if(ADT-IsFloorPlanTitle $Entry.SourceText){return '도면 제목'}
    $t=DT-IconText $(if($Entry.SourceText){[string]$Entry.SourceText}else{[string]$Entry.Label})
    if(!$t -or $t.Length -gt 140){return}
    if($Entry.FloorBasis -eq '층 속성'){return '층 표지'}
    if($Entry.Kind -eq 'Block' -and $Entry.Block -notmatch '^(?:\*U|A\$C)[A-Za-z0-9]+$' -and
      $Entry.Layer -match '(?i)(?:^|[_. -])(?:symbol|sym)(?:$|[_. -])|기호|심볼'){return '설비 기호'}
    if($t -match '(?i)(?<![a-z0-9])(?:IDF|MDF|FDF|TPS|EPS|CCTV|RJ[ -]?45|Wi[ -]?Fi)(?:[-_ ]?\d{1,4})?(?![a-z0-9])' -or
       $t -match '(?:통신|전기|기계|전산|서버|방재|장비|감시|분전)실|핸드홀|풀박스|단자함|배선반|배전반|분전반|스프링클러|소화전|유도등|비상벨|스피커|출입통제|감지기|자동제어반|케이블\s*트레이|카메라|무선\s*AP|모듈러\s*잭'){
        return '설비·공간'
    }
    if($t -match '(?i)^\s*(?:R|CAM|AP|DB|JB|PB|CB|EL|AHU|FCU|PANEL)\s*[-_]\s*\d{1,5}[A-Z]?(?![a-z0-9])'){return '식별 표기'}
}
function DT-FloorGroup($Entry){
    $value=[string]$Entry.SheetGroup
    if($value -and $value -notin '층 미지정','층 미확인','모형','Model'){return $value}
    if($Entry.Layout -and $Entry.Layout -notin 'Model','모형'){return ('배치 · '+$Entry.Layout)}
    '층 표기 미확인'
}
function DT-FloorOrder([string]$Name){
    if($Name -match '^지하\s*(\d+)층$'){return (100-[int]$Matches[1])}
    if($Name -match '^(\d+)층$'){return (100+[int]$Matches[1])}
    if($Name -match '^(\d+)~\d+층'){return (100+[int]$Matches[1])}
    if($Name -in '옥상','옥탑','지붕'){return 300}
    if($Name -eq '층 표기 미확인'){return 9999}
    9000
}
function DT-VisibilityNames {
    '범례','도면 제목','층 표지','범례 대응 기호','설비 기호','설비·공간','식별 표기','메모한 항목','기타 글자','기타 블록·속성','기타 항목'
}
function DT-VisibilityClass($Row,[string]$Tag){
    if($Tag){return $Tag}
    switch -Regex ([string]$Row.Kind){
        '^(Block|Attribute)$' {return '기타 블록·속성'}
        '^Text$' {return '기타 글자'}
        default {return '기타 항목'}
    }
}
function DT-VisibilityAllows($View,[string]$Category,[bool]$Searching){
    if($null -ne $View.VisibilityCustom){return [bool]$View.VisibilityCustom.Contains($Category)}
    if($Searching -or $View.ShowAll.Checked){return $true}
    $Category -notlike '기타*'
}
function DT-ChangeVisibility([string]$Mode,$Chosen=$null){
    $u=$script:dtUi
    if(!$u){return}
    $was=$u.Fill;$u.Fill=$true;$u.ResultPage=0
    try{
        $u.VisibilityCustom=$null
        if($Mode -ceq 'custom'){$u.VisibilityCustom=$Chosen}
        $u.ShowAll.Checked=$Mode -ceq 'all'
    }finally{$u.Fill=$was}
    if(!$was -and $u.Snapshot){
        $keep=if($u.Tree.SelectedNode.Tag){[string]$u.Tree.SelectedNode.Tag.StableKey}else{''}
        DT-Fill $u.Snapshot $keep -Redraw
    }
}
function DT-ShowVisibility {
    $u=$script:dtUi
    if(!$u){return}
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Text='표시할 도면 항목';$dlg.StartPosition='CenterParent';$dlg.ClientSize=[Drawing.Size]::new(450,375)
        $dlg.MinimizeBox=$false;$dlg.ShowInTaskbar=$false
        $layout=[Windows.Forms.TableLayoutPanel]::new();$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=3;$layout.Padding=[Windows.Forms.Padding]::new(12)
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',54))
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',42))
        $hint=Make-Label '전처리로 색인된 항목만 표시합니다. 따로 지정한 체크 항목은 검색에도 적용돼요.';$hint.Dock='Fill'
        $list=[Windows.Forms.CheckedListBox]::new();$list.Name='ArtCraftDrawingCategoryChecks';$list.Dock='Fill';$list.CheckOnClick=$true
        foreach($n in (DT-VisibilityNames)){
            [void]$list.Items.Add($n,(DT-VisibilityAllows $u $n $false))
        }
        $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.Dock='Fill';$buttons.WrapContents=$false
        $ok=Add-Button $buttons '적용';$ok.DialogResult='OK';$dlg.AcceptButton=$ok
        $cancel=Add-Button $buttons '취소';$cancel.DialogResult='Cancel';$dlg.CancelButton=$cancel
        $layout.Controls.Add($hint,0,0);$layout.Controls.Add($list,0,1);$layout.Controls.Add($buttons,0,2);$dlg.Controls.Add($layout)
        if($dlg.ShowDialog($u.Page.FindForm()) -eq 'OK'){
            $chosen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach($n in $list.CheckedItems){[void]$chosen.Add([string]$n)}
            DT-ChangeVisibility 'custom' $chosen
        }
    }finally{$dlg.Dispose()}
}
function DT-ApplySearch {
    $u=$script:dtUi
    if(!$u -or $u.Filter.IsDisposed){return}
    $u.SearchTimer.Stop()
    $next=$u.Filter.Text.Trim()
    if($next -ceq $u.AppliedFilter){return}
    $u.AppliedFilter=$next
    $u.ResultPage=0
    if($u.Snapshot -and (DT-SameProject $u.Project)){DT-Fill $u.Snapshot -Redraw}
}

function DT-AddPdfNodes($View,$Files,[string]$Query,[switch]$Outline){
    foreach($d in @($Files)){
        $node=$View.Tree.Nodes.Add(($d.Name+' · PDF'))
        $node.ImageKey='drawing';$node.SelectedImageKey='drawing'
        $node.ToolTipText=(Format-ArtCraftToolTip $('PDF 도면 · 펼치면 실제 쪽 목록'+$(if($Query){' (검색어 적용)'}else{''})))
        $node.Tag=[pscustomobject]@{Pdf=$true;PdfId=$d.Id;Sha=$d.Sha;Doc=$d;Page=0;CanFocus=$true;Query=$Query;Loading=$false;Loaded=$false}
        if($Outline){
            $node.Tag.Loaded=$true
            $bucket=$node.Nodes.Add('쪽 목록')
            $bucket.Tag=[pscustomobject]@{Pdf=$true;PdfId=$d.Id;Sha=$d.Sha;Doc=$d;Page=0;CanFocus=$false;Query=$Query;Loading=$false;Loaded=$false}
            $null=$bucket.Nodes.Add('펼쳐서 PDF 쪽 보기')
            $node.Expand()
        }else{$null=$node.Nodes.Add('펼쳐서 PDF 쪽 보기')}
    }
}
function DT-AddPdfPageLeaf($bucket,$FileTag,$p){
    $leaf=$bucket.Nodes.Add([string]$p.Caption)
    $leaf.ImageKey='drawing';$leaf.SelectedImageKey='drawing'
    $leaf.Tag=[pscustomobject]@{Pdf=$true;PdfId=$FileTag.PdfId;Sha=$FileTag.Sha;Page=$p.Page;CanFocus=$true}
    $leaf.ToolTipText=(Format-ArtCraftToolTip $(if($p.Hit){$p.Hit}elseif(!$p.Indexed -and !$p.Items.Count){'본문 색인 없음 · 원본 쪽은 열 수 있어요.'}elseif(!$p.Items.Count -and $p.Caption -eq ('PDF '+$p.Page+'쪽')){'본문은 색인됐지만 표시할 도면명·주요 항목을 찾지 못했어요.'}else{'더블클릭하면 원본 PDF의 이 쪽이 열려요.'}))
    foreach($item in @($p.Items)){
        $label=if($item.Visual){'AI 판독 후보 · '+$item.Label}else{[string]$item.Label}
        $child=$leaf.Nodes.Add($label)
        $child.ImageKey='drawing';$child.SelectedImageKey='drawing'
        $child.Tag=[pscustomobject]@{Pdf=$true;PdfId=$FileTag.PdfId;Sha=$FileTag.Sha;Page=$p.Page;CanFocus=$true;PdfTerm=[string]$item.Label}
        $child.ToolTipText=(Format-ArtCraftToolTip $('더블클릭하면 원본 PDF와 강조 미리보기가 열려요.'))
    }
}
function DT-LoadPdfNodes($Node){
    $u=$script:dtUi;$t=$Node.Tag
    if(!$t -or !$t.Pdf -or $t.Page -or $t.Loading -or $t.Loaded -or !(DT-SameProject $u.Project)){return}
    $t.Loading=$true
    if($Node.Nodes.Count){$Node.Nodes[0].Text='PDF 쪽 목록 읽는 중…'}
    $pipe=[PowerShell]::Create();$timer=[Windows.Forms.Timer]::new();$timer.Interval=120
    try{
        # The runspace reads SQLite; the Windows PDF count is delegated to an STA child.
        $job={param($App,$Project,$Doc,$Query) $ErrorActionPreference='Stop';. $App -CoreOnly;DN-PdfPageIndex $Project $Doc $Query}
        $null=$pipe.AddScript($job.ToString()).AddArgument($script:scriptFile).AddArgument($u.Project).AddArgument($t.Doc).AddArgument($t.Query)
        $timer.Tag=[pscustomobject]@{Pipe=$pipe;Async=$pipe.BeginInvoke();Project=$u.Project;Node=$Node}
        $timer.Add_Tick({
            param($sender,$e)
            $j=$sender.Tag
            if(!$j.Async.IsCompleted){return}
            $sender.Stop()
            try{
                $r=@($j.Pipe.EndInvoke($j.Async))
                if($j.Pipe.Streams.Error.Count -or $r.Count -ne 1){throw '쪽 목록을 읽지 못했어요.'}
                if(!(DT-SameProject $j.Project) -or !$j.Node.TreeView){return}
                $n=$j.Node;$n.Tag.Loaded=$true
                $n.TreeView.BeginUpdate()
                try{
                    $n.Nodes.Clear()
                    $r=$r[0]
                    $total=@($r.Pages).Count
                    $n.ToolTipText=(Format-ArtCraftToolTip $(('실제 {0}쪽 · 텍스트 색인 {1}쪽 · AI 판독 후보 {2}쪽' -f $r.Count,$r.Indexed,$r.VisualIndexed)))
                    if(!$total){$null=$n.Nodes.Add($(if(!$r.Indexed -and !$r.VisualIndexed){'검색할 색인이 없어요. 검색을 지우면 실제 쪽을 볼 수 있어요.'}else{'색인에서 일치하는 쪽을 찾지 못했어요.'}))}
                    $bucket=$null;$last=0
                    foreach($p in @($r.Pages)){
                        $b=[int]([Math]::Floor(($p.Page-1)/50))*50+1
                        if(!$bucket -or $last -ne $b){
                            $last=$b
                            $bucket=if($total -gt 50){$n.Nodes.Add(('{0}–{1}쪽' -f $b,[Math]::Min(($b+49),$r.Limit)))}else{$n}
                        }
                        DT-AddPdfPageLeaf $bucket $n.Tag $p
                    }
                    if($r.Count -gt $r.Limit){$null=$n.Nodes.Add(('자동 쪽 이동은 {0}쪽까지 지원해요.' -f $r.Limit))}
                }finally{$n.TreeView.EndUpdate()}
            }catch{
                if((DT-SameProject $j.Project) -and $j.Node.TreeView){$j.Node.Nodes.Clear();$null=$j.Node.Nodes.Add('쪽수를 확인하지 못했어요. 파일을 직접 열어 주세요.')}
            }finally{$j.Node.Tag.Loading=$false;$j.Pipe.Dispose();$sender.Dispose()}
        })
        $timer.Start()
    }catch{
        $t.Loading=$false;$timer.Dispose();$pipe.Dispose()
        $Node.Nodes.Clear();$null=$Node.Nodes.Add('쪽수를 확인하지 못했어요. 파일을 직접 열어 주세요.')
    }
}
function DT-AddCadOutline($u,$Snapshot,[string]$Chosen){
    $floorByDrawing=@{}
    foreach($floor in @($Snapshot.Floors)){
        if(!$floorByDrawing.ContainsKey($floor.DrawingId)){$floorByDrawing[$floor.DrawingId]=[Collections.Generic.List[object]]::new()}
        $floorByDrawing[$floor.DrawingId].Add($floor)
    }
    foreach($d in @($Snapshot.Drawings|Sort-Object Name,Id)){
        if($Chosen -and $Chosen -cne $d.Id){continue}
        $root=$u.Tree.Nodes.Add([string]$d.Name)
        $root.ImageKey='drawing';$root.SelectedImageKey='drawing'
        $frows=$floorByDrawing[$d.Id]
        if(!$frows){$null=$root.Nodes.Add('이 도면의 색인된 항목이 없어요.');$root.Expand();continue}
        foreach($r in @($frows|Sort-Object @{Expression={DT-FloorOrder $_.Floor}},Floor)){
            $floor=$root.Nodes.Add([string]$r.Floor)
            $floor.ToolTipText=(Format-ArtCraftToolTip $(('색인 {0:N0}개 · 펼치면 표시 항목을 확인합니다.' -f [long]$r.Rows)))
            $floor.ImageKey='floor';$floor.SelectedImageKey='floor'
            $floor.Tag=[pscustomobject]@{LazyCadFloor=$true;Floor=[string]$r.Floor;Id=[string]$d.Id;Sha=[string]$d.Sha;Loading=$false;Loaded=$false;Items=@()}
            $null=$floor.Nodes.Add('펼쳐서 상세 항목 보기')
        }
        $root.Expand()
    }
}
function DT-RenderLazyCadPage($Node,[int]$Page=0){
    $u=$script:dtUi;$tag=$Node.Tag
    if(!$tag -or !$tag.Loaded -or $Node.TreeView -ne $u.Tree){return}
    $limit=$script:ADTDisplayPageSize
    $total=@($tag.Items).Count
    $last=[Math]::Max(0,[int][Math]::Ceiling($total/[double]$limit)-1)
    $page=[Math]::Min($last,[Math]::Max(0,$Page))
    $u.Tree.BeginUpdate()
    try{
        $old=@($u.LeafNodes.Keys)
        foreach($key in $old){
            $ancestor=$u.LeafNodes[$key].Parent
            while($ancestor -and ![object]::ReferenceEquals($ancestor,$Node)){$ancestor=$ancestor.Parent}
            if($ancestor){$u.LeafNodes.Remove($key)}
        }
        $Node.Nodes.Clear()
        if(!$total){$null=$Node.Nodes.Add('표시할 항목이 없어요. 필요하면 표시 항목을 바꿔보세요.');return}
        if($page -gt 0){$n=$Node.Nodes.Add('이전 항목 보기');$n.Tag=[pscustomobject]@{LazyCadPage=$true;Page=$page-1}}
        $chunk=@($tag.Items|Select-Object -Skip ($page*$limit) -First $limit)
        DT-RenderCadSection $u $Node $chunk (!$u.ShowAll.Checked -and $null -eq $u.VisibilityCustom) ''
        if($page -lt $last){$n=$Node.Nodes.Add('다음 항목 보기');$n.Tag=[pscustomobject]@{LazyCadPage=$true;Page=$page+1}}
        $Node.ToolTipText=(Format-ArtCraftToolTip $(('표시 {0:N0}–{1:N0} / {2:N0}개' -f ($page*$limit+1),($page*$limit+$chunk.Count),$total)))
    }finally{$u.Tree.EndUpdate()}
}
function DT-LoadCadFloor($Node){
    $u=$script:dtUi;$t=$Node.Tag
    if(!$t -or !$t.LazyCadFloor -or $t.Loading -or $t.Loaded -or !(DT-SameProject $u.Project) -or !$u.Snapshot.RootOnly){return}
    $t.Loading=$true
    if($Node.Nodes.Count){$Node.Nodes[0].Text='도면 상세 항목 읽는 중…'}
    $pipe=[PowerShell]::Create();$timer=[Windows.Forms.Timer]::new();$timer.Interval=120
    try{
        $job={
            param($App,$Project,$Id,$Sha,$Floor,$Notes,$ShowAll,$Custom)
            $ErrorActionPreference='Stop';. $App -CoreOnly
            $view=@{ShowAll=@{Checked=$ShowAll};VisibilityCustom=$Custom}
            foreach($e in (Get-ArtCraftDrawingTreeFloorEntries $Project $Id $Sha $Floor)){
                if($ShowAll -and $null -eq $Custom){$e;continue}
                $tag=DT-ReviewTag $e ([string]$Notes[[string]$e.StableKey])
                if(DT-VisibilityAllows $view (DT-VisibilityClass $e $tag) $false){$e}
            }
        }
        $null=$pipe.AddScript($job.ToString()).AddArgument($script:scriptFile).AddArgument($u.Project).AddArgument($t.Id).AddArgument($t.Sha).AddArgument($t.Floor).AddArgument($u.Notes).AddArgument($u.ShowAll.Checked).AddArgument($u.VisibilityCustom)
        $timer.Tag=[pscustomobject]@{Pipe=$pipe;Pending=$pipe.BeginInvoke();Project=$u.Project;Node=$Node;Snapshot=$u.Snapshot}
        $u.FloorJobs.Add($timer)
        $timer.Add_Tick({
            param($sender,$eventArgs)
            $j=$sender.Tag
            if(!$j.Pending.IsCompleted){return}
            $sender.Stop()
            $u=$script:dtUi
            try{
                $rows=@($j.Pipe.EndInvoke($j.Pending))
                if($j.Pipe.Streams.Error.Count){throw 'CAD_FLOOR_READ'}
                if(!(DT-SameProject $j.Project) -or !$j.Node.TreeView -or ![object]::ReferenceEquals($u.Snapshot,$j.Snapshot)){return}
                $j.Node.Tag.Items=$rows;$j.Node.Tag.Loaded=$true
                DT-RenderLazyCadPage $j.Node
            }catch{
                if((DT-SameProject $j.Project) -and $j.Node.TreeView -and [object]::ReferenceEquals($u.Snapshot,$j.Snapshot)){
                    $j.Node.Tag.Loaded=$false;$j.Node.Nodes.Clear();$null=$j.Node.Nodes.Add('읽지 못했어요. 접었다 펼쳐 다시 확인하세요.')
                }
            }finally{$j.Node.Tag.Loading=$false;[void]$u.FloorJobs.Remove($sender);$j.Pipe.Dispose();$sender.Dispose()}
        })
        $timer.Start()
    }catch{
        $t.Loading=$false;[void]$u.FloorJobs.Remove($timer);$timer.Dispose();$pipe.Dispose()
        $Node.Nodes.Clear();$null=$Node.Nodes.Add('읽지 못했어요. 접었다 펼쳐 다시 확인하세요.')
    }
}
function DT-ActivateLazyCadPage($Node){
    if(!$Node -or !$Node.Tag -or !$Node.Tag.LazyCadPage){return $false}
    DT-RenderLazyCadPage $Node.Parent ([int]$Node.Tag.Page)
    $true
}

function DT-RenderCadSection($u,$section,$Rows,[bool]$curated,[string]$Keep,$Selected=$null,$Shown=$null){
                 $hasViews=[bool]@($Rows|Where-Object ViewId|Select-Object -First 1).Count
                 $byView=if($hasViews){@($Rows|Group-Object ViewId|Sort-Object @{Expression={if($_.Name){0}else{1}}},Name)}else{[pscustomobject]@{Name='';Group=$Rows}}
                 foreach($sub in @($byView)){
                   $folder=$section
                   if($sub.Name){
                       $seed=$sub.Group[0]
                       $folder=$section.Nodes.Add(([string]$seed.ViewTitle+' ('+$sub.Group.Count+')'))
                       $folder.ToolTipText=(Format-ArtCraftToolTip $($seed.ViewBasis));$folder.ImageKey='major';$folder.SelectedImageKey='major'
                   }
                   $byRoom=if(@($sub.Group|Where-Object Room|Select-Object -First 1).Count){@($sub.Group|Group-Object Room|Sort-Object @{Expression={if($_.Name){0}else{1}}},Name)}else{[pscustomobject]@{Name='';Group=$sub.Group}}
                   foreach($rgroup in @($byRoom)){
                   $rnode=$folder
                   if($rgroup.Name){$rnode=$folder.Nodes.Add(($rgroup.Name+' ('+$rgroup.Group.Count+')'));$rnode.ImageKey='major';$rnode.SelectedImageKey='major'}
                 foreach($cat in @($rgroup.Group|Group-Object {
                    if($_.IsLegend -or $_.Kind -eq 'Legend' -or (ADT-IsLegendTitle $_.SourceText)){'범례'}
                    elseif(ADT-IsFloorPlanTitle $_.SourceText){'도면 제목'}
                    elseif(ADL-TableOriginal $_){'범례'}
                    elseif($p=ADL-Placement $_){'범례 대응: '+$p.Caption}
                    elseif($curated -and ($tagName=DT-ReviewTag $_ ([string]$u.Notes[[string]$_.StableKey]))){$tagName}
                    elseif($_.LegendLabel){'범례: '+$_.LegendLabel}
                    elseif($_.Category){[string]$_.Category}
                    else{'기타 항목'}
                }|Sort-Object @{Expression={if($_.Name -like '범례*'){0}elseif($_.Name -eq '도면 제목'){1}else{2}}},Name)){
                
                $cn=$rnode.Nodes.Add(($cat.Name+' ('+$cat.Count+')'))
                $taxKey=if($cat.Name -match '^(범례:|기호\s*·|속성\s*·|블록\s*·)'){'minor'}else{'major'}
                 $cn.ImageKey=$taxKey;$cn.SelectedImageKey=$taxKey
                foreach($row in $cat.Group){
                    
                    $text=DT-EntryTitle $row
                    $legend=ADL-Placement $row
                    if($u.Notes[[string]$row.StableKey]){$text+='  · 메모'}
                    $node=$cn.Nodes.Add($text);$node.Tag=$row
                     $u.LeafNodes[[string]$row.StableKey]=$node
                    $icon=DT-IconKey $row
                    $node.ImageKey=$icon;$node.SelectedImageKey=$icon
                      $node.ToolTipText=(Format-ArtCraftToolTip $(([string]$row.Label+' / '+[string]$row.Layer+$(if($row.FloorBasis){' · '+$row.FloorBasis})+$(if($row.Room){' · '+$row.Room}else{if($row.NearRoom){' · '+$row.NearRoom+' 표기 근처 (실 경계 미확인)'}}))))
                    if($legend){$node.ToolTipText=(Format-ArtCraftToolTip ($node.ToolTipText+$(' · 범례 대응 기호: '+$legend.Caption+' · '+$legend.Basis)))}
                    if($Shown){$Shown.Value++}
                    if($Selected -and $row.StableKey -ceq $Keep){$Selected.Value=$node}
                }
            }
                   }
                 }
}

function DT-Fill($Snapshot=$null,[string]$Keep='',[switch]$Redraw){
    $u=$script:dtUi
    if(!$u){return}
    try{$u.Tree.BeginUpdate()}catch{return}
    try{
        $u.Fill=$true
        $u.Tree.Nodes.Clear()
        $u.LeafNodes.Clear()
        $u.Detail.Enabled=$false;$u.Go.Enabled=$false
        $u.ResultLabel.Text='';$u.ResultPrev.Visible=$false;$u.ResultNext.Visible=$false
        if(!$script:managedProject){
            DT-ClearSourceIcons $u
            $u.Info.Text='공사를 먼저 열어주세요.';$u.Project=$null;$u.Snapshot=$null;$u.Picker.Items.Clear();$u.Prev.Enabled=$false;$u.Next.Enabled=$false;return
        }
        if($u.Project -and !(DT-SameProject $u.Project)){DT-ClearSourceIcons $u}
        $u.Project=$script:managedProject
        if(!$u.AppliedFilter -and !$Keep){
            if(!$Snapshot -or !$Snapshot.RootOnly){$Snapshot=Get-ArtCraftDrawingTreeOutline $u.Project}
        }elseif(!$Snapshot -or $Snapshot.RootOnly){$Snapshot=Get-ArtCraftDrawingTreeSnapshot $u.Project}
        $u.Snapshot=$Snapshot
        $pdfs=@(DN-PdfFiles $u.Project $script:catalog|Sort-Object Name,Id)
        if(!$Redraw){
            $u.ReviewTags.Clear()
            $u.Notes=DT-ReadNotes $u.Project
            $savedId=if($u.Picker.SelectedItem){$u.Picker.SelectedItem.Id}else{''}
            $u.Picker.Items.Clear()
            [void]$u.Picker.Items.Add([pscustomobject]@{Id='';Caption='전체 도면'})
            $wantedIndex=0
            $sheets=if($Snapshot.Drawings){@($Snapshot.Drawings)}else{@(Get-ArtCraftDrawingRegistry $u.Project)}
            foreach($sheetRow in @($sheets|Sort-Object Name,Id)){
                $name=if($sheetRow.Name){$sheetRow.Name}else{$sheetRow.DrawingName}
                $id=if($sheetRow.Id){$sheetRow.Id}else{$sheetRow.DrawingId}
                $i=$u.Picker.Items.Add([pscustomobject]@{Id=$id;Caption=$name})
                if($savedId -ceq $id){$wantedIndex=$i}
            }
            foreach($d in $pdfs){
                $id='PDF:'+$d.Id
                $i=$u.Picker.Items.Add([pscustomobject]@{Id=$id;Caption=$d.Name+' · PDF'})
                if($savedId -ceq $id){$wantedIndex=$i}
            }
            $u.Picker.SelectedIndex=$wantedIndex
        }
        $chosen=if($u.Picker.SelectedItem){[string]$u.Picker.SelectedItem.Id}else{''}
        $u.Prev.Enabled=($u.Picker.SelectedIndex -gt 0)
        $u.Next.Enabled=($u.Picker.SelectedIndex -ge 0 -and $u.Picker.SelectedIndex -lt $u.Picker.Items.Count-1)
        $warning=if($Snapshot.Partial -or @($Snapshot.MissingDrawings).Count){' · 일부 추출 또는 미처리 도면 있음'}else{''}
        $want=$u.AppliedFilter
        $visiblePdf=@($pdfs|Where-Object {!$chosen -or $chosen -ceq ('PDF:'+$_.Id)})
        DT-AddPdfNodes $u $visiblePdf $want -Outline:([bool]$Snapshot.RootOnly)
        $pdfHint=if($visiblePdf.Count){' · PDF 도면 '+$visiblePdf.Count+'개 (펼쳐서 쪽 보기)'}else{''}
        if($Snapshot.RootOnly){
            DT-AddCadOutline $u $Snapshot $chosen
            $u.Info.Text=$(if($u.Tree.Nodes.Count){'도면과 층·배치만 먼저 표시합니다. 상세 항목은 펼쳐 주세요.'}else{'등록된 도면이 없어요.'})+$warning+$pdfHint
            return
        }
        if(!@($Snapshot.Entries).Count -and !$visiblePdf.Count){$u.Info.Text='표시할 항목이 없어요. 자료에서 로컬 추출을 먼저 실행하세요.';return}
        $curated=(!$want -and !$u.ShowAll.Checked -and $null -eq $u.VisibilityCustom)
        $selected=$null;$shown=0;$shownLimit=$script:ADTDisplayPageSize
        $scope=@($Snapshot.Entries | Where-Object {!$chosen -or $_.DrawingId -ceq $chosen})
        $matches=@(foreach($e in $scope){
                $key=[string]$e.StableKey
                if($want){
                    $hay=(''+$e.Label+' '+$e.SourceText+' '+$e.Layer+' '+$e.LegendLabel+' '+(ADL-Placement $e).Caption+' '+$e.Category+' '+$e.SheetGroup+' '+$e.ViewTitle+' '+$e.Room+' '+$e.NearRoom+' '+$e.Layout+' '+$e.DrawingName+' '+$u.Notes[$key])
                    if($hay.IndexOf($want,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
                }
                if(($want -or $u.ShowAll.Checked) -and $null -eq $u.VisibilityCustom){$e;continue}
                if(!$u.ReviewTags.ContainsKey($key)){$u.ReviewTags[$key]=DT-ReviewTag $e ([string]$u.Notes[$key])}
                $category=DT-VisibilityClass $e ([string]$u.ReviewTags[$key])
                if(DT-VisibilityAllows $u $category ([bool]$want)){$e}
        })
        $eligible=$matches.Count
        $maxPage=[Math]::Max(0,[int][Math]::Ceiling($eligible/[double]$shownLimit)-1)
        $u.ResultPage=[Math]::Max(0,[Math]::Min([int]$u.ResultPage,$maxPage))
        $u.ResultPrev.Enabled=$u.ResultPage -gt 0;$u.ResultNext.Enabled=$u.ResultPage -lt $maxPage
        $u.ResultPrev.Visible=$maxPage -gt 0;$u.ResultNext.Visible=$maxPage -gt 0
        $u.ResultLabel.Text=if($maxPage){([string]($u.ResultPage+1)+' / '+[string]($maxPage+1))}else{''}
        $reduced=@($matches|Select-Object -Skip ($u.ResultPage*$shownLimit) -First $shownLimit)
        foreach($g in @($reduced|Group-Object DrawingId)){
            $rows=@($g.Group)
            $sheet=$u.Tree.Nodes.Add([string]$rows[0].DrawingName)
            $sheet.ToolTipText=(Format-ArtCraftToolTip $([string]$rows[0].DrawingName))
            $sheet.ImageKey='drawing';$sheet.SelectedImageKey='drawing'
            $partitions=@($rows|Group-Object {DT-FloorGroup $_}|Sort-Object @{Expression={DT-FloorOrder $_.Name}},Name)
            foreach($part in $partitions){
                if($shown -ge $shownLimit){break}
                $section=$sheet.Nodes.Add(($part.Name+' ('+$part.Count+')'))
                $section.ImageKey='floor';$section.SelectedImageKey='floor'
                 DT-RenderCadSection $u $section @($part.Group) $curated $Keep ([ref]$selected) ([ref]$shown)
                 if($partitions.Count -eq 1 -and ($part.Name -cne '층 표기 미확인' -or $want)){$section.Expand()}
            }
            $sheet.Expand()
        }
        if($selected){$u.Tree.SelectedNode=$selected;$selected.EnsureVisible();DT-UpdateSelection}
        if(!$shown){
            $empty=if($null -ne $u.VisibilityCustom){'선택한 표시 항목에 결과가 없어요. 모두 보기로 확인하세요.'}
                elseif($want){'검색어와 일치하는 항목이 없어요.'}
                elseif($curated -and $scope.Count){'주요 항목을 찾지 못했어요. 모두 보기 또는 검색을 이용하세요.'}
                else{'이 도면에는 색인된 항목이 없어요.'}
            $u.Info.Text=$(if($visiblePdf.Count){'PDF 도면을 펼쳐 확인하세요.'}else{$empty})+$warning+$pdfHint
        }else{
            $mode=if($null -ne $u.VisibilityCustom){if($want){'필터 검색'}else{'선택 항목'}}elseif($want){'검색'}elseif($curated){'주요'}else{'전체'}
            $screenLimit=if($shown -lt $eligible){' · 화면 한도'}else{''}
            $u.Info.Text=('{0} 표시 {1:N0}개 / 색인 {2:N0}개{3}{4}' -f $mode,$shown,$scope.Count,$screenLimit,$warning)+$pdfHint
        }
    }catch{$u.Info.Text='도면 목록을 읽지 못했어요. '+$_.Exception.Message}
    finally{$u.Fill=$false;$u.Tree.EndUpdate()}
}
function DT-UpdateSelection {
    $u=$script:dtUi
    if(!$u){return}
    $row=if($u.Tree.SelectedNode){$u.Tree.SelectedNode.Tag}
    $u.Detail.Enabled=[bool]($row -and !$row.Pdf -and !$row.LazyCadFloor -and !$row.LazyCadPage)
    $u.Go.Enabled=[bool]($row -and $row.CanFocus)
}
function DT-Focus($Project,$Entry,[switch]$NoRaise,[switch]$ReturnIdentity,[switch]$SkipSourceIcon){
    if(!(DT-SameProject $Project)){throw '이 도면이 속한 공사를 먼저 열어주세요.'}
    if($script:job -or $script:agentRun){throw '질문이나 조회가 끝난 뒤 다시 눌러주세요.'}
    if(!$Entry.CanFocus){throw '이 항목은 도면에서 이동할 위치가 확인되지 않았어요.'}
    if(!$NoRaise -and !$ReturnIdentity){$null=CVX-RequireForOpen}
    if((CVX-IsCustom) -and !$ReturnIdentity){
        $r=Resolve-ArtCraftDrawingTreeEntry $Project $Entry
        $row=Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$r.DrawingId;Sha=$r.DrawingSha})
        CVX-DisplayRegistered $Project $row $r ([int]$cadLinkZoom.Value) -NoRaise:$NoRaise
        Set-Status ('사용자 지정 CAD에서 열었어요. 위치는 직접 찾아 주세요 · '+[string]$r.SourceText)
        return
    }
    if((CVX-IsCustom) -and $ReturnIdentity){throw '사용자 지정 CAD에서는 원본 기호 이미지 대신 도면 위치에서 확인해 주세요.'}
    $port=Get-CadUiPort
    $identity=Show-ArtCraftDrawingTreeEntry $Project $Entry $port ([int]$cadLinkZoom.Value)
    Set-ArtCraftDrawingBinding $port $identity
    if($script:leftWorkspace){[void](Show-ArtCraftCadSurface $port $identity)}
    if(!$NoRaise){AZ-PlaceOnOpenCad;try{$t=AZ-CadTarget;[void][ArtCraftCadDock]::RaiseVerified($t.Port,$t.Exe,$t.Handle)}catch{}}
    if(!$SkipSourceIcon){DT-StartSourceIcon $Project $Entry $port $identity}
    if($ReturnIdentity){$identity}
}
function DT-OpenPdf($Selection,$Project){
    if(!(DT-SameProject $Project)){throw '이 자료가 속한 공사를 먼저 열어주세요.'}
    $c=@($script:catalog|Where-Object {$_.Case -ceq (Current-Case) -and $_.Id -ceq $Selection.DocId -and $_.Sha -ceq $Selection.Sha})
    if($c.Count -ne 1 -or [int]$Selection.Page -lt 1){throw '시방서의 원본 버전이나 쪽을 확인할 수 없어요.'}
    $doc=$c[0]
    $derived=if([string]$Selection.Origin -cmatch '^hancom:([a-f0-9]{64})$'){$Matches[1]}else{''}
    $target=[pscustomobject]@{Case=(Current-Case);Sha=$doc.Sha;Doc=$doc;Kind='pdf';Page=[int]$Selection.Page;DerivedSha=$derived}
    $e=Get-ArtCraftLocationEvidence $script:root (Current-Case) $script:catalog $target
    $record=[pscustomobject]@{quoted=@([pscustomobject]@{location=('PDF '+$e.Page+'쪽');text=[string]$Selection.Keyword})}
    $saved=$script:arOpeningReference
    try{
        $script:arOpeningReference=$true
        Show-ArtCraftVerifiedLocation $e $f $record
        $d=[pscustomobject]@{Locations=@{'V1'=$target};Records=@()}
        AR-Complete Doc ($doc.Name+' · '+$e.Page+'쪽') V1 $d $null $e.Page
        if($script:azReference -and !$script:azReference.Window.IsDisposed){$script:azReference.Window.Activate()}
    }finally{$script:arOpeningReference=$saved}
}
function DT-PopupFinished($Context,[bool]$Error=$false){
    $s=$Context.Popup
    if(!$s -or $s.Input.IsDisposed){return}
    $s.Button.Enabled=$true
    if($Error){$s.Info.Text=$status.Text;return}
    if($s.Input.Text -ceq [string]$Context.Question){$s.Input.Clear()}
    $s.Info.Text='답변을 새 창에 열었어요.'
}
function DT-ShowDetail($Project,$Entry){
    if(!(DT-SameProject $Project) -or !$Entry){return}
    $detail=[Windows.Forms.Form]::new()
    $detail.Name='ArtCraftDrawingItemDetail';$detail.Text='도면 항목 · '+(DT-EntryTitle $Entry)
    $detail.StartPosition='CenterParent';$detail.Size=[Drawing.Size]::new(580,545);$detail.MinimumSize=[Drawing.Size]::new(465,505);$detail.Font=$f.Font
    $table=[Windows.Forms.TableLayoutPanel]::new();$table.Dock='Fill';$table.Padding=[Windows.Forms.Padding]::new(10)
    $table.ColumnCount=1;$table.RowCount=9
    foreach($h in 45,57,36,104,24,-1,64,28,28){
        [void]$table.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){[Windows.Forms.SizeType]::Percent}else{[Windows.Forms.SizeType]::Absolute}),$(if($h -lt 0){100}else{$h})))
    }
    $summary=Make-Label ([string]$Entry.DrawingName+'  /  '+[string]$Entry.Layout+'  /  '+[string]$Entry.Layer+[Environment]::NewLine+(DT-EntryTitle $Entry))
    $summary.Dock='Fill';$table.Controls.Add($summary,0,0)
    $memo=[Windows.Forms.TextBox]::new();$memo.Name='ArtCraftDrawingItemMemo'
    $memo.AccessibleName='이 항목 메모';$memo.Multiline=$true;$memo.MaxLength=2000;$memo.ScrollBars='Vertical';$memo.Dock='Fill'
    if($script:dtUi.Notes){$memo.Text=[string]$script:dtUi.Notes[[string]$Entry.StableKey]}
    $table.Controls.Add($memo,0,1)
    $row=[Windows.Forms.FlowLayoutPanel]::new();$row.Dock='Fill'
    $save=Add-Button $row '메모 저장';$save.Name='ArtCraftDrawingSaveMemo'
    $go=Add-Button $row '도면 위치';$go.Enabled=[bool]$Entry.CanFocus
    $legend=ADL-Placement $Entry
    if($legend){
        $goLegend=Add-Button $row '범례 원문'
        $goLegend.Name='ArtCraftDrawingLegendSource'
    }
    $table.Controls.Add($row,0,2)
    $sym=[Windows.Forms.SplitContainer]::new();$sym.Size=[Drawing.Size]::new(320,100);$sym.Dock='Fill';$sym.FixedPanel='Panel1';$sym.SplitterDistance=142;$sym.Panel1MinSize=44
    $symbol=[Windows.Forms.PictureBox]::new();$symbol.Name='ArtCraftDrawingSourceSymbol';$symbol.Dock='Fill';$symbol.SizeMode='Zoom'
    $symbol.Add_Disposed({param($s,$e);if($s.Image){$s.Image.Dispose()}})
    $sym.Panel1.Controls.Add($symbol)
    $pictInfo=[Windows.Forms.Panel]::new();$pictInfo.Dock='Fill'
    $caption=Make-Label '범례를 원본 도면에서 확인할 수 있어요.';$caption.Dock='Top';$caption.Height=35
    $original=[Windows.Forms.Button]::new();$original.Text='원본 확대';$original.Dock='Top';$original.Height=26;$original.Enabled=[bool]$Entry.CanFocus
    $original.Name='ArtCraftDrawingSymbolOriginal'
    $pictInfo.Controls.Add($original);$pictInfo.Controls.Add($caption);$sym.Panel2.Controls.Add($pictInfo)
    $table.Controls.Add($sym,0,3)
    $icon=DT-PickIcon $Entry
    if($icon -ne 'unknown'){
        try{Set-ArtCraftPreviewBitmap $symbol ([IO.File]::ReadAllBytes((Join-Path (DT-IconPack).Directory ($icon+'.png'))))
            $caption.Text='분류 아이콘 · 도면 원본 기호 아님'}catch{$icon='unknown'}
    }elseif($script:dtUi.SourceImages.ContainsKey([string]$Entry.StableKey)){
        Set-ArtCraftPreviewBitmap $symbol $script:dtUi.SourceImages[[string]$Entry.StableKey]
        $caption.Text='원본 도면 확대 · 주변 표기 포함'
    }
    $hint=Make-Label '시방서 대조 · 행을 두 번 누르면 PDF 원문'
    $hint.Dock='Fill';$table.Controls.Add($hint,0,4)
    $specs=[Windows.Forms.ListBox]::new();$specs.Name='ArtCraftDrawingSpecLinks';$specs.Dock='Fill';$specs.DisplayMember='Caption'
    $specs.IntegralHeight=$false;$specs.HorizontalScrollbar=$true
    $table.Controls.Add($specs,0,5)
    $compare=[Windows.Forms.TextBox]::new();$compare.Dock='Fill';$compare.Multiline=$true;$compare.ReadOnly=$true;$compare.ScrollBars='Vertical';$compare.AccessibleName='선택한 시방서 근거 상세'
    $table.Controls.Add($compare,0,6)
    $open=[Windows.Forms.Button]::new();$open.Text='PDF 열기'
    $open.Dock='Left';$open.Name='ArtCraftDrawingOpenSpec';$open.Enabled=$false;$table.Controls.Add($open,0,7)
    $info=Make-Label '메모와 시방서 표기는 판정이 아닙니다.'
    $info.Dock='Fill';$table.Controls.Add($info,0,8)
    $st=[pscustomobject]@{Project=$Project;Entry=$Entry;Info=$info;Memo=$memo;Specs=$specs;Open=$open;Hint=$hint;Symbol=$symbol;SymbolTitle=$caption;Compare=$compare}
    foreach($c in $save,$go,$specs,$open){$c.Tag=$st}
    if($legend){
        $goLegend.Tag=$st
        Add-ArtCraftWindowAction $goLegend ({param($s,$e);$a=$s.Tag;try{ADL-OpenSource $a.Project $a.Entry}catch{$a.Info.Text=$_.Exception.Message}})
        $info.Text='범례 대응: '+$legend.Caption+' · 도면상의 블록이며 실제 시공 확인은 아니에요.'
    }elseif(ADL-TableOriginal $Entry){
        $info.Text='범례에 표시된 예시입니다. 배치된 설비 수량에는 포함하지 않아요.'
    }
    $save.Add_Click({param($s,$e);$a=$s.Tag;try{
        DT-WriteNote $a.Project $a.Entry $a.Memo.Text
        $a.Info.Text=if($a.Memo.Text.Trim()){'이 항목에 메모를 저장했어요.'}else{'이 항목의 메모를 지웠어요.'}
        if($script:dtUi){DT-Fill $script:dtUi.Snapshot $a.Entry.StableKey}
    }catch{$a.Info.Text=$_.Exception.Message}})
    Add-ArtCraftWindowAction $go ({param($s,$e);$a=$s.Tag;try{DT-Focus $a.Project $a.Entry}catch{$a.Info.Text=$_.Exception.Message}})
    $specs.Add_SelectedIndexChanged({param($s,$e)
        $a=$s.Tag;$v=if($s.SelectedItem){$s.SelectedItem.Value}
        $a.Open.Enabled=[bool]$v
        if(!$v){$a.Compare.Clear();return}
        $lines=@(foreach($r in @($v.FieldChecks)){
            if($r){'{0}: 도면 {1} / 시방서 {2} ({3})' -f $r.Field,$r.Drawing,$r.Spec,$(if($r.Matches){'같음'}else{'다름'})}
        })
        $a.Compare.Text=(@($lines)+@([string]$v.Quote)) -join [Environment]::NewLine
    })
    $openLink={param($s,$e);$a=$s.Tag;try{if($a.Specs.SelectedItem.Value){DT-OpenPdf $a.Specs.SelectedItem.Value $a.Project}}catch{$a.Info.Text=$_.Exception.Message}}
    Add-ArtCraftWindowAction $open $openLink;$specs.Add_DoubleClick($openLink)
    try {
        foreach($evidence in @(Get-ArtCraftDrawingTreeSpecs $Project $script:catalog $Entry)){
            if(!$evidence){continue}
            $excerpt=([string]$evidence.Quote -replace '\s+',' ').Trim()
            $cap=('{0} · {1} {2}쪽' -f $evidence.Status,$evidence.DocName,$evidence.Page)
            [void]$specs.Items.Add([pscustomobject]@{Caption=$cap;Value=$evidence})
        }
        if(!$specs.Items.Count){$hint.Text='시방서에서 이 항목의 근거를 확인하지 못했어요.'}else{$specs.SelectedIndex=0}
    }catch{$hint.Text='시방서 근거를 불러오지 못했어요.'}
    $original.Tag=$st
    Add-ArtCraftWindowAction $original ({param($s,$e);DT-ViewSourceSymbol $s.Tag})
    $detail.Controls.Add($table)
    $script:dtUi.DetailController=$st
    if($icon -eq 'unknown' -and !$symbol.Image){
        $caption.Text=if($Entry.CanFocus){'일치하는 분류 아이콘이 없어요. 원본 확대를 눌러보세요.'}else{'일치하는 분류 아이콘이나 원본 위치가 없어요.'}
    }
    $detail.Show($f)
}
function DT-IndexOutcome($Snapshot,$ReviewRun){
    $pdf=@($Snapshot.PdfCoverage)
    $pages=0
    foreach($p in $pdf){$pages+=[int]$p.Pages}
    $partial=[bool]($Snapshot.Partial -or @($Snapshot.MissingDrawings).Count)
    if($ReviewRun -and $ReviewRun.PdfDrawingCount){
        $verified=@($ReviewRun.PdfDrawingReceipts)
        if($verified.Count -ne [int]$ReviewRun.PdfDrawingCount){$partial=$true}
        foreach($r in $verified){
            $rows=@($pdf|Where-Object {$_.Name -ceq $r.name -and $_.Sha -ceq $r.sha256})
            if($rows.Count -ne 1 -or $r.status -cne 'artifacts_ready' -or [int]$r.pages_expected -lt 1 -or
               [int]$rows[0].Pages -lt [int]$r.pages_expected){$partial=$true}
        }
    }
    $detail=if($pdf.Count){'PDF 도면 '+$pdf.Count+'개 · 본문 색인 '+$pages+'쪽'}else{'도면 목록을 정리했어요.'}
    if($partial){$detail+=' · 색인하지 못한 범위가 있어요.'}
    [pscustomobject]@{State=$(if($partial){'partial'}else{'ok'});Detail=$detail}
}
function DT-SetIndexProgress($ReviewRun,[string]$State,[string]$Detail){
    UP-Set $ReviewRun Drawing $State $Detail
    if($State -ceq 'failed'){UP-Set $ReviewRun Semantic skipped '의미 벡터: 원문 목록 준비에 실패해 구축하지 않았어요.' -SemanticCode 'SOURCE_INDEX_FAILED'}
    if($ReviewRun -and $ReviewRun.Route -ceq 'work-only' -and (UR-Same $ReviewRun) -and
       $docStatus -and $docStatus.Text -like '로컬 준비*도면 검색 색인 정리 중*'){
        $otherPartial=UP-Same $ReviewRun
        if($otherPartial){$otherPartial=[bool]@($script:upCurrent.Rows.Values|Where-Object {$_.State -in 'failed','partial'}).Count}
        $docStatus.Text='로컬 준비 '+$(if($otherPartial -or $State -in 'failed','partial'){'일부 완료'}else{'완료'})+' · '+$Detail+' · AI 요청 없음'
        Set-Status $docStatus.Text
    }
}
function DT-StartIndex([switch]$AfterReview,$ReviewRun) {
    if(!$script:managedProject -or ($f -and $f.IsDisposed)){AICAD-IndexState $ReviewRun failed;DT-SetIndexProgress $ReviewRun failed '공사 또는 도면 화면을 확인할 수 없어요.';return}
    if($script:dtIndex){
        # A run already reading old artifacts must not swallow the latest preprocessing refresh.
        if($AfterReview){$script:dtIndexPending=$script:managedProject;if($ReviewRun){$script:dtIndexPendingReview=$ReviewRun}}
        return
    }
    $project=$script:managedProject;$catalog=@($script:catalog)
    UP-Set $ReviewRun Drawing running '도면 항목을 DB에서 정리하는 중'
    $pipe=[PowerShell]::Create()
    try{
        $work={
            param($App,$Project,$Catalog)
            $ErrorActionPreference='Stop'
            . $App -CoreOnly
            Update-ArtCraftDrawingTree $Project $Catalog
        }
        [void]$pipe.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($project).AddArgument($catalog)
        $call=$pipe.BeginInvoke()
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=220
        $script:dtIndex=[pscustomobject]@{Pipe=$pipe;Call=$call;Timer=$timer;Project=$project;ReviewRun=$ReviewRun}
        if($script:dtUi){$script:dtUi.Info.Text='전처리 결과에서 범례와 도면 항목을 정리하는 중…';$script:dtUi.Refresh.Enabled=$false}
        $timer.Add_Tick({
            $j=$script:dtIndex
            if(!$j -or !$j.Call.IsCompleted){return}
            $j.Timer.Stop()
            try{
                $result=@($j.Pipe.EndInvoke($j.Call))
                if($j.Pipe.Streams.Error.Count){throw $j.Pipe.Streams.Error[0]}
                if($result.Count -ne 1 -or !$result[0]){throw '도면 목록을 만들지 못했어요.'}
                if((DT-SameProject $j.Project) -and !(DT-SameProject $script:dtIndexPending)){
                    $keep=if($script:dtUi -and (DT-SameProject $script:dtUi.Project) -and $script:dtUi.Tree.SelectedNode.Tag){
                        [string]$script:dtUi.Tree.SelectedNode.Tag.StableKey
                    }else{''}
                    DT-Fill $result[0] $keep
                    Post-SyncProject
                }
                if(DT-SameProject $j.Project){
                    $outcome=DT-IndexOutcome $result[0] $j.ReviewRun
                    AICAD-IndexState $j.ReviewRun ready
                    DT-SetIndexProgress $j.ReviewRun $outcome.State $outcome.Detail
                    if($j.ReviewRun -and $j.ReviewRun.SemanticOptIn){
                        $j.ReviewRun|Add-Member NoteProperty SemanticIndexReady $true -Force
                        try{SE-TryBuild $j.ReviewRun}catch{}
                    }
                }else{
                    AICAD-IndexState $j.ReviewRun failed
                    DT-SetIndexProgress $j.ReviewRun failed '공사가 바뀌어 목록을 갱신하지 못했어요.'
                }
            }catch{
                AICAD-IndexState $j.ReviewRun failed
                DT-SetIndexProgress $j.ReviewRun failed '도면 목록 갱신에 실패했어요.'
                if((DT-SameProject $j.Project) -and $script:dtUi){$script:dtUi.Info.Text='도면 목록을 만들지 못했어요. 로컬 추출 결과를 확인하세요.'}
                Write-ArtCraftDiagnosticFailure Extract drawing_index_failed '-' $_
            }finally{
                $j.Timer.Dispose();$j.Pipe.Dispose();$script:dtIndex=$null
                if($script:dtUi){$script:dtUi.Refresh.Enabled=$true}
                $pending=$script:dtIndexPending;$script:dtIndexPending=$null
                $review=$script:dtIndexPendingReview;$script:dtIndexPendingReview=$null
                if((DT-SameProject $pending) -and $f -and !$f.IsDisposed){DT-StartIndex -ReviewRun $review}else{AICAD-IndexState $review failed}
            }
        })
        $timer.Start()
    }catch{$pipe.Dispose();AICAD-IndexState $ReviewRun failed;DT-SetIndexProgress $ReviewRun failed '도면 목록 갱신을 시작하지 못했어요.';if($script:dtUi){$script:dtUi.Info.Text=$_.Exception.Message}}
}

function DT-SyncChromeToggle {
    $u=$script:dtUi
    if(!$u -or !$u.HideMenus -or $u.HideMenus.IsDisposed){return}
    $view=CVX-Current
    $u.HideMenus.Visible=($view.Kind -ceq 'CADCraft')
    $u.HideMenus.Checked=[bool]$script:azChrome
    DT-UpdateViewerCaption $u.Viewer
}
function DT-ToggleCadChrome {
    $u=$script:dtUi
    if(!$u -or !$u.HideMenus -or $u.HideMenus.IsDisposed -or $script:dtChromeBusy){return}
    if($script:job -or $script:agentRun){
        $u.Info.Text='다른 작업이 끝난 뒤 메뉴 표시를 바꿔주세요.'
        return
    }
    $before=$script:azChrome
    $script:dtChromeBusy=$true
    $u.HideMenus.Enabled=$false
    try{
        if($before){
            # Restore the same process/window that ArtCraft changed, not whichever drawing is now active.
            AZ-RestoreCadTools
            $u.Info.Text='CADCraft 메뉴와 도구를 이전 상태로 돌렸어요.'
        }else{
            $target=AZ-CadTarget
            AZ-HideCadTools $target
            $u.Info.Text='CADCraft 메뉴와 도구를 숨겼어요. 편집 기능은 그대로예요.'
        }
    }catch{
        $why=$_.Exception.Message
        if(!$before -and $script:azChrome){
            # A failed hide may have partly changed native UI. Revert the original lease if still verifiable.
            try{AZ-RestoreCadTools}catch{$why+=' 일부 도구를 숨겼을 수 있어요. 한 번 더 눌러 복원하세요.'}
        }
        $u.Info.Text=$why
    }finally{
        $script:dtChromeBusy=$false
        if(!$u.HideMenus.IsDisposed){$u.HideMenus.Enabled=$true;DT-SyncChromeToggle}
    }
}
function DT-PlaceView($HostPage) {
    $u=$script:dtUi
    if(!$u -or !$u.Layout -or $u.Layout.IsDisposed -or !$HostPage -or $HostPage.IsDisposed -or $u.Layout.Parent -eq $HostPage){return}
    $old=$u.Layout.Parent
    if($old){$old.SuspendLayout()}
    $HostPage.SuspendLayout()
    try{
        # Controls.Add reparents the grid, including live tree selection, scroll
        # position and registered handlers. The drawing view has only one owner.
        $HostPage.Controls.Add($u.Layout)
    }finally{
        if($old -and !$old.IsDisposed){$old.ResumeLayout($true)}
        $HostPage.ResumeLayout($true)
    }
}
function Show-ArtCraftDrawingTools {
    if(!(Test-ArtCraftProjectAccess)){return}
    if(!$script:dtUi){return}
    $tabs.SelectedTab=$script:dtUi.Page
    DT-PlaceView $script:dtUi.Page
    MR-SyncRibbon
    DT-SyncChromeToggle
    if(!(DT-SameProject $script:dtUi.Project) -or !$script:dtUi.Snapshot){DT-Fill}
}
function DT-OpenTreeViewer($Entry){
    $u=$script:dtUi
    if(!$u -or !$Entry -or !$Entry.CanFocus){return}
    try{
        if($Entry.Pdf){DN-OpenRegisteredPdf $u.Project $Entry.PdfId $Entry.Sha $Entry.Page $Entry.PdfTerm}
        else{DT-Focus $u.Project $Entry}
    }catch{$u.Info.Text=$_.Exception.Message}
}

function DT-UpdateViewerCaption($Button){
 if(!$Button -or $Button.IsDisposed){return}
 $can=CVX-CanChooseProjectViewer
 $Button.Text='DWG: '+(CVX-QuickCaption (CVX-Current) $script:appDir)+$(if($can){' ▼'})
 $Button.Enabled=$can
}
function DT-ShowViewerChoices($Button,$Menu){
 $u=$script:dtUi
 if(!$u -or !$Button -or !$Menu -or $Menu.IsDisposed -or !(CVX-CanChooseProjectViewer)){return}
 try{
  foreach($item in @($Menu.Items)){$item.Dispose()}
  $Menu.Items.Clear()
  $available=@(CVX-QuickChoices $script:appDir $script:appConfig)
  if(!$available.Count){
   $none=$Menu.Items.Add('사용 가능한 DWG 뷰어가 없어요.')
   $none.Enabled=$false
   $u.Info.Text='설정 → 파일·도구에서 사용자 지정 CAD 또는 CADCraft 실행파일을 확인해 주세요.'
  }
  foreach($pick in $available){
   $item=$Menu.Items.Add([string]$pick.Caption)
   $item.Checked=($pick.Mode -ceq (CVX-Preference))
   $item.Tag=$pick
   $item.Add_Click({param($sender,$e)
    $u=$script:dtUi
    if(!$u){return}
    try{
     $notice=CVX-ApplyQuickChoice $sender.Tag ($u.Viewer.FindForm())
     DT-SyncChromeToggle
     if($notice){$u.Info.Text=$notice;Set-Status $notice;HES-Refresh}
    }catch{$u.Info.Text=$_.Exception.Message;Set-Status $u.Info.Text}
   })
  }
  $Menu.Show($Button,[Drawing.Point]::new(0,$Button.Height))
 }catch{$u.Info.Text='DWG 뷰어 목록을 확인하지 못했어요. 설정 → 파일·도구를 확인해 주세요.'}
}

# Zero-height specifications are content-sized toolbar rows, not empty rows.
function DT-AddBrowserRows($Grid,[int[]]$Heights) {
    foreach($h in $Heights){
        if($h -eq 0){$style=[Windows.Forms.RowStyle]::new('AutoSize')}
        elseif($h -lt 0){$style=[Windows.Forms.RowStyle]::new('Percent',100)}
        else{$style=[Windows.Forms.RowStyle]::new('Absolute',$h)}
        [void]$Grid.RowStyles.Add($style)
    }
}
function DT-NewBrowserGroup([string]$Name,[string]$Caption,$Body,$BaseFont) {
    $group=[Windows.Forms.GroupBox]::new()
    $group.Name=$Name;$group.Text=$Caption;$group.AccessibleName=$Caption
    $group.Dock='Fill';$group.Margin=[Windows.Forms.Padding]::Empty
    $group.Padding=[Windows.Forms.Padding]::new(8,25,8,7)
    $group.ForeColor=[Drawing.Color]::FromArgb(31,61,92)
    $font=[Drawing.Font]::new($BaseFont.FontFamily,13,[Drawing.FontStyle]::Bold,[Drawing.GraphicsUnit]::Point)
    $group.Font=$font
    $group.Tag=$font
    $group.Add_Disposed({param($sender,$e);$sender.Tag.Dispose()})
    $Body.Font=$BaseFont;$Body.ForeColor=[Drawing.SystemColors]::ControlText
    $Body.Margin=[Windows.Forms.Padding]::Empty
    $group.Controls.Add($Body)
    return ,$group
}
function DT-NewBrowserToolbar {
    # Flow rows size to the preferred button height and wrap if the pane narrows.
    $flow=[Windows.Forms.FlowLayoutPanel]::new()
    $flow.Dock='Fill';$flow.AutoSize=$true;$flow.AutoSizeMode='GrowAndShrink'
    $flow.WrapContents=$true;$flow.Margin=[Windows.Forms.Padding]::Empty
    $flow.MinimumSize=[Drawing.Size]::new(0,36)
    return ,$flow
}
function DT-StyleBrowserButton($Button) {
    $Button.Margin=[Windows.Forms.Padding]::new(2,3,2,4)
    $Button.Padding=[Windows.Forms.Padding]::new(3,0,3,0)
    $Button.MinimumSize=[Drawing.Size]::new(0,27)
}
function Initialize-ArtCraftDrawingTools {
    if(!$script:artShell){return}
    $page=[Windows.Forms.TabPage]::new('도면')
    $page.Name='ArtCraftDrawingTools';$page.BackColor=[Drawing.Color]::FromArgb(246,249,252)
    $tabs.TabPages.Add($page)
    $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill'
    $grid.ColumnCount=1;$grid.RowCount=7
    DT-AddBrowserRows $grid @(0,0,0,24,-1,0,0)
    $group=DT-NewBrowserGroup 'ArtCraftDrawingGroup' '도면' $grid ($tabs.Font)
    $bar=[Windows.Forms.TableLayoutPanel]::new();$bar.Dock='Fill';$bar.ColumnCount=3;$bar.RowCount=1;$bar.AutoSize=$true;$bar.AutoSizeMode='GrowAndShrink';$bar.Margin=[Windows.Forms.Padding]::Empty;$bar.MinimumSize=[Drawing.Size]::new(0,38)
    [void]$bar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',87))
    [void]$bar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$bar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',100))
    $filter=[Windows.Forms.TextBox]::new();$filter.Anchor='Left, Right';$filter.MaxLength=150;$filter.Name='ArtCraftDrawingTreeFilter'
    $filter.AccessibleName='도면 목록 검색'
    $filter.AccessibleDescription='평소에는 색인 전체를 검색하며 직접 체크한 표시 항목이 있으면 그 범위만 검색합니다.'
    $filterLabel=Make-Label '항목 검색';$filterLabel.Dock='Fill'
    $bar.Controls.Add($filterLabel,0,0);$bar.Controls.Add($filter,1,0)
    $refresh=[Windows.Forms.Button]::new();$refresh.Text='목록 갱신';$refresh.Name='ArtCraftDrawingTreeRefresh';$refresh.Dock='Fill'
    $bar.Controls.Add($refresh,2,0);$grid.Controls.Add($bar,0,1)
    $choose=[Windows.Forms.TableLayoutPanel]::new();$choose.Dock='Fill';$choose.ColumnCount=4;$choose.RowCount=1;$choose.AutoSize=$true;$choose.AutoSizeMode='GrowAndShrink';$choose.Margin=[Windows.Forms.Padding]::Empty;$choose.MinimumSize=[Drawing.Size]::new(0,39)
    [void]$choose.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',87))
    [void]$choose.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$choose.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',53))
    [void]$choose.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',53))
    $picker=[Windows.Forms.ComboBox]::new();$picker.Anchor='Left, Right';$picker.DropDownStyle='DropDownList';$picker.DisplayMember='Caption'
    $picker.Name='ArtCraftDrawingFilePicker';$picker.AccessibleName='표시할 도면 파일'
    $prev=[Windows.Forms.Button]::new();$prev.Dock='Fill';$prev.Text='이전';$prev.Enabled=$false;$prev.Name='ArtCraftDrawingFilePrev'
    $next=[Windows.Forms.Button]::new();$next.Dock='Fill';$next.Text='다음';$next.Enabled=$false;$next.Name='ArtCraftDrawingFileNext'
    $pickLabel=Make-Label '도면 파일';$pickLabel.Dock='Fill'
    $choose.Controls.Add($pickLabel,0,0);$choose.Controls.Add($picker,1,0);$choose.Controls.Add($prev,2,0);$choose.Controls.Add($next,3,0)
    foreach($b in @($refresh,$prev,$next)){DT-StyleBrowserButton $b}
    $grid.Controls.Add($choose,0,0)
    $info=Make-Label '도면 항목 더블클릭: 위치로 이동'
    $info.Dock='Fill';$info.Name='ArtCraftDrawingTreeInfo'
    $info.AutoEllipsis=$true
    $showAll=[Windows.Forms.CheckBox]::new();$showAll.Name='ArtCraftDrawingTreeShowAll';$showAll.Checked=$false
    $vis=DT-NewBrowserToolbar
    $viewer=Add-Button $vis 'DWG 뷰어 ▼';$viewer.Name='ArtCraftDrawingViewerPicker'
    $viewer.AccessibleName='DWG 연결프로그램 선택';$viewer.AccessibleDescription='사용 가능 뷰어를 열고 선택하면 바로 저장합니다. PDF 설정은 변경하지 않습니다.'
    $viewerMenu=[Windows.Forms.ContextMenuStrip]::new();$viewer.ContextMenuStrip=$viewerMenu
    $viewer.Add_Click({param($sender,$e);DT-ShowViewerChoices $sender $sender.ContextMenuStrip})
    $viewer.Add_Disposed({param($sender,$e);if($sender.ContextMenuStrip){$sender.ContextMenuStrip.Dispose()}})
    $visEdit=Add-Button $vis '표시 항목…';$visEdit.Name='ArtCraftDrawingVisibility'
    $visFull=Add-Button $vis '모두 보기';$visFull.Name='ArtCraftDrawingVisibilityAll'
    $visNormal=Add-Button $vis '주요만';$visNormal.Name='ArtCraftDrawingVisibilityMain'
    foreach($b in @($viewer,$visEdit,$visFull,$visNormal)){DT-StyleBrowserButton $b}
    $visEdit.Add_Click({DT-ShowVisibility})
    $visFull.Add_Click({DT-ChangeVisibility 'all'})
    $visNormal.Add_Click({DT-ChangeVisibility 'main'})
    $grid.Controls.Add($vis,0,2);$grid.Controls.Add($info,0,3)
    $tree=[Windows.Forms.TreeView]::new();$tree.Name='ArtCraftDrawingTree';$tree.Dock='Fill';$tree.HideSelection=$false;$tree.ShowNodeToolTips=$true
    try{$tree.ImageList=(DT-IconPack).List}catch{}
    $grid.Controls.Add($tree,0,4)
    $act=DT-NewBrowserToolbar
    $nav=Add-Button $act '도면·층·구역';$nav.Name='ArtCraftDrawingNavigationButton'
    $nav.AccessibleDescription='등록 도면의 배치, 확인된 도곽·층·구역, 도면 PDF 실제 쪽으로 이동합니다.'
    $nav.Add_Click({try{DN-Show}catch{Set-Status $_.Exception.Message}})
    $go=Add-Button $act '위치로 이동';$go.Name='ArtCraftDrawingTreeGo';$go.Enabled=$false
    $detail=Add-Button $act '상세 · 메모';$detail.Name='ArtCraftDrawingTreeDetail';$detail.Enabled=$false
    if(!(MR-Enabled)){$config=Add-Button $act '도면 연결';$config.Add_Click({Open-ArtCraftResources Cad})}
    $resultPrev=Add-Button $act '항목 이전';$resultPrev.Name='ArtCraftDrawingResultsPrev';$resultPrev.Visible=$false
    $resultNext=Add-Button $act '항목 다음';$resultNext.Name='ArtCraftDrawingResultsNext';$resultNext.Visible=$false
    $resultLabel=Make-Label '';$resultLabel.AutoSize=$true;$act.Controls.Add($resultLabel)
    $resultPrev.Add_Click({$view=$script:dtUi;if($view.ResultPage -gt 0){$view.ResultPage--;DT-Fill $view.Snapshot -Redraw}})
    $resultNext.Add_Click({$view=$script:dtUi;$view.ResultPage++;DT-Fill $view.Snapshot -Redraw})
    foreach($b in @($act.Controls)){if($b -is [Windows.Forms.Button]){DT-StyleBrowserButton $b}}
    $grid.Controls.Add($act,0,5)
    $hideMenus=[Windows.Forms.CheckBox]::new()
    $hideMenus.Name='ArtCraftDrawingHideMenus';$hideMenus.Text='메뉴 숨기기 (도면만 표시)'
    $hideMenus.AccessibleName='CADCraft 메뉴 숨기기'
    $hideMenus.AccessibleDescription='CADCraft 메뉴와 도구를 숨깁니다. 다시 누르면 이전 상태로 돌아갑니다. 편집은 잠그지 않습니다.'
    $hideMenus.AutoSize=$true;$hideMenus.AutoCheck=$false;$hideMenus.Anchor='Left'
    $panelOptions=DT-NewBrowserToolbar
    $panelOptions.Controls.Add($hideMenus)
    $grid.Controls.Add($panelOptions,0,6)
    $searchTimer=[Windows.Forms.Timer]::new()
    $searchTimer.Interval=3000
    $searchTimer.Add_Tick({DT-ApplySearch})
    $filter.AccessibleDescription='입력을 멈추면 3초 후 검색합니다. Enter로 바로 검색할 수 있습니다.'
    $filter.Add_Disposed({$u=$script:dtUi;if($u -and $u.SearchTimer){$u.SearchTimer.Stop();$u.SearchTimer.Dispose()}})
    $script:dtUi=[pscustomobject]@{SearchTimer=$searchTimer;AppliedFilter='';Page=$page;Layout=$group;HideMenus=$hideMenus;ShowAll=$showAll;VisibilityCustom=$null;ResultPage=0;ResultPrev=$resultPrev;ResultNext=$resultNext;ResultLabel=$resultLabel;ReviewTags=@{};Project=$null;Snapshot=$null;Notes=@{};Tree=$tree;Filter=$filter;Detail=$detail;Go=$go;Refresh=$refresh;Info=$info;Viewer=$viewer;Fill=$false;Picker=$picker;Prev=$prev;Next=$next;SourceIcons=@{};SourceImages=@{};LeafNodes=@{};DetailController=$null;FloorJobs=[Collections.Generic.List[object]]::new()}
    $page.Controls.Add($group)
    $hideMenus.Add_Click({DT-ToggleCadChrome})
    DT-SyncChromeToggle
    $refresh.Add_Click({DT-StartIndex})
    $picker.Add_SelectedIndexChanged({$u=$script:dtUi;if(!$u.Fill -and $u.Snapshot){$u.ResultPage=0;DT-Fill $u.Snapshot -Redraw}})
    $prev.Add_Click({$u=$script:dtUi;if($u.Picker.SelectedIndex -gt 0){$u.Picker.SelectedIndex--}})
    $next.Add_Click({$u=$script:dtUi;if($u.Picker.SelectedIndex -lt $u.Picker.Items.Count-1){$u.Picker.SelectedIndex++}})
    $filter.Add_TextChanged({
        $u=$script:dtUi
        $u.SearchTimer.Stop()
        if($u.Filter.Text.Trim() -cne $u.AppliedFilter){$u.SearchTimer.Start()}
    })
    $filter.Add_KeyDown({param($sender,$e)
        if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;DT-ApplySearch}
    })
    $showAll.Add_CheckedChanged({
        $view=$script:dtUi
        if($view.Fill -or !$view.Snapshot){return}
        $keep=if($view.Tree.SelectedNode.Tag){[string]$view.Tree.SelectedNode.Tag.StableKey}else{''}
        DT-Fill $view.Snapshot $keep -Redraw
    })
    $tree.Add_BeforeExpand({param($sender,$e);DT-LoadPdfNodes $e.Node;DT-LoadCadFloor $e.Node})
    $tree.Add_AfterSelect({
        param($sender,$evt);$u=$script:dtUi
        if($u.Fill){return}
        DT-UpdateSelection
    })
    $tree.AccessibleDescription='항목을 선택하려면 한 번 클릭, 도면 위치는 더블클릭 또는 Enter.'
    $tree.Add_NodeMouseDoubleClick({
        param($sender,$e)
        if($e.Button -eq 'Left' -and (DT-ActivateLazyCadPage $e.Node)){return}
        if($e.Button -eq 'Left' -and $e.Node.Tag.CanFocus){DT-OpenTreeViewer $e.Node.Tag}
    })
    $tree.Add_KeyDown({
        param($sender,$e)
        if($e.KeyCode -eq 'Enter' -and (DT-ActivateLazyCadPage $sender.SelectedNode)){$e.SuppressKeyPress=$true;return}
        if($e.KeyCode -eq 'Enter' -and $sender.SelectedNode.Tag.CanFocus){$e.SuppressKeyPress=$true;DT-OpenTreeViewer $sender.SelectedNode.Tag}
    })
    $detailEvent={ $u=$script:dtUi;if($u.Tree.SelectedNode -and $u.Tree.SelectedNode.Tag -and !$u.Tree.SelectedNode.Tag.Pdf -and !$u.Tree.SelectedNode.Tag.LazyCadFloor -and !$u.Tree.SelectedNode.Tag.LazyCadPage){DT-ShowDetail $u.Project $u.Tree.SelectedNode.Tag} }
    $detail.Add_Click($detailEvent)
    $go.Add_Click({$u=$script:dtUi;if($u.Tree.SelectedNode.Tag){DT-OpenTreeViewer $u.Tree.SelectedNode.Tag}})
    $f.Add_FormClosed({
        foreach($t in @($script:dtUi.FloorJobs.ToArray())){
            $t.Stop()
            $j=$t.Tag
            if($j.Pending.IsCompleted){$j.Pipe.Dispose()}else{try{[void]$j.Pipe.BeginStop($null,$null)}catch{}}
            $t.Dispose()
        }
        $script:dtUi.FloorJobs.Clear()
        if($script:dtSourceJob){
            $j=$script:dtSourceJob;$script:dtSourceJob=$null;$script:dtSourcePending=$null
            $j.Timer.Stop();$j.Timer.Dispose()
            if($j.Call.IsCompleted){$j.Pipe.Dispose()}else{try{[void]$j.Pipe.BeginStop($null,$null)}catch{}}
        }
        if($script:dtIcons){
            $script:dtIcons.List.Dispose()
            foreach($bmp in $script:dtIcons.Owned.Values){$bmp.Dispose()}
            $script:dtIcons=$null
        }
        $script:dtIndexPending=$null
        if($script:dtIndex){$j=$script:dtIndex;$j.Timer.Stop();$j.Timer.Dispose();try{[void]$j.Pipe.BeginStop($null,$null)}catch{};$script:dtIndex=$null}
    })
}
