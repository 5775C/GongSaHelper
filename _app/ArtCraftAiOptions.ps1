#Requires -Version 5.1
# Capability whitelist, not a guess based on arbitrary custom model names.
function AIO-Cap([string]$Route,[string]$Model){
    $m=$Model -creplace '-\d{4}-?\d{2}-?\d{2}$',''
    $levels=@();$fast=$false;$initial=''
    switch -CaseSensitive ($Route){
        {$_ -cin 'ApiKey','ChatGPTPlan'}{
            switch -CaseSensitive ($m){
                'gpt-6.3-astra' {$levels=@('low','medium','high','xhigh','max');$initial='xhigh';$fast=$Route -ceq 'ApiKey'}
                'gpt-6.2-astra' {$levels=@('low','medium','high');$initial='high';$fast=$Route -ceq 'ApiKey'}
                'gpt-6.2-sol' {$levels=@('low','medium','high');$initial='high';$fast=$Route -ceq 'ApiKey'}
            }
        }
        'Gemini'{
            if($m -ceq 'gemini-4-neon'){$levels=@('low','medium','high','xhigh');$initial='xhigh'}
            elseif($m -ceq 'gemini-4-carbon'){$levels=@('low','medium','high');$initial='high'}
            # Priority is documented for Interactions, not enabled on this GenerateContent transport.
        }
        'Claude'{
            if($m -cin 'claude-opus-5-5','claude-sonnet-5-5'){
                $levels=@('low','medium','high','xhigh','max');$initial='xhigh';$fast=$m -ceq 'claude-opus-5-5'
            }
        }
    }
    [pscustomobject]@{Levels=$levels;Initial=$initial;Fast=$fast}
}
function AIO-Resolve([string]$Route,[string]$Model,$Choice,[switch]$Initial){
    $cap=AIO-Cap $Route $Model
    $same=($Choice -and $Choice.Route -ceq $Route -and $Choice.Model -ceq $Model)
    $effort=if($same){[string]$Choice.Effort}elseif($Initial){$cap.Initial}else{''}
    if($effort -and $cap.Levels -cnotcontains $effort){throw '선택한 모델에서 지원하지 않는 추론 강도입니다.'}
    # Ignore a stale Fast choice on the account route without losing its reasoning selection.
    $fast=($Route -cne 'ChatGPTPlan' -and $same -and [bool]$Choice.Fast)
    if($fast -and !$cap.Fast){throw '이 연결이나 모델은 빠른 처리를 지원하지 않습니다.'}
    [pscustomobject]@{Route=$Route;Model=$Model;Effort=[string]$effort;Fast=[bool]$fast}
}
function AIO-Apply([string]$Payload,[string]$Route,$Choice,[switch]$Initial){
    if(!$Choice -and !$Initial){return $Payload}
    $packet=$Payload|ConvertFrom-Json -ErrorAction Stop
    $c=AIO-Resolve $Route ([string]$packet.model) $Choice -Initial:$Initial
    if(!$c.Effort -and !$c.Fast){return $Payload}
    if($c.Effort){$packet|Add-Member NoteProperty reasoning ([ordered]@{effort=$c.Effort}) -Force}
    if($c.Fast){$packet|Add-Member NoteProperty service_tier 'fast' -Force}
    $packet|ConvertTo-Json -Depth 55 -Compress
}
function AIO-Quote($Estimate,$Choice){
    if(!$Estimate -or $Choice.Route -ceq 'ChatGPTPlan'){return $Estimate}
    ACQ-ScaleForecast $Estimate $(if($Choice.Fast){2d}else{1d})
}
function AIO-Notice($Choice){
    if(!$Choice){return ''}
    $parts=@()
    if($Choice.Effort){$parts+='추론 '+$Choice.Effort+' · 토큰·시간 변동분 미반영'}
    if($Choice.Fast){
        if($Choice.Route -cne 'ChatGPTPlan'){$parts+='유료 빠른 처리 · 동일 토큰 기준 단가 2배'}
    }
    $parts -join ' / '
}
function AIO-EffortTip([string]$Level,[string]$Route){
    $meter=if($Route -ceq 'ChatGPTPlan'){'API 요금 대신 계정 사용량이 달라질 수 있습니다.'}else{'토큰 단가는 그대로이고, 추론 토큰 수에 따라 실제 요금이 달라집니다.'}
    switch -CaseSensitive ($Level){
        '' {'요청에 추론 강도를 보내지 않습니다. 서비스의 모델 기본값을 사용합니다.'}
        low {'단순 확인에 적합. 보통 대기와 토큰 사용이 줄지만 여러 자료의 교차 검토에는 덜 적합할 수 있습니다. '+$meter}
        medium {'속도와 검토 깊이의 중간 수준. 실제 대기 시간과 사용량은 질문에 따라 다릅니다. '+$meter}
        high {'복합 비교에 적합. 대기와 추론 토큰이 늘 수 있습니다. '+$meter}
        xhigh {'여러 원문을 대조하는 어려운 검토용. 대기와 추론 토큰이 크게 늘 수 있으며, 고정 비용 배율은 없습니다. '+$meter}
        max {'가장 깊은 검토용. 대기와 토큰 사용이 가장 클 수 있으나 결과 개선이나 요금 상한을 보장하지 않습니다. '+$meter}
    }
}

