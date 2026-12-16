#Requires -Version 5.1
function UP-Format([double]$Seconds){
    $n=[long][Math]::Floor([Math]::Max(0,$Seconds))
    '{0:00}:{1:00}:{2:00}' -f [Math]::Floor($n/3600),([Math]::Floor($n/60)%60),($n%60)
}
function UP-Same($Run){
    [bool]($Run -and $script:upCurrent -and [object]::ReferenceEquals($Run,$script:upCurrent.Run))
}
function UP-Active {
    [bool]($script:upCurrent -and !$script:upCurrent.Finished -and (UR-Same $script:upCurrent.Run))
}
function UP-Outcome($Ui){
    if(!$Ui.Finished){return}
    if($Ui.Cancelled){return [pscustomobject]@{Title='중단됨';Message=$Ui.CancelDetail}}
    $limited=@($Ui.Rows.GetEnumerator()|Where-Object {$_.Key -cne 'Semantic' -and $_.Value.State -in 'partial','failed'}|ForEach-Object {$_.Value})
    $names=($limited|ForEach-Object {$_.Label}) -join ', '
    if($Ui.ResultReady){
        if($limited.Count){
            return [pscustomobject]@{Title='일부 완료';Message=('처리는 끝났어요. 채팅에서 결과를 확인하세요.'+[Environment]::NewLine+'확인 필요: '+$names)}
        }
        return [pscustomobject]@{Title='완료';Message='처리가 끝났어요. 채팅에서 결과를 확인하세요.'}
    }
    [pscustomobject]@{Title='완료하지 못함';Message='처리가 중단됐어요. 채팅에 결과가 없으니 자료 화면이나 자세히 보기를 확인하세요.'}
}
function UP-Paint {
    $u=$script:upCurrent
    if(!$u -or !$u.Window -or $u.Window.IsDisposed -or !$u.Window.Visible){return}
    $elapsed=$u.Clock.Elapsed.TotalSeconds
    $outcome=UP-Outcome $u
    $mainElapsed=if($u.Finished){$u.FinishedAt}else{$elapsed}
    $u.Total.Text='전체 소요시간: '+(UP-Format $mainElapsed)+' · '+$(if($outcome){$outcome.Title}else{'진행 중'})
    $u.Total.AccessibleName=$u.Total.Text
    $live=@(foreach($row in $u.Rows.Values){if($row.State -eq 'running' -and $row.Detail){$row.Detail}})
    $selected=$u.Grid.CurrentCell
    $item=if($selected -and $selected.RowIndex -ge 0){@($u.VisibleRows)[$selected.RowIndex]}
    $u.Detail.Text=if($outcome){$outcome.Message}elseif(!$live.Count -and $item -and $item.Detail){$item.Label+' · '+$item.Detail}elseif($live.Count){$live -join ' / '}else{'확인된 단계부터 차례대로 표시해요. 병렬 단계의 시간은 겹칠 수 있어요.'}
    if($outcome -and $script:spkReady -and $u.Rows['Semantic'].State -in 'pending','running','failed','skipped','cancelled'){
        $u.Detail.Text+=[Environment]::NewLine+$u.Rows['Semantic'].Detail
    }
    $aiText=UP-AiText $u
    if($u.AiDetail.Text -cne $aiText){$u.AiDetail.Text=$aiText}
    $u.ShowChat.Enabled=[bool]$u.ResultReady
    UR-RefreshCancel
    $u.Hide.Text=if($u.Finished){'닫기'}else{'숨기기'}
    $i=0
    foreach($row in $u.VisibleRows){
        $c=$u.Grid.Rows[$i].Cells
        $c[0].Value=($row.State -ceq 'ok')
        $c[2].Value=switch($row.State){ok{'완료'} partial{'일부 완료'} failed{'실패'} cancelled{'중단'} skipped{'건너뜀'} running{'진행 중'} default{'대기'}}
        $c[2].ToolTipText=(Format-ArtCraftToolTip $($row.Detail))
        $c[2].Style.ForeColor=switch($row.State){
            ok{[Drawing.Color]::SeaGreen} partial{[Drawing.Color]::DarkOrange} failed{[Drawing.Color]::Firebrick}
            running{[Drawing.Color]::RoyalBlue} default{[Drawing.Color]::DimGray}
        }
        $c[3].Value=if($row.Start -lt 0){'—'}else{UP-Format ($(if($row.End -lt 0){$elapsed}else{$row.End})-$row.Start)}
        $i++
    }
}
function UP-Stop {
    $u=$script:upCurrent;$script:upCurrent=$null
    if(!$u){return}
    if($u.Timer){$u.Timer.Stop();$u.Timer.Dispose()}
    if($u.Window -and !$u.Window.IsDisposed){$u.Window.Dispose()}
    $u.Clock.Stop()
    if($script:upButton -and !$script:upButton.IsDisposed){$script:upButton.Enabled=$false}
}
function UP-Tick {
    $u=$script:upCurrent
    if(!$u){return}
    if(!(UR-Same $u.Run)){UP-Stop;return}
    UP-Paint
}
function UP-Open {
    $u=$script:upCurrent
    if(!$u -or !(UR-Same $u.Run)){return}
    if($u.Window -and !$u.Window.IsDisposed){
        if(!$u.Window.Visible){$u.Window.Show($f)}
        if($u.Window.WindowState -eq 'Minimized'){$u.Window.WindowState='Normal'}
        UP-Paint;$u.Window.Activate();return
    }
    $w=[Windows.Forms.Form]::new()
    $w.Name='ArtCraftAnalysisProgress'
    $w.Text='자료 분석 진행 상황'
    $w.Font=$f.Font;$w.ShowInTaskbar=$false;$w.StartPosition='Manual'
    $w.Size=[Drawing.Size]::new(625,590);$w.MinimumSize=[Drawing.Size]::new(500,500)
    $work=[Windows.Forms.Screen]::FromControl($f).WorkingArea
    $w.Location=[Drawing.Point]::new([Math]::Max($work.Left,($work.Right-$w.Width-24)),[Math]::Min(($work.Top+90),[Math]::Max($work.Top,($work.Bottom-$w.Height))))
    $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.ColumnCount=1;$g.RowCount=5
    $g.Padding=[Windows.Forms.Padding]::new(12)
    foreach($n in 35,-1,50,106,46){[void]$g.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($n -lt 0){'Percent'}else{'Absolute'}),$(if($n -lt 0){100}else{$n})))}
    $w.Controls.Add($g)
    $total=[Windows.Forms.Label]::new();$total.Name='ArtCraftAnalysisTotal';$total.Dock='Fill'
    $total.Font=[Drawing.Font]::new($f.Font,[Drawing.FontStyle]::Bold);$g.Controls.Add($total,0,0)
    $view=[Windows.Forms.DataGridView]::new();$view.Name='ArtCraftAnalysisProgressSteps'
    $view.Dock='Fill';$view.ReadOnly=$true;$view.RowHeadersVisible=$false;$view.SelectionMode='FullRowSelect'
    $view.AllowUserToAddRows=$false;$view.AllowUserToDeleteRows=$false;$view.AllowUserToResizeRows=$false
    $view.BackgroundColor=[Drawing.Color]::White;$view.RowTemplate.Height=29
    $c=[Windows.Forms.DataGridViewCheckBoxColumn]::new();$c.HeaderText='완료';$c.Width=56;[void]$view.Columns.Add($c)
    foreach($pair in @(@{Title='분석 단계';Size=170},@{Title='상태';Size=96},@{Title='소요시간';Size=100})){
        $c=[Windows.Forms.DataGridViewTextBoxColumn]::new();$c.HeaderText=$pair.Title;$c.Width=$pair.Size
        $c.SortMode='NotSortable';[void]$view.Columns.Add($c)
        if($pair.Title -eq '분석 단계'){$c.AutoSizeMode='Fill';$c.MinimumWidth=$pair.Size}
    }
    $u.VisibleRows=@(foreach($step in $u.Rows.GetEnumerator()){if($step.Key -cne 'Semantic' -or $script:spkReady){$step.Value}})
    foreach($step in $u.Rows.GetEnumerator()){
        if($step.Key -ceq 'Semantic' -and !$script:spkReady){continue}
        [void]$view.Rows.Add([object[]]@($false,$step.Value.Label,'대기','—'))
    }
    $g.Controls.Add($view,0,1)
    $detail=[Windows.Forms.Label]::new();$detail.Name='ArtCraftAnalysisDetail';$detail.Dock='Fill'
    $detail.Padding=[Windows.Forms.Padding]::new(0,7,0,0);$g.Controls.Add($detail,0,2)
    $aiInfo=[Windows.Forms.TextBox]::new();$aiInfo.Dock='Fill';$aiInfo.Multiline=$true;$aiInfo.ReadOnly=$true;$aiInfo.ScrollBars='Vertical'
    $aiInfo.Name='ArtCraftAnalysisAiDetail';$aiInfo.AccessibleName='AI 예비 검토 상세'
    $g.Controls.Add($aiInfo,0,3)
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false;$g.Controls.Add($bar,0,4)
    $go=Add-Button $bar '채팅에서 결과 보기';Paint-Primary $go
    $go.Add_Click({if($script:upCurrent.ResultReady){$script:upCurrent.Window.Hide();UP-Present}})
    $diag=Add-Button $bar '자세히 보기';$diag.Name='ArtCraftAnalysisDetails';$diag.Add_Click({try{Show-ArtCraftDiagnostics $f}catch{Set-Status '진단 창을 열지 못했어요. 분석은 계속됩니다.'}})
    $stop=Add-Button $bar '분석 중단';$stop.Name='ArtCraftAnalysisProgressCancel';$stop.Add_Click({UR-RequestCancel})
    $hide=Add-Button $bar '숨기기';$hide.Add_Click({$script:upCurrent.Window.Hide()})
    $w.Add_FormClosing({param($s,$e);if($e.CloseReason -eq 'UserClosing'){$e.Cancel=$true;$s.Hide()}})
    $u.Window=$w;$u.Grid=$view;$u.Total=$total;$u.Detail=$detail;$u.AiDetail=$aiInfo;$u.Hide=$hide;$u.ShowChat=$go;$u.Cancel=$stop
    $w.Show($f)
    $view.ClearSelection();$view.CurrentCell=$null
    $view.Add_SelectionChanged({UP-Paint})
    UP-Paint
}
function UP-Begin($Run) {
    UP-Stop
    $rows=[ordered]@{}
    foreach($k in 'Extract','Organize','Drawing','Semantic','Law','AI','Result'){
        $label=switch($k){Extract{'로컬 파일 읽기·변환'} Organize{'원본 확인·시방서 정리'} Drawing{'도면 목록 갱신'} Semantic{'의미 벡터 구축 (백그라운드)'} Law{'법령 후보 조회·저장'} AI{'AI 예비 검토'} Result{'결과 저장·채팅 표시'}}
        $rows[$k]=[pscustomobject]@{Label=$label;State='pending';Detail='';Start=-1.0;End=-1.0}
    }
    $sem=$rows['Semantic']
    if($Run.SemanticOptIn){$sem.Detail='의미 벡터: 원문 색인 준비를 기다리는 중'}
    else{
        $sem.State='skipped'
        $skip=if($script:spkReady){'OPTION_OFF'}else{'PACK_NOT_READY'}
        $sem.Detail=if($script:spkReady){'의미 검색 보완이 꺼져 있어요.'}else{'의미 검색 팩이 준비되지 않았어요.'}
        SE-BuildDiagnostic $Run 'skipped' $skip 0
    }
    $tm=[Windows.Forms.Timer]::new();$tm.Interval=350;$tm.Add_Tick({UP-Tick})
    $script:upCurrent=[pscustomobject]@{Run=$Run;Rows=$rows;VisibleRows=@();Clock=[Diagnostics.Stopwatch]::StartNew();Timer=$tm;Finished=$false;FinishedAt=-1.0;Cancelled=$false;CancelDetail='';ResultReady=$false;Window=$null;Grid=$null;Total=$null;Detail=$null;AiDetail=$null;AiJob=$null;Hide=$null;ShowChat=$null;Cancel=$null}
    if($script:upButton){$script:upButton.Enabled=$true}
    UP-Set $Run Extract running '로컬 추출 도구 시작 중'
    $tm.Start()
    try{UP-Open}catch{Write-ArtCraftDiagnosticFailure App analysis_progress_ui_failed $Run.DiagId $_}
}
function UP-Set($Run,[string]$Key,[string]$State,[string]$Detail='', [string]$SemanticCode='', [int]$SemanticCount=-1, [int]$SemanticTotal=-1) {
    if(!(UP-Same $Run) -or ($script:upCurrent.Finished -and $Key -cne 'Semantic') -or !$script:upCurrent.Rows.Contains($Key)){return}
    $u=$script:upCurrent;$r=$u.Rows[$Key]
    if($r.State -notin 'pending','running'){return}
    $now=$u.Clock.Elapsed.TotalSeconds
    if($State -eq 'running' -and $r.Start -lt 0){$r.Start=$now}
    if($State -notin 'pending','running'){$r.End=$now}
    $r.State=$State;$r.Detail=$Detail
    if($Key -ceq 'Semantic'){
        $ms=[int]([Math]::Min(10000000,1000*[Math]::Max(0,($now-[Math]::Max(0,$r.Start)))))
        SE-BuildDiagnostic $Run $State $SemanticCode $ms $SemanticCount $SemanticTotal
    }
    if(!$u.Finished -and !@($u.Rows.GetEnumerator()|Where-Object {$_.Key -cne 'Semantic' -and $_.Value.State -in 'pending','running'}).Count){
        $u.Finished=$true
        $u.FinishedAt=$now
    }
    if($u.Finished -and $u.Rows['Semantic'].State -notin 'pending','running'){$u.Clock.Stop();$u.Timer.Stop()}
    try{UP-Paint}catch{}
}
function UP-CancelStages($Run,[string]$Detail){
    if(!(UP-Same $Run)){return}
    $u=$script:upCurrent
    $u.Cancelled=$true;$u.CancelDetail=$Detail
    foreach($k in $u.Rows.Keys){
        if($u.Rows[$k].State -in 'pending','running'){UP-Set $Run $k cancelled '사용자가 중단했어요.' -SemanticCode 'USER_CANCELLED'}
    }
    UP-Paint
}
function UP-FailLocal($Run,[string]$Detail){
    if(!(UP-Same $Run)){return}
    $u=$script:upCurrent
    foreach($k in $u.Rows.Keys){
        $row=$u.Rows[$k]
        if($row.State -eq 'pending'){UP-Set $Run $k skipped '앞 단계에서 진행이 중단됐어요.' -SemanticCode 'UPSTREAM_FAILED'}
        elseif($row.State -eq 'running' -and $k -notin 'Drawing','Law','Semantic'){UP-Set $Run $k failed $Detail}
    }
}
function UP-Present {
    if(MR-Enabled){CD-Dock}else{CD-Present}
}
function UP-ResultReady($Run){
    if(UP-Same $Run){$script:upCurrent.ResultReady=$true;UP-Paint}
}

