#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftAiReply.ps1')
$script:siwcResource='https://api.openai.com/v1'
$script:siwcAuthority='https://auth.openai.com'
function Initialize-ArtCraftSiwc {
    if(-not ('CadAsk.Siwc0313.Native' -as [type])){
        try{Add-Type -Path (Join-Path $PSScriptRoot 'ChatGptAuth.cs') -ReferencedAssemblies 'System.dll','System.Core.dll','System.Security.dll' -ErrorAction Stop}
        catch{if(-not ('CadAsk.Siwc0313.Native' -as [type])){throw 'CHATGPT_AUTH_COMPONENT_UNAVAILABLE'}}
    }
}
function Get-ArtCraftSiwcRoot {
    $local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if(-not $local){throw 'CHATGPT_AUTH_STORAGE_UNAVAILABLE'}
    Join-Path $local 'ArtCraft\ChatGPTPlanPreview'
}
function ConvertTo-ArtCraftForm($Pairs){
    (@(foreach($name in $Pairs.Keys){[uri]::EscapeDataString([string]$name)+'='+[uri]::EscapeDataString([string]$Pairs[$name])}) -join '&')
}
function Read-ArtCraftSiwcStore($Lease){
    $data=$Lease.Read()
    if(!$data){return [pscustomobject]@{host='';client='';subject='';email='';id='';nonce='';access='';refresh='';expires=0;earliest=0;pending_client='';scope=''}}
    $data|ConvertFrom-Json -ErrorAction Stop
}
function Get-ArtCraftSiwcStatus{
    Initialize-ArtCraftSiwc
    $l=[CadAsk.Siwc0313.Native]::Acquire((Get-ArtCraftSiwcRoot))
    try{
        $s=Read-ArtCraftSiwcStore $l
        $now=[CadAsk.Siwc0313.Native]::Now()
        $hasGrant=[bool](($s.scope -split '\s+') -contains 'chatgpt.tokens.use.direct')
        $connected=[bool]($hasGrant -and $s.access -and ([long]$s.expires -gt $now -or ($s.refresh -and [long]$s.earliest -le $now)))
        $identity=if($connected){
            $sha=[Security.Cryptography.SHA256]::Create()
            try{[Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($s.host,$s.client,$s.subject -join '|'))))}
            finally{$sha.Dispose()}
        }
        [pscustomobject]@{Connected=$connected;Registered=[bool]($s.client -or $s.pending_client);Email=[string]$s.email;CatalogIdentity=$identity}
    }finally{$l.Dispose()}
}
function Invoke-ArtCraftOAuth([string]$Path,$Pairs){
    $method=if($null -eq $Pairs){'GET'}else{'POST'}
    $body=if($null -ne $Pairs){ConvertTo-ArtCraftForm $Pairs}else{''}
    [CadAsk.Siwc0313.Native]::Http($method,($script:siwcAuthority+$Path),$body,15)
}
function Set-ArtCraftTokenRecord($Record,$Tokens,[switch]$Refresh){
    $scope=if($Tokens.scope){[string]$Tokens.scope}elseif($Refresh){[string]$Record.scope}else{''}
    $Record.scope=$scope
    if(($scope -split '\s+') -contains 'chatgpt.tokens.use.direct'){
        if($Tokens.token_type -ine 'Bearer' -or [string]$Tokens.access_token -notmatch '^[!-~]{20,24000}$' -or [string]$Tokens.refresh_token -notmatch '^[!-~]{10,24000}$' -or [long]$Tokens.expires_in -lt 1 -or [long]$Tokens.expires_in -gt 604800){throw 'CHATGPT_AUTH_RESPONSE_INVALID'}
        $Record.access=[string]$Tokens.access_token
        $Record.refresh=[string]$Tokens.refresh_token
        $Record.expires=[CadAsk.Siwc0313.Native]::Now()+[long]$Tokens.expires_in
        $Record.earliest=[long]$Tokens.earliest_refresh_at
    }else{
        $Record.access='';$Record.refresh='';$Record.expires=0;$Record.earliest=0
    }
}
function Get-ArtCraftOAuthErrorCode($Reply){
    try{
        $p=$Reply.Body|ConvertFrom-Json -ErrorAction Stop
        if($p.error -is [string]){return [string]$p.error}
        if($p.error.code){return [string]$p.error.code}
    }catch{}
    ''
}
function Clear-ArtCraftSiwcRegistrationLease($Attempt){
    if(!$Attempt -or !$Attempt.RegistrationLease -or !$Attempt.StoreRoot){return}
    $l=[CadAsk.Siwc0313.Native]::Acquire($Attempt.StoreRoot)
    try{
        $s=Read-ArtCraftSiwcStore $l
        if($s.registration_attempt -cne $Attempt.RegistrationLease){return}
        $s.PSObject.Properties.Remove('registration_attempt')
        $s.PSObject.Properties.Remove('registration_until')
        $l.Write(($s|ConvertTo-Json -Compress))
    }finally{$l.Dispose()}
}
function Stop-ArtCraftSiwcLogin($Attempt){
    if(!$Attempt){return}
    try{$Attempt.Stop()}finally{try{Clear-ArtCraftSiwcRegistrationLease $Attempt}catch{}}
}
function Start-ArtCraftSiwcLogin {
    Initialize-ArtCraftSiwc
    $root=Get-ArtCraftSiwcRoot
    $lease=[CadAsk.Siwc0313.Native]::Acquire($root)
    try{
        $s=Read-ArtCraftSiwcStore $lease
        if(!$s.host){$s.host='urn:uuid:'+([guid]::NewGuid().ToString());$lease.Write(($s|ConvertTo-Json -Compress))}
        $client=if($s.client){[string]$s.client}elseif([string]$s.pending_client -cmatch '^[A-Za-z0-9_-]{1,200}$' -and $s.pending_client -cne 'dynamic_agent_client'){[string]$s.pending_client}else{''}
        $now=[CadAsk.Siwc0313.Native]::Now()
        if(!$client -and $s.registration_attempt -and [long]$s.registration_until -gt $now){throw 'CHATGPT_REGISTRATION_IN_PROGRESS'}
        $a=New-Object CadAsk.Siwc0313.LoginAttempt
        $a.HostId=$s.host;$a.IsNew=!$client;$a.ClientId=$client;$a.ExpectedSubject=$s.subject;$a.StoreRoot=$root
        if($a.IsNew){
            $a.RegistrationLease=[guid]::NewGuid().ToString('N')
            $s|Add-Member NoteProperty registration_attempt $a.RegistrationLease -Force
            $s|Add-Member NoteProperty registration_until ($now+630) -Force
            try{$lease.Write(($s|ConvertTo-Json -Compress))}catch{$a.Stop();throw}
        }
        $pairs=[ordered]@{client_id=$client;ext_agent_host_id=$s.host;response_type='code';redirect_uri=$a.RedirectUri;scope='openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';resource=$script:siwcResource;state=$a.State;nonce=$a.Nonce;code_challenge_method='S256';code_challenge=[CadAsk.Siwc0313.Native]::Challenge($a.Verifier)}
        if($a.IsNew){$pairs.client_id='dynamic_agent_client';$pairs['agent_name_hint']='공사자료 AI 검토 도우미'}
        elseif($s.id){$pairs['id_token_hint']=$s.id}
        $a.AuthorizationUrl=$script:siwcAuthority+'/api/accounts/authorize?'+(ConvertTo-ArtCraftForm $pairs)
        $a
    }finally{$lease.Dispose()}
}
function Complete-ArtCraftSiwcLogin($Attempt){
    try{
        $callback=$Attempt.WaitCallback()
        $client=if($Attempt.IsNew){[string]$callback.ClientId}else{[string]$Attempt.ClientId}
        if(!$client -or $client -eq 'dynamic_agent_client' -or (!$Attempt.IsNew -and $callback.ClientId -and $callback.ClientId -cne $client)){throw 'CHATGPT_CLIENT_MISMATCH'}
        $Attempt.Check()
        $Attempt.MarkStep('registration')
        if($Attempt.IsNew){
            $pending=[CadAsk.Siwc0313.Native]::Acquire($Attempt.StoreRoot)
            try{
                $old=Read-ArtCraftSiwcStore $pending
                if($old.host -cne $Attempt.HostId -or $old.client -or ($Attempt.RegistrationLease -and $old.registration_attempt -cne $Attempt.RegistrationLease) -or ($old.pending_client -and $old.pending_client -cne $client)){throw 'CHATGPT_LOGIN_CHANGED'}
                $old|Add-Member NoteProperty pending_client $client -Force
                $pending.Write(($old|ConvertTo-Json -Compress))
            }finally{$pending.Dispose()}
        }
        $Attempt.MarkStep('exchange')
        $r=Invoke-ArtCraftOAuth '/api/accounts/oauth/token' ([ordered]@{grant_type='authorization_code';client_id=$client;code=$callback.Code;code_verifier=$Attempt.Verifier;redirect_uri=$Attempt.RedirectUri;resource=$script:siwcResource})
        if($r.StatusCode -ne 200){
            $known=''
            try{
                $e=$r.Body|ConvertFrom-Json -ErrorAction Stop
                $known=if($e.error -is [string]){[string]$e.error}else{[string]$e.error.code}
            }catch{}
            switch -CaseSensitive ($known){
                'invalid_grant' {throw 'CHATGPT_CODE_INVALID_GRANT'}
                'invalid_client' {throw 'CHATGPT_CODE_INVALID_CLIENT'}
                '3p_delegated_access_policy_denied' {throw 'CHATGPT_PLAN_NOT_ALLOWED'}
                default {throw 'CHATGPT_CODE_EXCHANGE_FAILED'}
            }
        }
        $Attempt.MarkStep('token')
        try{$t=$r.Body|ConvertFrom-Json -ErrorAction Stop}catch{throw 'CHATGPT_AUTH_RESPONSE_INVALID'}
        $Attempt.MarkStep('keys')
        $keys=Invoke-ArtCraftOAuth '/.well-known/jwks.json' $null
        if($keys.StatusCode -ne 200){throw 'CHATGPT_JWKS_UNAVAILABLE'}
        $Attempt.MarkStep('identity')
        $identity=[CadAsk.Siwc0313.Native]::VerifyIdentity([string]$t.id_token,$keys.Body,$client,$Attempt.Nonce,$true,[CadAsk.Siwc0313.Native]::Now())
        if($Attempt.ExpectedSubject -and $identity.Subject -cne $Attempt.ExpectedSubject){throw 'CHATGPT_ACCOUNT_MISMATCH'}
        $Attempt.MarkStep('storage')
        $lease=[CadAsk.Siwc0313.Native]::Acquire($Attempt.StoreRoot)
        try{
            $Attempt.Check()
            $s=Read-ArtCraftSiwcStore $lease
            $storedClient=if($s.client){$s.client}else{$s.pending_client}
            if($s.host -cne $Attempt.HostId -or $storedClient -cne $client -or $s.subject -cne $Attempt.ExpectedSubject){throw 'CHATGPT_LOGIN_CHANGED'}
            $s.client=$client;$s.subject=$identity.Subject;$s.email=$identity.Email;$s.id=[string]$t.id_token
            $s | Add-Member NoteProperty nonce ([string]$Attempt.Nonce) -Force
            $Attempt.MarkStep('permission')
            Set-ArtCraftTokenRecord $s $t
            $s|Add-Member NoteProperty pending_client '' -Force
            $Attempt.MarkStep('storage')
            $lease.Write(($s|ConvertTo-Json -Compress))
            $Attempt.MarkStep('done')
        }finally{$lease.Dispose()}
    }finally{Stop-ArtCraftSiwcLogin $Attempt}
}
function Get-ArtCraftPlanToken {
    Initialize-ArtCraftSiwc
    $lease=[CadAsk.Siwc0313.Native]::Acquire((Get-ArtCraftSiwcRoot))
    try{
        $s=Read-ArtCraftSiwcStore $lease
        if(!$s.access -or ($s.scope -split '\s+') -notcontains 'chatgpt.tokens.use.direct'){throw 'CHATGPT_PLAN_NOT_CONNECTED'}
        $now=[CadAsk.Siwc0313.Native]::Now()
        if($s.expires -gt $now+90){return [string]$s.access}
        if(!$s.refresh -or $s.earliest -gt $now){if($s.expires -gt $now){return [string]$s.access};throw 'CHATGPT_RECONNECT_REQUIRED'}
        $r=Invoke-ArtCraftOAuth '/api/accounts/oauth/token' ([ordered]@{grant_type='refresh_token';client_id=$s.client;refresh_token=$s.refresh;resource=$script:siwcResource})
        if($r.StatusCode -ne 200){
            $errorCode=Get-ArtCraftOAuthErrorCode $r
            if($errorCode -cin 'invalid_grant','invalid_refresh_token','token_expired','refresh_token_expired','refresh_token_invalidated','refresh_token_reused'){
                $s.access='';$s.refresh='';$s.expires=0;$s.earliest=0
                $lease.Write(($s|ConvertTo-Json -Compress))
                throw 'CHATGPT_RECONNECT_REQUIRED'
            }
            if($errorCode -ceq 'invalid_client'){throw 'CHATGPT_CODE_INVALID_CLIENT'}
            throw 'CHATGPT_AUTH_TEMPORARY'
        }
        $t=$r.Body|ConvertFrom-Json -ErrorAction Stop
        if($t.id_token){
            $keys=Invoke-ArtCraftOAuth '/.well-known/jwks.json' $null
            if($keys.StatusCode -ne 200){throw 'CHATGPT_JWKS_UNAVAILABLE'}
            $who=[CadAsk.Siwc0313.Native]::VerifyIdentity([string]$t.id_token,$keys.Body,$s.client,[string]$s.nonce,$false,[CadAsk.Siwc0313.Native]::Now())
            if($who.Subject -cne $s.subject){throw 'CHATGPT_ACCOUNT_MISMATCH'}
            $s.id=[string]$t.id_token
        }
        Set-ArtCraftTokenRecord $s $t -Refresh
        $lease.Write(($s|ConvertTo-Json -Compress))
        if(!$s.access){throw 'CHATGPT_PLAN_NOT_CONNECTED'}
        [string]$s.access
    }finally{$lease.Dispose()}
}
function Disconnect-ArtCraftSiwc {
    Initialize-ArtCraftSiwc
    $lease=[CadAsk.Siwc0313.Native]::Acquire((Get-ArtCraftSiwcRoot))
    try {
        $s=Read-ArtCraftSiwcStore $lease
        $revoked=!$s.refresh
        try{
            if($s.refresh){
                $d=Invoke-ArtCraftOAuth '/.well-known/openid-configuration' $null
                if($d.StatusCode -eq 200){
                    $u=[string](($d.Body|ConvertFrom-Json).revocation_endpoint)
                    [CadAsk.Siwc0313.Native]::RequireAuthUri($u)
                    $reply=[CadAsk.Siwc0313.Native]::Http('POST',$u,(ConvertTo-ArtCraftForm @{token=$s.refresh;token_type_hint='refresh_token';client_id=$s.client}),12)
                    $revoked=$reply.StatusCode -eq 200
                }
            }
        }catch{}finally{
            $s.access='';$s.refresh='';$s.expires=0;$s.earliest=0;$s.scope='';$s.id='';if($s.PSObject.Properties['nonce']){$s.nonce=''}
            $lease.Write(($s|ConvertTo-Json -Compress))
        }
        if(!$revoked){throw 'CHATGPT_LOCAL_LOGOUT_ONLY'}
    }finally{$lease.Dispose()}
}
function ConvertTo-ArtCraftPlanPayload([string]$Payload){
    $original=$Payload|ConvertFrom-Json -ErrorAction Stop
    $p=[ordered]@{model=$original.model;input=$original.input;instructions=$original.instructions;store=$false;stream=$true}
    foreach($k in @('tools','include','tool_choice')){if($original.PSObject.Properties[$k]){$p[$k]=$original.$k}}
    # Keep the account transport on its default service tier, including with stale callers.
    if($original.reasoning.effort){
        $chosen=AIO-Resolve 'ChatGPTPlan' ([string]$original.model) ([pscustomobject]@{Route='ChatGPTPlan';Model=[string]$original.model;Effort=[string]$original.reasoning.effort})
        if($chosen.Effort){$p.reasoning=@{effort=$chosen.Effort}}
    }
    # Only explicitly requested strict schema mode, verified with the plan endpoint.
    $format=$original.text.format
    if($format.type -ceq 'json_schema' -and $format.strict -is [bool] -and $format.strict -and
       $format.name -is [string] -and $format.name -cmatch '^[a-zA-Z0-9_-]{1,64}$' -and $format.schema -is [pscustomobject]){
        $p.text=@{format=@{type='json_schema';name=$format.name;strict=$true;schema=$format.schema}}
    }
    $p|ConvertTo-Json -Depth 30 -Compress
}
function Get-ArtCraftPlanTextEventKey($Event){
    # Never join text from different output items or content positions.
    $id=$Event.item_id;$out=$Event.output_index;$part=$Event.content_index
    if($id -isnot [string] -or $id -cnotmatch '^[A-Za-z0-9_-]{1,180}$' -or
       ($out -isnot [int] -and $out -isnot [long]) -or $out -lt 0 -or
       ($part -isnot [int] -and $part -isnot [long]) -or $part -lt 0){return $null}
    "$id/$out/$part"
}
function Read-ArtCraftPlanStream([IO.TextReader]$Reader,[switch]$ReturnResponse,$Progress=$null,$Capture=$null,[string]$WirePayload=''){
    $data=New-Object 'Collections.Generic.List[string]'
    $pieces=New-Object Text.StringBuilder
    $chars=0;$lastData=0L;$hasText=$false
    $textKey=$null;$messageKey=$null;$partKey=$null;$done=$null;$messageDoneText=$null;$partDoneText=$null;$safe=$true
    while($null -ne ($line=$Reader.ReadLine())){
        $chars+=$line.Length+1
        if($chars -gt 6291456){throw 'CHATGPT_RESPONSE_TOO_LARGE'}
        if($line.StartsWith('data:')){$data.Add($line.Substring(5).TrimStart(' '));continue}
        if($line.Length -or !$data.Count){continue}
        $body=$data -join [char]10;$data.Clear()
        if($body -eq '[DONE]'){break}
        try{$event=$body|ConvertFrom-Json -ErrorAction Stop}catch{throw 'CHATGPT_RESPONSE_FORMAT_INVALID'}
        if(!$event -or $event.type -isnot [string]){throw 'CHATGPT_RESPONSE_FORMAT_INVALID'}
        if($Capture){AICAP-StreamEvent $Capture $event}
        if($Progress -and $Progress.Snapshot -and $event.type -like 'response.*'){
            $now=[Diagnostics.Stopwatch]::GetTimestamp()
            if(!$lastData -or ($now-$lastData) -ge [Diagnostics.Stopwatch]::Frequency){$Progress.LastStreamTick=$now;$lastData=$now}
            if(!$hasText -and $event.type -ceq 'response.output_text.delta'){
                $m=$Progress.Snapshot
                APG-Update $Progress '모델 답변 수신 중' $m.Round $m.Calls $m.Reads receive_model
                $hasText=$true
            }
        }
        switch -CaseSensitive ($event.type){
            'response.completed' {
                $reply=$event.response
                ARA-Usage $Progress $reply
                $replyCode=ARA-ReplyCode $reply
                if($replyCode){throw $replyCode}
                # Preserve authoritative messages, function calls, refusals, and usage, unchanged.
                # Some complete account/PDF responses omit output entirely. Recover only one
                # verified text part, never a guessed partial message or missing tool call.
                if($null -ne $reply.output -and $reply.output -isnot [array]){throw 'CHATGPT_RESPONSE_OUTPUT_MISSING'}
                if($null -eq $reply.output -or $reply.output.Count -eq 0){
                    $textItem=if($textKey){$textKey.Substring(0,$textKey.LastIndexOf('/'))}else{''}
                    if(!$safe -or !$textKey -or ($messageKey -and $messageKey -cne $textItem) -or
                       ($partKey -and $partKey -cne $textKey) -or [string]::IsNullOrWhiteSpace($done) -or
                       ($null -ne $messageDoneText -and $messageDoneText -cne $done) -or
                       ($null -ne $partDoneText -and $partDoneText -cne $done) -or
                       $pieces.Length -eq 0 -or $pieces.ToString() -cne $done){throw 'CHATGPT_RESPONSE_OUTPUT_MISSING'}
                    $id=$textKey.Split('/')[0]
                    $reply|Add-Member -Force NoteProperty output @([pscustomobject]@{
                        id=$id;type='message';role='assistant';status='completed'
                        content=@([pscustomobject]@{type='output_text';text=$done})
                    })
                }
                if($ReturnResponse){return $reply}
                return (Read-CadAnswer ($reply|ConvertTo-Json -Depth 18 -Compress))
            }
            'response.failed' {ARA-Usage $Progress $event.response;$optionError=ARA-OpenAiOptionCode $event.response.error $WirePayload;if($optionError){throw $optionError};throw 'CHATGPT_RESPONSE_FAILED'}
            'response.incomplete' {ARA-Usage $Progress $event.response;throw (ARA-ReplyCode $event.response -IncompleteEvent)}
            'response.cancelled' {ARA-Usage $Progress $event.response;throw 'CHATGPT_RESPONSE_CANCELLED'}
            'error' {$detail=if($event.error){$event.error}else{$event};$optionError=ARA-OpenAiOptionCode $detail $WirePayload;if($optionError){throw $optionError};throw 'CHATGPT_RESPONSE_FAILED'}
            'response.output_text.delta' {
                if(!$safe){break}
                $key=Get-ArtCraftPlanTextEventKey $event
                if(!$key -or ($textKey -and $textKey -cne $key) -or $null -ne $done -or $event.delta -isnot [string]){
                    $safe=$false
                }else{$textKey=$key;[void]$pieces.Append($event.delta)}
            }
            'response.output_text.done' {
                if(!$safe){break}
                $key=Get-ArtCraftPlanTextEventKey $event
                if(!$key -or !$textKey -or $textKey -cne $key -or $null -ne $done -or $event.text -isnot [string]){
                    $safe=$false
                }else{$done=$event.text}
            }
            {$_ -cin @('response.output_item.added','response.output_item.done')} {
                if($event.item.type -ceq 'message'){
                    $id=$event.item.id;$out=$event.output_index
                    if($id -isnot [string] -or $id -cnotmatch '^[A-Za-z0-9_-]{1,180}$' -or
                       ($out -isnot [int] -and $out -isnot [long]) -or $out -lt 0){
                        $safe=$false
                    }else{
                        $key="$id/$out"
                        if($messageKey -and $messageKey -cne $key){$safe=$false}
                        $messageKey=$key
                        $itemParts=@($event.item.content | Where-Object { $null -ne $_ })
                        if($itemParts.Count -gt 1 -or ($itemParts.Count -eq 1 -and $itemParts[0].type -cne 'output_text')){$safe=$false}
                        if($event.type -ceq 'response.output_item.done' -and $itemParts.Count -eq 1 -and $itemParts[0].text -is [string] -and $itemParts[0].text.Length){
                            if($null -ne $messageDoneText -and $messageDoneText -cne $itemParts[0].text){$safe=$false}
                            $messageDoneText=$itemParts[0].text
                        }
                    }
                }elseif($event.item.type -cne 'reasoning'){$safe=$false}
            }
            {$_ -cin @('response.content_part.added','response.content_part.done')} {
                $key=Get-ArtCraftPlanTextEventKey $event
                if(!$key -or $event.part.type -cne 'output_text' -or ($partKey -and $partKey -cne $key)){$safe=$false}
                else{
                    $partKey=$key
                    if($event.type -ceq 'response.content_part.done' -and $event.part.text -is [string] -and $event.part.text.Length){
                        if($null -ne $partDoneText -and $partDoneText -cne $event.part.text){$safe=$false}
                        $partDoneText=$event.part.text
                    }
                }
            }
            default {
                if($event.type -cmatch '^response\.(refusal|function_call|custom_tool_call|mcp_|web_search_call|file_search_call|code_interpreter_call|image_generation_call|computer_call)'){
                    $safe=$false
                }
            }
        }
    }
    throw 'CHATGPT_STREAM_INTERRUPTED'
}
function ConvertFrom-ArtCraftPlanModels([string]$Json) {
    $catalog=ConvertFrom-Json -InputObject $Json -ErrorAction Stop
    if(-not $catalog.PSObject.Properties['models'] -or $catalog.models -isnot [array]){throw 'CHATGPT_MODEL_CATALOG_INVALID'}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($item in $catalog.models){
        $id=[string]$item.slug
        if($item.visibility -cne 'list' -or $id -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,95}$' -or !$seen.Add($id)){continue}
        $name=([string]$item.display_name -replace '[\x00-\x1f\x7f]',' ').Trim()
        if(!$name){$name=$id}
        if($name.Length -gt 100){$name=$name.Substring(0,100)}
        [pscustomobject]@{Slug=$id;Label=$name}
    }
}
function Invoke-ArtCraftPlan([string]$Kind,[string]$Payload,[switch]$ReturnResponse,$Progress=$null){
    $token=Get-ArtCraftPlanToken
    $models=$Kind -eq 'Models'
    $route=if($models){'/models'}else{'/responses'}
    $request=[Net.HttpWebRequest][Net.WebRequest]::Create($script:siwcResource+$route)
    $request.AllowAutoRedirect=$false;$request.UseDefaultCredentials=$false
    $request.Timeout=30000;$request.ReadWriteTimeout=45000
    $request.Headers['Authorization']='Bearer '+$token
    try{
        if(!$models){
            $request.Method='POST';$request.ContentType='application/json';$request.Accept='text/event-stream'
            $wire=ConvertTo-ArtCraftPlanPayload $Payload
            $capture=AICAP-Begin 'ChatGPT 계정' $wire $token
            if($Progress){ARA-Start $Progress $(if($Progress.ReplyDiagnostics.Round -gt 0){$Progress.ReplyDiagnostics.Round}else{1}) (($wire|ConvertFrom-Json).max_output_tokens)}
            $bytes=[Text.Encoding]::UTF8.GetBytes($wire);$request.ContentLength=$bytes.Length
        }
        try{
            if(!$models){
                $out=$request.GetRequestStream()
                try{$out.Write($bytes,0,$bytes.Length)}finally{$out.Dispose()}
            }
            $r=$request.GetResponse()
        }catch{
            $exception=$_.Exception.GetBaseException()
            $web=$_.Exception
            while($web -and $web -isnot [Net.WebException]){$web=$web.InnerException}
            if(!$web -and $exception -isnot [IO.IOException] -and $exception -isnot [Net.Sockets.SocketException]){throw}
            $err=if($web){$web.Response}
            if($err){
                $code=[int]$err.StatusCode
                try{$optionError=if(!$models -and $code -eq 400){ARA-OpenAiOptionHttp $code $wire ([string]$_.ErrorDetails.Message) $err}}finally{$err.Dispose()}
                if($optionError){throw $optionError}
                if($capture){AICAP-Write $capture transport_error $null $code}
                switch($code){401 {throw 'CHATGPT_RECONNECT_REQUIRED'} 403 {throw 'CHATGPT_PLAN_NOT_ALLOWED'} 429 {throw 'CHATGPT_PLAN_LIMIT'}}
                if($code -ge 100 -and $code -le 599){throw ('CHATGPT_ACCOUNT_HTTP_'+$code)}
            }
            if($capture){AICAP-Write $capture transport_error $null}
            throw 'CHATGPT_NETWORK_NO_RESPONSE'
        }
        try{
            $stream=$r.GetResponseStream();$reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8)
            try{
                if(!$models){
                    try{Read-ArtCraftPlanStream $reader -ReturnResponse:$ReturnResponse -Progress $Progress -Capture $capture -WirePayload $wire;return}
                    catch{
                        if($capture){AICAP-Write $capture stream_stopped $null}
                        $inner=$_.Exception.GetBaseException()
                        if($inner -is [IO.IOException] -or $inner -is [Net.WebException] -or $inner -is [Net.Sockets.SocketException]){throw 'CHATGPT_STREAM_INTERRUPTED'}
                        throw
                    }
                }
                $buffer=New-Object char[] 4096;$out=New-Object Text.StringBuilder
                while(($len=$reader.Read($buffer,0,$buffer.Length)) -gt 0){
                    if($out.Length+$len -gt 2097152){throw 'CHATGPT_RESPONSE_TOO_LARGE'}
                    [void]$out.Append($buffer,0,$len)
                }
                ConvertFrom-ArtCraftPlanModels $out.ToString()
            }finally{$reader.Dispose()}
        }finally{$r.Dispose()}
    }finally{$request.Abort()}
}
