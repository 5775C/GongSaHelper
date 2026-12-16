#Requires -Version 5.1
# The popup owns a reversible UI lock only. The intake runspace remains the sole writer.
function AIN-SafeLine([string]$Value,[int]$Limit=150){
    $s=($Value -replace '[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',' ').Trim()
    if($s.Length -gt $Limit){
        $n=$Limit-1
        if($n -gt 0 -and [char]::IsHighSurrogate($s[$n-1])){$n--}
        $s=$s.Substring(0,$n)+'…'
    }
    $s
}
function AIN-Unlock($State){
    if(!$State -or !$State.Locked){return}
    $State.Locked=$false
    if($State.Owner -and !$State.Owner.IsDisposed){$State.Owner.Enabled=[bool]$State.OwnerEnabled}
}
function AIN-Label([string]$Text){
    $label=[Windows.Forms.Label]::new()
    $label.Text=$Text;$label.Dock='Fill';$label.TextAlign='MiddleLeft';$label.AutoEllipsis=$true
    $label.Margin=[Windows.Forms.Padding]::new(0,0,0,2)
    $label
}
function AIN-Create($Owner){
    $popup=[Windows.Forms.Form]::new()
    $popup.Name='ArtCraftIntakeProgress';$popup.Text='파일 일괄등록'
    $popup.StartPosition='CenterParent';$popup.ShowInTaskbar=$false;$popup.MinimizeBox=$false;$popup.MaximizeBox=$false
    $popup.ClientSize=[Drawing.Size]::new(635,380);$popup.MinimumSize=[Drawing.Size]::new(530,360)
    $popup.Font=$Owner.Font;$popup.TopMost=$Owner.TopMost
    $layout=[Windows.Forms.TableLayoutPanel]::new()
    $layout.Dock='Fill';$layout.Padding=[Windows.Forms.Padding]::new(15,10,15,10)
    $layout.ColumnCount=1;$layout.RowCount=8
    foreach($height in 37,29,22,27,31,31,-1,42){
        $kind=if($height -lt 0){'Percent'}else{'Absolute'}
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new($kind,$(if($height -lt 0){100}else{$height})))
    }
    $title=AIN-Label '파일 일괄등록';$title.Font=[Drawing.Font]::new($Owner.Font.FontFamily,14,[Drawing.FontStyle]::Bold)
    $title.Name='ArtCraftIntakeProgressTitle'
    $stage=AIN-Label '첨부 목록을 확인하는 중…';$stage.Name='ArtCraftIntakeProgressStage'
    $bar=[Windows.Forms.ProgressBar]::new();$bar.Name='ArtCraftIntakeBatchProgress';$bar.AccessibleName='이번 묶음 진행'
    $bar.Dock='Fill';$bar.Style='Marquee';$bar.MarqueeAnimationSpeed=30
    $count=AIN-Label '처리 대상 확인 중';$count.Name='ArtCraftIntakeBatchCount'
    $file=AIN-Label ''; $file.Name='ArtCraftIntakeProgressFile';$file.ForeColor=[Drawing.Color]::FromArgb(60,76,99)
    $queue=AIN-Label '이 창에 파일을 더 끌어놓으면 같은 공사에 대기합니다.'
    $queue.Name='ArtCraftIntakeProgressQueue';$queue.ForeColor=[Drawing.Color]::FromArgb(32,78,137)
    $details=[Windows.Forms.TextBox]::new()
    $details.Name='ArtCraftIntakeProgressDetails';$details.AccessibleName='일괄등록 결과와 안내'
    $details.Dock='Fill';$details.ReadOnly=$true;$details.Multiline=$true;$details.ScrollBars='Vertical'
    $details.Text='등록 중에는 공사 편집이 잠깁니다. 원본 파일은 변경하지 않아요.'
    $buttons=[Windows.Forms.FlowLayoutPanel]::new()
    $buttons.Dock='Fill';$buttons.FlowDirection='RightToLeft';$buttons.WrapContents=$false;$buttons.Padding=[Windows.Forms.Padding]::new(0,4,0,0)
    $close=[Windows.Forms.Button]::new();$close.Name='ArtCraftIntakeProgressClose';$close.Text='닫기';$close.AutoSize=$true;$close.Enabled=$false
    $log=[Windows.Forms.Button]::new();$log.Name='ArtCraftIntakeProgressLogs';$log.Text='자세히 보기';$log.AutoSize=$true
    $add=[Windows.Forms.Button]::new();$add.Name='ArtCraftIntakeProgressAdd';$add.Text='파일 더 추가…';$add.AutoSize=$true
    $buttons.Controls.AddRange(@($close,$log,$add))
    $layout.Controls.Add($title,0,0);$layout.Controls.Add($stage,0,1);$layout.Controls.Add($bar,0,2)
    $layout.Controls.Add($count,0,3);$layout.Controls.Add($file,0,4);$layout.Controls.Add($queue,0,5)
    $layout.Controls.Add($details,0,6);$layout.Controls.Add($buttons,0,7)
    $popup.Controls.Add($layout)
    $state=[pscustomobject]@{
        Window=$popup;Owner=$Owner;OwnerEnabled=$true;Locked=$false;Running=$false;Clock=$null;JobId=''
        Stage=$stage;Bar=$bar;Count=$count;File=$file;Queue=$queue;Details=$details;Title=$title
        Close=$close;Add=$add;Log=$log;Batch=0;BatchFailed=$false;Summaries=[Collections.Generic.List[string]]::new()
        LastCurrent=0;LastTotal=0;Documents=0;Drawings=0;ConvertedHancom=0;NeedsPdf=0;Failures=0
    }
    $popup.Tag=$state
    $popup.Add_FormClosing({
        param($sender,$e)
        if($sender.Tag.Running -and $e.CloseReason -eq 'UserClosing'){$e.Cancel=$true}
    })
    $popup.Add_FormClosed({
        param($sender,$e)
        AIN-Unlock $sender.Tag
        if($script:artIntakeProgress -and [object]::ReferenceEquals($script:artIntakeProgress.Window,$sender)){$script:artIntakeProgress=$null}
    })
    $close.Add_Click({param($sender,$e);$dialog=$sender.FindForm();if(!$dialog.Tag.Running){$dialog.Close()}})
    $log.Add_Click({param($sender,$e);Show-ArtCraftDiagnostics ($sender.FindForm())})
    $add.Add_Click({param($sender,$e);if($sender.FindForm().Tag.Running){Show-ArtCraftAttachmentPicker}})
    foreach($target in @($popup,$layout,$title,$stage,$bar,$count,$file,$queue,$details,$buttons,$add,$log)){
        $target.AllowDrop=$true
        $effect={
            param($sender,$e)
            $e.Effect=[Windows.Forms.DragDropEffects]::None
            $dialog=$sender.FindForm()
            if($dialog -and $dialog.Tag.Running -and $script:job -and $script:job.Kind -ceq 'LocalIntake' -and
               $e.Data -and $e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)){
                $e.Effect=[Windows.Forms.DragDropEffects]::Copy
            }
        }
        $target.Add_DragEnter($effect);$target.Add_DragOver($effect)
        $target.Add_DragDrop({
            param($sender,$e)
            $dialog=$sender.FindForm()
            if($dialog -and $dialog.Tag.Running -and $script:job -and $script:job.Kind -ceq 'LocalIntake' -and
               $e.Data -and $e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)){
                Start-ArtCraftIntakeUI ([string[]]$e.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
            }
        })
    }
    $state
}
function AIN-UseJob($Owner,$Job){
    if(!$Job -or $Job.Kind -cne 'LocalIntake' -or !$Owner -or $Owner.IsDisposed -or !$Owner.Visible){return}
    $ui=$script:artIntakeProgress
    if(!$ui -or $ui.Window.IsDisposed){
        $ui=AIN-Create $Owner
        $script:artIntakeProgress=$ui
    }
    $first=-not $ui.Running
    if($first){
        $ui.Summaries.Clear();$ui.Batch=0;$ui.BatchFailed=$false
        $ui.Documents=0;$ui.Drawings=0;$ui.ConvertedHancom=0;$ui.NeedsPdf=0;$ui.Failures=0
        $ui.Clock=[Diagnostics.Stopwatch]::StartNew()
        $ui.Title.Text='파일 일괄등록'
        $ui.Details.Text='등록 중에는 공사 편집이 잠깁니다. 원본 파일은 변경하지 않아요.'
    }
    if($first -or $ui.JobId -cne $Job.DiagId){$ui.Batch++;$ui.JobId=$Job.DiagId}
    $ui.Running=$true
    $ui.Close.Enabled=$false;$ui.Add.Enabled=$true;$ui.Add.Visible=$true
    $ui.Bar.Style='Marquee';$ui.Bar.Value=0
    $ui.LastCurrent=0;$ui.LastTotal=0
    $ui.Count.Text='처리 대상 확인 중'
    $ui.Stage.Text=if($ui.Batch -eq 1){'첨부 목록을 확인하는 중…'}else{'대기 목록을 이어서 등록하는 중…'}
    $ui.File.Text=''
    $ui.Queue.Text='이 창에 파일을 더 끌어놓으면 같은 공사에 대기합니다.'
    $projectName=AIN-SafeLine ([string]$Job.Context.Project.Name) 64
    $ui.Window.Text=if($projectName){'파일 일괄등록 · '+$projectName}else{'파일 일괄등록'}
    try{
        if(!$ui.Window.Visible){$ui.Window.Show($Owner)}
        if(!$ui.Locked){
            $ui.OwnerEnabled=$Owner.Enabled
            $ui.Locked=$true
            $Owner.Enabled=$false
        }
        $ui.Window.Activate()
    }catch{
        $ui.Running=$false
        AIN-Unlock $ui
        if(!$ui.Window.IsDisposed){$ui.Window.Dispose()}
        if($script:artIntakeProgress -and [object]::ReferenceEquals($script:artIntakeProgress,$ui)){$script:artIntakeProgress=$null}
        throw
    }
}
function AIN-Render($Job,[int]$Queued,[int]$Limit){
    $ui=$script:artIntakeProgress
    if(!$ui -or !$ui.Running -or $ui.Window.IsDisposed -or $ui.JobId -cne $Job.DiagId){return}
    $snap=$Job.Progress.Attachment
    $cur=0;$total=0;$processed=0;$known=$false;$registered=0;$failedCount=0
    $stage='첨부 목록 확인 중'
    if($snap){
        $known=$true
        $cur=[Math]::Max(0,[int]$snap.Current);$total=[Math]::Max(0,[int]$snap.Total)
        $processed=[Math]::Max(0,[int]$snap.Processed)
        $registered=[Math]::Max(0,[int]$snap.Registered);$failedCount=[Math]::Max(0,[int]$snap.Failed)
        $stage=switch -Exact ([string]$snap.Stage){
            'convert' {'한글 파일을 PDF로 변환하는 중'}
            'register' {'파일 분류·등록 중'}
            'finalize' {'등록 결과를 저장하는 중'}
            default {'첨부 목록 확인 중'}
        }
        $name=AIN-SafeLine ([string]$snap.File) 110
        $detail=AIN-SafeLine ([string]$snap.Detail) 130
        $ui.File.Text=(@($name,$detail)|Where-Object {$_}) -join '  ·  '
    }elseif([string]$Job.Progress.Label -match '· ([0-9]{1,4})/([0-9]{1,4})$'){
        $cur=[int]$Matches[1];$total=[int]$Matches[2];$processed=[Math]::Max(0,$cur-1)
        $stage=if($Job.Progress.Label -like '*PDF*'){'한글 파일을 PDF로 변환하는 중'}else{'파일 분류·등록 중'}
    }else{
        $label=AIN-SafeLine ([string]$Job.Progress.Label) 90
        if($label -like '첨부*'){$stage=$label}
    }
    if($total -gt 0){
        $ui.LastCurrent=$cur;$ui.LastTotal=$total
        $ui.Bar.Style='Continuous'
        $ui.Bar.Maximum=$total
        $ui.Bar.Value=[Math]::Max(0,[Math]::Min($total,$processed))
        $ui.Count.Text=('{0}번째 묶음 · {1}/{2}개 처리 · 경과 {3:hh\:mm\:ss}' -f $ui.Batch,$ui.Bar.Value,$total,$ui.Clock.Elapsed)
        if($known){$ui.Count.Text+=(' · 등록 처리 {0}개 · 제외/실패 {1}개' -f $registered,$failedCount)}
        if($snap -and ([int]$snap.Converted -gt 0)){$ui.Count.Text+=' · PDF 변환 '+[int]$snap.Converted+'개'}
        if($cur -gt $processed -and $cur -le $total){$stage+=(' ({0}/{1}개째)' -f $cur,$total)}
    }else{
        $ui.Bar.Style='Marquee'
        $ui.Count.Text=('{0}번째 묶음 · 경과 {1:hh\:mm\:ss}' -f $ui.Batch,$ui.Clock.Elapsed)
    }
    $ui.Stage.Text=$stage
    $notice=AIN-SafeLine ([string]$Job.IntakeQueueNotice) 180
    $ui.Queue.Text=if($notice){$notice}elseif($Queued -gt 0){('추가 대기 {0}/{1}개 · 이번 묶음 뒤 순서대로 등록합니다.' -f $Queued,$Limit)}else{'이 창에 파일을 더 끌어놓으면 같은 공사에 대기합니다.'}
    if(($Job.Clock.ElapsedMilliseconds-$Job.PhaseAt) -ge 45000){
        $ui.Stage.Text+=' · 오래 걸리고 있어요. 자세히 보기를 확인하세요.'
    }
}
function AIN-Summary([string]$Message,$HancomNeedsPdf=$null,$Stats=$null,[switch]$Failure,$PdfOversize=$null){
    $ui=$script:artIntakeProgress
    if(!$ui -or !$ui.Running -or $ui.Window.IsDisposed){return}
    $s=('묶음 {0} · {1}' -f $ui.Batch,(AIN-SafeLine $Message 330))
    $warn=@($HancomNeedsPdf|Where-Object {$_})
    if($warn.Count){
        $s+=[Environment]::NewLine+'아래 한글 파일을 PDF로 저장한 뒤 다시 첨부하세요. 해당 파일은 자료 목록에 올리지 않았어요.'
        foreach($item in $warn){
            $name=AIN-SafeLine ([string]$item.Name) 120
            $reason=AIN-SafeLine ([string]$item.Reason) 140
            $s+=[Environment]::NewLine+'  - '+$name+$(if($reason){' · '+$reason}else{''})
        }
    }
    if($PdfOversize){
        $s+=[Environment]::NewLine+('첨부 한도({0}MiB)를 넘는 PDF는 등록하지 않았어요. 나눠서 다시 첨부해 주세요.' -f ((Get-ArtCraftPdfFileLimit)/1MB))
        foreach($name in $PdfOversize){$s+=[Environment]::NewLine+'  - '+(AIN-SafeLine ([string]$name) 120)}
        if($Stats.PdfOversize -gt @($PdfOversize).Count){$s+=[Environment]::NewLine+'  외 '+($Stats.PdfOversize-@($PdfOversize).Count)+'개'}
    }
    if($Stats){
        $ui.Documents+=[int]$Stats.Documents;$ui.Drawings+=[int]$Stats.Drawings
        $ui.ConvertedHancom+=[int]$Stats.ConvertedHancom;$ui.NeedsPdf+=[int]$Stats.HancomNeedsPdf;$ui.Failures+=[int]$Stats.Failed
    }
    if($Failure -or $warn.Count -or $ui.NeedsPdf){$ui.BatchFailed=$true}
    if($ui.Summaries.Count -ge 25){$ui.Summaries.RemoveAt(0)}
    $ui.Summaries.Add($s)
    $all=($ui.Summaries -join ([Environment]::NewLine+[Environment]::NewLine))
    if($ui.Batch -gt 25){$all='최근 25개 묶음을 표시합니다.'+[Environment]::NewLine+[Environment]::NewLine+$all}
    $ui.Details.Text=$all
}
function AIN-Finish {
    $ui=$script:artIntakeProgress
    if(!$ui -or !$ui.Running){return}
    $ui.Running=$false
    if($ui.Clock){$ui.Clock.Stop()}
    try{
        if($ui.Window.IsDisposed){return}
        $ui.Title.Text=if($ui.BatchFailed){'일괄등록 종료 · 확인 필요'}else{'일괄등록 완료'}
        $ui.Stage.Text=('{0}개 묶음 · 전체 경과 {1:hh\:mm\:ss}' -f $ui.Batch,$ui.Clock.Elapsed)
        $ui.Bar.Style='Continuous'
        if(!$ui.BatchFailed){
            if($ui.Bar.Maximum -lt 1){$ui.Bar.Maximum=1}
            $ui.Bar.Value=$ui.Bar.Maximum
        }
        $summary=('자료 {0}개 · CAD 도면 {1}개' -f $ui.Documents,$ui.Drawings)
        if($ui.ConvertedHancom){$summary+=' · 한글→PDF '+$ui.ConvertedHancom+'개'}
        if($ui.NeedsPdf){$summary+=' · 직접 변환 '+$ui.NeedsPdf+'개'}
        if($ui.Failures){$summary+=' · 등록 실패 '+$ui.Failures+'개'}
        $ui.Count.Text=$summary
        $ui.File.Text='';$ui.Queue.Text='공사 편집 잠금이 해제됐어요.'
        $ui.Close.Enabled=$true;$ui.Add.Visible=$false
    }finally{AIN-Unlock $ui}
}
