#Requires -Version 5.1
# A section reply can be saved only from an explicitly sent scope draft and a
# body read from its exact registered source revision. Ordinary chats are not captured.
function STN-Key($Project,$Tag){
    if(!$Project -or !$Tag -or !$Tag.Doc -or $Tag.Doc.Case -cne $Project.Case -or
       $Tag.Doc.Id -cnotmatch '^[a-f0-9]{24}$' -or $Tag.Doc.Sha -cnotmatch '^[a-f0-9]{64}$' -or
       !$Tag.Row.Location -or !$Tag.Row.ExactSourceText){return}
    $r=$Tag.Row;$source=E-Hash ([Text.Encoding]::UTF8.GetBytes([string]$r.ExactSourceText))
    $seed=@($Project.Id,$Tag.Doc.Id,$Tag.Doc.Sha,$Tag.OutlinePath,$r.Location,$r.Page,$r.ExactSourceLastPage,$r.Sheet,$r.Cell,$r.DerivedSha,$source) -join [char]31
    [pscustomobject]@{Key=(E-Hash ([Text.Encoding]::UTF8.GetBytes($seed)));ProjectId=$Project.Id;Root=$Project.Path;Case=$Project.Case;DocId=$Tag.Doc.Id;DocSha=$Tag.Doc.Sha;
        Page=[int]$r.Page;LastPage=[int]$r.ExactSourceLastPage;Sheet=[string]$r.Sheet;Cell=[string]$r.Cell;Location=[string]$r.Location;DerivedSha=[string]$r.DerivedSha}
}
function STN-Arm($Tag,[string]$Draft){
    $k=STN-Key $script:managedProject $Tag
    $script:stnDraft=$null
    if($k -and $script:currentThread -and $Draft){$script:stnDraft=[pscustomobject]@{Scope=$k;Thread=$script:currentThread.Id;Question=$Draft.Trim()}}
}
function STN-SendScope([string]$Question,$Allowed){
    $d=$script:stnDraft
    if(!$d -or !$script:managedProject -or !$script:currentThread -or $d.Thread -cne $script:currentThread.Id -or $d.Question -cne $Question.Trim() -or
       $d.Scope.ProjectId -cne $script:managedProject.Id -or $d.Scope.Root -ine $script:managedProject.Path -or $d.Scope.Case -cne (Current-Case)){return}
    $matches=@($Allowed|Where-Object {$_.Case -ceq $d.Scope.Case -and $_.Id -ceq $d.Scope.DocId -and $_.Sha -ceq $d.Scope.DocSha})
    if($matches.Count -ne 1){throw '이 시방서가 현재 채팅 근거 범위에서 빠져 있어요. 근거 파일에서 선택해 주세요.'}
    $null=E-OriginalPath $d.Scope.Root $matches[0]
    $d.Scope
}
function STN-Live($Scope){
    if(!$Scope -or !$script:managedProject -or $Scope.ProjectId -cne $script:managedProject.Id -or
       $Scope.Root -ine $script:managedProject.Path -or $Scope.Case -cne (Current-Case)){return}
    $rows=@($script:catalog|Where-Object {$_.Case -ceq $Scope.Case -and $_.Id -ceq $Scope.DocId -and $_.Sha -ceq $Scope.DocSha})
    if($rows.Count -ne 1){return}
    try{
        $null=E-OriginalPath $Scope.Root $rows[0]
        if($Scope.DerivedSha){
            $item=HPAR-Find $Scope.Root $rows[0]
            if(!$item -or $item.Sha -cne $Scope.DerivedSha){return}
        }
        $rows[0]
    }catch{}
}
function STN-HasRead($State,$Scope){
    if(!$State -or !$State.UsedReads -or !$State.Map){return $false}
    foreach($id in $State.UsedReads.Keys){
        $d=$State.Map[$id]
        if(!$d -or $d.Id -cne $Scope.DocId -or $d.Sha -cne $Scope.DocSha){continue}
        foreach($s in @($State.UsedReads[$id])){
            $loc=[string]$s.location
            if(!$s.text -or !$loc){continue}
            if($Scope.Page -gt 0){
                if($loc -match '^PDF ([1-9][0-9]{0,8})쪽(?:\D|$)' -and [int]$Matches[1] -ge $Scope.Page -and
                   [int]$Matches[1] -le [Math]::Max($Scope.Page,$Scope.LastPage)){return $true}
            }elseif($Scope.Sheet -and $Scope.Cell){
                $target=[regex]::Match($Scope.Cell,'[0-9]+$').Value
                if($target -and $loc -ceq ($Scope.Sheet+' · '+$target+'행')){return $true}
            }elseif($loc -ceq $Scope.Location){return $true}
        }
    }
    return $false
}
function STN-Store($Context,[string]$AnswerText){
    $k=$Context.BoardScope
    if(!(STN-Live $k) -or !(STN-HasRead $Context.LocalAction $k) -or !$AnswerText.Trim() -or
       $AnswerText -match '등록한 원본에서 이번 질문의 근거를 읽지 못했습니다|^\s*\[\[WORK\]\]'){return $false}
    $raw=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($match in [regex]::Matches($AnswerText,'\[\[(?:DOC|LOC|REF):((?:[DV][1-9]\d{0,3})|(?:C[A-F0-9]{10}-[1-9]\d?))\|([^\]\r\n]{1,150})\]\]')){
        if($raw.Count -ge 8){break}
        if(!$seen.Add($match.Groups[1].Value)){continue}
        $v=SVR-Evidence $Context $match.Groups[1].Value ([pscustomobject]@{DocId=''})
        if($v){$raw.Add($v)}
    }
    $body=$AnswerText -replace '\[\[(?:DOC|LOC|REF):[^\[\]\r\n|]+\|([^\[\]\r\n]+)\]\]','$1' -replace '(?m)^\s*\[\[(?:ASK|CADVIEW):[^\r\n]*\]\]\s*$',''
    $body=AP-SafeText $body @($key.Text,$lawOc.Text,(Get-ArtCraftActiveLawOc))
    $body=$body.Trim()
    if(!$body){return $false}
    $limited=($body.Length -gt 10000)
    if($limited){$body=$body.Substring(0,10000)}
    $data=[ordered]@{body=$body;limited=$limited;links=$raw.ToArray();at=[DateTimeOffset]::UtcNow.ToString('o')}
    $db=AD-ProjectDb $script:managedProject
    AD-Exec $db "CREATE TABLE IF NOT EXISTS ac_outline_chat_result (key TEXT PRIMARY KEY, document_id TEXT NOT NULL, document_sha TEXT NOT NULL, answer_json TEXT NOT NULL CHECK(json_valid(answer_json)));"
    $fields=(@($k.Key,$k.DocId,$k.DocSha,(ConvertTo-Json -InputObject $data -Depth 12 -Compress))|ForEach-Object {AD-Literal $_}) -join ','
    AD-Exec $db ('INSERT OR REPLACE INTO ac_outline_chat_result VALUES ('+$fields+');')
    return $true
}
function STN-Read($Tag){
    try{
        $k=STN-Key $script:managedProject $Tag
        if(!(STN-Live $k)){return}
        $db=AD-ProjectDb $script:managedProject
        if(![IO.File]::Exists($db) -or !@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_outline_chat_result';" -ReadOnly).Count){return}
        $r=@(AD-Query $db ('SELECT answer_json FROM ac_outline_chat_result WHERE key='+(AD-Literal $k.Key)+' AND document_id='+(AD-Literal $k.DocId)+' AND document_sha='+(AD-Literal $k.DocSha)+';') -ReadOnly)
        if($r.Count -eq 1 -and $r[0].answer_json.Length -le 72000){$r[0].answer_json|ConvertFrom-Json -ErrorAction Stop}
    }catch{}
}
function STN-Paint($Box,$Tag){
    $saved=STN-Read $Tag
    if(!$saved){
        STB-Paragraph $Box '이 세부 항목만 따로 검토한 답변은 아직 저장되지 않았어요.'
        return
    }
    $at=AP-ShowTurnTime ([string]$saved.at)
    if($at){STB-Paragraph $Box ('이 항목의 채팅 검토 · '+$at)}
    $rows=@([string]$saved.body -split '\r?\n')
    for($i=0;$i -lt $rows.Count;$i+=9){
        STB-Paragraph $Box ($rows[$i..([Math]::Min($i+8,$rows.Count-1))] -join [Environment]::NewLine)
    }
    if($saved.limited){STB-Paragraph $Box '나머지 답변은 채팅에서 확인해 주세요.'}
    foreach($ref in @($saved.links|Where-Object {$_ -and $_.Label}|Select-Object -First 8)){
        STB-Link $Box ([string]$ref.Label) $ref
    }
}
