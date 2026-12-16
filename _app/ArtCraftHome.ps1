#Requires -Version 5.1
. (Join-Path $PSScriptRoot ArtCraftHomeReadiness.ps1)
$script:artHomeLegacyCards=[ordered]@{
    ownership='공통 · 담당 범위와 결재·보고 경로 확인'
    basis='설계 · 승인 도면·시방서·물량내역서 확인'
    context='공사 · 현 공정·다음 일정·전임자 미결 확인'
    references='설계 · 개정본·범례·외부참조 누락 확인'
    coordination='협의 · 인접 공종 도면과 간섭·책임 구간 확인'
    contacts='공통 · 설계·시공·감리·내부 연락 경로 확인'
    supervision='감리용역 · 용역 범위·감리 배치·보고 일정 확인'
    inspection='검사 준비 · 계약 검사와 해당 법정검사 증빙 구분'
    handover='인수인계 · 준공도서·시험기록·미결 사항 확인'
}
$script:artHomeStages=@('단계 미확인','착공 전','공사 중','검사·준공 준비')
function Read-ArtCraftHomeSetup($Project){
    $checked=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $r=[pscustomobject]@{Stage='단계 미확인';Checked=$checked;Rows=@()}
    if(!$Project){return $r}
    $s=AP-Read (Join-Path $Project.Path '초기_준비.json') 196608
    if(!$s){return $r}
    if($s.Schema -cnotin 'artcraft-project-setup.v1','artcraft-project-setup.v2' -or $s.ProjectId -cne $Project.Id -or $s.Stage -cnotin $script:artHomeStages){throw '초기 준비 기록 형식을 확인하세요.'}
    if($s.Schema -ceq 'artcraft-project-setup.v1'){
        $r.Rows=@(foreach($id in $script:artHomeLegacyCards.Keys){[pscustomobject]@{Id=$id;Label=$script:artHomeLegacyCards[$id];Url='';Citation=''}})
    }else{$r.Rows=@(Read-ArtCraftChecklistRows $s.Rows)}
    foreach($row in $r.Rows){if(@($s.Checked) -ccontains $row.Id){[void]$checked.Add($row.Id)}}
    $r.Stage=[string]$s.Stage
    $r
}
function Write-ArtCraftHomeSetup($Project,[string]$Stage,[string[]]$Checked,$Rows){
    if(!$Project -or $Stage -cnotin $script:artHomeStages){throw '공사와 단계를 확인하세요.'}
    $actual=AP-OpenProject $Project.Path
    if($actual.Id -cne $Project.Id){throw '공사가 변경되어 저장하지 않았습니다.'}
    $prior=Read-ArtCraftHomeSetup $actual
    $rowsOut=if($PSBoundParameters.ContainsKey('Rows')){@(Read-ArtCraftChecklistRows $Rows)}else{@($prior.Rows)}
    $valid=@(foreach($row in $rowsOut){if($Checked -ccontains $row.Id){$row.Id}})
    AP-Write (Join-Path $actual.Path '초기_준비.json') ([ordered]@{Schema='artcraft-project-setup.v2';ProjectId=$actual.Id;Stage=$Stage;Rows=@($rowsOut|Where-Object {$_});Checked=$valid})
}
function Update-ArtCraftHome([switch]$RefreshList,[switch]$RefreshSetup){
    $h=$script:artHome
    if(!$h){return}
    if($RefreshList){
        $query=$h.AppliedSearch
        $prior=$h.List.SelectedItem
        $h.List.BeginUpdate()
        try{
            $h.List.Items.Clear()
            $showAll=[bool]$h.ShowAll
            $items=if($query -or $showAll){@(AP-AdminProjects $script:projectDataHome $query -MaxCount 80 -CachedOnly)}else{@(AP-AdminProjects $script:projectDataHome '' -RecentOnly -MaxCount 12 -CachedOnly)}
            if(!$query -and !$items.Count -and !$showAll){
                $items=@(AP-AdminProjects $script:projectDataHome '' -MaxCount 30 -CachedOnly)
                $showAll=$true
            }
            foreach($p in @($items|Where-Object {$_})){
                [void]$h.List.Items.Add($p)
                if(($prior -and $p.Id -ceq $prior.Id) -or (!$prior -and $script:managedProject -and $p.Id -ceq $script:managedProject.Id)){$h.List.SelectedIndex=$h.List.Items.Count-1}
            }
            if($h.List.SelectedIndex -lt 0 -and $h.List.Items.Count){$h.List.SelectedIndex=0}
            $h.ListLabel.Text=if($query){'검색 결과 '+$h.List.Items.Count+'개'}elseif($showAll){'공사 목록 '+$h.List.Items.Count+'개'}else{'최근 공사 '+$h.List.Items.Count+'개 · 오래된 공사는 이름으로 검색'}
        }catch{$h.ListLabel.Text='최근 목록을 열지 못했습니다. 설정에서 폴더를 확인하세요.'}
        finally{$h.List.EndUpdate()}
    }
    $p=$script:managedProject
    $case=Current-Case
    $name=if($p){$p.Name}else{'아직 선택한 공사가 없어요'}
    $h.Active.Text=$name
    VR-RefreshHome
    $docN=@($script:catalog|Where-Object {$_.Case -ceq $case}).Count
    $draw=if($script:qfBinding -and $script:qfBinding.Case -ceq $case){'도면 연결 기록 있음'}else{'도면 미연결'}
    $h.Context.Text='참고자료 '+$docN+'개  ·  '+$draw
    $h.Next.Enabled=[bool]$p
    $h.NextHint.Text=if($p){'시방서·도면·내역서를 자료 화면에서 한 번에 추가할 수 있어요.'}else{'새 공사를 만들거나 목록에서 열면 자료를 추가할 수 있어요.'}
}
function Invoke-ArtCraftHomeSearch {
    $h=$script:artHome
    if(!$h){return}
    $h.AppliedSearch=$h.Search.Text.Trim()
    Update-ArtCraftHome -RefreshList
}
function Read-ArtCraftHomeName([string]$Title,[string]$Initial=''){
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Text=$Title;$dlg.Width=420;$dlg.Height=160;$dlg.StartPosition='CenterParent';$dlg.Font=$f.Font
        $p=[Windows.Forms.FlowLayoutPanel]::new();$p.Dock='Fill';$p.FlowDirection='TopDown';$p.WrapContents=$false;$p.Padding=[Windows.Forms.Padding]::new(12)
        $dlg.Controls.Add($p)
        Add-Label $p '공사 이름 (공백은 _로 저장됩니다)'
        $field=[Windows.Forms.TextBox]::new();$field.Width=360;$field.MaxLength=74;$field.Text=$Initial;$p.Controls.Add($field)
        $ok=Add-Button $p '확인';$ok.DialogResult='OK';$dlg.AcceptButton=$ok
        if($dlg.ShowDialog($f) -eq 'OK'){return $field.Text.Trim()}
        ''
    }finally{$dlg.Dispose()}
}
function Open-ArtCraftHomeProject($Project){
    if(!$Project -or $script:job -or $script:agentRun){throw '실행 중인 작업이 끝나면 공사를 열 수 있어요.'}
    $old=Current-Case
    if(!$script:artHomeDrafts){$script:artHomeDrafts=@{}}
    $oldKey=Get-ArtCraftId ($script:root+'|'+$old)
    $script:artHomeDrafts[$oldKey]=$q.Text
    $loading=ATL-Begin project
    $done=$false
    try{
        Open-ArtCraftProjectAt $Project -LoadState $(if($loading){$loading.State})
        $newKey=Get-ArtCraftId ($script:root+'|'+(Current-Case))
        if($script:artHomeDrafts.ContainsKey($newKey)){$q.Text=[string]$script:artHomeDrafts[$newKey]}
        if($script:mrHomePage){$tabs.SelectedTab=$script:mrHomePage}else{$script:artTabs.ShowHome()}
        Update-ArtCraftHome -RefreshList -RefreshSetup
        $script:artHome.Message.Text='불러오기 완료 · '+$script:managedProject.Name
        $done=$true
    }finally{ATL-End $loading $done}
}
function Get-ArtCraftProjectDateLabel([string]$Value){
    if(!$Value){return '—'}
    $parsed=[DateTime]::MinValue
    if([DateTime]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$parsed)){
        return $parsed.ToLocalTime().ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
    }
    '—'
}
function Get-ArtCraftProjectColumnWidth([int]$Span){
    $wide=$Span -ge 540
    $date=[Math]::Min($(if($wide){112}else{94}),[Math]::Max(32,[int]($Span*.22)))
    $stage=[Math]::Min($(if($wide){96}else{76}),[Math]::Max(48,[int]($Span*.24)))
    @([Math]::Max(30,($Span-2*$date-$stage)),$stage,$date,$date)
}
function Set-ArtCraftProjectDateColumns($List,$Header){
    $Header.Name='ArtCraftHomeProjectDateHeader'
    $Header.Height=25;$Header.BackColor=[Drawing.Color]::FromArgb(230,239,249)
    $pair=[pscustomobject]@{List=$List;Header=$Header}
    $Header.Tag=$pair
    $Header.Add_Paint({param($sender,$evt)
        $span=[Math]::Max(150,($sender.Tag.List.ClientSize.Width-2-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth))
        $widths=Get-ArtCraftProjectColumnWidth $span;$x=3;$idx=0
        $lastHeader=if($span -ge 540){'마지막 수정일'}else{'수정일'}
        foreach($text in '공사 이름','공사 단계','생성일',$lastHeader){
            $rect=[Drawing.Rectangle]::new($x,0,$widths[$idx],$sender.Height)
            [Windows.Forms.TextRenderer]::DrawText($evt.Graphics,$text,$sender.Font,$rect,$sender.ForeColor,([Windows.Forms.TextFormatFlags]'Left,VerticalCenter,SingleLine,EndEllipsis,NoPrefix'))
            $x+=$widths[$idx];$idx++
        }
    })
    $List.DrawMode='OwnerDrawFixed';$List.ItemHeight=[Math]::Max(24,($List.Font.Height+7))
    $List.AccessibleDescription='공사 이름, 공사 단계, 생성일, 마지막 수정일 순서입니다. 기록이 없는 공사 단계나 날짜는 —로 표시됩니다.'
    $List.Add_DrawItem({param($sender,$evt)
        if($evt.Index -lt 0 -or $evt.Index -ge $sender.Items.Count){return}
        $a=$sender.Items[$evt.Index]
        $evt.DrawBackground()
        $span=[Math]::Max(150,($sender.ClientSize.Width-2-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth))
        $widths=Get-ArtCraftProjectColumnWidth $span;$x=$evt.Bounds.X+2;$idx=0
        $stage=ADH-StageName ([string]$a.ReviewStage)
        if(!$stage){$stage='—'}
        foreach($txt in @([string]$a.Name,$stage,(Get-ArtCraftProjectDateLabel $a.CreatedUtc),(Get-ArtCraftProjectDateLabel $a.ModifiedUtc))){
            $rect=[Drawing.Rectangle]::new($x,$evt.Bounds.Y,$widths[$idx],$evt.Bounds.Height)
            [Windows.Forms.TextRenderer]::DrawText($evt.Graphics,$txt,$evt.Font,$rect,$evt.ForeColor,([Windows.Forms.TextFormatFlags]'Left,VerticalCenter,SingleLine,EndEllipsis,NoPrefix'))
            $x+=$widths[$idx];$idx++
        }
        $evt.DrawFocusRectangle()
    })
}
function Initialize-ArtCraftHome {
    if(!$script:leftWorkspace -or !$script:artTabs){return}
    $container=[Windows.Forms.Panel]::new()
    $container.Name='ArtCraftProjectHome';$container.BackColor=[Drawing.Color]::FromArgb(245,248,252)
    $container.Padding=[Windows.Forms.Padding]::new(14);$container.AutoScroll=$true
    $grid=[Windows.Forms.TableLayoutPanel]::new()
    $grid.ColumnCount=1;$grid.Dock='Top';$grid.AutoSize=$true;$grid.AutoSizeMode='GrowAndShrink';$grid.Margin=[Windows.Forms.Padding]::new(0)
    $container.Controls.Add($grid)
    function Add-ArtCraftHomeRow($ctl){
        $ctl.Dock='Fill'
        [void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize))
        $grid.Controls.Add($ctl,0,$grid.RowCount);$grid.RowCount++
    }
    function New-ArtCraftHomeLabel([string]$Text,[int]$Size=10,[switch]$Bold){
        $l=[Windows.Forms.Label]::new();$l.Text=$Text;$l.AutoSize=$true;$l.ForeColor=[Drawing.Color]::FromArgb(32,55,84)
        $style=if($Bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}
        $l.Font=[Drawing.Font]::new($f.Font.FontFamily,[float]$Size,$style)
        $l
    }
    $envBox=$null;$headingLeft=$null
    if(MR-Enabled){
        $headingLeft=[Windows.Forms.TableLayoutPanel]::new()
        $headingLeft.Name='ArtCraftHomeSummary'
        $headingLeft.Anchor='Top,Left,Right';$headingLeft.ColumnCount=1
        $headingLeft.AutoSize=$true;$headingLeft.AutoSizeMode='GrowAndShrink'
        $envBox=HES-Create
        Add-ArtCraftHomeRow (HES-Header $headingLeft $envBox)
        $container.Add_VisibleChanged({param($sender,$e);if($sender.Visible){HES-Refresh}})
    }
    function Add-ArtCraftHomeHeaderRow($ctl){
        if(!$headingLeft){Add-ArtCraftHomeRow $ctl;return}
        $ctl.Dock='Fill'
        [void]$headingLeft.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize))
        $headingLeft.Controls.Add($ctl,0,$headingLeft.RowCount);$headingLeft.RowCount++
    }
    $active=New-ArtCraftHomeLabel '' 18 -Bold;$active.Name='ArtCraftHomeActive';Add-ArtCraftHomeHeaderRow $active
    $info=New-ArtCraftHomeLabel '';Add-ArtCraftHomeHeaderRow $info
    $analysisState=New-ArtCraftHomeLabel ''; $analysisState.Name='ArtCraftHomeReviewState';Add-ArtCraftHomeHeaderRow $analysisState;PRST-Home $analysisState
    if($headingLeft){
        foreach($summaryLine in $active,$info,$analysisState){$summaryLine.MaximumSize=[Drawing.Size]::new(540,0)}
    }
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.AutoSize=$true;$bar.WrapContents=$true
    if(!(MR-Enabled)){Add-ArtCraftHomeRow $bar}
    $add=Add-Button $bar '새 공사';$add.Name='ArtCraftHomeCreate';Paint-Primary $add
    $open=Add-Button $bar '선택한 공사 열기';$open.Name='ArtCraftHomeOpen'
    $rename=Add-Button $bar '이름 변경';$rename.Name='ArtCraftHomeRename'
    $refresh=Add-Button $bar '공사 목록 새로고침';$refresh.Name='ArtCraftHomeRefreshFolder'
    $refresh.Add_Click({
        if($script:ahqJob){$script:artHome.Message.Text='공사 목록을 백그라운드에서 찾는 중…';return}
        if($script:job -or $script:agentRun){return}
        try{
            $script:artHome.Message.Text='공사 폴더의 DB를 확인하는 중…'
            Start-ApiJob 'LocalHomeIndex' $script:projectDataHome '' $null
        }catch{$script:artHome.Message.Text='공사 폴더 확인을 시작하지 못했어요.'}
    })
    $container.AllowDrop=$true;$grid.AllowDrop=$true
    foreach($surface in @($container,$grid)){
        $surface.Add_DragEnter({param($sender,$ev);if($ev.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)){$ev.Effect=[Windows.Forms.DragDropEffects]::Copy}})
        $surface.Add_DragDrop({param($sender,$ev);if($ev.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)){
            if(!(Test-ArtCraftProjectAccess)){return}
            Open-ArtCraftResources Docs
            Start-ArtCraftIntakeUI ([string[]]$ev.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
        }})
    }
    $search=[Windows.Forms.TextBox]::new();$search.Name='ArtCraftHomeSearch';$search.AccessibleName='공사 검색';$search.MaxLength=100
    Add-ArtCraftHomeHeaderRow (New-ArtCraftHomeLabel '공사 이름 검색' 10 -Bold)
    $search.AccessibleDescription='검색어를 입력하고 Enter 또는 검색 버튼을 누르세요.'
    $searchRow=[Windows.Forms.TableLayoutPanel]::new()
    $searchRow.Name='ArtCraftHomeSearchRow'
    $searchRow.ColumnCount=2;$searchRow.RowCount=1
    $searchRow.AutoSize=$true;$searchRow.AutoSizeMode='GrowAndShrink';$searchRow.Margin=[Windows.Forms.Padding]::Empty
    [void]$searchRow.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    [void]$searchRow.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::AutoSize))
    $search.Anchor='Left,Right'
    $searchRow.Controls.Add($search,0,0)
    $searchGo=Add-Button $searchRow '검색';$searchGo.Name='ArtCraftHomeSearchGo';$searchGo.AccessibleName='공사 검색 실행'
    $searchGo.Anchor='Right';$searchGo.MinimumSize=[Drawing.Size]::new(64,29)
    $searchRow.SetCellPosition($searchGo,[Windows.Forms.TableLayoutPanelCellPosition]::new(1,0))
    Add-ArtCraftHomeHeaderRow $searchRow
    $listLabel=New-ArtCraftHomeLabel '최근 공사';Add-ArtCraftHomeRow $listLabel
    $dateHeader=[Windows.Forms.Panel]::new();$dateHeader.Margin=[Windows.Forms.Padding]::new(3,2,3,0)
    Add-ArtCraftHomeRow $dateHeader
    $list=[Windows.Forms.ListBox]::new();$list.Name='ArtCraftHomeProjects';$list.DisplayMember='Name';$list.Height=224;$list.IntegralHeight=$false
    $list.Margin=[Windows.Forms.Padding]::new(3,0,3,3)
    Set-ArtCraftProjectDateColumns $list $dateHeader
    Add-ArtCraftHomeRow $list
    if(MR-Enabled){
        # Keep creation and selection actions together below the list.
        Add-ArtCraftHomeRow $bar
        $open.Enabled=($list.SelectedIndex -ge 0);$rename.Enabled=$open.Enabled
        $list.Tag=[pscustomobject]@{Open=$open;Rename=$rename}
        $list.Add_SelectedIndexChanged({param($sender,$evt)
            $selected=($sender.SelectedIndex -ge 0)
            $sender.Tag.Open.Enabled=$selected;$sender.Tag.Rename.Enabled=$selected
        })
    }
    $jump=[Windows.Forms.FlowLayoutPanel]::new();$jump.AutoSize=$true;$jump.WrapContents=$true
    $jump.Margin=[Windows.Forms.Padding]::new(0,12,0,0)
    Add-ArtCraftHomeRow $jump
    $docs=Add-Button $jump '다음: 자료 추가 →';$docs.Name='ArtCraftHomeGoFiles';$docs.MinimumSize=[Drawing.Size]::new(188,46);Paint-Primary $docs
    $docs.AccessibleDescription='현재 공사의 첨부·분석 화면으로 이동'
    $hint=New-ArtCraftHomeLabel '';Add-ArtCraftHomeRow $hint
    $msg=New-ArtCraftHomeLabel '';Add-ArtCraftHomeRow $msg
    $help=[Windows.Forms.FlowLayoutPanel]::new()
    $help.Name='ArtCraftHomeUsageHelp';$help.FlowDirection='TopDown';$help.WrapContents=$false
    $help.AutoSize=$true;$help.AutoSizeMode='GrowAndShrink'
    $help.BackColor=[Drawing.Color]::White
    $help.Padding=[Windows.Forms.Padding]::new(10,8,10,8)
    $help.Margin=[Windows.Forms.Padding]::new(3,16,3,3)
    $help.Controls.Add((New-ArtCraftHomeLabel '사용 방법' 10 -Bold))
    $help.Controls.Add((New-ArtCraftHomeLabel '1. 새 공사를 만들거나 목록에서 공사를 엽니다. 공사를 열어야 자료·메모·검색·채팅을 이용할 수 있어요.'))
    $help.Controls.Add((New-ArtCraftHomeLabel '2. 자료에서 시방서와 도면을 추가하고 자료 분석을 실행합니다.'))
    $help.Controls.Add((New-ArtCraftHomeLabel '3. 검색(Ctrl+F)에서 자료를 찾고, 채팅(Ctrl+T)에서 질문합니다.'))
    Add-ArtCraftHomeRow $help
    $script:artHome=[pscustomobject]@{Panel=$container;Environment=$envBox;Active=$active;Context=$info;Search=$search;SearchButton=$searchGo;AppliedSearch='';List=$list;ListLabel=$listLabel;Message=$msg;Next=$docs;NextHint=$hint;ShowAll=$false}
    $searchGo.Add_Click({Invoke-ArtCraftHomeSearch})
    $search.Add_KeyDown({param($sender,$eventArgs)
        if($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Enter -and $eventArgs.Modifiers -eq [Windows.Forms.Keys]::None){
            $eventArgs.SuppressKeyPress=$true
            Invoke-ArtCraftHomeSearch
        }
    })
    $open.Add_Click({try{Open-ArtCraftHomeProject $script:artHome.List.SelectedItem}catch{$script:artHome.Message.Text=$_.Exception.Message}})
    $list.Add_DoubleClick({try{if($script:artHome.List.SelectedItem){Open-ArtCraftHomeProject $script:artHome.List.SelectedItem}}catch{$script:artHome.Message.Text=$_.Exception.Message}})
    $add.Add_Click({
        if($script:job -or $script:agentRun){return}
        try{
            $name=Read-ArtCraftHomeName '새 공사'
            if($name){Open-ArtCraftHomeProject (AP-NewProject $script:projectDataHome $name)}
        }catch{$script:artHome.Message.Text=$_.Exception.Message}
    })
    $rename.Add_Click({
        $h=$script:artHome;$p=$h.List.SelectedItem
        if(!$p){$h.Message.Text='이름을 바꿀 공사를 먼저 선택하세요.';return}
        if($script:job -or $script:agentRun){return}
        try{
            $name=Read-ArtCraftHomeName '공사 표시 이름 변경' $p.Name
            if(!$name){return}
            $new=AP-RenameProject $script:projectDataHome $p $name
            if($script:managedProject -and $script:managedProject.Id -ceq $new.Id){
                $script:managedProject=$new
                Refresh-Cases $new.Name
                Update-ArtCraftProjectUI;Update-QfHeader
            }
            $h.Search.Clear();Invoke-ArtCraftHomeSearch
            $h.Message.Text='표시 이름을 바꿨어요. 폴더·첨부·대화는 그대로입니다.'
        }catch{$h.Message.Text=$_.Exception.Message}
    })
    $docs.Add_Click({Open-ArtCraftResources Docs})
    if(MR-Enabled){
        $pg=[Windows.Forms.TabPage]::new('공사')
        $pg.Name='ArtCraftProjectPage';$tabs.TabPages.Add($pg)
        $script:mrHomePage=$pg
        $container.Dock='Fill';$pg.Controls.Add($container)
        $add.Text='새 공사';$open.Text='열기';$refresh.Text='목록 새로고침'
        $list.Height=290
        $container.Tag='single-flow'
    }else{$script:artTabs.SetHome($container)}
    Update-ArtCraftHome -RefreshList -RefreshSetup
    HES-Refresh
}
function AHQ-Stop {
    $j=$script:ahqJob;$script:ahqJob=$null
    if(!$j){return}
    try{$j.Timer.Stop();$j.Timer.Dispose()}catch{}
    try{if(!$j.Pending.IsCompleted){[void]$j.Pipe.BeginStop($null,$null)}else{$j.Pipe.Dispose()}}catch{}
}
function AHQ-Tick {
    $j=$script:ahqJob
    if(!$j -or !$j.Pending.IsCompleted){return}
    try{
        $answer=@($j.Pipe.EndInvoke($j.Pending))
        if($j.Pipe.Streams.Error.Count -or $answer.Count -ne 1){throw 'HOME_PORTABLE_LIST_FAILED'}
        if($script:projectDataHome -ieq $j.Root -and $script:artHome){
            Update-ArtCraftHome -RefreshList
            if($script:artHome.Message.Text -ceq '공사 목록을 백그라운드에서 찾는 중…'){
                $script:artHome.Message.Text=if($answer[0].Skipped){'목록을 갱신했어요. 일부 폴더는 목록 새로고침에서 확인하세요.'}else{''}
            }
        }
    }catch{
        if($script:artHome -and $script:artHome.Message.Text -ceq '공사 목록을 백그라운드에서 찾는 중…'){$script:artHome.Message.Text='공사 목록을 찾지 못했어요. 목록 새로고침을 눌러 주세요.'}
    }finally{AHQ-Stop}
}
function AHQ-Start {
    if(!$script:artHome -or $script:ahqJob){return}
    $p=$null;$timer=$null
    try{
        $root=[string]$script:projectDataHome
        if(!$root -or (ADH-ListReady $root)){return}
        $p=[PowerShell]::Create()
        [void]$p.AddScript({
            param($app,$root)
            $ErrorActionPreference='Stop'
            . $app -CoreOnly
            ADH-BuildPortableList $root
        }.ToString()).AddArgument($script:scriptFile).AddArgument($root)
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=300
        $timer.Add_Tick({AHQ-Tick})
        $script:ahqJob=@{Pipe=$p;Pending=$p.BeginInvoke();Timer=$timer;Root=$root}
        $script:artHome.Message.Text='공사 목록을 백그라운드에서 찾는 중…'
        $timer.Start()
    }catch{
        if($timer){$timer.Dispose()}
        if($p){$p.Dispose()}
        $script:ahqJob=$null
    }
}
function Show-ArtCraftHome {
    if(!$script:artHome){return}
    if($script:mrHomePage){
        $tabs.SelectedTab=$script:mrHomePage
        MR-SyncRibbon
    }else{
        Show-ArtCraftDocumentWorkspace
        $script:artTabs.ShowHome()
    }
    Update-ArtCraftHome -RefreshList
    HES-Refresh
}
