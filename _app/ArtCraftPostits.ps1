#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftPostitStorage.ps1')
$script:postColors=[ordered]@{yellow='노랑';green='연두';blue='하늘';pink='분홍';gray='회색'}
function Post-Color([string]$Key){
 switch -CaseSensitive ($Key){
  green {[Drawing.Color]::FromArgb(232,247,216)} blue {[Drawing.Color]::FromArgb(219,239,255)}
  pink {[Drawing.Color]::FromArgb(255,227,237)} gray {[Drawing.Color]::FromArgb(238,240,244)}
  default {[Drawing.Color]::FromArgb(255,248,208)}
 }
}
function Post-Types {
 if(!('ArtCraftPostitCanvas' -as [type])){
    Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftPostitCanvas.cs') -ReferencedAssemblies 'System.dll','System.Drawing.dll','System.Windows.Forms.dll' -ErrorAction Stop
 }
}
function Post-Matches([string]$Query,$Item){
 if(!$Query){return $true}
 foreach($x in @([string]$Item.Label,[string]$Item.Note.Body)){if($x.IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -ge 0){return $true}}
 $false
}
function Post-DefaultGuide {
 $text=@'
도면을 보며 기억할 위치나 확인할 사항을 이 공사에 메모해 둘 수 있어요. 공사를 바꾸면 그 공사의 메모가 표시됩니다.

## 글과 사진 남기기
- 메모 (Ctrl+Q)를 열고 **새 포스트잇**을 눌러 제목과 내용을 적은 뒤 **저장**하세요.
- 배경색을 고르고, 본문에는 제목·목록·강조·인용 등 간단한 Markdown을 쓸 수 있어요.
- **화면 캡처** 또는 Ctrl+Shift+F8로 영역을 드래그해서 붙이거나, Win+Shift+S로 캡처한 사진을 본문에서 Ctrl+V로 붙이세요.

## 옆에 띄우고 다시 찾기
- **항상 위**를 켜면 도면을 보면서도 메모를 옆에 띄워 둘 수 있어요.
- 휠을 돌리면 확대·축소되고, 휠을 누른 채 드래그하면 화면이 움직입니다. **폭 맞춤**으로 되돌릴 수 있어요.
- 위쪽 **검색**으로 제목·내용을 찾고, 옆 목록에서 다른 메모로 바꾸세요. 저장한 메모는 **편집**하거나 **삭제**할 수 있습니다.

이 기본 안내는 읽기 전용입니다. 직접 바꾸고 싶으면 **포스트잇으로 복사**를 눌러 내 메모로 저장하세요.
'@
 [pscustomobject]@{Kind='Guide';Key='builtin-postit-guide-v1';Label='기본 · 포스트잇 사용법';Note=[pscustomobject]@{Title='포스트잇 사용법';Body=$text;Color='blue'};Candidate=$null}
}
function Post-Items($Project,$Snapshot){
 if(!$Project){return}
 Post-DefaultGuide
 foreach($note in @(PN-List $Project)){
    [pscustomobject]@{Kind='Note';Key=[string]$note.Id;Label=[string]$note.Title;Note=$note;Candidate=$null}
 }
 $cad=@{};foreach($row in @(Get-ArtCraftDrawingRegistry $Project)){$cad[$row.Id]=$row}
 $seen=@{}
 foreach($card in @(RFP-ReadCards $Project)){
    $reg=$cad[$card.DrawingId]
    if(!$reg -or $reg.Sha -cne $card.DrawingSha -or $seen.ContainsKey($card.Key)){continue}
    $seen[$card.Key]=$true
    $c=[pscustomobject]@{Key=$card.Key;Type=$card.Type;DrawingId=$card.DrawingId;DrawingSha=$card.DrawingSha;DrawingName=$reg.Name;Layout=$card.Layout;Entry=$null;Saved=$card}
    [pscustomobject]@{Kind='Saved';Key=[string]$card.Key;Label=('추천 이미지 · '+$c.Type+' · '+$reg.Name);Note=$null;Candidate=$c}
 }
 $pending=@{}
 foreach($old in @(AICAD-ReadPanels $Project)){
    if($old.stable_key -and !$seen.ContainsKey($old.stable_key) -and $old.kind -cin '범례·기호표','일반사항·주기사항','도면 목록'){$pending[$old.stable_key]=$old}
 }
 if(!$pending.Count){return}
 foreach($e in @($Snapshot.Entries)){
    if(!$e -or !$e.StableKey){continue}
    $old=$pending[$e.StableKey]
    if(!$old -or $e.DrawingId -cne $old.drawing_id -or $e.DrawingSha -cne $old.source_sha -or !$cad[$e.DrawingId] -or $cad[$e.DrawingId].Sha -cne $e.DrawingSha){continue}
    $c=RFP-Candidate $e $old.kind;if(!$c){continue}
    [void]$pending.Remove($e.StableKey)
    [pscustomobject]@{Kind='Location';Key=[string]$c.Key;Label=('추천 위치 · '+$c.Type+' · '+$c.DrawingName);Note=$null;Candidate=$c}
    if(!$pending.Count){break}
 }
}
function Post-ImageBytes($Project,$Item){
 $card=RFP-VerifyCard $Project $Item.Candidate
 $stream=CW-OpenRead (RFP-CardPath $Project $card)
 try{
    if($stream.Length -gt 32MB -or (CW-HashStream $stream) -cne $card.PngSha){throw '기존 범례 이미지가 변경됐어요.'}
    $stream.Position=0;$buffer=[IO.MemoryStream]::new()
    try{$stream.CopyTo($buffer);return ,$buffer.ToArray()}finally{$buffer.Dispose()}
 }finally{$stream.Dispose()}
}
function Post-Decode([byte[]]$Bytes){
 if(!$Bytes -or $Bytes.Length -lt 33){throw '사진 없음'}
 $stream=[IO.MemoryStream]::new($Bytes,$false);$img=$null
 try{$img=[Drawing.Image]::FromStream($stream,$false,$true);[Drawing.Bitmap]::new($img)}
 finally{if($img){$img.Dispose()};$stream.Dispose()}
}
function Post-PopupBody($State,$Item){
 $g=[Collections.Generic.Dictionary[string,Drawing.Bitmap]]::new([StringComparer]::Ordinal)
 $title='포스트잇';$body=if($State.Project){'목록에서 메모를 선택하세요.'}else{'공사를 열면 공사별 메모가 표시됩니다.'};$color='yellow';$missing=0;$nl=[Environment]::NewLine
 try{
    if($Item.Kind -ceq 'Note'){
        $title=[string]$Item.Note.Title;$body=[string]$Item.Note.Body;$color=[string]$Item.Note.Color
        foreach($m in [regex]::Matches($body,'!\[\[사진:([a-f0-9]{32})\]\]')){
            $key=$m.Groups[1].Value;if($g.ContainsKey($key)){continue}
            try{$g.Add($key,(Post-Decode (PN-ReadImage $State.Project $Item.Note.Id $key)))}catch{$missing++}
        }
    }elseif($Item.Kind -ceq 'Guide'){
        $title=[string]$Item.Note.Title;$body=[string]$Item.Note.Body;$color=[string]$Item.Note.Color
    }elseif($Item.Kind -cin 'Saved','Location'){
        $title=$Item.Candidate.Type;$body='> '+$Item.Candidate.DrawingName+' · '+$Item.Candidate.Layout
        if($Item.Kind -ceq 'Saved'){
            $key='0'*32
            try{$g.Add($key,(RFP-ReadBitmap (Post-ImageBytes $State.Project $Item)));$body+=$nl+'![[사진:'+$key+']]'}
            catch{$missing++;$body+=$nl+'저장 이미지를 확인하지 못했어요.'}
        }else{$body+=$nl+'기존에 저장된 범례 후보입니다. 원본 위치에서 확인할 수 있어요.'}
    }
    $State.Canvas.SetNote($title,$body,(Post-Color $color),$g)
    $g.Clear()
    return $missing
 }finally{foreach($b in $g.Values){$b.Dispose()}}
}
function Post-Grid([int[]]$Sizes){
 $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.ColumnCount=1;$g.RowCount=$Sizes.Count;$g.Padding=[Windows.Forms.Padding]::new(8)
 foreach($n in $Sizes){$null=$g.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($n -lt 0){'Percent'}else{'Absolute'}),$(if($n -lt 0){100}else{$n})))}
 return ,$g
}
function Post-Bar { $p=[Windows.Forms.FlowLayoutPanel]::new();$p.Dock='Fill';$p.WrapContents=$false;return ,$p }
function Post-Edit($Project,$Item,$Owner,[Drawing.Bitmap]$Captured=$null){
 if(!(DT-SameProject $Project)){throw '메모가 속한 공사를 먼저 열어 주세요.'}
 Post-Types
 $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftPostitEdit';$w.Text=if($Item.Kind -ceq 'Note'){'포스트잇 편집'}else{'새 포스트잇'}
 $w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(690,520);$w.MinimumSize=[Drawing.Size]::new(460,345);$w.Font=$Owner.Font
 $root=Post-Grid @(26,34,37,-1,30,39);$w.Controls.Add($root)
 $root.Controls.Add((Make-Label '제목'),0,0)
 $title=[Windows.Forms.TextBox]::new();$title.Name='ArtCraftPostitTitle';$title.Dock='Fill';$title.MaxLength=120;$root.Controls.Add($title,0,1)
 $row=Post-Bar;$root.Controls.Add($row,0,2)
 $cl=Make-Label '배경색';$cl.AutoSize=$true;$row.Controls.Add($cl)
 $color=[Windows.Forms.ComboBox]::new();$color.Name='ArtCraftPostitColor';$color.DropDownStyle='DropDownList';$color.Width=104
 $color.Items.AddRange([object[]]@($script:postColors.Values));$color.SelectedIndex=0;$row.Controls.Add($color)
 $hint=Make-Label 'Markdown: # 제목, - 목록, **강조**, > 인용';$hint.AutoSize=$true;$row.Controls.Add($hint)
 $editor=[ArtCraftPostitEditor]::new();$editor.Name='ArtCraftPostitBody';$editor.AccessibleName='포스트잇 본문';$editor.Dock='Fill'
 $editor.Multiline=$true;$editor.ScrollBars='Vertical';$editor.AcceptsReturn=$true;$editor.MaxLength=32000;$root.Controls.Add($editor,0,3)
 $status=Make-Label 'Win+Shift+S로 캡처한 뒤, 본문에서 Ctrl+V로 사진을 넣으세요.';$status.Dock='Fill';$status.AutoEllipsis=$true;$root.Controls.Add($status,0,4)
 $buttons=Post-Bar;$root.Controls.Add($buttons,0,5)
 $save=Add-Button $buttons '저장';$save.Name='ArtCraftPostitSave';$cancel=Add-Button $buttons '취소';$cancel.DialogResult='Cancel';$w.CancelButton=$cancel
 $st=[pscustomobject]@{Project=$Project;Note=$null;Saved=$null;Title=$title;Color=$color;Body=$editor;Hint=$status;Images=@{}}
 $w.Tag=$st
 if($Captured){
    try{
        $token=[guid]::NewGuid().ToString('N')
        $st.Images[$token]=PN-EncodeImage $Captured
        $title.Text='화면 메모 · '+(Get-Date -Format 'MM-dd HH:mm')
        $editor.Text='![[사진:'+$token+']]'+[Environment]::NewLine
        $status.Text='저장하면 이 공사의 메모에 사진을 넣고 항상 위 창으로 열어요. 취소하면 저장하지 않습니다.'
        $w.Tag|Add-Member NoteProperty CapturedDraft $true
    }catch{$w.Dispose();throw}
 }
 if($Item.Kind -ceq 'Note'){
    $st.Note=$Item.Note;$title.Text=[string]$Item.Note.Title;$editor.Text=[string]$Item.Note.Body
    $i=[Array]::IndexOf([string[]]@($script:postColors.Keys),[string]$Item.Note.Color);if($i -ge 0){$color.SelectedIndex=$i}
 }elseif($Item.Kind -ceq 'Guide'){
    $title.Text=[string]$Item.Note.Title;$editor.Text=[string]$Item.Note.Body;$color.SelectedIndex=2
 }elseif($Item.Kind -cin 'Saved','Location'){
    $label=$Item.Candidate.Type+' · '+$Item.Candidate.DrawingName
    $title.Text=if($label.Length -le 120){$label}else{$label.Substring(0,119)}
    $editor.Text='> '+$Item.Candidate.DrawingName+' · '+$Item.Candidate.Layout
    if($Item.Kind -ceq 'Saved'){
        $image=$null
        try{
            $image=RFP-ReadBitmap (Post-ImageBytes $Project $Item);$token=[guid]::NewGuid().ToString('N')
            $st.Images[$token]=PN-EncodeImage $image
            $editor.AppendText([Environment]::NewLine*2+'![[사진:'+$token+']]'+[Environment]::NewLine)
        }catch{$status.Text='기존 범례 사진을 복사하지 못했어요: '+$_.Exception.Message}
        finally{if($image){$image.Dispose()}}
    }
 }
 $editor.add_ClipboardBusy({param($s,$e);$s.FindForm().Tag.Hint.Text='클립보드를 읽지 못했어요. 잠시 후 Ctrl+V를 다시 눌러 주세요.'})
 $editor.add_ImagePaste({
    param($editorControl,$image)
    $st=$editorControl.FindForm().Tag
    try{
        $text=$st.Body.Text
        foreach($key in @($st.Images.Keys)){if(!$text.Contains('![[사진:'+$key+']]')){$st.Images.Remove($key)}}
        $count=@([regex]::Matches($text,'!\[\[사진:[a-f0-9]{32}\]\]') | ForEach-Object Value | Sort-Object -Unique).Count
        if($count -ge 8){throw '한 메모에는 사진을 8장까지 넣을 수 있어요.'}
        if($text.Length-$st.Body.SelectionLength+46 -gt $st.Body.MaxLength){throw '메모가 길어 사진을 더 넣을 수 없어요.'}
        $png=PN-EncodeImage $image;$token=[guid]::NewGuid().ToString('N');$st.Images[$token]=$png
        $st.Body.SelectedText=[Environment]::NewLine+'![[사진:'+$token+']]'+[Environment]::NewLine
        $st.Hint.Text='사진을 넣었어요. 저장하면 이 줄에 사진이 표시됩니다.'
    }catch{$st.Hint.Text=$_.Exception.Message}
 })
 $save.Add_Click({
    param($sender,$e);$state=$sender.FindForm().Tag
    try{
        if(!(DT-SameProject $state.Project)){throw '공사가 바뀌었어요. 이 메모는 저장하지 않았습니다.'}
        $n=$state.Note
        $id=if($n){[string]$n.Id}else{''};$rev=if($n){[int]$n.Revision}else{0}
        $key=@($script:postColors.Keys)[$state.Color.SelectedIndex]
        $state.Saved=PN-Save $state.Project ([pscustomobject]@{Id=$id;Title=$state.Title.Text;Body=$state.Body.Text;Color=$key;Pinned=[bool]($state.CapturedDraft -or ($n -and $n.Pinned));Revision=$rev}) $state.Images
        $sender.FindForm().DialogResult='OK'
    }catch{$state.Hint.Text=$_.Exception.Message}
 })
 try { if($w.ShowDialog($Owner) -eq 'OK'){$st.Saved} }
 finally{$w.Dispose()}
}
function Post-ApplyPopup($State,$Item){
 $State.Current=$Item;$n=Post-PopupBody $State $Item;$State.Switching=$true
 try{
    $State.Window.Text=if($Item){'포스트잇 · '+$Item.Label}else{'포스트잇'}
    $State.Edit.Enabled=($Item.Kind -ceq 'Note');$State.Delete.Enabled=$State.Edit.Enabled
    $State.Copy.Enabled=($Item.Kind -cin 'Guide','Saved','Location');$State.Source.Enabled=($Item.Kind -cin 'Saved','Location')
    $State.Pin.Checked=if($Item.Kind -ceq 'Note'){[bool]$Item.Note.Pinned}else{$State.Window.TopMost}
    $State.Window.TopMost=$State.Pin.Checked
    $State.Help.Text=if(!$State.Project){'공사를 연 뒤 메모를 다시 열어 주세요.'}elseif($n){'사진 '+$n+'개를 읽지 못했어요. 메모는 그대로 두었습니다.'}else{'휠: 확대·축소 · 휠 클릭 후 드래그: 이동'}
 }finally{$State.Switching=$false}
}
function Post-SelectPopup($State,[string]$Keep=''){
 if($State.Window.IsDisposed){return}
 if(!$Keep -and $State.Current){$Keep=$State.Current.Key}
 $State.Switching=$true
 try{
    $found=-1;$State.Choice.Items.Clear()
    foreach($r in @($State.Rows)){
        if(!(Post-Matches $State.Search.Text.Trim() $r)){continue}
        $i=$State.Choice.Items.Add($r)
        if($r.Key -ceq $Keep){$found=$i}
    }
    if($found -ge 0){$State.Choice.SelectedIndex=$found}
    elseif($State.Choice.Items.Count){$State.Choice.SelectedIndex=0}
 }finally{$State.Switching=$false}
 $picked=$State.Choice.SelectedItem
 if($null -eq $picked -or ![object]::ReferenceEquals($picked,$State.Current)){Post-ApplyPopup $State $picked}
}
function Post-UpdateViews($Project,[string]$Select=''){
    $panel=$script:postUi.Postits
    if(!$panel -or !(DT-SameProject $Project)){return}
    Post-SyncProject -Force
    if($Select -and $panel.View -and !$panel.View.IsDisposed){
        $details=$panel.View.Tag
        if($details.Search.Text){$details.Search.Clear()}
        Post-SelectPopup $details $Select
    }
}
function Post-RemoveItem($Project,$Item,$Owner){
 if(!$Item -or $Item.Kind -cne 'Note' -or !(DT-SameProject $Project)){return}
 if([Windows.Forms.MessageBox]::Show($Owner,'이 포스트잇을 삭제할까요? 메모에 붙인 사진도 함께 삭제됩니다.','포스트잇 삭제','YesNo','Question') -ne 'Yes'){return}
 PN-Delete $Project $Item.Note.Id $Item.Note.Revision
 Post-UpdateViews $Project
}
function Post-Show($Panel,$Item){
 $p=$Panel.Project;if($p -and !(DT-SameProject $p)){throw '공사를 먼저 열어 주세요.'}
 if($Panel.View -and !$Panel.View.IsDisposed){
    if($Panel.View.WindowState -eq 'Minimized'){$Panel.View.WindowState='Normal'}
    $s=$Panel.View.Tag
    if($Item){if($s.Search.Text){$s.Search.Clear()};Post-SelectPopup $s $Item.Key}
    $Panel.View.Activate();return
 }
 Post-Types
 $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftPostitViewer';$w.Text='포스트잇';$w.Font=$f.Font
 $w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(820,690);$w.MinimumSize=[Drawing.Size]::new(530,350)
 $root=Post-Grid @(36,62,-1,25);$w.Controls.Add($root)
 $head=[Windows.Forms.TableLayoutPanel]::new();$head.Dock='Fill';$head.ColumnCount=3;$head.RowCount=1
 $null=$head.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',48));$null=$head.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',40));$null=$head.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',60));$root.Controls.Add($head,0,0)
 $head.Controls.Add((Make-Label '검색'),0,0)
 $search=[Windows.Forms.TextBox]::new();$search.Name='ArtCraftPostitFind';$search.AccessibleName='포스트잇 검색';$search.Dock='Fill';$head.Controls.Add($search,1,0)
 $choose=[Windows.Forms.ComboBox]::new();$choose.Name='ArtCraftPostitChoice';$choose.AccessibleName='다른 포스트잇 선택';$choose.DropDownStyle='DropDownList';$choose.DisplayMember='Label';$choose.Dock='Fill';$head.Controls.Add($choose,2,0)
 $tools=Post-Bar;$tools.WrapContents=$true;$root.Controls.Add($tools,0,1)
 $add=Add-Button $tools '새 포스트잇';$add.Name='ArtCraftNewPostit';$add.Enabled=[bool]$p
 $cap=Add-Button $tools '화면 캡처';$cap.Name='ArtCraftPostitCapture';$cap.Enabled=[bool]$p
 $cap.AccessibleDescription='영역을 드래그해 메모에 붙입니다. Ctrl+Shift+F8도 사용할 수 있습니다.'
 $cap.Add_Click({SP-StartCapture})
 $edit=Add-Button $tools '편집';$del=Add-Button $tools '삭제';$copy=Add-Button $tools '포스트잇으로 복사';$source=Add-Button $tools '원본 위치';$fit=Add-Button $tools '폭 맞춤'
 $pin=[Windows.Forms.CheckBox]::new();$pin.Text='항상 위';$pin.Name='ArtCraftPostitPin';$pin.AutoSize=$true;$pin.Margin=[Windows.Forms.Padding]::new(4,7,1,0);$tools.Controls.Add($pin)
 $canvas=[ArtCraftPostitCanvas]::new();$canvas.Dock='Fill';$root.Controls.Add($canvas,0,2)
 $help=Make-Label '';$help.Dock='Fill';$root.Controls.Add($help,0,3)
 $st=[pscustomobject]@{Window=$w;Project=$p;Rows=$Panel.Rows;Search=$search;Choice=$choose;Canvas=$canvas;Help=$help;Pin=$pin;Edit=$edit;Delete=$del;Copy=$copy;Source=$source;Current=$null;Switching=$false;Panel=$Panel}
 $w.Tag=$st;$Panel.View=$w
 $w.Add_FormClosed({param($s,$e);if([object]::ReferenceEquals($s.Tag.Panel.View,$s)){$s.Tag.Panel.View=$null}})
 $search.Add_TextChanged({param($s,$e);Post-SelectPopup $s.FindForm().Tag})
 $choose.Add_SelectedIndexChanged({param($s,$e);$v=$s.FindForm().Tag;if(!$v.Switching){Post-ApplyPopup $v $s.SelectedItem}})
 foreach($b in @($edit,$copy)){$b.Add_Click({
    param($s,$e);$v=$s.FindForm().Tag
    try{$saved=Post-Edit $v.Project $v.Current $v.Window;if($saved){Post-UpdateViews $v.Project $saved.Id}}
    catch{$v.Help.Text=$_.Exception.Message}
 })}
 $add.Add_Click({
    param($s,$e);$v=$s.FindForm().Tag
    try{$saved=Post-Edit $v.Project $null $v.Window;if($saved){Post-UpdateViews $v.Project $saved.Id}}
    catch{$v.Help.Text=$_.Exception.Message}
 })
 $del.Add_Click({param($s,$e);$v=$s.FindForm().Tag;try{Post-RemoveItem $v.Project $v.Current $v.Window}catch{$v.Help.Text=$_.Exception.Message}})
 Add-ArtCraftWindowAction $source ({param($s,$e);$v=$s.FindForm().Tag;try{if(!(DT-SameProject $v.Project)){throw '이 공사의 도면을 먼저 열어 주세요.'};RFP-Jump $v.Project $v.Current.Candidate}catch{$v.Help.Text=$_.Exception.Message}})
 $fit.Add_Click({param($s,$e);$s.FindForm().Tag.Canvas.FitWidth()})
 $pin.Add_CheckedChanged({
    param($s,$e);$v=$s.FindForm().Tag;if($v.Switching){return}
    try{if($v.Current.Kind -ceq 'Note'){PN-Pin $v.Project $v.Current.Note.Id $s.Checked;$v.Current.Note.Pinned=$s.Checked};$v.Window.TopMost=$s.Checked}
    catch{$v.Help.Text=$_.Exception.Message;$v.Switching=$true;try{$s.Checked=$v.Window.TopMost}finally{$v.Switching=$false}}
 })
 try{Post-SelectPopup $st ([string]$Item.Key);if($Panel.ReadError){$help.Text=$Panel.ReadError};$w.Show($f)}catch{$Panel.View=$null;$w.Dispose();throw}
}

