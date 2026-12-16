#Requires -Version 5.1
function OA429-Policy([int]$Status,[string]$Body,[string]$RetryAfter,[int]$Retries,[int]$WaitUsed,[DateTimeOffset]$Now=[DateTimeOffset]::UtcNow){
    if($Status -ne 429){return @{Kind='other';Seconds=0}}
    $type='';$code=''
    if($Body -and $Body.Length -le 65536){
        try{$detail=(ConvertFrom-Json -InputObject $Body -ErrorAction Stop).error;$type=[string]$detail.type;$code=[string]$detail.code}catch{}
    }
    if("$type $code" -match '(?i)insufficient_quota|credit_balance|billing|spend_limit|usage_limit|hard_limit|payment|quota_exceeded'){return @{Kind='quota';Seconds=0}}
    if($code -cnotin 'rate_limit_exceeded','slow_down','rate_limit_reached' -and $type -cnotin 'rate_limit_error','rate_limit_exceeded'){return @{Kind='unknown';Seconds=0}}
    $seconds=if($Retries -eq 0){5}else{10}
    if($RetryAfter -match '^\s*\d{1,9}\s*$'){$seconds=[Math]::Max(1,[int]$RetryAfter)}
    elseif($RetryAfter){
        $date=[DateTimeOffset]::MinValue
        if([DateTimeOffset]::TryParseExact($RetryAfter.Trim(),'r',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$date)){
            $seconds=[Math]::Max(1,[Math]::Ceiling(($date-$Now).TotalSeconds))
        }
    }
    if($Retries -ge 2 -or ($WaitUsed+$seconds) -gt 120){return @{Kind='limit';Seconds=0}}
    @{Kind='retry';Seconds=[int]$seconds}
}
function OA429-Read($Record,[int]$Retries,[int]$WaitUsed){
    try{$res=$Record.Exception.Response;$status=[int]$res.StatusCode}catch{return @{Kind='other';Seconds=0}}
    if($status -ne 429){return @{Kind='other';Seconds=0}}
    $header='';$body=[string]$Record.ErrorDetails.Message
    try{
        if($res -is [Net.HttpWebResponse]){$header=[string]$res.Headers['Retry-After']}
        else{$header=[string](@($res.Headers.GetValues('Retry-After'))[0])}
    }catch{}
    if(!$body -and $res -is [Net.HttpWebResponse]){
        try{
            $stream=$res.GetResponseStream()
            if($stream){
                $reader=[IO.StreamReader]::new($stream)
                try{$chars=[char[]]::new(65537);$n=$reader.ReadBlock($chars,0,$chars.Length);if($n -lt $chars.Length){$body=[string]::new($chars,0,$n)}}
                finally{$reader.Dispose()}
            }
        }catch{}
    }
    OA429-Policy $status $body $header $Retries $WaitUsed
}
function OA429-Wait([int]$Seconds,[int]$NextTry,$Progress){
    $old=if($Progress){$Progress.Label}else{''}
    $watch=[Diagnostics.Stopwatch]::StartNew();$last=-1
    try{
        while($watch.Elapsed.TotalSeconds -lt $Seconds){
            if($Progress -and $Progress.CancelRequested){throw 'ARTCRAFT_USER_CANCELLED'}
            $remaining=[Math]::Max(1,[int][Math]::Ceiling($Seconds-$watch.Elapsed.TotalSeconds))
            if($Progress -and $remaining -ne $last){
                $Progress.Label=('OpenAI 요청 제한 · {0}초 대기 후 재시도 ({1}/2)' -f $remaining,$NextTry)
                $last=$remaining
            }
            Start-Sleep -Milliseconds 150
        }
        if($Progress -and $Progress.CancelRequested){throw 'ARTCRAFT_USER_CANCELLED'}
    }finally{if($Progress){$Progress.Label=$old}}
}
function Invoke-ArtCraftOpenAiRateRetry($Progress,[scriptblock]$Send,[scriptblock]$Observe,[scriptblock]$Decide={param($e,$n,$w) OA429-Read $e $n $w},[scriptblock]$Wait={param($s,$n,$p) OA429-Wait $s $n $p}){
    $retries=0;$waitUsed=0
    while($true){
        if($Progress -and $Progress.CancelRequested){throw 'ARTCRAFT_USER_CANCELLED'}
        try{return (& $Send)}catch{
            $errorRecord=$_
            if($Observe){& $Observe $errorRecord}
            $decision=& $Decide $errorRecord $retries $waitUsed
            if($decision.Kind -ceq 'quota'){throw 'OPENAI_API_429_QUOTA'}
            if($decision.Kind -ceq 'limit'){throw 'OPENAI_API_429_RETRY_EXHAUSTED'}
            if($decision.Kind -ceq 'unknown'){throw 'OPENAI_API_429_UNCLASSIFIED'}
            if($decision.Kind -cne 'retry'){throw}
            $retries++;$waitUsed+=$decision.Seconds
            & $Wait $decision.Seconds $retries $Progress
        }
    }
}
