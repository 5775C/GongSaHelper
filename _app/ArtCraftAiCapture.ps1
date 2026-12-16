#Requires -Version 5.1
# Explicit, process-only opt-in. Never exported by ArtCraftDiagnosticExport.
function AICAP-Base {
    $local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if(!$local){throw 'AI_CAPTURE_LOCAL_FOLDER'}
    Join-Path (Join-Path $local 'GongsaReview') 'AI-Capture'
}
function AICAP-State {
    [AppDomain]::CurrentDomain.GetData('ArtCraft.DeveloperAiCapture.v1')
}
function AICAP-Active($State){
    [bool]($State -and $State.Enabled -and [DateTime]::UtcNow -lt $State.Until -and
        [object]::ReferenceEquals($State,(AICAP-State)))
}
function AICAP-Stop {
    $s=AICAP-State
    if($s){$s.Enabled=$false}
    [AppDomain]::CurrentDomain.SetData('ArtCraft.DeveloperAiCapture.v1',$null)
}
function AICAP-Start {
    $root=AICAP-Base
    if(!(ADG-PlainPath $root)){throw 'AI_CAPTURE_LOCAL_FOLDER'}
    [void][IO.Directory]::CreateDirectory($root)
    $name=[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,10)+'.jsonl'
    $target=Join-Path $root $name
    if(!(ADG-PlainPath $target)){throw 'AI_CAPTURE_LOCAL_FOLDER'}
    $stream=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    $stream.Dispose()
    $s=[hashtable]::Synchronized(@{Enabled=$true;Until=[DateTime]::UtcNow.AddMinutes(30);Path=$target;Bytes=0L})
    [AppDomain]::CurrentDomain.SetData('ArtCraft.DeveloperAiCapture.v1',$s)
    $s
}
function AICAP-SafeText([string]$Value,$Secrets){
    if(!$Value){return $Value}
    # Known actual credential values are only used in memory for redaction, never serialized.
    foreach($secret in @($Secrets)){
        if($secret -is [string] -and $secret.Length -ge 8){$Value=$Value.Replace($secret,'[redacted credential]')}
    }
    $Value=$Value -replace '(?i)Bearer\s+[A-Za-z0-9._~+/=-]{8,}','Bearer [redacted]'
    $Value=$Value -creplace '(?:sk-[A-Za-z0-9_-]{12,}|AIza[0-9A-Za-z_-]{30,}|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)','[redacted credential]'
    $Value=$Value -replace '(?i)data:[^,\s]{1,100};base64,[A-Za-z0-9+/=_-]+','[omitted binary]'
    $Value=$Value -replace '(?i)(\b(?:api[_ -]?key|access[_ -]?token|refresh[_ -]?token|password|passwd|secret)\s*[:=]\s*)[^\s,;]{8,}','${1}[redacted credential]'
    $Value=$Value -replace '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{2048,}={0,2}(?![A-Za-z0-9+/])','[omitted opaque data]'
    if($Value.Length -gt 160000){$Value=$Value.Substring(0,160000)+' [truncated]'}
    $Value
}
function AICAP-Clean($Value,$Secrets,[int]$Depth=0){
    if($Depth -gt 45){return '[omitted: depth limit]'}
    if($null -eq $Value){return $null}
    if($Value -is [string]){return (AICAP-SafeText $Value $Secrets)}
    if($Value -is [System.Collections.IList]){
        $list=[Collections.Generic.List[object]]::new()
        foreach($item in $Value){$list.Add((AICAP-Clean $item $Secrets ($Depth+1)))}
        return ,($list.ToArray())
    }
    if($Value -is [System.Collections.IDictionary] -or $Value -is [pscustomobject]){
        $dict=$Value -is [System.Collections.IDictionary]
        $names=if($dict){$Value.Keys}else{$Value.PSObject.Properties.Name}
        $kind=if($dict){$Value['type']}else{$Value.PSObject.Properties['type'].Value}
        $thought=if($dict){$Value['thought']}else{$Value.PSObject.Properties['thought'].Value}
        if($kind -cin 'reasoning','thinking','redacted_thinking' -or $thought -eq $true){return @{type='hidden_reasoning';omitted=$true}}
        $map=[ordered]@{}
        foreach($key in $names){
            if([string]$key -match '(?i)^(?:authorization|proxy.authorization|headers|cookies?|set.cookie|x.api.key|x.goog.api.key|api[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|client[_-]?secret|password|encrypted[_-]?content|thinking|signature|thought[_-]?signature|image[_-]?url|image[_-]?base64|inline[_-]?data|file[_-]?data|base64|data)$'){
                $map[[string]$key]='[omitted]'
                continue
            }
            $v=if($dict){,$Value[$key]}else{,$Value.PSObject.Properties[$key].Value}
            $map[(AICAP-SafeText ([string]$key) $Secrets)]=(AICAP-Clean $v $Secrets ($Depth+1))
        }
        return $map
    }
    if($Value -is [ValueType]){return $Value}
    '[omitted]'
}
function AICAP-Write($Trace,[string]$Event,$Body,[int]$Status=0,[switch]$Json){
    if(!$Trace -or !(AICAP-Active $Trace.State)){return}
    $s=$Trace.State
    try{
        if($Json){
            if(([string]$Body).Length -gt 12582912){$Body=@{omitted='source body too large'}}
            else{try{$Body=ConvertFrom-Json -InputObject ([string]$Body) -ErrorAction Stop}catch{$Body=@{omitted='not JSON'}}}
        }
        $clean=AICAP-Clean $Body $Trace.Secrets
        $line=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');id=$Trace.Id;provider=$Trace.Provider;event=$Event;http_status=$Status;body=$clean}|ConvertTo-Json -Depth 50 -Compress -ErrorAction Stop
        $utf8=[Text.UTF8Encoding]::new($false)
        $bytes=$utf8.GetByteCount($line)+1
        if($bytes -gt 2097152){
            $line=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');id=$Trace.Id;provider=$Trace.Provider;event=$Event;http_status=$Status;body=@{omitted='sanitized record exceeds 2 MiB'}}|ConvertTo-Json -Compress
            $bytes=$utf8.GetByteCount($line)+1
        }
        [Threading.Monitor]::Enter($s.SyncRoot)
        try{
            if(!(AICAP-Active $s)){return}
            if($s.Bytes+$bytes -gt 33554432){$s.Enabled=$false;return}
            if(!(ADG-PlainPath $s.Path) -or ![IO.File]::Exists($s.Path)){$s.Enabled=$false;return}
            $disk=[IO.FileInfo]::new($s.Path).Length
            if($disk+$bytes -gt 33554432){$s.Enabled=$false;return}
            [IO.File]::AppendAllText($s.Path,$line+"`n",$utf8)
            $s.Bytes+=$bytes
        }finally{[Threading.Monitor]::Exit($s.SyncRoot)}
    }catch{}
}
function AICAP-Begin([string]$Provider,[string]$Payload,[string]$Secret=''){
    $s=AICAP-State
    if(!(AICAP-Active $s)){return}
    $trace=[pscustomobject]@{State=$s;Id=[guid]::NewGuid().ToString('N').Substring(0,16);Provider=$Provider;Secrets=@($Secret)}
    AICAP-Write $trace request $Payload -Json
    $trace
}
function AICAP-Response($Trace,[string]$Json){
    AICAP-Write $Trace response $Json 200 -Json
}
function AICAP-StreamEvent($Trace,$Event){
    if(!$Trace){return}
    $type=[string]$Event.type
    # Keep terminal wire response plus errors and output/tool deltas for interrupted streams.
    # Exclude hidden reasoning events entirely.
    if($type -match 'reasoning|thinking'){return}
    if($type -cin 'response.completed','response.failed','response.incomplete','error'){
        AICAP-Write $Trace response_event $Event 200
    }elseif($type -cin 'response.output_text.delta','response.refusal.delta','response.function_call_arguments.done','response.output_item.done'){
        AICAP-Write $Trace stream_event $Event 200
    }
}
function AICAP-Toggle($Owner){
    $old=AICAP-State
    if(AICAP-Active $old){AICAP-Stop;return 'AI 요청·응답 캡처를 껐어요. 이미 만든 파일은 로컬에 남습니다.'}
    $loc='%LOCALAPPDATA%\GongsaReview\AI-Capture'
    $lines=@(
        '앞으로 30분 동안 AI 요청과 응답의 JSON을 개발용으로 기록합니다. 앱을 닫거나 이 항목을 다시 휠클릭하면 중단됩니다.',
        '질문·답변·원문 발췌와 도구 결과가 남을 수 있습니다. 비공개 업무자료가 없는 테스트 공사에서만 권장합니다.',
        '인증 헤더·키 및 이미지 데이터는 기록하지 않습니다. 그래도 텍스트의 개인정보가 모두 제거되는 것은 아닙니다.',
        ('일반 진단 ZIP에는 포함되지 않습니다. 로컬 보관 위치: '+$loc),
        '기록을 시작할까요?'
    ) -join ([Environment]::NewLine+[Environment]::NewLine)
    $answer=[Windows.Forms.MessageBox]::Show($Owner,$lines,'개발용 AI 요청·응답 캡처','YesNo','Warning',[Windows.Forms.MessageBoxDefaultButton]::Button2)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return 'AI 요청·응답 캡처를 켜지 않았어요.'}
    try{[void](AICAP-Start);'AI 요청·응답 캡처 켜짐 (최대 30분) · '+$loc}
    catch{'로컬 캡처 폴더를 열 수 없어 시작하지 않았어요.'}
}
