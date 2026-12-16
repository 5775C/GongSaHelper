#Requires -Version 5.1
function CW-NewLocalTranscript($Fallback,[ValidateSet('ChatWebView','HelpWebView')][string]$Profile='ChatWebView') {
    $asset=Join-Path $PSScriptRoot 'chat-web'
    if(!$script:cwSdkReady){
        $sdk=Get-ArtCraftWebViewSdk
        if(!('ArtCraftWebChat' -as [type])){
            Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftWebChat.cs') -ReferencedAssemblies @($sdk.Core,$sdk.WinForms,'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll') -ErrorAction Stop
        }
        $script:cwSdkReady=$true
    }
    $folder=Join-Path (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'ArtCraft') $Profile
    [ArtCraftWebChat]::new($Fallback,$asset,$folder,$null)
}

function CW-Initialize($Surface) {
    if($script:cwAttempted -or !$Surface.Visible -or $Surface.IsDisposed -or $SmokeTest -or $QuestionFirstSmoke){return}
    $script:cwAttempted=$true
    try {
        $view=CW-NewLocalTranscript $answer 'ChatWebView'
        $view.Add_ReferenceClicked({
            param($sender,$eventArgs)
            if(!$script:cwActions.ContainsKey($eventArgs.Key)){return}
            $ref=$script:cwActions[$eventArgs.Key]
            Move-ToAnswerObject $ref.Id $ref.Snapshot (CD-Owner) -ChatOriginal -PdfAnchor $ref.PdfAnchor
        })
        $view.Add_ShortcutPressed({param($sender,$eventArgs);[void](AR-RunShortcut $eventArgs.Key)})
        foreach($json in $script:cwTurns){$view.AppendTranscript($json)}
        $script:cwView=$view
        $view.Add_WebReadyChanged({CW-PaintPendingNative})
        AF-WebAppearance $view
        $Surface.Controls.Add($view)
        if($script:cwPendingLabel){$Surface.Controls.SetChildIndex($script:cwPendingLabel,$Surface.Controls.Count-1)}
        CW-PaintPendingNative
        CW-SendPending
    }catch{
        if($answer.Parent -ne $Surface){$Surface.Controls.Add($answer)}
        $answer.Visible=$true;$answer.BringToFront()
        Write-ArtCraftDiagnosticFailure App web_chat_unavailable '-' $_
    }
}

function CW-Attach($Surface) {
    $script:cwEpoch=0;$script:cwImageChars=0;$script:cwPdfWorkers=0
    $script:cwPdfQueue=[Collections.Generic.List[object]]::new()
    $script:cwTurns=[Collections.Generic.List[string]]::new()
    $script:cwActions=@{}
    $script:cwPending=$null
    $label=[Windows.Forms.Label]::new()
    $label.Name='ArtCraftPendingAnswer';$label.Dock='Bottom';$label.Visible=$false
    $label.Height=[Math]::Max(48,$Surface.Font.Height*3);$label.Padding=[Windows.Forms.Padding]::new(10,4,10,4)
    $label.TextAlign='MiddleLeft';$label.BackColor=[Drawing.Color]::FromArgb(237,244,251)
    $label.ForeColor=[Drawing.Color]::FromArgb(34,64,94)
    $Surface.Controls.Add($label);$Surface.Controls.SetChildIndex($label,$Surface.Controls.Count-1)
    $script:cwPendingLabel=$label
    $Surface.Add_VisibleChanged({param($sender,$eventArgs);CW-Initialize $sender})
}

function CW-Reset {
    $script:cwPending=$null
    CW-PaintPendingNative
    $script:cwEpoch++;$script:cwImageChars=0
    if($null -ne $script:cwPdfQueue){$script:cwPdfQueue.Clear()}
    if(!$script:cwTurns){$script:cwTurns=[Collections.Generic.List[string]]::new()}else{$script:cwTurns.Clear()}
    $script:cwActions=@{}
    if($script:cwView){$script:cwView.ResetTranscript()}
}

