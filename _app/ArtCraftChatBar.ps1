#Requires -Version 5.1
# Inline selection belongs to this chat UI, never to the persisted review settings.
function IC-Position {
    $u=$script:ic
    if(!$u -or $u.Layout -or $u.Panel.IsDisposed){return}
    $u.Layout=$true
    try{
        $p=$u.Panel;$w=$p.ClientSize.Width
        if($w -lt 40){return}
        $gap=[Math]::Max(4,[int]($p.Font.Height/3))
        $u.Route.ItemHeight=[Math]::Max(12,$u.Model.Height-6)
        $height=[Math]::Max($u.Route.Height,$u.Model.Height)
        $measure={param($text) [Windows.Forms.TextRenderer]::MeasureText($text,$p.Font).Width+28}
        $rw=& $measure 'ChatGPT 계정'
        $mw=& $measure 'claude-sonnet-5-5'
        $cw=if($u.Box){& $measure $(if($u.Box -eq $claudeCache){'Claude 캐시 1시간'}else{'캐시 12시간'})}else{0}
        $options=$u.Inline.Panel
        $preferred=$options.GetPreferredSize([Drawing.Size]::Empty)
        $rowHeight=[Math]::Max($height,$preferred.Height)
        $mw=[Math]::Min(($mw+28),$w)
        $x=0;$y=1
        foreach($part in @(@{Control=$u.Route;Width=[Math]::Min($rw,$w)},
                            @{Control=$u.Model;Width=$mw},
                            @{Control=$options;Width=$preferred.Width},
                            @{Control=$u.Box;Width=$cw})){
            if(!$part.Control -or !$part.Width){continue}
            $width=[Math]::Min($part.Width,$w)
            if($x -gt 0 -and $x+$width -gt $w){$x=0;$y+=$rowHeight+$gap}
            $control=$part.Control
            $control.SetBounds($x,($y+[int](($rowHeight-$control.Height)/2)),$width,$control.Height)
            $x+=$width+$gap
        }
        $u.Model.DropDownWidth=[Math]::Max($u.Model.Width,($mw*2))
        $u.Route.DropDownWidth=[Math]::Max($u.Route.Width,($rw+100))
        $y+=$rowHeight+$gap
        if($u.Long){
            $h=$p.Font.Height+9
            $u.Consent.SetBounds(0,$y,$w,$h)
            $y+=$h
        }
        $line=[Math]::Max($u.Cost.Font.Height,$p.Font.Height)+5
        $size=[Windows.Forms.TextRenderer]::MeasureText($u.Cost.Text,$u.Cost.Font).Width+12
        if($size -gt $w){
            $limits=[Drawing.Size]::new($w,0)
            $line=[Math]::Max($line,[Windows.Forms.TextRenderer]::MeasureText($u.Cost.Text,$u.Cost.Font,$limits,[Windows.Forms.TextFormatFlags]::WordBreak).Height+5)
        }
        $u.Cost.SetBounds(0,$y,[Math]::Min($w,$size),$line)
        $space=($w-$size -gt (& $measure $mentionHint.Text))
        if(!$space){$y+=$line;$size=0}
        $mentionHint.SetBounds($size,$y,($w-$size),$line)
        $need=$y+$line+3
        if($chat.RowStyles[5].Height -ne $need){
            $chat.RowStyles[5].Height=$need
            if($p.IsHandleCreated -and !$u.Pending){
                $u.Pending=$true
                [void]$p.BeginInvoke([Action]{
                    $script:ic.Pending=$false
                    if(!$script:ic.Panel.IsDisposed){$chat.PerformLayout();IC-Position}
                })
            }
        }
    }finally{$u.Layout=$false}
}
function IC-Quote {
    $u=$script:ic
    if(!$u -or $u.Sync -or $u.Panel.IsDisposed){return}
    $u.Timer.Stop()
    $route=$u.Route.SelectedItem.Value;$slug=[string]$u.Model.SelectedItem.Slug
    $u.Panel.Enabled=!$script:job
    $opts=AIO-Resolve $route $slug $u.AiOptions
    AIO-InlineRefresh $u.Inline $route $slug $opts -Unavailable:($workMode.Checked -or [bool]$script:job)
    $optText=if(!$workMode.Checked){AIO-Notice $opts}
    $u.Tip.SetToolTip($u.Model,(Format-ArtCraftToolTip ([string]$u.Model.SelectedItem.Label)))
    $hasRate=[bool]($slug -and (Get-ArtCraftApiRates $slug))
    $open=($route -ceq 'ApiKey' -and $hasRate -and (Test-ArtCraftCacheModel $slug))
    $native=($route -ceq 'Claude' -and $hasRate)
    $cacheChoice.Visible=$open;$cacheChoice.Enabled=$open
    $claudeCache.Visible=$native;$claudeCache.Enabled=$native
    $u.Box=if($native){$claudeCache}elseif($open){$cacheChoice}
    $u.Long=($open -and $cacheChoice.SelectedIndex -eq 1)
    $u.Consent.Visible=$u.Long
    if(!$u.Long){$u.Consent.Checked=$false}
    $u.Tip.SetToolTip($u.Consent,(Format-ArtCraftToolTip ($(if($u.Long){ACC-Notice $slug}else{''}))))
    $paint=$u.Paint
    & $paint $null ''
    $msg=''
    try{
        if($workMode.Checked){$u.Cost.Text='Work 인계 · API 전송 없음'}
        elseif(!$route){$u.Cost.Text='사용할 AI 연결을 선택하세요'}
        elseif(!$slug){$u.Cost.Text='모델을 선택하세요'}
        elseif($route -ceq 'ChatGPTPlan'){$u.Cost.Text='ChatGPT 계정 · Codex·Work 사용량 적용'}
        elseif(!$hasRate){$u.Cost.Text='예상 요금 미등록 · 유료 요청';$msg='서비스 제공자의 공식 요금표를 확인하세요. 예상액을 $0으로 처리하지 않습니다.'}
        else{
            $scopeNow=$u.Scope
            if(!$scopeNow -or $scopeNow.Key -cne (CE-Key)){$scopeNow=CE-Scope;$u.Scope=$scopeNow}
            $hist=@(PM-History $scopeNow $script:conversation $scopeNow.Case|Select-Object -Last 6)
            $count=$scopeNow.Documents.Count+$scopeNow.Drawings.Count
            $draft=$q.Text+[string]$prompt.Text+[string]$notes.Text
            $plan=ACQ-ChatWork $draft '' $null $hist $false $count
            $stats=if($script:icCostKey -ceq $scopeNow.Key -and !$scopeNow.Restricted){$script:icStats}
            $samples=0
            if(!$opts.Effort -and !$opts.Fast -and $stats -and $stats.N -gt 0){
                $samples=$stats.N
                $plan.Rounds=[int][Math]::Ceiling(($plan.Rounds+$stats.Calls/$samples)/2)
                $plan.PastIn=$stats.Input/$stats.Calls
                $plan.PastOut=$stats.Output/$stats.Calls
            }
            $ttl=if($native){@('','5m','1h')[$claudeCache.SelectedIndex]}else{''}
            $estimate=ACQ-ChatEstimate $slug $plan $u.Long $ttl
            $estimate=AIO-Quote $estimate $opts
            & $paint $estimate $(if($optText){'이번 질문 기준액 약'}else{'이번 질문 약'})
            $msg="문서 $($scopeNow.Documents.Count)개 · 도면 $($scopeNow.Drawings.Count)개 · 대화 $($hist.Count)회 · 공사 채팅 통계 $samples건"+[Environment]::NewLine+"색인 검색과 원문 발췌 등 약 $($plan.Rounds)회 호출 가정 · 할인 미반영 · 청구 상한 아님"
            if(Get-Command AFX-Note -ErrorAction SilentlyContinue){$msg+=[Environment]::NewLine+(AFX-Note)}
            if($ttl){$msg+=if($ttl -eq '5m'){' · 캐시 쓰기 1.25배'}else{' · 캐시 쓰기 2배'}}
        }
    }catch{$u.Cost.Text='예상 요금 계산 불가'}
    if($optText){$msg=($msg+[Environment]::NewLine+$optText).Trim();$u.Cost.Text+=' · '+$optText}
    $u.Cost.AccessibleDescription=$msg;$u.Tip.SetToolTip($u.Cost,(Format-ArtCraftToolTip ($msg)))
    IC-Position
}
function IC-Later {
    if($script:ic -and !$script:ic.Panel.IsDisposed){$script:ic.Timer.Stop();$script:ic.Timer.Start()}
}
function IC-PickModels([string]$Keep=''){
    $u=$script:ic;$item=$u.Route.SelectedItem
    $u.LastRoute=$item.Value
    $u.Model.Items.Clear()
    $u.Model.Enabled=[bool]($item.Ready -and $item.Models.Count)
    if(!$u.Model.Enabled){return}
    $u.Model.Items.AddRange([object[]]$item.Models)
    if(!$Keep -or $item.Models.Slug -cnotcontains $Keep){$Keep=$item.Default}
    $index=0
    for($i=0;$i -lt $item.Models.Count;$i++){
        if($item.Models[$i].Slug -ceq $Keep){$index=$i;break}
    }
    $u.Model.SelectedIndex=$index
}
function IC-Reset {
    $u=$script:ic
    $u.Consent.Checked=$false
    $u.AiOptions=$null
    ACC-SetChoice $cacheChoice 0
    $claudeCache.SelectedIndex=0
}
function IC-Refresh {
    $u=$script:ic
    if(!$u -or $u.Sync -or $u.Panel.IsDisposed){return}
    $u.Sync=$true
    try{
        $routes=@(AIC-Routes -Cached)
        $default=if($script:mpUi){$script:mpUi.Desired}elseif($provider.SelectedIndex -eq 1){'ApiKey'}else{'ChatGPTPlan'}
        $selected=$u.Route.SelectedItem
        $wanted=if($u.Custom -and $u.Default -ceq $default){$selected.Value}else{$default}
        if($u.Default -cne $default){$u.Custom=$false}
        $u.Default=$default
        $keep=if($selected.Value -ceq $wanted -and $u.Custom){$u.Model.SelectedItem.Slug}
        $before=$u.Model.SelectedItem.Slug
        $u.Route.Items.Clear();$u.Route.Tag.Last=-1
        $u.Route.Items.AddRange([object[]]$routes)
        for($i=0;$i -lt $routes.Count;$i++){
            if($routes[$i].Value -ceq $wanted -and $routes[$i].Ready){$u.Route.SelectedIndex=$i;break}
        }
        IC-PickModels $keep
        if($selected.Value -cne $u.Route.SelectedItem.Value -or $before -cne $u.Model.SelectedItem.Slug){IC-Reset}
    }finally{$u.Sync=$false}
    IC-Quote
}
function IC-Choice {
    $u=$script:ic
    $route=$u.Route.SelectedItem.Value;$slug=[string]$u.Model.SelectedItem.Slug
    if(!$route -or !$slug){throw '채팅 입력칸 위에서 등록된 AI 연결과 모델을 선택하세요.'}
    $valid=@(AIC-Routes|Where-Object {$_.Value -ceq $route -and $_.Ready -and $_.Models.Slug -ccontains $slug})
    if(!$valid.Count -or $slug -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$'){throw '선택한 연결과 모델을 확인할 수 없습니다. 계정·API 설정을 확인하세요.'}
    MP-Assert $route $slug
    if($route -cne 'ChatGPTPlan' -and !(Get-ArtCraftApiRates $slug)){
        $notice="선택한 모델($slug)의 요금을 이 앱에서 계산할 수 없습니다. 무료가 아니며 서비스 제공자가 사용량에 따라 청구할 수 있습니다. 공식 요금과 데이터 처리 조건을 확인했고 이번 질문 및 답변에 필요한 후속 요청을 보내시겠습니까?"
        $ok=[Windows.Forms.MessageBox]::Show($u.Panel.FindForm(),$notice,'API 요금 확인 필요',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning,[Windows.Forms.MessageBoxDefaultButton]::Button2)
        if($ok -ne [Windows.Forms.DialogResult]::Yes){throw '요금 미확인 모델의 전송을 취소했습니다.'}
    }
    if($route -ceq 'ApiKey' -and $cacheChoice.SelectedIndex -eq 1){
        if(!$u.Consent.Checked -or !(ACC-Notice $slug)){throw '입력칸 위에서 이번 질문의 12시간 캐시 요금에 동의하거나 30분을 선택하세요.'}
        $cacheChoice.Tag.ApprovedModel=$slug
    }
    $ttl=if($route -ceq 'Claude' -and (Get-ArtCraftApiRates $slug)){@('','5m','1h')[$claudeCache.SelectedIndex]}else{''}
    [pscustomobject]@{Route=$route;Slug=$slug;ClaudeTtl=$ttl;AiOptions=(AIO-Resolve $route $slug $u.AiOptions)}
}
function IC-Init {
    $panel=[Windows.Forms.Panel]::new();$panel.Name='ArtCraftChatModelBar';$panel.Dock='Fill';$panel.Margin=[Windows.Forms.Padding]::Empty
    $route=[Windows.Forms.ComboBox]::new();$route.Name='ArtCraftTaskAiRoute';$route.AccessibleName='채팅 AI 연결'
    $pick=[Windows.Forms.ComboBox]::new();$pick.Name='ArtCraftTaskAiModel';$pick.AccessibleName='채팅 모델'
    $inline=AIO-InlineNew 'ArtCraftChatAiOptions' {param($next) $script:ic.AiOptions=$next;IC-Quote}
    foreach($c in $route,$pick){$c.DropDownStyle='DropDownList';$c.DisplayMember='Label'}
    $consent=[Windows.Forms.CheckBox]::new();$consent.Text='이번 질문 12시간 캐시 쓰기 요금 동의';$consent.Name='ArtCraftCacheConsent'
    $cost=Make-Label ''; $cost.ForeColor=[Drawing.Color]::FromArgb(29,73,121)
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=280
    $tip=[Windows.Forms.ToolTip]::new();$tip.AutoPopDelay=15000
    $tip.SetToolTip($chatEvidence,(Format-ArtCraftToolTip (((CE-Guidance) -join [Environment]::NewLine))))
    $chat.SuspendLayout()
    try{
        $mentionHint.Dock='None';$mentionHint.TextAlign='MiddleRight'
        $panel.Controls.AddRange([Windows.Forms.Control[]]@($route,$pick,$inline.Panel,$cacheChoice,$claudeCache,$consent,$cost,$mentionHint))
        $chat.Controls.Add($panel,0,5)
        $script:ic=@{Panel=$panel;Route=$route;Model=$pick;Inline=$inline;AiOptions=$null;Consent=$consent;Cost=$cost;Paint=(ACQ-Bind $cost);Timer=$timer;Tip=$tip;Sync=$false;Custom=$false}
        MPU-Wire $route
        $route.Add_SelectedIndexChanged({
            $u=$script:ic
            if($u.Sync -or $u.Route.Tag.Changing -or $u.LastRoute -ceq $u.Route.SelectedItem.Value){return}
            $u.Sync=$true
            try{$u.Custom=$true;IC-PickModels;IC-Reset}finally{$u.Sync=$false}
            IC-Quote
        })
        $pick.Add_SelectedIndexChanged({if(!$script:ic.Sync){$script:ic.Custom=$true;IC-Reset;IC-Quote}})
        $cacheChoice.Add_SelectedIndexChanged({IC-Quote})
        $claudeCache.Add_SelectedIndexChanged({IC-Quote})
        $panel.Add_SizeChanged({IC-Position})
        $panel.Add_VisibleChanged({if($script:ic.Panel.Visible){IC-Refresh;Update-ArtCraftCostUI}})
        $timer.Add_Tick({IC-Quote})
        $panel.Add_Disposed({$script:ic.Timer.Dispose();$script:ic.Tip.Dispose()})
        foreach($box in $q,$notes,$prompt){$box.Add_TextChanged({IC-Later})}
        $workMode.Add_CheckedChanged({IC-Later})
        $accountModel.Add_SelectedIndexChanged({IC-Refresh})
        IC-Refresh
    }finally{$chat.ResumeLayout($true)}
}