function AIO-InlineNew([string]$Name,[scriptblock]$Changed){
    $panel=[Windows.Forms.FlowLayoutPanel]::new()
    $panel.Name=$Name;$panel.AutoSize=$true;$panel.AutoSizeMode='GrowAndShrink';$panel.WrapContents=$false
    $panel.Margin=[Windows.Forms.Padding]::Empty
    $tip=[Windows.Forms.ToolTip]::new();$tip.AutoPopDelay=15000;$tip.ShowAlways=$true
    $label=[Windows.Forms.Label]::new();$label.Name=$Name+'EffortLabel';$label.Text='추론: 기본값'
    $label.AutoEllipsis=$true;$label.TextAlign='MiddleLeft'
    $label.Size=[Drawing.Size]::new(92,24);$label.Margin=[Windows.Forms.Padding]::new(0,1,0,0)
    $slider=[Windows.Forms.TrackBar]::new();$slider.Name=$Name+'Effort';$slider.AccessibleName='추론 강도'
    $slider.AutoSize=$false;$slider.Size=[Drawing.Size]::new(94,25);$slider.Margin=[Windows.Forms.Padding]::Empty
    $slider.TickStyle='BottomRight';$slider.Minimum=0;$slider.Maximum=0;$slider.SmallChange=1;$slider.LargeChange=1
    $fast=[Windows.Forms.CheckBox]::new();$fast.Name=$Name+'Fast';$fast.Text='Fast'
    $fast.AccessibleName='빠른 처리 (Fast)';$fast.AutoSize=$true;$fast.Margin=[Windows.Forms.Padding]::new(6,4,0,0)
    $panel.Controls.AddRange([Windows.Forms.Control[]]@($label,$slider,$fast))
    $ui=@{Panel=$panel;Label=$label;Slider=$slider;Fast=$fast;Tip=$tip;Changed=$Changed;Sync=$false;Options=@('');CanFast=$false;CanEffort=$false;Route='';Model=''}
    $slider.Tag=$ui;$fast.Tag=$ui
    $slider.Add_ValueChanged({param($sender,$eventArgs) AIO-InlineCommit $sender.Tag})
    $fast.Add_CheckedChanged({param($sender,$eventArgs) AIO-InlineCommit $sender.Tag})
    $panel.Add_Disposed({$tip.Dispose()}.GetNewClosure())
    $ui
}
function AIO-InlineState([string]$Route,[string]$Model,$Selection,[switch]$Initial,[switch]$Unavailable){
    $cap=AIO-Cap $Route $Model
    $choice=AIO-Resolve $Route $Model $Selection -Initial:$Initial
    $options=@('')+@($cap.Levels)
    $pos=[Array]::IndexOf([object[]]$options,[object]$choice.Effort)
    [pscustomobject]@{Options=$options;Position=[Math]::Max(0,$pos);Choice=$choice
        CanEffort=[bool]($Route -and $Model -and !$Unavailable -and $cap.Levels.Count)
        CanFast=[bool]($Route -and $Model -and !$Unavailable -and $cap.Fast)}
}
function AIO-InlineRefresh($Ui,[string]$Route,[string]$Model,$Selection,[switch]$Initial,[switch]$Unavailable){
    if(!$Ui -or $Ui.Panel.IsDisposed){return}
    $state=AIO-InlineState $Route $Model $Selection -Initial:$Initial -Unavailable:$Unavailable
    $Ui.Sync=$true
    try{
        $Ui.Route=$Route;$Ui.Model=$Model;$Ui.Options=$state.Options
        $Ui.CanFast=$state.CanFast;$Ui.CanEffort=$state.CanEffort
        $Ui.Slider.Maximum=$state.Options.Count-1
        $Ui.Slider.Value=$state.Position
        $Ui.Slider.Enabled=$state.CanEffort
        $Ui.Fast.Visible=($Route -cne 'ChatGPTPlan')
        $Ui.Fast.Checked=$state.Choice.Fast
        $Ui.Fast.Enabled=$state.CanFast
        $level=if($state.Choice.Effort){$state.Choice.Effort}else{'기본값'}
        $Ui.Label.Text='추론: '+$level
        $effortHelp=if($Unavailable -or !$Route -or !$Model){'AI 연결과 모델을 선택하면 설정할 수 있어요.'}
            elseif(!$state.CanEffort){'이 모델은 별도 추론 강도를 지정할 수 없어요.'}
            else{(AIO-EffortTip $state.Choice.Effort $Route)+' 왼쪽 끝은 모델 기본값입니다. 방향키로도 바꿀 수 있어요.'}
        $Ui.Slider.AccessibleDescription=$Ui.Label.Text+'. '+$effortHelp
        $Ui.Tip.SetToolTip($Ui.Slider,(Format-ArtCraftToolTip ($effortHelp)));$Ui.Tip.SetToolTip($Ui.Label,(Format-ArtCraftToolTip ($effortHelp)))
        $fastHelp=if($Unavailable -or !$Route -or !$Model){'AI 연결과 모델을 선택하면 설정할 수 있어요.'}
            elseif(!$state.CanFast){'현재 연결과 모델에 Fast를 적용할 수 없어요.'}
            else{'서버 응답이 빨라질 수 있어요. 동일 토큰 기준 단가는 2배이며 로컬 처리 시간은 바뀌지 않아요.'}
        $Ui.Fast.AccessibleDescription=$fastHelp;$Ui.Tip.SetToolTip($Ui.Fast,(Format-ArtCraftToolTip ($fastHelp)))
    }finally{$Ui.Sync=$false}
}
function AIO-InlineCommit($Ui){
    if(!$Ui -or $Ui.Sync -or !$Ui.Route -or !$Ui.Model -or (!$Ui.CanEffort -and !$Ui.CanFast)){return}
    $next=AIO-Resolve $Ui.Route $Ui.Model ([pscustomobject]@{Route=$Ui.Route;Model=$Ui.Model
        Effort=[string]$Ui.Options[$Ui.Slider.Value];Fast=($Ui.CanFast -and $Ui.Fast.Checked)})
    & $Ui.Changed $next
}