function CW-Append($Display,$Snapshot,[string]$Question,[bool]$System,$LiveRefs,[string]$QuestionTime="",[string]$AnswerTime="",[switch]$Stored) {
    try {
        $refs=@{}
        $body=[Text.StringBuilder]::new()
        $allowed=@{}
        $seen=@{};$requests=[Collections.Generic.List[object]]::new()
        foreach($ref in $LiveRefs){if($ref.Id){$allowed[[string]$ref.Id]=$true}}
        $tags=$null
        foreach($seg in $Display.Segments){
            if($seg.ID -and $allowed.ContainsKey([string]$seg.ID)){
                $token=[guid]::NewGuid().ToString('N')
                $refs[$token]=@{label=[string]$seg.Text;active=$true}
                $script:cwActions[$token]=[pscustomobject]@{Id=[string]$seg.ID;Snapshot=$Snapshot;PdfAnchor=[string]$seg.Text}
                if((!$Stored -or $Snapshot.Docs.HistoryReplay) -and !$SmokeTest -and !$QuestionFirstSmoke -and $requests.Count -lt 3){
                    $req=CW-GetPdfExcerptRequest $Snapshot ([string]$seg.ID) ([string]$seg.Text) $token ([ref]$tags)
                    if($req){
                        $k=if($Stored){@($req.Target.Doc.Id,$req.Target.Page,$req.Term) -join '|'}else{[string]$seg.ID}
                        if(!$seen.ContainsKey($k)){$requests.Add($req);$seen[$k]=$true}
                    }
                }
                [void]$body.Append('ACREF'+$token+'END')
            }else{[void]$body.Append([string]$seg.Text)}
        }
        $txt=[regex]::Replace($body.ToString(),'(?m)^[ \t]*\[\[FLOW:([^\[\]\r\n]{3,230})\]\][ \t]*$',{
            param($m)
            $steps=@($m.Groups[1].Value -split '>'|ForEach-Object {$_.Trim()})
            if($steps.Count -lt 2 -or $steps.Count -gt 5 -or @($steps|Where-Object {!$_ -or $_.Length -gt 44}).Count){return $m.Value}
            '> **검토 흐름**  '+($steps -join ' → ')
        })
        $json=ConvertTo-Json -InputObject @{op='append';question=$Question;system=$System;questionTime=$QuestionTime;answerTime=$AnswerTime;body=$txt;refs=$refs} -Depth 5 -Compress
        $script:cwTurns.Add($json)
        if($script:cwView){$script:cwView.AppendTranscript($json)}
        CW-StartPdfExcerpts $requests.ToArray()
    }catch{Write-ArtCraftDiagnosticFailure App web_chat_render_failed '-' $_}
}
# PDF snippets stay in the local transcript process. Neither HTML nor model output supplies image URLs.
function CW-GetPdfExcerptRequest($Snapshot,[string]$Id,[string]$Caption,[string]$Token,[ref]$TagCache){
    if($Id -cnotmatch '^V[1-9][0-9]{0,8}$' -or $Caption.Length -lt 4 -or $Caption.Length -gt 100 -or
        $Caption -match '[\x00-\x1f"]' -or !$Snapshot.Docs -or !$Snapshot.Docs.Locations -or
        !$Snapshot.Docs.Locations.ContainsKey($Id)){return}
    if($Caption -cmatch '^PDF [1-9][0-9]{0,8}쪽 원문 열기$'){return}
    $target=$Snapshot.Docs.Locations[$Id]
    if($target.Kind -cne 'pdf' -or [int]$target.Page -le 0 -or [string]$target.Sha -cnotmatch '^[a-f0-9]{64}$' -or
        $target.Case -cne (Current-Case)){return}
    # Only registered drawings earn automatic images. A caption is a search hint, not
    # proof a page contains a diagram, and cannot override the project's chosen role.
    if($target.Doc.Ext -cne '.pdf' -or $target.Doc.VerifiedLaw){return}
    $tagMap=$null
    if($null -ne $TagCache){$tagMap=$TagCache.Value}
    if($null -eq $tagMap -and $script:managedProject -and $script:managedProject.Case -ceq $target.Case){
        $tagMap=Get-ArtCraftIntakeTagMap $script:managedProject
        if($null -ne $TagCache){$TagCache.Value=$tagMap}
    }
    if(!(Test-ArtCraftPdfDrawing $target.Doc $tagMap)){return}
    [pscustomobject]@{Token=$Token;Target=$target;Term=$Caption.Trim()}
}

function CW-ReadPdfExcerpt([string]$Root,[string]$Case,$Catalog,$Request){
    $where=Get-ArtCraftLocationEvidence $Root $Case $Catalog $Request.Target
    if($where.Kind -cne 'pdf'){return}
    $sha=if($Request.Target.DerivedSha){[string]$Request.Target.DerivedSha}else{[string]$Request.Target.Sha}
    # A dash-leading anchor or quote is intentionally not sent to the argument parser.
    if($Request.Term.StartsWith('-')){return}
    $p=EP-Pdfium $PSScriptRoot @('--excerpt-page',$where.Raw,[string]$where.Page,$sha,$Request.Term) 9000 970000
    if($p.state -cne 'verified' -or [int]$p.page -ne [int]$where.Page -or
        [int]$p.width -le 0 -or [int]$p.width -gt 3000 -or [int]$p.height -le 0 -or [int]$p.height -gt 3000 -or
        ([string]$p.png).Length -gt 934000 -or ([string]$p.png) -cnotmatch '^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$'){return}
    [pscustomobject]@{Token=$Request.Token;Target=$Request.Target;Png=[string]$p.png;Width=[int]$p.width;Height=[int]$p.height
        Label=((ConvertTo-QfSafeLabel $where.Doc.Name 110)+' · '+$where.Page+'쪽 원본 열기')}
}

