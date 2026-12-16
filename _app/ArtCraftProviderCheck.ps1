#Requires -Version 5.1
function MPC-Failure($Vendor,[int]$Code,[string]$Detail){
    $g=$Vendor -ceq 'Gemini'
    $status=if($Code -eq 401 -or $Detail -match 'API_KEY_(INVALID|EXPIRED)|API key (not valid|is invalid|has expired)|invalid x-api-key|authentication_error'){
        'API 키가 유효하지 않거나 만료됐습니다. 키를 다시 입력하세요.'
    }elseif($g -and $Detail -match 'BILLING_DISABLED|enable billing|billing (is )?(not enabled|required)|free.?tier|free[_ ]quota|paid (tier|plan) required'){
        '유료 프로젝트가 아니거나 결제가 비활성 상태입니다. Google AI Studio에서 결제를 확인하세요.'
    }elseif($Code -eq 429){'요청 한도 또는 할당량을 초과했습니다. 요금제는 판별할 수 없습니다.'}
    elseif($Code -eq 403){'접근이 거부됐습니다. 키 제한, 모델 권한 및 결제 계정 상태를 확인하세요.'}
    elseif($Code -eq 404){'모델을 사용할 수 없습니다. 모델 제공 여부와 권한을 확인하세요.'}
    elseif(!$Code){'서버에 연결하지 못했습니다. 네트워크를 확인하세요.'}
    elseif($Code -ge 500){'공급자 서버 오류입니다. 잠시 후 직접 다시 확인하세요.'}
    else{'키 또는 모델 접근 상태를 확인하지 못했습니다.'}
    [pscustomobject]@{Ok=$false;Text=($status+$(if($Code){" (HTTP $Code)"}))}
}
function MPC-Probe([string]$Vendor,[string]$Secret,[string]$Model){
    $ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue'
    $g=$Vendor -ceq 'Gemini'
    if($Secret -cnotmatch '\A[!-~]{1,500}\z'){return MPC-Failure $Vendor 0 'API_KEY_INVALID'}
    $opts=@{UseBasicParsing=$true;MaximumRedirection=0;TimeoutSec=25;ErrorAction='Stop'}
    if($g){
        $Model='gemini-4-neon'
        $opts.Uri='https://generativelanguage.googleapis.com/v1beta/models/gemini-4-neon:generateContent'
        $opts.Headers=@{'x-goog-api-key'=$Secret}
        $opts.Method='Post';$opts.ContentType='application/json; charset=utf-8'
        $opts.Body=[Text.Encoding]::UTF8.GetBytes('{"contents":[{"role":"user","parts":[{"text":"Reply with OK only."}]}],"generationConfig":{"maxOutputTokens":256}}')
    }elseif($Vendor -ceq 'Claude' -and $Model -cin 'claude-sonnet-5-5','claude-opus-5-5'){
        $opts.Uri="https://api.anthropic.com/v1/models/$Model";$opts.Method='Get'
        $opts.Headers=@{'x-api-key'=$Secret;'anthropic-version'='2023-06-01'}
    }else{throw '지원하지 않는 API입니다.'}
    try{$r=Invoke-WebRequest @opts}
    catch{
        $response=$_.Exception.Response
        $code=[int]$response.StatusCode;$detail=[string]$_.ErrorDetails.Message
        if($response -and !$detail){
            try{$reader=[IO.StreamReader]::new($response.GetResponseStream());try{$detail=$reader.ReadToEnd()}finally{$reader.Dispose()}}catch{}
        }
        return MPC-Failure $Vendor $code $detail
    }
    try{
        $raw=[Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())|ConvertFrom-Json -ErrorAction Stop
        if($g -and $raw.modelVersion -cmatch '\Agemini-4-neon(?:-\d{4}-?\d{2}-?\d{2})?\z' -and $raw.candidates[0].finishReason -ceq 'STOP' -and
            @($raw.candidates[0].content.parts|Where-Object {!$_.thought -and $_.text -match '^\s*OK[.!]?\s*$'}).Count){
            return [pscustomobject]@{Ok=$true;Text='Neon 테스트 성공 · 유료 모델 이용 가능'}
        }
        if(!$g -and $raw.id -ceq $Model){return [pscustomobject]@{Ok=$true;Text='선택한 Claude 모델 조회 성공'}}
    }catch{}
    [pscustomobject]@{Ok=$false;Text='응답에서 선택한 모델의 사용 가능 여부를 확인하지 못했습니다.'}
}
