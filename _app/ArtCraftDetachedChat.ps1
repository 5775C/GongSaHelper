#Requires -Version 5.1
function CD-Owner {
    if($script:detachedChat -and !$script:detachedChat.IsDisposed){return $script:detachedChat}
    return $f
}
function CD-UpdateTitle {
    $w=$script:detachedChat
    if($w -and !$w.IsDisposed){
        $w.Text=$script:artCraftWindowTitle+' · 대화'+$(if($script:managedProject){' · '+$script:managedProject.Name})
    }
}
function CD-Focus {
    $w=$script:detachedChat
    if(!$w -or $w.IsDisposed){return $false}
    if($w.WindowState -eq 'Minimized'){$w.WindowState='Normal'}
    if($f.TopMost -and !$w.TopMost){$w.Tag.RaisedForPinnedMain=$true;$w.TopMost=$true}
    $zone=AZ-GetOpenZone 'Chat';if($zone){CD-ApplyZone $w $zone}
    $w.BringToFront();$w.Activate();[void]$q.Focus()
    return $true
}
function CD-ApplyZone($Window,[Drawing.Rectangle]$Zone) {
    if(!$Window -or $Window.IsDisposed -or $Zone.Width -lt 420 -or $Zone.Height -lt 360){return}
    if($Window.Tag.Full){Set-AnswerFullscreen $Window $false}
    if(!$script:azChatBefore -or ![object]::ReferenceEquals($script:azChatBefore.Window,$Window)){
        $old=if($Window.WindowState -eq 'Normal'){$Window.Bounds}else{$Window.RestoreBounds}
        $oldState=if($Window.WindowState -eq 'Minimized'){'Normal'}else{$Window.WindowState}
        $script:azChatBefore=[pscustomobject]@{Window=$Window;Bounds=$old;State=$oldState}
    }
    $Window.WindowState='Normal'
    $Window.Bounds=$Zone
}
function CD-RestoreZone {
    $old=$script:azChatBefore;$script:azChatBefore=$null
    if(!$old -or !$old.Window -or $old.Window.IsDisposed -or ![object]::ReferenceEquals($old.Window,$script:detachedChat)){return}
    if($old.Window.Tag.Full){Set-AnswerFullscreen $old.Window $false}
    $old.Window.WindowState='Normal'
    if(@(AZ-Screens|Where-Object {$_.Work.IntersectsWith($old.Bounds)}).Count){$old.Window.Bounds=$old.Bounds}
    $old.Window.WindowState=$old.State
}
function CD-ClearMentionOverlay {
    if(!$script:amInputs -or !$q){return}
    $entry=$script:amInputs[$q]
    if(!$entry){return}
    $entry.Timer.Stop()
    AM-Hide $entry
    if($entry.List){
        $entry.List.Dispose()
        $entry.List=$null
    }
}
function CD-Return($Window) {
    if(![object]::ReferenceEquals($script:detachedChat,$Window)){return}
    $state=$Window.Tag
    CD-ClearMentionOverlay
    $script:detachedChat=$null
    if($script:azChatBefore -and [object]::ReferenceEquals($script:azChatBefore.Window,$Window)){$script:azChatBefore=$null}
    if(!$chat.IsDisposed){$state.Shell.Controls.Remove($chat)}
    if($state.Hint -and !$state.Hint.IsDisposed){$state.Hint.Dispose()}
    if(!$script:detachedChatExiting -and !$chatPage.IsDisposed){
        $chatPage.Controls.Add($chat)
        $chat.Dock='Fill'
        if($script:mrExpandAnswer){$script:mrExpandAnswer.Text='대화를 새 창으로'}
        Set-QfLayout
        $q.Select($state.LastStart,$state.LastLength)
        if($tabs.SelectedTab -eq $chatPage){$q.Focus()}
    }elseif(!$chat.IsDisposed){
        $chat.Dispose()
    }
}
function CD-Exit {
    $script:detachedChatExiting=$true
    if($script:detachedChat -and !$script:detachedChat.IsDisposed){$script:detachedChat.Close()}
}
# Chat stays in the assistant unless the operator explicitly detaches it.
function CD-Present([switch]$MainNavigation) {
    if(!(Test-ArtCraftProjectAccess)){return}
    if($script:detachedChatExiting -or $f.IsDisposed -or $chatPage.IsDisposed){return}
    if($MainNavigation){
        $tabs.SelectedTab=$chatPage
        if($script:detachedChat -and !$script:detachedChat.IsDisposed){return}
    }elseif(CD-Focus){return}
    $tabs.SelectedTab=$chatPage
    [void]$q.Focus()
}
function CD-Dock {
    if($script:detachedChat -and !$script:detachedChat.IsDisposed){$script:detachedChat.Close()}
    CD-Present
}
function CD-Open {
    if(!(Test-ArtCraftProjectAccess)){return}
    if(CD-Focus){return}
    if($f.IsDisposed -or $chatPage.IsDisposed){return}
    $win=[Windows.Forms.Form]::new()
    $win.Name='ArtCraftDetachedConversation';$win.StartPosition='Manual'
    $win.Font=$f.Font;$win.KeyPreview=$true;$win.ShowInTaskbar=$true
    $win.FormBorderStyle='Sizable';$win.MinimumSize=[Drawing.Size]::new(420,360)
    $win.BackColor=$chatPage.BackColor
    $wa=[Windows.Forms.Screen]::FromControl($f).WorkingArea
    $width=[Math]::Min(1000,[Math]::Max(420,$wa.Width-28))
    $height=[Math]::Min(790,[Math]::Max(360,$wa.Height-28))
    $win.SetBounds(($wa.Left+[int](($wa.Width-$width)/2)),($wa.Top+[int](($wa.Height-$height)/2)),$width,$height)
    $layout=[Windows.Forms.TableLayoutPanel]::new()
    $layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=2
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',42))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    $win.Controls.Add($layout)
    $bar=[Windows.Forms.FlowLayoutPanel]::new()
    $bar.Dock='Fill';$bar.WrapContents=$false;$bar.AutoScroll=$true
    $layout.Controls.Add($bar,0,0)
    $threads=Add-Button $bar '대화 목록';$threads.Add_Click({Open-ArtCraftThreadPicker})
    $new=Add-Button $bar '새 대화';$new.Add_Click({Start-ArtCraftNewChat})
    $chatExport=Add-Button $bar '내보내기…';$chatExport.Name='ArtCraftDetachedChatExport';$chatExport.Add_Click({Open-ArtCraftChatExport})
    $back=Add-Button $bar '본창으로 돌아가기';$back.Add_Click({CD-Dock})
    $full=Add-Button $bar '전체화면 (F11)'
    $full.Add_Click({param($sender,$evt);$w=$sender.FindForm();Set-AnswerFullscreen $w (-not $w.Tag.Full)})
    $win.Add_KeyDown({param($sender,$evt)
        if(!$evt.Handled -and $evt.Modifiers -eq [Windows.Forms.Keys]::Control -and $evt.KeyCode -in 'Q','F','T' -and (AR-RunShortcut ([string]$evt.KeyCode))){
            $evt.SuppressKeyPress=$true
            return
        }
        if($evt.KeyCode -eq 'F11' -or ($evt.KeyCode -eq 'Escape' -and $sender.Tag.Full)){
            $evt.SuppressKeyPress=$true;Set-AnswerFullscreen $sender (-not $sender.Tag.Full)
        }
    })
    $hint=[Windows.Forms.FlowLayoutPanel]::new()
    $hint.Dock='Fill';$hint.FlowDirection='TopDown';$hint.Padding=[Windows.Forms.Padding]::new(12);$hint.WrapContents=$false
    $hint.Name='ArtCraftDetachedChatHint'
    Add-Label $hint '대화가 별도 창에 열려 있어요.'
    $go=Add-Button $hint '대화 창 앞으로 가져오기';$go.Name='ArtCraftBringChatForward';Add-ArtCraftWindowAction $go ({CD-Focus|Out-Null})
    $join=Add-Button $hint '본창으로 다시 붙이기';$join.Name='ArtCraftRejoinChat';$join.Add_Click({CD-Dock})
    $win.Tag=[pscustomobject]@{Shell=$layout;Hint=$hint;Full=$false;FullButton=$full;PreviousState=$null;PreviousBounds=$null;LastStart=$q.SelectionStart;LastLength=$q.SelectionLength;RaisedForPinnedMain=$false}
    $win.Add_Deactivate({param($sender,$evt)
        if($sender.Tag.RaisedForPinnedMain){$sender.Tag.RaisedForPinnedMain=$false;$sender.TopMost=$false}
    })
    $win.Add_FormClosing({param($sender,$evt)
        $sender.Tag.LastStart=$q.SelectionStart;$sender.Tag.LastLength=$q.SelectionLength
        CD-Return $sender
    })
    try{
        CD-ClearMentionOverlay
        $script:detachedChat=$win
        $chatPage.Controls.Remove($chat)
        $chatPage.Controls.Add($hint)
        $layout.Controls.Add($chat,0,1)
        CD-UpdateTitle
        if($script:mrExpandAnswer){$script:mrExpandAnswer.Text='대화 창으로 이동'}
        $zone=AZ-GetOpenZone 'Chat';if($zone){CD-ApplyZone $win $zone}
        $win.Show()
        if($zone){CD-ApplyZone $win $zone}
        $q.Select($win.Tag.LastStart,$win.Tag.LastLength);$q.Focus()
    }catch{
        CD-Return $win
        $win.Dispose()
        Set-Status '대화를 새 창으로 열지 못했어요. 대화는 본창에 그대로 있습니다.'
    }
}
