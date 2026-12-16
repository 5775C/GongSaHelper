#Requires -Version 5.1
# Response diagnostics use only enumerated protocol outcomes and bounded integers.
function ARA-ReplyCode($Reply,[switch]$IncompleteEvent){
    if($IncompleteEvent -or ($Reply -and $Reply.status -ceq 'incomplete')){
        if($IncompleteEvent -and $Reply -and $Reply.status -and $Reply.status -cne 'incomplete'){return 'CHATGPT_RESPONSE_STATUS_INVALID'}
        $reason=$Reply.incomplete_details.reason
        if($reason -is [string]){
            switch -CaseSensitive ($reason){
                'max_output_tokens' {return 'CHATGPT_RESPONSE_INCOMPLETE_OUTPUT_LIMIT'}
                'content_filter' {return 'CHATGPT_RESPONSE_INCOMPLETE_CONTENT_FILTER'}
            }
        }
        return 'CHATGPT_RESPONSE_INCOMPLETE'
    }
    if(!$Reply){return 'CHATGPT_RESPONSE_MISSING'}
    switch -CaseSensitive ($Reply.status){
        'completed' {return}
        'failed' {return 'CHATGPT_RESPONSE_FAILED'}
        'cancelled' {return 'CHATGPT_RESPONSE_CANCELLED'}
        {$_ -ceq 'queued' -or $_ -ceq 'in_progress'} {return 'CHATGPT_RESPONSE_NOT_FINAL'}
        default {return 'CHATGPT_RESPONSE_STATUS_INVALID'}
    }
}
function ARA-Number($Value,[int]$Minimum=0){
    if(($Value -is [int] -or $Value -is [long]) -and $Value -ge $Minimum -and $Value -le 10000000){return [int]$Value}
    -1
}
function ARA-Start($Progress,$Round,$Limit){
    if($Progress){$Progress.ReplyDiagnostics=@{Round=(ARA-Number $Round 1);Limit=(ARA-Number $Limit 1);Output=-1}}
}
function ARA-Usage($Progress,$Reply){
    if($Progress -and $Progress.ReplyDiagnostics){
        $d=$Progress.ReplyDiagnostics
        $Progress.ReplyDiagnostics=@{Round=$d.Round;Limit=$d.Limit;Output=(ARA-Number $Reply.usage.output_tokens)}
        if($Progress.TraceId){
            $code=ARA-ReplyCode $Reply
            if(!$code){$code='COMPLETED'}
            Write-ArtCraftDetailedDiagnostic -Area $Progress.TraceArea -Event model_receipt -Id $Progress.TraceId -ParentId $Progress.TraceParent -Code $code -Round $d.Round -OutputLimit $d.Limit -OutputTokens $Progress.ReplyDiagnostics.Output
        }
    }
}
function ARA-ApiTransportCode($Record){
    $e=if($Record){$Record.Exception}
    for($i=0;$i -lt 8 -and $e;$i++){
        if($e -is [TimeoutException] -or ($e -is [Net.WebException] -and $e.Status -eq [Net.WebExceptionStatus]::Timeout)){
            return 'CHATGPT_NETWORK_TIMEOUT'
        }
        $e=$e.InnerException
    }
    'CHATGPT_NETWORK_NO_RESPONSE'
}
function ARA-OpenAiOptionCode($Detail,[string]$Wire){
    if(!$Detail -or !$Wire -or $Detail.param -isnot [string]){return}
    $tag=switch -CaseSensitive ($Detail.param){
        'reasoning' {'REASONING'}
        'reasoning.effort' {'REASONING'}
        'service_tier' {'FAST'}
        default {return}
    }
    $code=[string]$Detail.code
    if($code -cnotin 'unsupported_parameter','unsupported_value','unknown_parameter','invalid_parameter','invalid_value','invalid_service_tier','invalid_request_error','subscription_sharing_unsupported_capability'){
        if($code -or $Detail.type -cne 'invalid_request_error'){return}
    }
    try{$p=ConvertFrom-Json -InputObject $Wire -ErrorAction Stop}catch{return}
    if($tag -ceq 'REASONING' -and $p.reasoning.effort){return 'OPENAI_OPTION_REASONING'}
    if($tag -ceq 'FAST' -and $p.service_tier -cin 'fast','priority'){return 'OPENAI_OPTION_FAST'}
}
function ARA-OpenAiOptionHttp([int]$Status,[string]$Wire,[string]$Body,$Response=$null){
    if($Status -ne 400 -or !$Wire){return}
    if(!$Body -and $Response -is [Net.HttpWebResponse]){
        try{
            $stream=$Response.GetResponseStream()
            if($stream){
                $reader=[IO.StreamReader]::new($stream)
                try{$chars=[char[]]::new(65537);$n=$reader.ReadBlock($chars,0,$chars.Length);if($n -lt $chars.Length){$Body=[string]::new($chars,0,$n)}}
                finally{$reader.Dispose()}
            }
        }catch{}
    }
    if(!$Body -or $Body.Length -gt 65536){return}
    try{
        $parsed=ConvertFrom-Json -InputObject $Body -ErrorAction Stop
        ARA-OpenAiOptionCode $parsed.error $Wire
    }catch{}
}
function ARA-ErrorCode($Record,[string]$Message=''){
    $strict='^(CHATGPT_(?:NETWORK_NO_RESPONSE|NETWORK_TIMEOUT|STREAM_INTERRUPTED|RESPONSE_(?:MISSING|NOT_FINAL|STATUS_INVALID|FORMAT_INVALID|CANCELLED|FAILED|OUTPUT_MISSING|TOO_LARGE|INCOMPLETE(?:_OUTPUT_LIMIT|_CONTENT_FILTER)?)|ACCOUNT_HTTP_[1-5][0-9]{2}))$'
    $openAiThrottle='^(?:OPENAI_API_429_(?:QUOTA|RETRY_EXHAUSTED|UNCLASSIFIED)|OPENAI_OPTION_(?:REASONING|FAST))$'
    if($Message -cmatch $openAiThrottle){return $Message}
    if($Message -cmatch $strict){return $Matches[1]}
    $e=if($Record){$Record.Exception}
    for($i=0;$i -lt 8 -and $e;$i++){
        if($e.Message -cmatch $openAiThrottle){return $e.Message}
        if($e.Message -cmatch $strict){return $Matches[1]}
        $e=$e.InnerException
    }
}
function ARA-Ui([string]$Code){
    switch -CaseSensitive ($Code){
        'OPENAI_OPTION_REASONING' {return 'OpenAI가 이 요청의 추론 강도(reasoning.effort)를 받아들이지 않았어요. 모델 옆 추론 슬라이더를 왼쪽 끝(기본값)으로 옮긴 뒤 다시 시도하세요.'}
        'OPENAI_OPTION_FAST' {return 'OpenAI가 이 요청의 빠른 처리(service_tier)를 받아들이지 않았어요. 모델·계정·워크스페이스 또는 API 프로젝트에서 지원하지 않을 수 있어요. 자동으로 다시 보내지 않았어요. 모델 옆 Fast 체크를 끄고 다시 시도하세요.'}
        'OPENAI_API_429_QUOTA' {return 'OpenAI API 크레딧 또는 지출 한도에 도달했어요. 결제와 한도를 확인하세요. 자동으로 다시 보내지 않았어요.'}
        'OPENAI_API_429_RETRY_EXHAUSTED' {return 'OpenAI API 요청 제한이 계속되거나 서버가 긴 대기를 요구했어요. 지금은 추가 요청을 멈췄어요.'}
        'OPENAI_API_429_UNCLASSIFIED' {return 'OpenAI가 HTTP 429를 반환했지만 속도 제한인지 결제 한도인지 구분하지 못했어요. 자동으로 다시 보내지 않았어요.'}
    }
    $hint=switch -CaseSensitive ($Code){
        'CHATGPT_NETWORK_TIMEOUT' {'앱의 API 응답 대기 시간이 끝났어요. 서버에서 처리가 끝났는지 또는 과금됐는지는 확인할 수 없어요.'}
        'CHATGPT_NETWORK_NO_RESPONSE' {'AI 서버에서 응답을 받지 못했어요. 연결 상태를 확인해 주세요.'}
        'CHATGPT_STREAM_INTERRUPTED' {'답변 스트림이 완료 신호 전에 끊겼어요.'}
        'CHATGPT_RESPONSE_INCOMPLETE_OUTPUT_LIMIT' {'모델이 이번 요청의 출력 한도에 도달해 답변을 마치지 못했어요. 검토 범위를 좁혀 다시 질문해 주세요.'}
        'CHATGPT_RESPONSE_INCOMPLETE_CONTENT_FILTER' {'모델의 콘텐츠 필터로 답변이 완료되지 않았어요.'}
        'CHATGPT_RESPONSE_INCOMPLETE' {'모델이 답변을 완료하지 못했고, 구체적인 이유는 전달되지 않았어요.'}
        'CHATGPT_RESPONSE_FAILED' {'AI 서버에서 요청 실패를 반환했어요.'}
        'CHATGPT_RESPONSE_CANCELLED' {'AI 서버에서 요청이 취소됐어요.'}
        'CHATGPT_RESPONSE_NOT_FINAL' {'AI 서버에서 대기 중 상태를 반환했고, 최종 답변은 받지 못했어요.'}
        'CHATGPT_RESPONSE_OUTPUT_MISSING' {'완료 신호는 받았지만 표시할 답변 내용이 없어요.'}
        'CHATGPT_RESPONSE_MISSING' {'표시할 응답 본문을 받지 못했어요.'}
        'CHATGPT_RESPONSE_TOO_LARGE' {'받은 응답이 앱에서 읽을 수 있는 크기를 넘었어요.'}
        {$_ -cin 'CHATGPT_RESPONSE_STATUS_INVALID','CHATGPT_RESPONSE_FORMAT_INVALID'} {'받은 AI 응답의 상태 또는 형식을 확인하지 못했어요.'}
        default {if($Code -cmatch '^CHATGPT_ACCOUNT_HTTP_([1-5][0-9]{2})$'){'AI 서버가 요청을 받아들이지 않았어요 (HTTP '+$Matches[1]+').'}}
    }
    if($hint){$hint+' 자동으로 다시 보내지는 않았어요.'}
}