function CW-StartPdfExcerpts($Requests){
    if(!$Requests -or !$Requests.Count -or $script:cwImageChars -ge 10MB){return}
    if($null -eq $script:cwPdfQueue){$script:cwPdfQueue=[Collections.Generic.List[object]]::new()}
    # Newest evidence gets priority when replaying a long thread. Only one worker runs at a time.
    $script:cwPdfQueue.InsertRange(0,[object[]]@($Requests))
    if($script:cwPdfQueue.Count -gt 96){$script:cwPdfQueue.RemoveRange(96,$script:cwPdfQueue.Count-96)}
    if(!$script:cwRestoring){CW-PumpPdfExcerpts}
}
function CW-PumpPdfExcerpts {
    if($f.IsDisposed -or $script:cwRestoring -or $script:cwPdfWorkers -ge 1 -or !$script:cwPdfQueue -or !$script:cwPdfQueue.Count){return}
    if($script:cwImageChars -ge 10MB){$script:cwPdfQueue.Clear();return}
    $n=[Math]::Min(3,$script:cwPdfQueue.Count)
    $Requests=$script:cwPdfQueue.GetRange(0,$n).ToArray()
    $script:cwPdfQueue.RemoveRange(0,$n)
    $ps=[PowerShell]::Create()
    $timer=[Windows.Forms.Timer]::new()
    try{
        $root=[string]$script:root;$case=[string](Current-Case)
        [void]$ps.AddScript({
            param($entry,$root,$case,$catalog,$requests)
            $ErrorActionPreference='Stop'
            . $entry -CoreOnly
            . (Join-Path ([IO.Path]::GetDirectoryName($entry)) 'ArtCraftWebChat.ps1')
            foreach($req in $requests){
                try{
                    $excerpt=CW-ReadPdfExcerpt $root $case $catalog $req
                    if($excerpt){Write-ArtCraftDetailedDiagnostic Evidence chat_excerpt_ready -Number $req.Target.Page;$excerpt}
                    else{Write-ArtCraftDetailedDiagnostic Evidence chat_excerpt_link_only -Number $req.Target.Page}
                }catch{
                    if(Test-ArtCraftDetailedDiagnosticEnabled){Write-ArtCraftDiagnosticFailure Evidence chat_excerpt_failed '-' $_}
                }
            }
        }.ToString()).AddArgument($script:scriptFile).AddArgument($root).AddArgument($case).AddArgument(@($script:catalog)).AddArgument(@($Requests))
        $timer.Tag=[pscustomobject]@{Ps=$ps;Call=$ps.BeginInvoke();Epoch=$script:cwEpoch;Root=$root;Case=$case}
        $timer.Interval=100
        $timer.Add_Tick({param($sender,$e)
            $job=$sender.Tag
            if(!$job.Call.IsCompleted){return}
            $sender.Stop()
            try{
                $result=@($job.Ps.EndInvoke($job.Call))
                if($job.Epoch -ne $script:cwEpoch -or $job.Root -ine $script:root -or $job.Case -cne (Current-Case) -or $f.IsDisposed){return}
                foreach($p in $result){
                    if(!$p.Token -or !$script:cwActions.ContainsKey([string]$p.Token) -or
                        $script:cwImageChars+([string]$p.Png).Length -gt 10MB){continue}
                    $matches=@($script:catalog|Where-Object {$_.Case -ceq $job.Case -and $_.Id -ceq $p.Target.Doc.Id -and $_.Sha -ceq $p.Target.Sha})
                    if($matches.Count -ne 1 -or !(MR-IsRegisteredPdfDrawing $matches[0])){continue}
                    $json=ConvertTo-Json -InputObject @{op='pdfEvidence';token=$p.Token;png=$p.Png;label=$p.Label;width=$p.Width;height=$p.Height} -Compress
                    $script:cwImageChars+=([string]$p.Png).Length
                    $script:cwTurns.Add($json)
                    if($script:cwView){$script:cwView.AppendTranscript($json)}
                }
            }catch{Write-ArtCraftDiagnosticFailure App web_chat_pdf_excerpt_failed '-' $_}
            finally{$script:cwPdfWorkers--; $job.Ps.Dispose();$sender.Dispose();CW-PumpPdfExcerpts}
        })
        $timer.Start()
        $script:cwPdfWorkers++
    }catch{$timer.Dispose();$ps.Dispose();$script:cwPdfQueue.Clear();Write-ArtCraftDiagnosticFailure App web_chat_pdf_excerpt_failed '-' $_}
}

