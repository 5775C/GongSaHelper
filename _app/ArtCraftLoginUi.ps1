function Open-ArtCraftLoginBrowser([string]$AuthorizationUrl){
    $u=[Uri]$AuthorizationUrl
    if($u.Scheme -cne 'https' -or $u.Host -cne 'auth.openai.com' -or $u.AbsolutePath -cne '/api/accounts/authorize'){throw 'CHATGPT_LOGIN_BROWSER_URL_INVALID'}
    Start-Process -FilePath $AuthorizationUrl -ErrorAction Stop
}
function Clear-ArtCraftLoginBrowserTicket {
    $ticket=$script:artLoginBrowserTicket
    $script:artLoginBrowserTicket=$null
    if($ticket -and $ticket.Timer){$ticket.Timer.Stop();$ticket.Timer.Dispose()}
}
function Queue-ArtCraftLoginBrowser($Attempt){
    Clear-ArtCraftLoginBrowserTicket
    $delay=[Windows.Forms.Timer]::new()
    $delay.Interval=90
    $script:artLoginBrowserTicket=[pscustomobject]@{Attempt=$Attempt;Timer=$delay;Deadline=[DateTime]::UtcNow.AddSeconds(15)}
    $delay.Add_Tick({
        param($sender,$evt)
        $t=$script:artLoginBrowserTicket
        if(!$t -or ![object]::ReferenceEquals($sender,$t.Timer)){return}
        if(!$script:job -or $script:job.Kind -cne 'PlanLogin' -or ![object]::ReferenceEquals($script:job.Attempt,$t.Attempt)){
            Clear-ArtCraftLoginBrowserTicket
            return
        }
        if(!$t.Attempt.WaitingForBrowser){
            if([DateTime]::UtcNow -gt $t.Deadline){
                $script:artLoginUiFailure='로그인 결과를 받을 준비를 시작하지 못했어요. 앱을 다시 연 뒤 새로 연결하세요.'
                Clear-ArtCraftLoginBrowserTicket
                $t.Attempt.Stop()
            }
            return
        }
        Clear-ArtCraftLoginBrowserTicket
        try{
            Open-ArtCraftLoginBrowser $t.Attempt.AuthorizationUrl
            MAC-Result Connect pending '브라우저에서 로그인과 동의를 마치세요.'
            $loginProbe.Enabled=$true
        }catch{
            $script:artLoginUiFailure='로그인 브라우저를 열지 못했어요. 기본 브라우저를 확인한 뒤 다시 연결하세요.'
            $t.Attempt.Stop()
        }
    })
    $delay.Start()
}

function Open-ArtCraftLoginProbe {
    $j=$script:job
    if(!$j -or $j.Kind -cne 'PlanLogin' -or !$j.Attempt.WaitingForBrowser){
        $settingsStatus.Text='진행 중인 로그인에서만 로컬 연결을 확인할 수 있어요.'
        return
    }
    $u=[Uri]$j.Attempt.ProbeUri
    if($u.Scheme -cne 'http' -or $u.Host -cne '127.0.0.1' -or $u.AbsolutePath -cne '/auth/check' -or $u.Query){throw 'LOGIN_PROBE_INVALID'}
    Start-Process -FilePath $u.AbsoluteUri -ErrorAction Stop
}
function Update-ArtCraftLoginTrace($J,[switch]$Complete) {
    if(!$J -or $J.Kind -cne 'PlanLogin' -or !$J.Attempt){return}
    $probe=if($J.Attempt.BrowserProbeSeen){'브라우저 로컬 확인: 성공'}else{'브라우저 로컬 확인: 미수신'}
    $callback=if($J.Attempt.CallbackSeen){'로그인 결과: 수신'}else{'로그인 결과: 미수신'}
    $stage=if($Complete){'종료'}elseif($J.Attempt.CallbackSeen){'연결 완료 처리 중'}elseif($J.Attempt.WaitingForBrowser){'브라우저 대기 중'}else{'시작 중'}
    $stepName=switch -CaseSensitive ($J.Attempt.Step){
        'registration' {'앱 등록'}; 'exchange' {'OpenAI 연결 응답'}; 'token' {'응답 형식'}
        'keys' {'OpenAI 검증 키'}; 'identity' {'계정 검증'}; 'permission' {'플랜 사용 권한'}
        'storage' {'이 PC에 저장'}; 'done' {'연결 저장 완료'}; default {'브라우저 결과 받기'}
    }
    $loginTrace.Text='이번 시도: '+$stage+' · '+$callback+' · 마지막 단계: '+$stepName+' · '+$probe
    if($Complete){$loginProbe.Enabled=$false}
}

function Show-ArtCraftLoginSuccessNotice($Owner){
    if(!$Owner -or $Owner.IsDisposed -or !$Owner.Visible){return}
    $Owner.Activate()
    $message='ChatGPT 계정이 연결됐어요.'+[Environment]::NewLine+[Environment]::NewLine+
        '브라우저에 127.0.0.1 페이지를 찾을 수 없다고 나와도, 이번 로그인 창은 닫아도 됩니다.'
    [void][Windows.Forms.MessageBox]::Show($Owner,$message,'ChatGPT 계정 연결 완료','OK','Information')
}
function Queue-ArtCraftLoginSuccessNotice($Owner,$Job,$Status){
    if(!$Owner -or $Owner.IsDisposed -or !$Owner.IsHandleCreated -or !$Job -or
        $Job.Kind -cne 'PlanLogin' -or !$Job.Attempt -or !$Job.Attempt.CallbackSeen -or
        $Job.Attempt.Step -cne 'done' -or !$Status.Connected){return}
    $notice=[Windows.Forms.Timer]::new()
    $notice.Interval=100
    $notice.Tag=$Owner
    $notice.Add_Tick({
        param($sender,$e)
        $window=$sender.Tag
        $sender.Stop();$sender.Tag=$null;$sender.Dispose()
        if(!$window -or $window.IsDisposed -or !$window.Visible -or ($script:job -and $script:job.Kind -in 'PlanLogin','PlanLogout')){return}
        try{
            if((Get-ArtCraftSiwcStatus).Connected){Show-ArtCraftLoginSuccessNotice $window}
        }catch{}
    })
    $notice.Start()
}
