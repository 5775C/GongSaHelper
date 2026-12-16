#Requires -Version 5.1
function AUS-RenderDocs {
 $u=$script:stUi
 $u.Tree.BeginUpdate()
 try{
  $u.Tree.Nodes.Clear();$u.Open.Enabled=$false
  foreach($x in @($u.Documents)){
   if($u.Filter.SelectedIndex -gt 0 -and $x.Role -cne $u.Filter.SelectedItem){continue}
   $node=$u.Tree.Nodes.Add([string]$x.Doc.Name)
   $node.ToolTipText=(Format-ArtCraftToolTip $($x.Role+' · '+$x.Doc.Name))
   $node.Tag=[pscustomobject]@{Doc=$x.Doc;Row=$null;Source=$x}
   if(!$x.Loaded -or $x.Items.Count){$null=$node.Nodes.Add('목차 읽기…')}
  }
  $u.Info.Text=if(!$u.Project){'먼저 공사를 열어 주세요.'}else{'파일·목차 더블클릭: 원본 열기 · '+$u.Tree.Nodes.Count+'개'}
 }finally{$u.Tree.EndUpdate()}
}
function AUS-FillOutline($Node,$Source){
 $Node.Nodes.Clear();$stack=@{0=$Node}
 foreach($r in @($Source.Items)){
  $depth=[Math]::Max(1,[int]$r.Depth)
  foreach($k in @($stack.Keys)){if([int]$k -ge $depth){$stack.Remove($k)}}
  $parent=$Node
  for($i=$depth-1;$i -gt 0;$i--){if($stack.ContainsKey($i)){$parent=$stack[$i];break}}
  $child=$parent.Nodes.Add([string]$r.Label)
  if($r.Location){$child.ToolTipText=(Format-ArtCraftToolTip $([string]$r.Location))}
  $child.Tag=[pscustomobject]@{Doc=$Source.Doc;Row=$r};$stack[$depth]=$child
 }
}
function AUS-Outline($Project,$Doc){
 $items=@((ST-Build $Project @($Doc) -AllDocuments).Items)
 if($Doc.Ext -ceq '.xlsx'){
  $index=Get-ArtCraftIndexedWorkbookWindow $Project.Path $Doc '' 1 1 1 1
  $old=@{}
  foreach($i in $items){if($i.Depth -eq 1 -and $i.Sheet){$old[[string]$i.Sheet]=$true}}
  foreach($s in @($index.sheets)){
   if($s.name -and !$old[[string]$s.name]){$items+=ST-Row $s.name 1 ('시트 · '+$s.name) '' 0 $s.name ''}
  }
 }
 $items
}
function AUS-StartOutline($Node){
 $u=$script:stUi;$src=$Node.Tag.Source
 if(!$src){return}
 if($src.Loaded){if($Node.Nodes.Count -eq 1 -and !$Node.Nodes[0].Tag){AUS-FillOutline $Node $src};return}
 if($src.Busy -or !(DT-SameProject $u.Project)){return}
 $src.Busy=$true
 $pipe=[PowerShell]::Create();$timer=[Windows.Forms.Timer]::new();$timer.Interval=180
 try{
  $job={param($Main,$P,$Doc) $ErrorActionPreference='Stop';. $Main -CoreOnly;AUS-Outline $P $Doc}
  [void]$pipe.AddScript($job.ToString()).AddArgument($script:scriptFile).AddArgument($u.Project).AddArgument($src.Doc)
  $timer.Tag=[pscustomobject]@{Pipe=$pipe;Async=$pipe.BeginInvoke();Project=$u.Project;Node=$Node;Source=$src}
  $timer.Add_Tick({
   param($sender,$e)
   $j=$sender.Tag;if(!$j.Async.IsCompleted){return};$sender.Stop()
   $s=$j.Source
   try{
    $s.Items=@($j.Pipe.EndInvoke($j.Async))
    if($j.Pipe.Streams.Error.Count){throw $j.Pipe.Streams.Error[0]}
    $s.Loaded=$true;$s.Busy=$false
    if((DT-SameProject $j.Project) -and $j.Node.TreeView){AUS-FillOutline $j.Node $s}
   }catch{
    if((DT-SameProject $j.Project) -and $j.Node.TreeView){$j.Node.Nodes.Clear();$null=$j.Node.Nodes.Add('목차를 읽지 못했어요. 파일을 직접 열어 주세요.')}
   }finally{$s.Busy=$false;$j.Pipe.Dispose();$sender.Dispose()}
  })
  $timer.Start()
 }catch{$src.Busy=$false;$pipe.Dispose();$timer.Dispose()}
}
function AUS-SemanticUi {
 $u=$script:stUi
 if(!$u -or !$u.SemanticRow -or $u.SemanticRow.IsDisposed){return}
 $ready=[bool]$script:spkReady
 if($u.SemanticAvailable -eq $ready){return}
 $u.SemanticAvailable=$ready
 $u.SemanticRow.Visible=$ready
 # Installation readiness can change while the search tab is open.
 if($u.SearchBox.Text.Trim() -and (DT-SameProject $u.Project) -and $u.SemanticSearch.Checked){AUS-SemanticChanged -NoSave}
}
function AUS-SemanticChanged([switch]$NoSave){
 $u=$script:stUi
 if(!$u -or $u.SearchBox.IsDisposed){return}
 if(!$NoSave){SPK-Preference 'UnifiedSearch' $(if($u.SemanticSearch.Checked){'on'}else{'off'}) -Save}
 $u.SearchRevision++
 AUS-ResetSearch $u
 if($u.SearchBox.Text.Trim() -and (DT-SameProject $u.Project)){AUS-StartSearch}
}
function AUS-ResetSearch($u){
 $u.DocOffset=0;$u.CadOffset=0;$u.LastQuery='';$u.QueuedRevision=-1
 $u.DocList.Items.Clear();$u.CadList.Items.Clear()
 $u.DocPager.Prev.Enabled=$false;$u.DocPager.Next.Enabled=$false;$u.DocPager.Title.Text='문서'
 $u.CadPager.Prev.Enabled=$false;$u.CadPager.Next.Enabled=$false;$u.CadPager.Title.Text='도면'
 $u.SearchInfo.Text='문서·도면 전체 로컬 검색 · AND / OR / IN 지원 · 위쪽 필터와 무관'
}
function AUS-RefreshRegistrationStamp {
 $u=$script:stUi;$p=$script:managedProject
 if(!$u -or !$p -or $u.SearchBox.IsDisposed -or !(DT-SameProject $u.Project)){return}
 $sources=AUS-Sources $p @($script:catalog|Sort-Object Id -CaseSensitive)
 $stamp=E-Hash ([Text.Encoding]::UTF8.GetBytes($sources.Documents+'|'+$sources.Drawings))
 $prior=$u.RegistrationStamp
 $u.RegistrationStamp=$stamp
 if(!$prior -or $prior -ceq $stamp){return}
 $q=$u.SearchBox.Text.Trim()
 $replay=[bool]($q -and ($q -ceq $u.LastQuery -or ($u.SearchBusy -and $q -ceq $u.ActiveQuery)))
 $u.SearchRevision++
 AUS-ResetSearch $u
 if($replay){AUS-StartSearch}
}
function ST-Refresh {
 $u=$script:stUi;if(!$u){return}
 $p=$script:managedProject
 $same=$p -and $u.Project -and $p.Id -ceq $u.Project.Id -and $p.Path -ieq $u.Project.Path
 if(!$same){$u.SearchTimer.Stop();$u.SearchBox.Clear();$u.SearchRevision++;$u.RegistrationStamp="";AUS-ResetSearch $u}
 $u.Project=$p
 AUS-SemanticUi
 if($p){
  $tags=Get-ArtCraftIntakeTagMap $p
  $u.Documents=@(foreach($d in @($script:catalog|Where-Object Case -CEQ $p.Case|Sort-Object Name,Id)){
   $role=if($d.VerifiedLaw){'법령·기준'}else{Get-ArtCraftDocumentIntakeRole $d $tags}
    if(Test-ArtCraftPdfDrawing $d $tags){continue}
   [pscustomobject]@{Doc=$d;Role=$role;Loaded=$false;Busy=$false;Items=@()}
  })
 }else{$u.Documents=@()}
 $filter=if($same){[string]$u.Filter.SelectedItem}else{'전체 문서'}
 $u.Filter.BeginUpdate()
 try{
  $u.Filter.Items.Clear();$null=$u.Filter.Items.Add('전체 문서')
  foreach($role in @($u.Documents|ForEach-Object Role|Where-Object {$_}|Sort-Object -Unique)){$null=$u.Filter.Items.Add($role)}
  $i=$u.Filter.Items.IndexOf($filter);$u.Filter.SelectedIndex=[Math]::Max(0,$i)
 }finally{$u.Filter.EndUpdate()}
 AUS-RenderDocs;Post-SyncProject
 AUS-RefreshRegistrationStamp
}
function AUS-VerifiedDoc($Project,[string]$Id,[string]$Sha){
 if(!(DT-SameProject $Project)){throw '이 자료가 속한 공사를 먼저 열어 주세요.'}
 $d=@($script:catalog|Where-Object {$_.Id -ceq $Id -and $_.Sha -ceq $Sha -and $_.Case -ceq (Current-Case)})
 if($d.Count -ne 1){throw '자료 개정이 바뀌었어요. 목록을 새로고침해 주세요.'}
 $d[0]
}
function AUS-OpenDoc($Doc,$Row){
 if($Row.Page -and (HPAR-IsHancom $Doc)){
  $derived=HPAR-Find $script:root $Doc
  if(!$derived -or $derived.Sha -cne $Row.DerivedSha){throw '한글 PDF 사본의 개정을 확인하지 못했어요.'}
 }
 if($Doc.Ext -ceq '.xlsx' -and $Row.Sheet){
  if($Row.Cell){
   $t=[pscustomobject]@{Doc=$Doc;Sha=$Doc.Sha;Case=$Doc.Case;Kind='xlsx';Sheet=$Row.Sheet;Cell=$Row.Cell}
   $e=Get-ArtCraftLocationEvidence $script:root (Current-Case) $script:catalog $t
  }else{
   $index=Get-ArtCraftIndexedWorkbookWindow $script:root $Doc '' 1 1 1 1
   if(@($index.sheets|Where-Object {$_.name -ceq $Row.Sheet -and $_.readable}).Count -ne 1){throw '시트를 확인하지 못했어요. 파일을 직접 열어 주세요.'}
   $e=[pscustomobject]@{Doc=$Doc;Raw=(E-OriginalPath $script:root $Doc);Sheet=$Row.Sheet;Cell='A1'}
  }
  $artCraftExcelTrace=New-ArtCraftExcelTrace 'SEARCH'
  $r=Open-ArtCraftExcelOriginal $e
  Set-Status (Show-ArtCraftExcelLocationStatus $r)
  Show-ArtCraftExcelProtectionNotice $r $Doc $null $e
 }else{
  $page=if($Row){[int]$Row.Page}else{0}
  if($page -gt 0 -and $Doc.Ext -cne '.pdf' -and !(HPAR-IsHancom $Doc)){$page=0}
  MR-OpenRegisteredOriginal $Doc $page @($Row.HighlightText) -SpecificPdfItem:([bool]($Row -and $Row.SpecificPdfItem))
 }
}
function AUS-OpenNode($Node){
 $u=$script:stUi;$t=$Node.Tag;if(!$t){return}
 try{AUS-OpenDoc (AUS-VerifiedDoc $u.Project $t.Doc.Id $t.Doc.Sha) $t.Row}catch{$u.Info.Text=$_.Exception.Message}
}
function AUS-OpenHit($List){
 $u=$script:stUi
 if(!$List.SelectedItems.Count -or !(DT-SameProject $u.Project)){return}
 $hit=$List.SelectedItems[0].Tag
 try{
   if($hit.semantic -and (PM-Hashes $u.Project).ContainsKey([string]$hit.s)){throw '이 자료는 현재 의미 검색 대상이 아니에요.'}
  if($hit.kind -ceq 'cad'){
   $entry=Resolve-ArtCraftDrawingTreeEntry $u.Project ([pscustomobject]@{StableKey=$hit.stable;DrawingId=$hit.i;DrawingSha=$hit.s})
   DT-Focus $u.Project $entry -SkipSourceIcon
  }elseif($hit.kind -ceq 'cad-file'){
   $reg=Get-ArtCraftVerifiedDrawingRegistration $u.Project ([pscustomobject]@{ProjectId=$u.Project.Id;DrawingId=$hit.i;Sha=$hit.s})
   $null=CVX-RequireForOpen
   if(CVX-IsCustom){CVX-DisplayRegistered $u.Project $reg}else{
    $port=Get-CadUiPort
    $identity=Open-ArtCraftRegisteredDrawing $u.Project $reg $port
    Set-ArtCraftDrawingBinding $port $identity;MR-ActivateCadWindow
   }
  }else{
   $d=AUS-VerifiedDoc $u.Project $hit.i $hit.s
   $page=[int]$hit.pg;$sheet=[string]$hit.sheet;$cell=[string]$hit.cell;$derived=''
   if($hit.origin -cmatch '^hancom:([a-f0-9]{64})$'){$derived=$Matches[1]}
   if(!$page -and $d.Ext -ceq '.pdf' -and [string]$hit.loc -cmatch '^PDF ([1-9][0-9]{0,4})쪽(?![0-9])'){$page=[int]$Matches[1]}
   if($d.Ext -ceq '.xlsx' -and !$sheet -and ([string]$hit.loc -cmatch '^(.+?) · ([1-9][0-9]{0,6})행$')){
    $candidateSheet=$Matches[1];$row=$Matches[2]
    if([string]$hit.excerpt -cmatch '^([A-Z]{1,3})([1-9][0-9]{0,6})=' -and $Matches[2] -ceq $row){$sheet=$candidateSheet;$cell=$Matches[1]+$row}
   }
   $highlight=if($hit.kind -ceq 'drawing-pdf-visual'){@([string]$u.LastQuery)}elseif($hit.kind -cne 'pdf-visual' -and $page -gt 0 -and ($d.Ext -ceq '.pdf' -or (HPAR-IsHancom $d))){@([string]$u.LastQuery,[string]$hit.excerpt)}else{@()}
    AUS-OpenDoc $d ([pscustomobject]@{Page=$page;Sheet=$sheet;Cell=$cell;DerivedSha=$derived;HighlightText=$highlight;SpecificPdfItem=($hit.kind -ceq 'drawing-pdf-visual')})
  }
 }catch{$u.SearchInfo.Text='원본을 열지 못했어요. '+$_.Exception.Message}
}
function AUS-ListResults($List,$Rows){
 $List.BeginUpdate()
 try{
  $List.Items.Clear()
  foreach($r in @($Rows)){
   $line=[Windows.Forms.ListViewItem]::new([string]$r.n)
   $line.ForeColor=[Drawing.Color]::FromArgb(22,82,165)
   $where=if($r.loc){[string]$r.loc}else{'파일'}
   if($r.kind -cin 'pdf-visual','drawing-pdf-visual'){$where+=' · AI 판독 후보'}
    if($r.semantic){$where+=' · 의미 후보'}
   $null=$line.SubItems.Add($where)
   $null=$line.SubItems.Add((([string]$r.excerpt -replace '\s+',' ').Trim()))
   $line.ToolTipText=(Format-ArtCraftToolTip $($r.n+' · '+$where+[Environment]::NewLine+[string]$r.excerpt))
   $line.Tag=$r;$null=$List.Items.Add($line)
  }
 }finally{$List.EndUpdate()}
}
function AUS-UpdatePager($pager,[int]$count,[int]$start,[bool]$more,[string]$caption,[int]$semantic=0){
 $pager.Title.Text=$caption+$(if($count){' '+($start+1)+'–'+($start+$count)}else{' 0건'})
 if($semantic){$pager.Title.Text+=' · 의미 후보 '+$semantic+'건'}
 $pager.Prev.Enabled=$start -gt 0;$pager.Next.Enabled=$more
}
function AUS-StartSearch([string]$Side='',[int]$Step=0){
 $u=$script:stUi;if(!$u -or $u.SearchBox.IsDisposed){return}
 $u.SearchTimer.Stop()
 if(!(DT-SameProject $u.Project)){$u.SearchInfo.Text='먼저 공사를 열어 주세요.';return}
 $q=$u.SearchBox.Text.Trim()
 if(!$q){AUS-ResetSearch $u;return}
 if($q -match '(?is)^\s*SELECT\b.+\bFROM\b'){
  AUS-ResetSearch $u;$u.SearchInfo.Text='일반 SELECT 문은 자료 → 데이터베이스에서 실행하세요.';return
 }
 if(AUQ-Advanced $q){
  try{[void](AUQ-Parse $q)}catch{AUS-ResetSearch $u;$u.SearchInfo.Text=$_.Exception.Message;return}
 }
 if($u.SearchBusy){if($u.SearchRevision -ne $u.ActiveRevision){$u.QueuedRevision=$u.SearchRevision};return}
 $docStart=0;$cadStart=0
 if($Side -and $q -ceq $u.LastQuery){
  $docStart=$u.DocOffset;$cadStart=$u.CadOffset
  if($Side -ceq 'doc'){$docStart=[Math]::Max(0,($docStart+$Step*60))}else{$cadStart=[Math]::Max(0,($cadStart+$Step*60))}
 }
  $semMode='off'
  if($u.SemanticAvailable -and $u.SemanticSearch.Checked){
   $semMode=if(($script:artSemanticBuild -and !$script:artSemanticBuild.Process.HasExited) -or ($script:job -and $script:job.Context -and $script:job.Context.LocalAction -and $script:job.Context.LocalAction.SemReady)){'busy'}else{'on'}
  }
 $u.SearchBusy=$true;$u.ActiveQuery=$q;$u.ActiveRevision=$u.SearchRevision;$u.QueuedRevision=-1;$u.SearchInfo.Text='공사 DB에서 검색 중…'
 $u.DocPager.Prev.Enabled=$false;$u.DocPager.Next.Enabled=$false;$u.CadPager.Prev.Enabled=$false;$u.CadPager.Next.Enabled=$false
 $progress=[hashtable]::Synchronized(@{Baseline=$null})
 $pipe=[PowerShell]::Create();$tm=[Windows.Forms.Timer]::new();$tm.Interval=120
 try{
  $job={param($Main,$P,$Docs,$Q,$DocStart,$CadStart,$SemanticMode,$Progress) $ErrorActionPreference='Stop';. $Main -CoreOnly;AUS-SearchBrowser $P $Docs $Q $DocStart $CadStart $SemanticMode $Progress}
  [void]$pipe.AddScript($job.ToString()).AddArgument($script:scriptFile).AddArgument($u.Project).AddArgument(@($script:catalog)).AddArgument($q).AddArgument($docStart).AddArgument($cadStart).AddArgument($semMode).AddArgument($progress)
  $tm.Tag=[pscustomobject]@{Pipe=$pipe;Call=$pipe.BeginInvoke();View=$u;Project=$u.Project;Query=$q;Revision=$u.SearchRevision;D=$docStart;C=$cadStart;Progress=$progress;BaseShown=$false}
  $tm.Add_Tick({
   param($sender,$e)
   $j=$sender.Tag;$u=$j.View
   if(!$j.Call.IsCompleted){
    $preview=$j.Progress.Baseline
    if(!$j.BaseShown -and $preview -and !$u.SearchBox.IsDisposed -and $u.SearchRevision -eq $j.Revision -and (DT-SameProject $j.Project) -and $u.SearchBox.Text.Trim() -ceq $j.Query){
     $j.BaseShown=$true
     try{
      $u.LastQuery=$j.Query
      AUS-ListResults $u.DocList $preview.Docs;AUS-ListResults $u.CadList $preview.Cad
      $u.SearchInfo.Text='키워드 결과 · 의미 후보 찾는 중…'
     }catch{Write-ArtCraftDiagnosticFailure Extract unified_lexical_preview_failed '-' $_}
    }
    return
   }
   $sender.Stop()
   try{
    $result=@($j.Pipe.EndInvoke($j.Call))
    if($j.Pipe.Streams.Error.Count){throw $j.Pipe.Streams.Error[0]}
    if($u.SearchBox.IsDisposed -or $u.SearchRevision -ne $j.Revision -or !(DT-SameProject $j.Project) -or $u.SearchBox.Text.Trim() -cne $j.Query){return}
    if($result.Count -ne 1){throw '검색 결과 형식이 올바르지 않아요.'}
    $r=$result[0]
    AUS-ListResults $u.DocList (@($r.Docs)+@($r.SemanticDocs));AUS-ListResults $u.CadList (@($r.Cad)+@($r.SemanticCad))
    $u.LastQuery=$j.Query;$u.DocOffset=$j.D;$u.CadOffset=$j.C
    AUS-UpdatePager $u.DocPager $r.Docs.Count $j.D $r.DocMore '문서' $r.SemanticDocs.Count
    AUS-UpdatePager $u.CadPager $r.Cad.Count $j.C $r.CadMore '도면' $r.SemanticCad.Count
     $count=$r.SemanticDocs.Count+$r.SemanticCad.Count
     $matchCount=$r.Docs.Count+$r.Cad.Count
    $u.SearchInfo.Text=if($count){'로컬 검색 결과 · 의미 후보 '+$count+'건 · 더블클릭으로 원문 확인'}
      elseif($r.SemanticStatus -ceq 'missing'){'키워드 결과만 표시 · 의미 색인은 자료 분석에서 구축해 주세요.'}
      elseif($r.SemanticStatus -ceq 'busy'){'키워드 결과만 표시 · 의미 모델 사용 중, 잠시 뒤 다시 검색해 주세요.'}
      elseif($r.SemanticStatus -ceq 'unavailable'){'키워드 결과만 표시 · 이번 의미 검색을 완료하지 못했어요.'}
      elseif($r.NoIndex){'본문 색인이 없어요. 자료 분석 후 다시 검색해 주세요.'}
      elseif(!$matchCount){'색인에서 일치 항목을 찾지 못했어요. 색인에 없는 원문은 확인되지 않아요.'}
      elseif($r.SemanticStatus -ceq 'exact'){'정확 검색식 · 키워드 결과만 표시 · 더블클릭으로 원문 확인'}
     else{'로컬 검색 결과 · 더블클릭: 원본 · AI 판독 후보는 원문 확인 필요'}
   }catch{
    if(!$u.SearchBox.IsDisposed -and $u.SearchRevision -eq $j.Revision -and (DT-SameProject $j.Project) -and $u.SearchBox.Text.Trim() -ceq $j.Query){
     AUS-ResetSearch $u;$u.SearchInfo.Text='로컬 검색을 완료하지 못했어요. 자료 분석 상태를 확인해 주세요.'
     Write-ArtCraftDiagnosticFailure Extract unified_local_search_failed '-' $_
    }
   }finally{
     $u.SearchBusy=$false;$j.Pipe.Dispose();$sender.Dispose()
     if(!$u.SearchBox.IsDisposed -and $u.QueuedRevision -eq $u.SearchRevision){AUS-StartSearch}
    }
  })
  $tm.Start()
 }catch{$pipe.Dispose();$tm.Dispose();$u.SearchBusy=$false;$u.SearchInfo.Text='로컬 검색을 시작하지 못했어요.'}
}
function AUS-NewResultList($Parent,[string]$Name,[string]$Side){
 $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.RowCount=2;$g.ColumnCount=1
 DT-AddBrowserRows $g @(0,-1)
 $head=DT-NewBrowserToolbar
 $title=Make-Label $Name;$title.AutoSize=$true;$head.Controls.Add($title)
 $prev=Add-Button $head '이전';$next=Add-Button $head '다음';$prev.Enabled=$false;$next.Enabled=$false
 foreach($b in @($prev,$next)){DT-StyleBrowserButton $b}
 $prev.Tag=$Side;$next.Tag=$Side
 $prev.Add_Click({param($sender,$e);AUS-StartSearch $sender.Tag -1})
 $next.Add_Click({param($sender,$e);AUS-StartSearch $sender.Tag 1})
 $list=[Windows.Forms.ListView]::new();$list.Name='ArtCraftUnifiedResults'+$Side;$list.Dock='Fill';$list.View='Details'
 $list.FullRowSelect=$true;$list.MultiSelect=$false;$list.HideSelection=$false;$list.ShowItemToolTips=$true
 $null=$list.Columns.Add('파일',150);$null=$list.Columns.Add('위치',103);$null=$list.Columns.Add('일치한 내용',262)
 $list.Add_DoubleClick({param($sender,$e);AUS-OpenHit $sender})
 $list.Add_KeyDown({param($sender,$e);if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;AUS-OpenHit $sender}})
 $g.Controls.Add($head,0,0);$g.Controls.Add($list,0,1);$Parent.Controls.Add($g)
 [pscustomobject]@{List=$list;Title=$title;Prev=$prev;Next=$next}
}
function ST-PlaceDrawingTools {
 $u=$script:stUi
 if(!$u -or !$script:dtUi -or $u.DrawingHost.IsDisposed){return}
 if($tabs.SelectedTab -eq $u.Page){
  DT-PlaceView $u.DrawingHost;DT-SyncChromeToggle
  if(!(DT-SameProject $script:dtUi.Project) -or !$script:dtUi.Snapshot){DT-Fill}
 }else{DT-PlaceView $script:dtUi.Page}
}
function Show-ArtCraftSpecTree {
    if(!(Test-ArtCraftProjectAccess)){return}
 if(!$script:stUi){return}
 $already=$tabs.SelectedTab -eq $script:stUi.Page
 $refresh=(!$already -or !(DT-SameProject $script:stUi.Project))
 $loading=if($refresh -and $script:managedProject){ATL-Begin search}
 $done=$false
 try{
  $tabs.SelectedTab=$script:stUi.Page
  if($already){ST-PlaceDrawingTools} # A tab switch already invokes placement.
  if($refresh){
   if($loading){$loading.State.Step='search_docs'}
   ST-Refresh
  }
  if($script:stUi.SearchBox.CanFocus){$null=$script:stUi.SearchBox.Focus();$script:stUi.SearchBox.SelectAll()}
  $done=$true
 }finally{ATL-End $loading $done}
}
function Initialize-ArtCraftSpecTree {
 if(!(MR-Enabled)){return}
 $p=[Windows.Forms.TabPage]::new('검색');$p.Name='ArtCraftSpecTreePage';$tabs.TabPages.Add($p)
 $split=STQ-InitSplit 'ArtCraftUnifiedTopBottom' 'Horizontal' 0.57
 $top=STQ-InitSplit 'ArtCraftUnifiedBrowseSplit' 'Vertical' 0.50
 $docs=[Windows.Forms.TableLayoutPanel]::new();$docs.Dock='Fill';$docs.RowCount=7;$docs.ColumnCount=1
 DT-AddBrowserRows $docs @(0,38,36,24,-1,0,36)
 $docGroup=DT-NewBrowserGroup 'ArtCraftDocumentGroup' '문서' $docs ($tabs.Font)
 $bar=DT-NewBrowserToolbar
 $bar.MinimumSize=[Drawing.Size]::new(0,39)
 $label=Make-Label '분류';$label.AutoSize=$true;$bar.Controls.Add($label)
 $filter=[Windows.Forms.ComboBox]::new();$filter.Name='ArtCraftDocumentCategory';$filter.DropDownStyle='DropDownList';$filter.Width=124
 $null=$filter.Items.Add('전체 문서');$filter.SelectedIndex=0;$bar.Controls.Add($filter)
 $refresh=Add-Button $bar '새로고침'
 DT-StyleBrowserButton $refresh
 $docs.Controls.Add($bar,0,0)
 $action=DT-NewBrowserToolbar
 $open=Add-Button $action '원본 열기';$open.Enabled=$false
 DT-StyleBrowserButton $open;$docs.Controls.Add($action,0,5)
 $info=Make-Label '파일·목차 더블클릭: 원본 열기';$info.Dock='Fill';$info.AutoEllipsis=$true
 $tree=[Windows.Forms.TreeView]::new();$tree.Dock='Fill';$tree.Name='ArtCraftDocumentOutline';$tree.HideSelection=$false;$tree.ShowNodeToolTips=$true
 $docs.Controls.Add($info,0,3);$docs.Controls.Add($tree,0,4)
 $right=[Windows.Forms.Panel]::new();$right.Name='ArtCraftSearchDrawingHost';$right.Dock='Fill';$right.Margin=[Windows.Forms.Padding]::Empty
 $top.Panel1.Controls.Add($docGroup);$top.Panel2.Controls.Add($right);$split.Panel1.Controls.Add($top)
 $search=[Windows.Forms.TableLayoutPanel]::new();$search.Dock='Fill'
 $search.RowCount=3;$search.ColumnCount=1;DT-AddBrowserRows $search @(0,24,-1)
 $searchGroup=DT-NewBrowserGroup 'ArtCraftUnifiedSearchGroup' '통합검색 (로컬 SQLite DB 조회)' $search ($tabs.Font)
 $sb=DT-NewBrowserToolbar
 $q=[Windows.Forms.TextBox]::new();$q.Name='ArtCraftUnifiedSearchBox';$q.AccessibleName='문서와 도면 통합검색';$q.Width=224;$q.Margin=[Windows.Forms.Padding]::new(2,4,6,4);$q.MaxLength=360;$sb.Controls.Add($q)
 $go=Add-Button $sb '검색';$go.Name='ArtCraftUnifiedSearchGo'
 $clear=Add-Button $sb '지우기'
 $wizard=Add-Button $sb '고급검색…';$wizard.Name='ArtCraftUnifiedSearchWizard'
 $queryHelp=Add-Button $sb '쿼리 도움말';$queryHelp.Name='ArtCraftUnifiedSearchHelp'
 foreach($b in @($go,$clear,$wizard,$queryHelp)){DT-StyleBrowserButton $b}
  $semRow=[Windows.Forms.FlowLayoutPanel]::new()
  $semRow.AutoSize=$true;$semRow.AutoSizeMode='GrowAndShrink';$semRow.WrapContents=$false
  $semRow.Margin=[Windows.Forms.Padding]::Empty;$semRow.Visible=$false
  $semToggle=[Windows.Forms.CheckBox]::new();$semToggle.Name='ArtCraftUnifiedSemanticSearch';$semToggle.Text='의미 벡터 검색'
  $semToggle.AutoSize=$true;$semToggle.Margin=[Windows.Forms.Padding]::new(8,7,2,4)
  $semToggle.Checked=((SPK-Preference 'UnifiedSearch') -ceq 'on')
  $semToggle.AccessibleDescription='키워드 결과 뒤에 비슷한 표현의 후보를 보탭니다. 이 설정은 통합검색에만 적용됩니다.'
  $semRow.Controls.Add($semToggle)
  $semHelp=Add-Button $semRow '?';$semHelp.Name='ArtCraftUnifiedSemanticHelp';$semHelp.AccessibleName='의미 벡터 검색 도움말'
  DT-StyleBrowserButton $semHelp
  $semHelp.Add_Click({param($o,$e);UR-ShowSemanticHelp ($o.FindForm())})
  $semTip=[Windows.Forms.ToolTip]::new()
  $semTip.SetToolTip($semToggle,(Format-ArtCraftToolTip ($semToggle.AccessibleDescription)));$semTip.SetToolTip($semHelp,(Format-ArtCraftToolTip ('의미 벡터 검색 도움말')))
  $semRow.Add_Disposed({$semTip.Dispose()}.GetNewClosure())
  $sb.Controls.Add($semRow)
 $note=Make-Label '';$note.Name='ArtCraftUnifiedSearchStatus';$note.Dock='Fill';$note.AutoEllipsis=$true
 $results=STQ-InitSplit 'ArtCraftUnifiedResultsSplit' 'Vertical' 0.50
 $dl=AUS-NewResultList $results.Panel1 '문서' 'doc'
 $cl=AUS-NewResultList $results.Panel2 '도면' 'cad'
 $search.Controls.Add($sb,0,0);$search.Controls.Add($note,0,1);$search.Controls.Add($results,0,2)
 $split.Panel2.Controls.Add($searchGroup);$p.Controls.Add($split)
 $delay=[Windows.Forms.Timer]::new()
 $delay.Interval=3000
 $delay.Add_Tick({AUS-StartSearch})
 $q.AccessibleDescription='AND, OR, IN 검색식 지원. 입력을 멈추면 3초 후, Enter는 즉시 검색합니다.'
 $q.Add_Disposed({$u=$script:stUi;if($u -and $u.SearchTimer){$u.SearchTimer.Stop();$u.SearchTimer.Dispose()}})
 $script:stUi=[pscustomobject]@{SearchTimer=$delay;SearchRevision=0;ActiveRevision=-1;ActiveQuery="";RegistrationStamp="";QueuedRevision=-1;Page=$p;Tree=$tree;Filter=$filter;Open=$open;Info=$info;Documents=@();Project=$null;DrawingHost=$right;SearchBox=$q;SearchGo=$go;SearchInfo=$note;SearchBusy=$false;LastQuery='';DocOffset=0;CadOffset=0;SemanticRow=$semRow;SemanticSearch=$semToggle;SemanticAvailable=$false;DocList=$dl.List;CadList=$cl.List;DocPager=$dl;CadPager=$cl}
 AUS-ResetSearch $script:stUi
  AUS-SemanticUi
  $semToggle.Add_CheckedChanged({AUS-SemanticChanged})
 $refresh.Add_Click({ST-Refresh});$filter.Add_SelectedIndexChanged({AUS-RenderDocs})
 $tabs.Add_SelectedIndexChanged({ST-PlaceDrawingTools})
 $tree.Add_BeforeExpand({param($o,$e);AUS-StartOutline $e.Node})
 $tree.Add_AfterSelect({param($o,$e);$script:stUi.Open.Enabled=[bool]$e.Node.Tag})
 Add-ArtCraftWindowAction $open ({AUS-OpenNode $script:stUi.Tree.SelectedNode})
 $tree.Add_NodeMouseDoubleClick({param($o,$e);AUS-OpenNode $e.Node})
 $tree.Add_KeyDown({param($o,$e);if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;AUS-OpenNode $o.SelectedNode}})
 $go.Add_Click({AUS-StartSearch});$q.Add_KeyDown({param($o,$e);if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;AUS-StartSearch}})
 $q.Add_TextChanged({
    $u=$script:stUi
    $u.SearchTimer.Stop()
    $u.SearchRevision++;$u.QueuedRevision=-1
    if($u.LastQuery -or $u.DocList.Items.Count -or $u.CadList.Items.Count){AUS-ResetSearch $u}
    if($u.SearchBox.Text.Trim()){
     if(DT-SameProject $u.Project){$u.SearchInfo.Text='입력 후 3초 뒤 검색 · Enter로 바로 검색';$u.SearchTimer.Start()}
    }else{AUS-ResetSearch $u}
 })
 $clear.Add_Click({$script:stUi.SearchBox.Clear();AUS-ResetSearch $script:stUi;$script:stUi.SearchBox.Focus()|Out-Null})
 $queryHelp.Add_Click({param($s,$e);Show-ArtCraftQueryHelp ($s.FindForm())})
 $wizard.Add_Click({
    param($s,$e)
    try{
        $project=$script:stUi.Project
         if(!(DT-SameProject $project)){Set-Status '먼저 공사를 열어 주세요.';return}
         $files=@(AUS-WizardFiles $project $script:catalog)
         $text=Show-ArtCraftQueryWizard ($s.FindForm()) $files
         if(!(DT-SameProject $project)){return}
        if($text){$script:stUi.SearchBox.Text=$text;AUS-StartSearch}
    }catch{Set-Status '고급검색 화면을 열지 못했어요.'}
 })
}