# Transient presentation only; never enters cwTurns, completion payloads, or history.
function CW-PaintPendingNative {
    $label=$script:cwPendingLabel
    if(!$label -or $label.IsDisposed){return}
    $p=$script:cwPending
    $label.Visible=[bool]($p -and !($script:cwView -and $script:cwView.WebReady))
    $label.Text=if($p){$p.Text+$(if($p.Elapsed){' · '+$p.Elapsed})}else{''}
    $label.AccessibleName=$label.Text
}
function CW-SendPending([string]$ClearId=''){
    try{
        $view=$script:cwView
        if(!$view -or $view.IsDisposed){return}
        if($ClearId){
            $view.SetPendingActivity((ConvertTo-Json -InputObject @{op='activityClear';id=$ClearId} -Compress),$true)
        }elseif($script:cwPending){
            $p=$script:cwPending
            $json=ConvertTo-Json -InputObject @{op='activity';id=$p.Id;text=$p.Text;elapsed=$p.Elapsed;outcome=$p.Outcome} -Compress
            $view.SetPendingActivity($json,$false)
        }
    }catch{Write-ArtCraftDiagnosticFailure App chat_progress_render_failed '-' $_}
}
function CW-AnswerBegin($Job){
    if(!$Job -or $Job.Kind -cne 'Answer' -or !$Job.Context.ChatMode){return}
    $script:cwPending=@{Id=[string]$Job.DiagId;Text='질문을 준비하는 중…';Elapsed='';Outcome='running'}
    CW-PaintPendingNative
    CW-SendPending
}
function CW-PendingStep([string]$Stage,[string]$Label,[bool]$CancelRequested){
    if($CancelRequested){return '답변 중단 요청 중…'}
    if($Label -match '^OpenAI 요청 제한'){return '서버 요청 제한으로 잠시 기다리는 중…'}
    switch -CaseSensitive ($Stage){
        'prepare_sources' {'등록 자료에서 근거를 찾을 준비 중…'}
        'prepare_cad_index' {'등록 도면 목록을 확인하는 중…'}
        'prepare_cad_candidates' {'도면에서 검토할 위치를 찾는 중…'}
        'prepare_model_request' {'모델에 보낼 질문과 근거를 정리하는 중…'}
        'wait_model' {'모델 응답을 기다리는 중…'}
        'receive_model' {'모델 응답을 받는 중…'}
        'read_evidence' {if($Label){$Label}else{'근거 원문을 확인하는 중…'}}
        'assemble_response' {'근거와 답변을 정리하는 중…'}
        default {'답변을 준비하는 중…'}
    }
}
function CW-AnswerTick($Job,[string]$Stage){
    $p=$script:cwPending
    if(!$p -or $p.Id -cne $Job.DiagId -or $p.Outcome -cne 'running'){return}
    $text=CW-PendingStep $Stage ([string]$Job.Progress.Label) ([bool]$Job.CancelRequested)
    $elapsed='{0:hh\:mm\:ss}' -f $Job.Clock.Elapsed
    if($p.Text -ceq $text -and $p.Elapsed -ceq $elapsed){return}
    $p.Text=$text;$p.Elapsed=$elapsed
    CW-PaintPendingNative
    CW-SendPending
}
function CW-AnswerFinish([string]$Id,[ValidateSet('done','failed','stopped')][string]$Outcome,[string]$Detail=''){
    $p=$script:cwPending
    if(!$p -or $p.Id -cne $Id){return}
    if($Outcome -ceq 'done'){
        $script:cwPending=$null
        CW-PaintPendingNative
        CW-SendPending $Id
        return
    }
    $p.Outcome=$Outcome;$p.Elapsed=''
    $p.Text=if($Outcome -ceq 'stopped'){'답변을 중단했어요. 필요하면 질문을 다시 보내세요.'}
        elseif($Detail){$Detail}
        else{'답변을 완료하지 못했어요. 아래 상태 안내를 확인한 뒤 다시 시도하세요.'}
    CW-PaintPendingNative
    CW-SendPending
}
