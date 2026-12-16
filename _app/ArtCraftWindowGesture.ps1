#Requires -Version 5.1
# For explicit viewer/preview buttons. Mouse down alone never opens a window.
function Add-ArtCraftWindowAction($Button,[scriptblock]$Handler){
    $state=[pscustomobject]@{Handler=$Handler;Last=-1L;X=0;Y=0;Pressed=$false}
    if($Button -is [Windows.Forms.ToolStripButton]){
        $Button.DoubleClickEnabled=$true
        $Button.ToolTipText=(Format-ArtCraftToolTip $($Button.Text+' (더블클릭)'))
        $Button.Add_DoubleClick($Handler)
        return
    }
    $hint=[Windows.Forms.ToolTip]::new();$hint.SetToolTip($Button,(Format-ArtCraftToolTip ('더블클릭 또는 Enter')))
    $Button.AccessibleDescription='더블클릭 또는 Enter로 엽니다.'
    $Button.Add_Disposed({$hint.Dispose()}.GetNewClosure())
    $Button.Add_MouseDown({
        param($sender,$e)
        $state.Pressed=$e.Button -eq [Windows.Forms.MouseButtons]::Left
    }.GetNewClosure())
    $Button.Add_MouseUp({
        param($sender,$e)
        if(!$state.Pressed -or $e.Button -ne [Windows.Forms.MouseButtons]::Left -or !$sender.ClientRectangle.Contains($e.Location)){
            $state.Pressed=$false;$state.Last=-1L;return
        }
        $state.Pressed=$false
        $now=[Diagnostics.Stopwatch]::GetTimestamp()
        $age=if($state.Last -lt 0){[double]::PositiveInfinity}else{($now-$state.Last)*1000.0/[Diagnostics.Stopwatch]::Frequency}
        $size=[Windows.Forms.SystemInformation]::DoubleClickSize
        if($age -le [Windows.Forms.SystemInformation]::DoubleClickTime -and
            [Math]::Abs($state.X-$e.X) -le [Math]::Max(1,$size.Width/2) -and
            [Math]::Abs($state.Y-$e.Y) -le [Math]::Max(1,$size.Height/2)){
            $state.Last=-1L
            & $state.Handler $sender $e
        }else{$state.Last=$now;$state.X=$e.X;$state.Y=$e.Y}
    }.GetNewClosure())
    $Button.Add_Leave({$state.Last=-1L;$state.Pressed=$false}.GetNewClosure())
    $Button.Add_KeyDown({
        param($sender,$e)
        if($e.KeyCode -in [Windows.Forms.Keys]::Enter,[Windows.Forms.Keys]::Space -and $e.Modifiers -eq [Windows.Forms.Keys]::None){
            $e.SuppressKeyPress=$true;$state.Last=-1L;& $state.Handler $sender $e
        }
    }.GetNewClosure())
}
