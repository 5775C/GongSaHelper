#Requires -Version 5.1
function MP-Parts($Content,$Google){
    foreach($part in @($Content)){
        if($part -is [string]){$s=$part}
        elseif($part.type -cin 'input_text','output_text','text'){$s=[string]$part.text}
        elseif($part.type -ceq 'input_image' -and $part.image_url -cmatch '\Adata:(image/(?:png|jpeg|webp));base64,([A-Za-z0-9+/=]+)\z'){
            if($Google){@{inlineData=@{mimeType=$Matches[1];data=$Matches[2]}}}
            else{@{type='image';source=@{type='base64';media_type=$Matches[1];data=$Matches[2]}}}
            continue
        }else{throw '지원하지 않는 첨부 형식입니다.'}
        if($s.Trim()){if($Google){@{text=$s}}else{@{type='text';text=$s}}}
    }
}
function MP-Body($Route,$Packet,[string]$ClaudeTtl=''){
    MP-Assert $Route $Packet.model
    $google=$Route -ceq 'Gemini'
    $field=if($google){'parts'}else{'content'}
    $history=[Collections.Generic.List[object]]::new()
    $system=[string]$Packet.instructions
    foreach($m in @($Packet.input)){
        if($m.vendorSkip){continue}
        if($m.vendorTurn){$history.Add($m.vendorTurn);continue}
        $role='user'
        if($m.type -ceq 'function_call_output'){
            $tool=$script:mpCalls[$m.call_id]
            if(!$tool){throw '도구 응답을 확인할 수 없습니다.'}
            $pieces=@(MP-Parts $m.output $google)
            if($google){
                $fr=@{name=$tool.name;response=@{result=(@($pieces|ForEach-Object {$_.text}) -join " ")}}
                if($tool.id){$fr.id=$tool.id}
                $parts=@(@{functionResponse=$fr})+@($pieces|Where-Object inlineData)
            }else{$parts=@(@{type='tool_result';tool_use_id=$tool.id;content=$pieces})}
        }elseif($m -is [string]){$parts=@(MP-Parts $m $google)}
        else{
            if($m.role -ceq 'assistant'){$role=if($google){'model'}else{'assistant'}}
            elseif($m.role -cnotin 'user','developer','system'){throw '지원하지 않는 메시지 형식입니다.'}
            $parts=@(MP-Parts $m.content $google)
            if($m.role -cin 'developer','system' -and !$history.Count){$system+=[Environment]::NewLine+(@($parts|ForEach-Object {$_.text}) -join ' ');continue}
        }
        if(!$parts.Count){continue}
        if($history.Count -and $role -eq 'user' -and $history[-1].role -eq 'user'){$history[-1][$field]+=$parts}
        else{$history.Add(@{role=$role;$field=$parts})}
    }
    if($google){
        $body=@{contents=$history.ToArray()}
        if($system){$body.systemInstruction=@{parts=@(@{text=$system})}}
    }else{
        $body=@{model=$Packet.model;max_tokens=64000;messages=$history.ToArray()}
        if($system){$body.system=$system}
        if($ClaudeTtl -cin '5m','1h'){$body.cache_control=@{type='ephemeral';ttl=$ClaudeTtl}}
    }
    if($Packet.text.format.schema){
        if($google){$body.generationConfig=@{responseMimeType='application/json';responseJsonSchema=$Packet.text.format.schema}}
        else{$body.output_config=@{format=@{type='json_schema';schema=$Packet.text.format.schema}}}
    }
    if($Packet.reasoning.effort -or $Packet.service_tier){
        if($Packet.service_tier -and $Packet.service_tier -cne 'fast'){throw '지원하지 않는 처리 등급입니다.'}
        $opt=AIO-Resolve $Route ([string]$Packet.model) ([pscustomobject]@{Route=$Route;Model=[string]$Packet.model;Effort=[string]$Packet.reasoning.effort;Fast=($Packet.service_tier -ceq 'fast')})
        if($opt.Effort){
            if($google){
                if(!$body.generationConfig){$body.generationConfig=@{}}
                $body.generationConfig.thinkingConfig=@{thinkingLevel=$opt.Effort.ToUpperInvariant()}
            }else{
                if(!$body.output_config){$body.output_config=@{}}
                $body.output_config.effort=$opt.Effort
            }
        }
        if($opt.Fast){$body.speed='fast'}
    }
    $defs=@(foreach($ns in $Packet.tools){
        if($ns.name -cne 'artcraft'){throw '지원하지 않는 도구입니다.'}
        foreach($fn in $ns.tools){
            $def=@{name=$fn.name;description=$fn.description}
            if($google){$def.parametersJsonSchema=$fn.parameters}else{$def.input_schema=$fn.parameters}
            $def
        }
    })
    if($defs.Count){
        if($google){
            $body.tools=@(@{functionDeclarations=$defs})
            if($Packet.tool_choice -cin 'required','none'){
                $body.toolConfig=@{functionCallingConfig=@{mode=$(if($Packet.tool_choice -eq 'required'){'ANY'}else{'NONE'})}}
            }
        }else{
            $body.tools=$defs
            if($Packet.tool_choice -ceq 'none'){$body.tool_choice=@{type='none'}}
            elseif($Packet.tool_choice -ceq 'required'){
                if(($Packet.model -creplace '-\d{4}-?\d{2}-?\d{2}$','') -cin 'claude-opus-5-5','claude-sonnet-5-5'){
                    $body.tool_choice=@{type='auto'}
                    $body.system=[string]$body.system+[Environment]::NewLine+'Before giving any factual conclusion, call the relevant original-source tool first. If the source cannot be verified, state what could not be verified.'
                }else{$body.tool_choice=@{type='any'}}
            }
        }
    }
    $body
}
function MP-Reply($Route,$Slug,$Raw,[string]$ClaudeTtl=''){
    MP-Assert $Route $Slug
    $google=$Route -ceq 'Gemini'
    if($google){
        $v=$Raw.modelVersion;$c=$Raw.candidates[0]
        if($c.finishReason -cne 'STOP'){throw 'Gemini 응답이 완료되지 않았습니다.'}
        $native=$c.content;$items=$native.parts
        $u=$Raw.usageMetadata;$read=[long]$u.cachedContentTokenCount;$all=$u.promptTokenCount;$out=[long]$u.candidatesTokenCount+[long]$u.thoughtsTokenCount
    }else{
        $v=$Raw.model
        if($Raw.stop_reason -cnotin 'end_turn','tool_use'){throw 'Claude 응답이 완료되지 않았습니다.'}
        $items=$Raw.content;$native=@{role='assistant';content=$items}
        $u=$Raw.usage;$read=[long]$u.cache_read_input_tokens;$all=[long]$u.input_tokens+$read+[long]$u.cache_creation_input_tokens;$out=$u.output_tokens
    }
    if($v -cnotmatch ('\A'+[regex]::Escape($Slug)+'(?:-\d{4}-?\d{2}-?\d{2})?\z')){throw '응답 모델이 선택과 다릅니다.'}
    if(!$script:mpCalls){$script:mpCalls=@{}}
    $output=@(foreach($part in $items){
        if($part.functionCall -or $part.type -ceq 'tool_use'){
            if($google){$call=$part.functionCall;$params=$call.args}else{$call=$part;$params=$part.input}
            $cid=[guid]::NewGuid().ToString('N')
            $script:mpCalls[$cid]=@{name=$call.name;id=$call.id}
            if($null -eq $params){$params=@{}}
            @{type='function_call';namespace='artcraft';name=$call.name;call_id=$cid;arguments=(ConvertTo-Json -InputObject $params -Depth 24 -Compress)}
        }elseif($part.text -and !$part.thought){
            @{type='message';role='assistant';content=@(@{type='output_text';text=$part.text})}
        }
    })
    if(!$output.Count){throw '응답이 비어 있습니다.'}
    $output[0].vendorTurn=$native
    for($i=1;$i -lt $output.Count;$i++){$output[$i].vendorSkip=$true}
    $reply=@{status='completed';model=$Slug;output=$output}
    if(!$google -and $u.speed -cin 'fast','standard'){$reply.service_tier=[string]$u.speed}
    if($u){$reply.usage=@{input_tokens=$all;output_tokens=$out;input_tokens_details=@{cached_tokens=$read;cache_write_tokens=0}}}
    if(!$google -and $u){
        $d=$reply.usage.input_tokens_details
        $d.cache_write_tokens=[long]$u.cache_creation_input_tokens
        if($u.cache_creation){
            $d.write5m=[long]$u.cache_creation.ephemeral_5m_input_tokens
            $d.write1h=[long]$u.cache_creation.ephemeral_1h_input_tokens
        }elseif($ClaudeTtl -ceq '5m'){$d.write5m=$d.cache_write_tokens}
        elseif($ClaudeTtl -ceq '1h'){$d.write1h=$d.cache_write_tokens}
    }
    $reply|ConvertTo-Json -Depth 40 -Compress|ConvertFrom-Json
}
function MP-Request($Route,$Packet,$Secret,[string]$ClaudeTtl=''){
    if(!$Secret -or $Route -cnotin 'Gemini','Claude'){throw 'API 연결을 확인하세요.'}
    $body=MP-Body $Route $Packet $ClaudeTtl
    if($Route -ceq 'Gemini'){
        $uri='https://generativelanguage.googleapis.com/v1beta/models/'+$Packet.model+':generateContent'
        $headers=@{'x-goog-api-key'=$Secret}
    }else{
        $uri='https://api.anthropic.com/v1/messages'
        $headers=@{'x-api-key'=$Secret;'anthropic-version'='2023-06-01'}
    }
    $wire=$body|ConvertTo-Json -Depth 55 -Compress
    $capture=AICAP-Begin $Route $wire $Secret
    $bytes=[Text.Encoding]::UTF8.GetBytes($wire)
    try{
        $r=Invoke-WebRequest -Uri $uri -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $bytes -MaximumRedirection 0 -TimeoutSec 0 -UseBasicParsing -ErrorAction Stop
        $json=Read-OpenAIUtf8 $r
        AICAP-Response $capture $json
        $raw=$json|ConvertFrom-Json -ErrorAction Stop
    }catch{
        $status=[int]$_.Exception.Response.StatusCode
        AICAP-Write $capture transport_error $null $status
        throw ("$Route API 요청 실패 (HTTP "+$status+'). 자동 전환하지 않았습니다.')
    }
    MP-Reply $Route $Packet.model $raw $ClaudeTtl
}
