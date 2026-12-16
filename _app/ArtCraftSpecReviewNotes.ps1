#Requires -Version 5.1
# Human review notes; no model calls and no compliance verdict.
function STV-State([string]$Status){
    switch -CaseSensitive ($Status){'checked'{'확인함'} 'need'{'자료 필요'} 'review'{'보완 검토'} default {'미기록'}}
}
function STV-Key($Tag){
    if(!$Tag -or $Tag.Auto -or $Tag.Law -or $Tag.HintOnly -or $Tag.Row.Depth -le 0 -or
        $Tag.Doc.Id -cnotmatch '^[a-f0-9]{24}$' -or $Tag.Doc.Sha -cnotmatch '^[a-f0-9]{64}$'){return}
    $r=$Tag.Row
    if($Tag.Requirement){
        if($Tag.Requirement.Id -cnotmatch '^SR[a-f0-9]{28}$' -or $Tag.Requirement.DocSha -cne $Tag.Doc.Sha -or $Tag.Requirement.DocId -cne $Tag.Doc.Id){return}
        $position=[string]$Tag.Requirement.Id
    }else{$position=@($r.Label,$r.Location,$r.Page,$r.Sheet,$r.Cell) -join [char]31}
    SR-Hash (@($Tag.Doc.Id,$Tag.Doc.Sha,$position) -join [char]31)
}
function STV-Save($Project,$Tag,$Drawing,[string]$Status,[string]$Note){
    $key=STV-Key $Tag
    if(!$key -or $Tag.Doc.Case -cne $Project.Case -or $Status -cnotin 'checked','need','review' -or $Note.Length -gt 1200){throw '검토 기록을 저장할 수 없습니다.'}
    $db=AD-ProjectDb $Project
    if(!(STV-CurrentDocTag $Project ([pscustomobject]@{Id=$Tag.Doc.Id;Sha=$Tag.Doc.Sha;Title=$Tag.Row.Label;Location=$Tag.Row.Location;Page=$Tag.Row.Page;Sheet=$Tag.Row.Sheet;Cell=$Tag.Row.Cell}))){throw '현재 시방서 개정본을 선택해 주세요.'}
    $r=$Tag.Row;$q=$Tag.Requirement
    $cad=$null
    if($Drawing){
        if($Drawing.StableKey -cnotmatch '^AT[a-f0-9]{64}$' -or $Drawing.DrawingSha -cnotmatch '^[a-f0-9]{64}$' -or $Drawing.DrawingId -cnotmatch '^G[a-f0-9]{32}$'){throw '도면 개정 정보를 확인하지 못했어요.'}
        $null=Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$Drawing.DrawingId;Sha=$Drawing.DrawingSha})
        $cad=[ordered]@{Key=$Drawing.StableKey;Sha=$Drawing.DrawingSha;Id=$Drawing.DrawingId;Name=$Drawing.DrawingName;Title=(DT-EntryTitle $Drawing);Layout=$Drawing.Layout;Handle=$Drawing.Handle}
    }
    $doc=[ordered]@{Id=$Tag.Doc.Id;Sha=$Tag.Doc.Sha;Name=$Tag.Doc.Name;Title=$r.Label;Location=$r.Location;Page=$r.Page;Sheet=$r.Sheet;Cell=$r.Cell;Article=$q.Article;Paragraph=$q.Paragraph}
    $record=[ordered]@{Doc=$doc;Drawing=$cad;Note=$Note}
    $at=[DateTime]::UtcNow.ToString('o')
    AD-Exec $db @"
BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS ac_spec_review (
 review_key TEXT PRIMARY KEY, status TEXT NOT NULL CHECK(status IN ('checked','need','review')), edited_utc TEXT NOT NULL, evidence TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ac_spec_review_status ON ac_spec_review(status,edited_utc DESC);
CREATE TABLE IF NOT EXISTS ac_spec_review_history (
 history_id INTEGER PRIMARY KEY, review_key TEXT NOT NULL, status TEXT NOT NULL, edited_utc TEXT NOT NULL, evidence TEXT NOT NULL);
INSERT INTO ac_spec_review_history(review_key,status,edited_utc,evidence)
 SELECT review_key,status,edited_utc,evidence FROM ac_spec_review WHERE review_key=$(AD-Literal $key);
INSERT INTO ac_spec_review(review_key,status,edited_utc,evidence) VALUES($(AD-Literal $key),$(AD-Literal $Status),$(AD-Literal $at),$(AD-Literal (ConvertTo-Json $record -Depth 5 -Compress)))
 ON CONFLICT(review_key) DO UPDATE SET status=excluded.status,edited_utc=excluded.edited_utc,evidence=excluded.evidence;
COMMIT;
"@
}
function STV-Records($Project,[string]$Key='',[switch]$Pending){
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return}
    if(!@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_spec_review';" -ReadOnly).Count){return}
    $where=if($Key){' WHERE review_key='+(AD-Literal $Key)}elseif($Pending){" WHERE status IN ('need','review')"}else{''}
    foreach($row in @(AD-Query $db ('SELECT review_key,status,edited_utc,evidence FROM ac_spec_review'+$where+' ORDER BY edited_utc DESC,review_key;') -ReadOnly)){
        $a=ConvertFrom-Json -InputObject $row.evidence -ErrorAction Stop
        [pscustomobject]@{Key=$row.review_key;Status=$row.status;At=$row.edited_utc;Doc=$a.Doc;Drawing=$a.Drawing;Note=$a.Note}
    }
}
function STV-ActiveRecords($Project){
    $docSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($d in @($script:catalog)){
        if($d.Case -ceq $Project.Case){[void]$docSet.Add(([string]$d.Id+'|'+[string]$d.Sha))}
    }
    $cadSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($c in @(Get-ArtCraftDrawingRegistry $Project)){[void]$cadSet.Add(([string]$c.Id+'|'+[string]$c.Sha))}
    foreach($r in @(STV-Records $Project)){
        $stale=(!$docSet.Contains(([string]$r.Doc.Id+'|'+[string]$r.Doc.Sha))) -or
            ($r.Drawing -and !$cadSet.Contains(([string]$r.Drawing.Id+'|'+[string]$r.Drawing.Sha)))
        Add-Member -InputObject $r -NotePropertyName NeedsRecheck -NotePropertyValue ([bool]$stale)
        $r
    }
}
function STV-FindNode($Nodes,[string]$Key){
    foreach($n in $Nodes){
        if($n.Tag -and (STV-Key $n.Tag) -ceq $Key){return $n}
        $found=STV-FindNode $n.Nodes $Key
        if($found){return $found}
    }
}
function STV-SyncButtons {
    $u=$script:stUi
    if(!$u -or !$u.Review){return}
    $ok=[bool]($u.Project -and (DT-SameProject $u.Project))
    $u.Pending.Enabled=$ok
    $u.Review.Enabled=[bool]($ok -and (STV-Key (STQ-ActiveNode $u).Tag))
    $u.Review.Text='검토 기록'
    if($u.Review.Enabled){
        $k=STV-Key (STQ-ActiveNode $u).Tag
        if($u.ReviewIndex.ContainsKey($k)){$u.Review.Text='검토 기록 · '+$(if($u.ReviewIndex[$k] -ceq 'stale'){'재확인 필요'}else{STV-State $u.ReviewIndex[$k]})}
    }
}
function STV-RefreshIndex {
    $u=$script:stUi
    $u.ReviewIndex=@{}
    if($u.Project -and (DT-SameProject $u.Project)){
        try{foreach($entry in @(STV-ActiveRecords $u.Project)){$u.ReviewIndex[[string]$entry.Key]=if($entry.NeedsRecheck){'stale'}else{[string]$entry.Status}}}catch{$u.Info.Text='저장된 검토 기록을 읽지 못했어요.'}
    }
    $n=@($u.ReviewIndex.Values|Where-Object {$_ -in 'need','review','stale'}).Count
    $u.Pending.Text='미결 '+$n+'건'
    STV-SyncButtons
}
function STV-Dialog([string]$Title,[int]$Height){
    $w=[Windows.Forms.Form]::new()
    $w.Text=$Title;$w.ClientSize=[Drawing.Size]::new(670,$Height);$w.MinimumSize=[Drawing.Size]::new(570,$Height)
    $w.StartPosition='CenterParent';$w.ShowInTaskbar=$false;$w.FormBorderStyle='Sizable';$w.MinimizeBox=$false
    $w
}
function STV-Edit {
    $u=$script:stUi;$tag=(STQ-ActiveNode $u).Tag
    $key=STV-Key $tag
    if(!$key -or !(DT-SameProject $u.Project)){return}
    try{$old=STV-Records $u.Project $key|Select-Object -First 1}catch{$u.Info.Text='검토 기록을 읽지 못했어요.';return}
    $drawing=$u.CadTree.SelectedNode.Tag.Entry
    if(!$drawing -and $old.Drawing -and $u.CadSnapshot){
        $drawing=$u.CadSnapshot.Entries|Where-Object {$_.StableKey -ceq $old.Drawing.Key -and $_.DrawingSha -ceq $old.Drawing.Sha -and $_.DrawingId -ceq $old.Drawing.Id}|Select-Object -First 1
    }
    if($drawing -and !$drawing.CanFocus){$drawing=$null}
    $w=STV-Dialog '검토 기록' 300
    $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill';$grid.Padding=[Windows.Forms.Padding]::new(12);$grid.ColumnCount=1;$grid.RowCount=4
    foreach($h in 90,-1,35,37){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $summary=[Windows.Forms.TextBox]::new();$summary.Dock='Fill';$summary.ReadOnly=$true;$summary.Multiline=$true;$summary.ScrollBars='Vertical'
    $summary.Text=(@(($tag.Doc.Name+' · '+$tag.Row.Label),$tag.Row.Location,$(if($drawing){'도면: '+$drawing.DrawingName+' · '+(DT-EntryTitle $drawing)}else{'도면: 위치 미선택'}))|Where-Object {$_}) -join [Environment]::NewLine
    $note=[Windows.Forms.TextBox]::new();$note.Dock='Fill';$note.Multiline=$true;$note.ScrollBars='Vertical';$note.MaxLength=1200;$note.Text=[string]$old.Note;$note.AccessibleName='검토 메모'
    $tip=Make-Label '메모는 선택 사항입니다. 기록은 적합 판정이나 승인을 뜻하지 않습니다.';$tip.Dock='Fill'
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false
    $msg=Add-Button $bar '확인함';$msg.Tag='checked'
    $msg=Add-Button $bar '자료 필요';$msg.Tag='need'
    $msg=Add-Button $bar '보완 검토';$msg.Tag='review'
    $cancel=Add-Button $bar '취소';$cancel.DialogResult='Cancel';$w.CancelButton=$cancel
    $w.Tag=[pscustomobject]@{Project=$u.Project;Item=$tag;Drawing=$drawing;Note=$note;Tip=$tip}
    foreach($b in @($bar.Controls|Where-Object Tag)){
        $b.Add_Click({
            param($s,$e)
            $w=$s.FindForm();$ctx=$w.Tag
            if(!(DT-SameProject $ctx.Project)){$ctx.Tip.Text='공사가 바뀌었어요.';return}
            try{STV-Save $ctx.Project $ctx.Item $ctx.Drawing ([string]$s.Tag) $ctx.Note.Text;$w.DialogResult='OK'}
            catch{$ctx.Tip.Text='저장하지 못했어요. 공사 폴더의 권한과 자료 상태를 확인해 주세요.'}
        })
    }
    $grid.Controls.Add($summary,0,0);$grid.Controls.Add($note,0,1);$grid.Controls.Add($tip,0,2);$grid.Controls.Add($bar,0,3);$w.Controls.Add($grid)
    try{if($w.ShowDialog($u.Page.FindForm()) -eq 'OK'){STV-RefreshIndex}}finally{$w.Dispose()}
}
function STV-CurrentDocTag($Project,$Saved){
    if(!$Saved -or !(DT-SameProject $Project)){return}
    $d=@($script:catalog|Where-Object {$_.Case -ceq $Project.Case -and $_.Id -ceq $Saved.Id -and $_.Sha -ceq $Saved.Sha})
    if($d.Count -eq 1){[pscustomobject]@{Doc=$d[0];Row=(ST-Row $Saved.Title 3 $Saved.Location '' ([int]$Saved.Page) $Saved.Sheet $Saved.Cell)}}
}
function STV-CurrentDrawing($Snapshot,$Saved){
    if(!$Snapshot -or !$Saved){return}
    $Snapshot.Entries|Where-Object {$_.CanFocus -and $_.StableKey -ceq $Saved.Key -and $_.DrawingSha -ceq $Saved.Sha -and $_.DrawingId -ceq $Saved.Id}|Select-Object -First 1
}
function STV-PendingDialog {
    $u=$script:stUi
    if(!(DT-SameProject $u.Project)){return}
    try{$items=@(STV-ActiveRecords $u.Project|Where-Object {$_.NeedsRecheck -or $_.Status -cin 'need','review'})}catch{$u.Info.Text='미결 기록을 읽지 못했어요.';return}
    $w=STV-Dialog '미결 검토' 500
    $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill';$grid.Padding=[Windows.Forms.Padding]::new(12);$grid.ColumnCount=1;$grid.RowCount=4
    foreach($h in 32,-1,118,37){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $filter=[Windows.Forms.ComboBox]::new();$filter.DropDownStyle='DropDownList';$filter.Width=175;$filter.AccessibleName='미결 상태 필터'
    $filter.Items.AddRange([object[]]@('미결 전체','자료 필요','보완 검토','재확인 필요'))
    $list=[Windows.Forms.ListView]::new();$list.Dock='Fill';$list.View='Details';$list.FullRowSelect=$true;$list.MultiSelect=$false;$list.HideSelection=$false
    [void]$list.Columns.Add('상태',95);[void]$list.Columns.Add('항목',365);[void]$list.Columns.Add('기록일',142)
    $detail=[Windows.Forms.TextBox]::new();$detail.ReadOnly=$true;$detail.Multiline=$true;$detail.ScrollBars='Vertical';$detail.Dock='Fill'
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill'
    $spec=Add-Button $bar '시방서 원문';$spec.Enabled=$false
    $cad=Add-Button $bar '도면 위치';$cad.Enabled=$false
    $go=Add-Button $bar '검토 항목으로';$go.Enabled=$false
    $close=Add-Button $bar '닫기';$close.DialogResult='Cancel';$w.CancelButton=$close
    $ctx=[pscustomobject]@{Project=$u.Project;Items=$items;List=$list;Detail=$detail;Spec=$spec;Cad=$cad;Go=$go;Snapshot=$u.CadSnapshot;Selected=$null}
    $w.Tag=$ctx
    $filter.Add_SelectedIndexChanged({
        param($s,$e)
        $c=$s.FindForm().Tag;$c.List.Items.Clear();$c.Spec.Enabled=$false;$c.Cad.Enabled=$false;$c.Go.Enabled=$false
        foreach($r in $c.Items){
            if($s.SelectedIndex -eq 1 -and ($r.NeedsRecheck -or $r.Status -cne 'need')){continue}
            if($s.SelectedIndex -eq 2 -and ($r.NeedsRecheck -or $r.Status -cne 'review')){continue}
            if($s.SelectedIndex -eq 3 -and !$r.NeedsRecheck){continue}
            $i=[Windows.Forms.ListViewItem]::new($(if($r.NeedsRecheck){'재확인 필요'}else{STV-State $r.Status}))
            [void]$i.SubItems.Add([string]$r.Doc.Title)
            $date=[DateTimeOffset]::MinValue
            [void][DateTimeOffset]::TryParse([string]$r.At,[ref]$date)
            [void]$i.SubItems.Add($date.ToLocalTime().ToString('yyyy-MM-dd HH:mm'))
            $i.Tag=$r;[void]$c.List.Items.Add($i)
        }
        $c.Detail.Text=if($c.List.Items.Count){'항목을 선택하면 기록과 원본 위치를 볼 수 있어요.'}else{'이 상태의 기록이 없어요.'}
    })
    $list.Add_SelectedIndexChanged({
        param($s,$e)
        $c=$s.FindForm().Tag
        if(!$s.SelectedItems.Count){$c.Spec.Enabled=$false;$c.Cad.Enabled=$false;$c.Go.Enabled=$false;return}
        $r=$s.SelectedItems[0].Tag
        $c.Spec.Enabled=[bool](STV-CurrentDocTag $c.Project $r.Doc)
        $c.Cad.Enabled=[bool](!$r.NeedsRecheck -and (STV-CurrentDrawing $c.Snapshot $r.Drawing))
        $c.Go.Enabled=$c.Spec.Enabled
        $docLine=$r.Doc.Name+' · '+$r.Doc.Location+$(if(!$c.Spec.Enabled){' (원본 또는 개정 확인 필요)'})
        $cadLine=if($r.Drawing){$r.Drawing.Name+' · '+$r.Drawing.Title+$(if(!$c.Cad.Enabled){' (위치 또는 개정 확인 필요)'})}else{'기록된 도면 위치 없음'}
        $c.Detail.Text=(@($(if($r.NeedsRecheck){'이전 기록: '+(STV-State $r.Status)+' · 등록 자료 또는 개정 변경'}),$docLine,$cadLine,[string]$r.Note)|Where-Object {$_}) -join [Environment]::NewLine
    })
    $spec.Add_Click({param($s,$e);$c=$s.FindForm().Tag;if($c.List.SelectedItems.Count){$t=STV-CurrentDocTag $c.Project $c.List.SelectedItems[0].Tag.Doc;if($t){ST-OpenSelected $t}}})
    $cad.Add_Click({param($s,$e);$c=$s.FindForm().Tag;if($c.List.SelectedItems.Count -and (DT-SameProject $c.Project)){$d=STV-CurrentDrawing $c.Snapshot $c.List.SelectedItems[0].Tag.Drawing;if($d){try{DT-Focus $c.Project $d -SkipSourceIcon}catch{$c.Detail.Text+=' · 도면 위치를 열지 못했어요.'}}}})
    $go.Add_Click({param($s,$e);$dlg=$s.FindForm();$c=$dlg.Tag;if($c.List.SelectedItems.Count){$c.Selected=$c.List.SelectedItems[0].Tag;$dlg.DialogResult='OK'}})
    $grid.Controls.Add($filter,0,0);$grid.Controls.Add($list,0,1);$grid.Controls.Add($detail,0,2);$grid.Controls.Add($bar,0,3);$w.Controls.Add($grid)
    $filter.SelectedIndex=0
    try{
        if($w.ShowDialog($u.Page.FindForm()) -eq 'OK' -and (DT-SameProject $u.Project) -and $ctx.Selected){
            if($u.Filter.Text){$u.Filter.Clear()}
            $u.ScopeId='';STQ-RenderRequirements $u
            $n=STV-FindNode $u.Tree.Nodes $ctx.Selected.Key
            if(!$n){$n=STV-FindNode $u.RequirementTree.Nodes $ctx.Selected.Key}
            if($n){$n.TreeView.SelectedNode=$n;$n.EnsureVisible()}
            else{$u.Info.Text='이전 목차 항목이 현재 트리에 없어요. 원문에서 위치를 확인해 주세요.'}
        }
    }finally{$w.Dispose()}
}