function Post-SyncProject([switch]$Force){
    $u=$script:postUi
    if(!$u){return}
    $v=$u.Postits;$p=$script:managedProject
    $changed=($null -eq $p -xor $null -eq $v.Project) -or ($p -and $v.Project -and ($p.Id -cne $v.Project.Id -or $p.Path -ine $v.Project.Path))
    if($changed -and $v.View -and !$v.View.IsDisposed){$v.View.Close()}
    $v.Project=$p
    if(!$Force -and (!$v.View -or $v.View.IsDisposed)){return}
    $snapshot=$null
    if($p){
        try{
            if($script:dtUi -and (DT-SameProject $script:dtUi.Project) -and $script:dtUi.Snapshot -and !$script:dtUi.Snapshot.RootOnly){$snapshot=$script:dtUi.Snapshot}
            else{$snapshot=Get-ArtCraftDrawingTreeSnapshot $p}
        }catch{}
    }
    $v.ReadError=''
    try{$v.Rows=@(Post-Items $p $snapshot)}
    catch{$v.Rows=@();$v.ReadError='포스트잇을 읽지 못했어요: '+$_.Exception.Message}
    if($v.View -and !$v.View.IsDisposed){
        $state=$v.View.Tag;$state.Rows=$v.Rows
        Post-SelectPopup $state
        if($v.ReadError){$state.Help.Text=$v.ReadError}
    }
}
function Initialize-ArtCraftPostitWorkspace {
    if(!(MR-Enabled)){return}
    $script:postUi=[pscustomobject]@{Postits=[pscustomobject]@{Project=$null;Rows=@();View=$null;ReadError=''}}
}
function Show-ArtCraftPostitWorkspace {
    if(!(Test-ArtCraftProjectAccess)){return}
    if(!$script:postUi){return}
    $panel=$script:postUi.Postits
    try{
        if(!$panel.View -or $panel.View.IsDisposed -or ($panel.Project -and !(DT-SameProject $panel.Project)) -or (!$panel.Project -and $script:managedProject)){
            Post-SyncProject -Force
        }
        Post-Show $panel $null
    }catch{
        [void][Windows.Forms.MessageBox]::Show($f,$_.Exception.Message,'메모','OK','Information')
    }
}
function Post-CaptureToNote($Project,[Drawing.Bitmap]$Image){
    if(!$Image -or !$script:postUi -or !(DT-SameProject $Project)){throw '공사가 바뀌었어요. 화면을 메모에 저장하지 않았습니다.'}
    $panel=$script:postUi.Postits
    $owner=if($panel.View -and !$panel.View.IsDisposed -and $panel.Project -and (DT-SameProject $panel.Project)){$panel.View}else{$f}
    $r=Post-Edit $Project $null $owner $Image
    if($r){
        Post-UpdateViews $Project $r.Id
        Post-Show $panel ([pscustomobject]@{Key=$r.Id})
    }
}
