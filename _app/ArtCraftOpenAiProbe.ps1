#Requires -Version 5.1
function OAP-ErrorBody([string]$Body,[string]$Key){
    if(!$Body){return '(서버 응답 본문 없음)'}
    try{$parsed=ConvertFrom-Json -InputObject $Body -ErrorAction Stop}
    catch{return '(JSON이 아닌 서버 본문은 민감정보 보호를 위해 표시하지 않습니다.)'}
    $clean=AICAP-Clean $parsed @($Key)
    $safe=ConvertTo-Json -InputObject $clean -Depth 48
    $safe=$safe -replace '(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b','[이메일 가림]'
    $safe=$safe -replace '(?i)\b(?:org|proj|user|sess|acct)[_-][A-Z0-9_-]{5,}\b','[계정 식별자 가림]'
    $safe=$safe -replace '(?i)https?://[^\s"<>?]+\?[^\s"<>]+','[쿼리 포함 URL 가림]'
    $safe=$safe -replace '(?im)("(?:organization|project|user|email|phone|name|address|ip_address|token|session|credential)(?:[_-]?id)?"\s*:\s*)"(?:\\.|[^"\\])*"','$1"[가림]"'
    $safe
}
function OAP-Wire([string]$Key,[ValidateSet('models','responses')][string]$Path,[string]$Payload){
    $req=[Net.HttpWebRequest][Net.WebRequest]::Create('https://api.openai.com/v1/'+$Path)
    $req.Timeout=20000;$req.ReadWriteTimeout=20000;$req.AllowAutoRedirect=$false
    $req.Headers['Authorization']='Bearer '+$Key
    $req.Method=if($Path -ceq 'models'){'GET'}else{'POST'}
    $res=$null
    try{
        if($Path -ceq 'responses'){
            $buf=[Text.Encoding]::UTF8.GetBytes($Payload)
            $req.ContentType='application/json; charset=utf-8';$req.ContentLength=$buf.Length
            $out=$req.GetRequestStream();try{$out.Write($buf,0,$buf.Length)}finally{$out.Dispose()}
        }
        try{$res=$req.GetResponse()}catch [Net.WebException]{
            $res=$_.Exception.Response
            if(!$res){return @{Code=0;Body='';ReadFailed=$false}}
        }
        $code=[int]$res.StatusCode
        try{
            $reader=[IO.StreamReader]::new($res.GetResponseStream(),[Text.Encoding]::UTF8)
            try{
                $chars=[char[]]::new(2097153);$count=$reader.ReadBlock($chars,0,$chars.Length)
                if($count -ge $chars.Length){return @{Code=$code;Body='';TooLarge=$true}}
                return @{Code=$code;Body=([string]::new($chars,0,$count))}
            }finally{$reader.Dispose()}
        }catch{return @{Code=$code;Body='';ReadFailed=$true}}
    }catch{return @{Code=0;Body='';ReadFailed=$false}}
    finally{if($res){$res.Dispose()}}
}
function OAP-Result([string]$Phase,$Reply,[string]$Key,[string]$Notice){
    $body=if($Reply.TooLarge){'(서버 응답이 안전 표시 한도를 초과했습니다.)'}elseif($Reply.ReadFailed){'(서버 응답 본문을 읽지 못했습니다.)'}else{OAP-ErrorBody $Reply.Body $Key}
    @{Ok=$false;Details=($Phase+' | '+$(if($Reply.Code){'HTTP '+$Reply.Code}else{'HTTP 응답 없음'})+[Environment]::NewLine+$Notice+[Environment]::NewLine+[Environment]::NewLine+$body)}
}
function Invoke-ArtCraftOpenAiProbe([string]$Key,[string]$Model,$Progress,[scriptblock]$Send={param($k,$p,$b) OAP-Wire $k $p $b}){
    $Key=Get-KeyValue $Key
    if($Model -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$'){throw '테스트할 OpenAI 모델을 선택하세요.'}
    $list=& $Send $Key 'models' ''
    if($list.Code -ne 200 -or $list.TooLarge -or $list.ReadFailed){return (OAP-Result '모델 조회' $list $Key '모델 목록을 확인하지 못했습니다. 질문은 보내지 않았습니다.')}
    try{$catalog=ConvertFrom-Json -InputObject $list.Body -ErrorAction Stop
        if(!$catalog.PSObject.Properties['data']){throw 'MODEL_LIST_SHAPE'}
        $ids=@($catalog.data|ForEach-Object {[string]$_.id})
    }catch{return (OAP-Result '모델 조회' $list $Key '모델 목록 형식을 확인하지 못했습니다. 질문은 보내지 않았습니다.')}
    if($ids -cnotcontains $Model){return @{Ok=$false;Details='모델 목록에 선택한 모델이 없습니다. 다른 모델을 선택하세요. 질문은 보내지 않았습니다.'}}
    $packet=[ordered]@{model=$Model;input='OK';store=$false;max_output_tokens=16}
    $effort=(AIO-Resolve 'ApiKey' $Model $null -Initial).Effort
    if($effort){$packet['reasoning']=@{effort=$effort}}
    if($Progress){$Progress.Label='모델에 테스트 질문 1건 전송 중'}
    $wire=ConvertTo-Json -InputObject $packet -Depth 5 -Compress
    $reply=& $Send $Key 'responses' $wire
    if($reply.Code -eq 200 -and !$reply.TooLarge -and !$reply.ReadFailed){
        try{
            $obj=ConvertFrom-Json -InputObject $reply.Body -ErrorAction Stop
            $clipped=($obj.status -ceq 'incomplete' -and $obj.incomplete_details.reason -ceq 'max_output_tokens')
            if($obj.object -ceq 'response' -and !$obj.error -and ($obj.status -ceq 'completed' -or $clipped)){
                return @{Ok=$true;Model=$Model;Clipped=$clipped;Catalog=$ids}
            }
        }catch{}
    }
    $how=if($effort){'초기 검토 기본 추론 강도: '+$effort}else{'별도 추론 강도 없음'}
    $optionError=ARA-OpenAiOptionHttp $reply.Code $wire $reply.Body
    $note=if($optionError){[Environment]::NewLine+(ARA-Ui $optionError)+' 연결 테스트는 초기 검토 기본 옵션을 검사합니다.'}else{''}
    OAP-Result '응답 생성' $reply $Key ("모델: $Model / $how / 자동 재전송 없음"+$note)
}
function Show-ArtCraftOpenAiProbeError($Owner,[string]$Details){
    $dialog=[Windows.Forms.Form]::new()
    try{
        $dialog.Text='OpenAI API 연결 테스트 오류';$dialog.StartPosition='CenterParent';$dialog.Size=[Drawing.Size]::new(740,470);$dialog.MinimumSize=[Drawing.Size]::new(480,300)
        $body=[Windows.Forms.TextBox]::new();$body.Dock='Fill';$body.Multiline=$true;$body.ReadOnly=$true;$body.WordWrap=$false;$body.ScrollBars='Both'
        $body.AccessibleName='민감정보를 가린 서버 오류 응답';$body.Text=($Details -replace '\r?\n',[Environment]::NewLine)
        $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Bottom';$bar.Height=42
        $copy=[Windows.Forms.Button]::new();$copy.Text='전체 복사';$copy.AutoSize=$true;$copy.Tag=$body
        $copy.Add_Click({param($sender,$eventArgs);try{[Windows.Forms.Clipboard]::SetText($sender.Tag.Text)}catch{$sender.Tag.Focus();$sender.Tag.SelectAll()}})
        $close=[Windows.Forms.Button]::new();$close.Text='닫기';$close.DialogResult='OK'
        $bar.Controls.Add($copy);$bar.Controls.Add($close);$dialog.Controls.Add($body);$dialog.Controls.Add($bar);$dialog.CancelButton=$close
        $body.Select(0,0)
        [void]$dialog.ShowDialog($Owner)
    }finally{$dialog.Dispose()}
}
