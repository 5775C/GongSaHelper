
function Revoke-ArtCraftCad {
    if(-not $script:agentBadge){return}
    $script:agentGeneration++
    $script:agentLease=$null
    if($script:agentRun){
        $script:agentRun.Cancel.Cancel()
        $script:agentBadge.Text='제어 회수 중'
    }else{$script:agentBadge.Text='직접 조작'}
}

function Initialize-ArtCraftCad {
    $script:agentGeneration=0
    $script:agentBadge=$script:artShell.AddStatus('직접 조작')
    # AI-driven unsolicited viewer movement is retired. Manual verified links do not use a lease.
    $script:agentLease=$null
    $script:agentTimer=New-Object Windows.Forms.Timer
    $script:agentTimer.Interval=120
    $script:agentTimer.Add_Tick({
        $job=$script:agentRun
        if(-not $job -or -not $job.Pending.IsCompleted){return}
        $script:agentTimer.Stop()
        $script:agentRun=$null
        try{
            $result=@($job.Pipe.EndInvoke($job.Pending))
            if($job.Cancel.IsCancellationRequested -or $job.Generation -ne $script:agentGeneration){
                $script:agentBadge.Text='직접 조작'
                Set-Status 'CAD 조작을 회수했습니다. 선택·확대 상태는 CADCraft에서 확인하세요.'
            }elseif($result -contains 'ARTCRAFT_CAD_VIEW_OK'){
                $script:agentBadge.Text='조회 맡김 · '+$script:agentLease.Name
                Set-Status 'CADCraft의 객체 선택·확대 응답을 확인했습니다.'
            }else{throw 'CAD_VIEW_NOT_CONFIRMED'}
        }catch{
            Revoke-ArtCraftCad
            Set-Status 'CAD 명령 결과를 확인하지 못했습니다. 화면과 현재 작업 사본을 확인하고 다시 검색하세요.'
        }finally{
            $job.Pipe.Dispose()
            $job.Cancel.Dispose()
        }
    })
    $f.Add_FormClosing({
        param($sender,$event)
        Revoke-ArtCraftCad
        if($script:agentRun){$event.Cancel=$true}
    })
    foreach($field in @($portField,$workingFolder)){
        $field.Add_TextChanged({Revoke-ArtCraftCad})
    }
}

function Request-ArtCraftCadView($Metadata,[string]$Text) {
    $lease=$script:agentLease
    if(-not $lease -or $script:agentRun -or $Metadata.AgentGeneration -ne $lease.Generation -or (Current-Case) -cne $lease.Case){return}
    if(-not [object]::ReferenceEquals($Metadata.Cad,$lease.Cad) -or -not [object]::ReferenceEquals($script:cadContext,$lease.Cad)){return}
    $action=[regex]::Matches($Text,'(?m)^\[\[CADVIEW:(C[A-F0-9]{10}-\d{1,2})\]\]\s*$')
    if($action.Count -ne 1){return}
    $id=$action[0].Groups[1].Value
    if(-not $lease.Cad.references.ContainsKey($id)){return}
    $pipe=[PowerShell]::Create()
    $cancel=New-Object Threading.CancellationTokenSource
    try{
        $null=$pipe.AddScript({
            param($AppDir,$Lease,$Id,$Cancel)
            $ErrorActionPreference='Stop'
            . (Join-Path $AppDir 'Bridge.ps1')
            . (Join-Path $AppDir 'WorkingCopy.ps1')
            $work=Get-CadWorkCopy -DrawingPath $Lease.Cad.work.DrawingPath -WorkRoot $Lease.Root
            if(-not $work -or $work.CurrentSha -cne $Lease.Cad.work.CurrentSha -or $work.SessionId -cne $Lease.Cad.work.SessionId){throw 'CAD_WORK_CHANGED'}
            Show-CraftReference $Lease.Cad $Id $Cancel
            'ARTCRAFT_CAD_VIEW_OK'
        }.ToString()).AddArgument($script:appDir).AddArgument($lease).AddArgument($id).AddArgument($cancel.Token)
        $pending=$pipe.BeginInvoke()
        $script:agentRun=[pscustomobject]@{Pipe=$pipe;Pending=$pending;Cancel=$cancel;Generation=$lease.Generation}
        $script:agentBadge.Text='위치로 이동 중 · '+$lease.Name
        $script:agentTimer.Start()
    }catch{
        $pipe.Dispose()
        $cancel.Dispose()
        Revoke-ArtCraftCad
        Set-Status 'CAD 명령을 시작하지 못했습니다.'
    }
}