function UP-AiText($Ui){
    $job=$Ui.AiJob
    if(!$job -or !$job.Progress.Snapshot){
        $basicStatus=switch($Ui.Rows['AI'].State){ok{'완료'} partial{'일부 완료'} failed{'실패'} skipped{'실행하지 않았어요.'} cancelled{'중단했어요.'} default{''}}
        if($basicStatus){return 'AI 예비 검토: '+$basicStatus}
        return 'AI 예비 검토: 시작하면 호출 회차, 근거 도구와 경과 시간이 여기에 표시됩니다.'
    }
    $m=$job.Progress.Snapshot
    $running=$Ui.Rows['AI'].State -eq 'running'
    $now=if($running){[Diagnostics.Stopwatch]::GetTimestamp()}else{$job.End}
    $span=if($now -gt 0){UP-Format (($now-$m.Tick)/[double][Diagnostics.Stopwatch]::Frequency)}else{'—'}
    $recent=@($job.Progress.Events.ToArray() | Select-Object -Last 4 | ForEach-Object {$_.Label -replace ' · [0-9]+차$',''})
    $path=if($job.Plan){'ChatGPT 계정'}elseif($job.Context.AiRoute -cin 'Gemini','Claude'){$job.Context.AiRoute+' API'}else{'OpenAI API'}
    $aiStatus=switch($Ui.Rows['AI'].State){ok{'완료'} partial{'일부 완료'} failed{'실패'} skipped{'건너뜀'} cancelled{'중단'} default{'종료'}}
    $title=if($running){$m.Label+' · 이 단계 '+$span}else{'AI 예비 검토 '+$aiStatus}
    if(!$running -and $Ui.Rows['AI'].Detail){$title+=' · '+$Ui.Rows['AI'].Detail}
    $round=if($m.Round -gt 0){'요청 '+$m.Round+'차'}else{'요청 준비'}
    $message= @("$path · $title","$round · 근거 도구 $($m.Calls)회 · 본문·이미지 읽기 $($m.Reads)회")
    if($running -and $m.Stage -ceq 'wait_model'){
        $message+=if($job.Plan){'모델 응답을 기다리는 중이에요. 서버 내부 진행률은 알 수 없어요.'}else{'API 응답이 올 때까지는 진행률을 알 수 없어요.'}
    }elseif($running -and $m.Stage -ceq 'receive_model' -and $job.Progress.LastStreamTick){
        $message+='마지막 수신 '+(UP-Format (($now-$job.Progress.LastStreamTick)/[double][Diagnostics.Stopwatch]::Frequency))+' 전'
    }
    if($running -and $recent.Count){$message+=('최근: '+($recent -join ' → '))}
    $message -join [Environment]::NewLine
}
