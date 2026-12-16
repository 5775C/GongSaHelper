
#Requires -Version 5.1
function SRU-Path($Project){
    if(!$Project -or $Project.Id -cnotmatch '^[a-f0-9]{32}$'){throw '공사를 확인해 주세요.'}
    AP-AssertPlain $Project.Path
    Join-Path $Project.Path '시방서_요구사항.json'
}
function SRU-Read($Project,$Catalog){
    try {
        $p=SRU-Path $Project
        if(![IO.File]::Exists($p)){return}
        AP-AssertPlain $p
        $f=Get-Item -LiteralPath $p
        if($f.Length -gt 3MB){return}
        $data=[IO.File]::ReadAllText($p,[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop
        if($data.Schema -cne 'artcraft.spec-requirements.v1' -or $data.ProjectId -cne $Project.Id -or @($data.Entries).Count -gt 320){return}
        $ids=@{}
        $tags=Get-ArtCraftIntakeTagMap $Project
        foreach($d in @($Catalog|Where-Object {SR-IsSpec $Project $_ $tags})){$ids[[string]$d.Id]=[string]$d.Sha}
        foreach($r in @($data.Entries)){
            if($ids[[string]$r.DocId] -ceq $r.DocSha){$r}
        }
    }catch{}
}
function SRU-Write($Project,$Entries){
    $p=SRU-Path $Project
    if([IO.File]::Exists($p)){AP-AssertPlain $p}
    $data=[ordered]@{Schema='artcraft.spec-requirements.v1';ProjectId=$Project.Id;UpdatedUtc=[DateTimeOffset]::UtcNow.ToString('o');Entries=@($Entries|Select-Object -First 320)}
    $json=$data|ConvertTo-Json -Depth 10
    if([Text.Encoding]::UTF8.GetByteCount($json) -gt 3MB){throw '시방서 요구사항 저장 한도를 넘었습니다.'}
    $temp=$p+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temp,$json,[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($p)){[IO.File]::Replace($temp,$p,[NullString]::Value)}else{[IO.File]::Move($temp,$p)}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function SRU-Prepare($Run){
    if(!(UR-Same $Run)){return}
    $docs=@($Run.ReviewDocs)
    if(!$docs.Count){return}
    $p=$script:managedProject
    $previous=@{}
    foreach($x in @(SRU-Read $p $docs)){$previous[[string]$x.Id]=$x}
    $found=@(SR-Collect $p $docs|Select-Object -First 320)
    foreach($x in $found){
        $old=$previous[[string]$x.Id]
        if($old -and $old.DocSha -ceq $x.DocSha -and $old.Quote -ceq $x.Quote){
            foreach($prop in 'Summary','Detail','Laws','OfficialLaws'){$x|Add-Member NoteProperty $prop $old.$prop -Force}
        }
    }
    SRU-Write $p $found
    SR-Packet $found
}
function SRU-AddToPayload([string]$Json,$Packet,[switch]$Pilot){
    if(!$Packet -or !@($Packet.Rows).Count -or !$Packet.Json){return $Json}
    $payload=$Json|ConvertFrom-Json -ErrorAction Stop
    $ending=@'
같은 section_id에 속한 세부 항목은 같은 대항목입니다. 관련 법령은 대항목 전체 문맥에서 고르고, 직접 언급되거나 관련성이 설명되는 후보만 대항목 대표 ID에 한 번 기록하세요. 각 항목의 원문 위치와 세부 요지는 그대로 유지하세요.
첨부된 requirements는 시방서 원문 발췌입니다. 발췌에서 직접 뒷받침되는 항목만 요약하고 원문 ID를 유지하세요. 관련 법령 제목·조·항은 후보일 뿐이며 값을 모르면 생략하세요. URL과 적합 판정은 반환하지 마세요. 답변 맨 끝에 spec_analysis 코드 블록 하나를 넣고 JSON 객체로 작성하세요. 형식: {"items":[{"id":"원문 ID","summary":"요지","detail":"검토할 내용","laws":[{"name":"법령명","article":"제1조","paragraph":1}]}]}. 이 발췌로 나머지 문서까지 읽었다고 말하지 마세요.
'@
    $payload.instructions=[string]$payload.instructions+[Environment]::NewLine+$ending
    $payload.input=[string]$payload.input+[Environment]::NewLine+'requirements: '+[string]$Packet.Json
    $next=$payload|ConvertTo-Json -Depth 18 -Compress
    if(($Pilot -and [Text.Encoding]::UTF8.GetByteCount($next) -gt 24000) -or [Text.Encoding]::UTF8.GetByteCount($next) -gt 40000){return $Json}
    $next
}
function SRU-ApplyEnrichment($Context,[string]$Text){
    if(!$Context -or !$Context.SpecPacket -or !@($Context.SpecPacket.Rows).Count -or !$script:managedProject -or $Context.Case -cne (Current-Case)){return $Text}
    try{
        $r=SR-ParseEnrichment $Text @($Context.SpecPacket.Rows)
        $rows=@(SRU-Read $script:managedProject $script:catalog)
        $good=@{}
        foreach($m in @($r.Items)){$good[[string]$m.Id]=$m}
        foreach($x in $rows){
            $m=$good[[string]$x.Id]
            if(!$m){continue}
            foreach($prop in 'Summary','Detail','Laws'){$x|Add-Member NoteProperty $prop $m.$prop -Force}
        }
        if($good.Count){SRU-Write $script:managedProject $rows}
        return [string]$r.Text
    }catch{return ($Text -replace '(?ms)^\s*\x60{3}spec_analysis\b.*?(?:^\s*\x60{3}\s*$|\z)','').Trim()}
}
function SRU-LawKey($r){
    [pscustomobject]@{Id=$r.Id;DocId=$r.DocId;Sha=$r.DocSha;FileName=$r.DocName;Locator=$r.Location;Title=$r.Title;Text=$r.Quote;Summary=$r.Summary}
}
function SRU-StartLawVerification($Project,$Rows,[string]$Credential){
    if(!$Project -or !$Rows -or $script:sruLawJob){return}
    $jobs=[Collections.Generic.List[object]]::new();$left=3
    foreach($r in @($Rows)){
        if($left -le 0){break}
        $batch=@(foreach($x in @($r.Laws|Select-Object -First $left)){
            [pscustomobject]@{Title=[string]$x.Name;Article=$x.Article;Branch=$x.Branch;Paragraph=$x.Paragraph;Reason='시방서 요구사항에서 제안한 관련 후보'}
        })
        if(!$batch.Count){continue}
        $jobs.Add([pscustomobject]@{Row=(SRU-LawKey $r);Candidates=$batch})
        $left-=$batch.Count
    }
    if(!$jobs.Count){return}
    $p=[PowerShell]::Create()
    try{
        $work={param($Main,$Items,$Secret)
            $ErrorActionPreference='Stop'
            . $Main -CoreOnly
            foreach($x in $Items){
                $r=@(Resolve-ArtCraftSpecLawCandidates @($x.Candidates) $Secret)
                [pscustomobject]@{Key=$x.Row;Resolved=$r}
            }
        }
        [void]$p.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($jobs.ToArray()).AddArgument($Credential)
        $call=$p.BeginInvoke()
        $tm=[Windows.Forms.Timer]::new();$tm.Interval=300
        $script:sruLawJob=[pscustomobject]@{Pipe=$p;Call=$call;Timer=$tm;Project=$Project}
        $tm.Add_Tick({
            param($sender,$ev)
            $j=$script:sruLawJob
            if(!$j -or !$j.Call.IsCompleted){return}
            $sender.Stop()
            try{
                $results=@($j.Pipe.EndInvoke($j.Call))
                if(DT-SameProject $j.Project){
                    $rows=@(SRU-Read $j.Project $script:catalog)
                    foreach($x in $results){
                        $hit=@($rows|Where-Object {$_.Id -ceq $x.Key.Id -and $_.DocSha -ceq $x.Key.Sha})
                        if($hit.Count -ne 1){continue}
                        $classified=@(SL-CacheRows $x.Resolved | Select-Object -First 3)
                        $verified=@($classified|Where-Object Url)
                        $hit[0]|Add-Member NoteProperty OfficialLaws $verified -Force
                        if($classified.Count){[void](Save-ArtCraftSpecLawCache $j.Project $x.Key $classified)}
                    }
                    if($results.Count){SRU-Write $j.Project $rows}
                    if($script:stUi -and $tabs.SelectedTab -eq $script:stUi.Page){ST-Refresh}
                }
            }catch{Write-ArtCraftDiagnosticFailure Law spec_law_verify_failed '-' $_}
            finally{$sender.Dispose();$j.Pipe.Dispose();$script:sruLawJob=$null}
        })
        $tm.Start()
    }catch{$p.Dispose();$script:sruLawJob=$null}
}
function SRU-Followup([string]$Payload,$Project,$Catalog,[string]$Question){
    if(!$Project -or !$Question -or $Question -notmatch '법령|법률|조문|법제처|시방서|요구사항'){return $Payload}
    try{
        $base=@(SRU-Read $Project $Catalog)
        $groups=@(SG-Groups $base)
        $rows=@($groups)+@($base|Where-Object {@($_.OfficialLaws).Count})
        $selected=@(@(foreach($r in $rows){
            $file=[IO.Path]::GetFileNameWithoutExtension([string]$r.DocName)
            $match=($file.Length -ge 4 -and $Question.IndexOf($file,[StringComparison]::OrdinalIgnoreCase) -ge 0)
            if(!$match -and [string]$r.Title -and ([string]$r.Title).Length -ge 4){$match=$Question.IndexOf([string]$r.Title,[StringComparison]::OrdinalIgnoreCase) -ge 0}
            if(!$match){foreach($law in @($r.OfficialLaws)){if($law.Title -and $Question.IndexOf([string]$law.Title,[StringComparison]::OrdinalIgnoreCase) -ge 0){$match=$true;break}}}
            if($match){
                $md=@(Read-ArtCraftSpecLawCache $Project (SRU-LawKey $r)|Where-Object Url)
                if($md.Count){[pscustomobject]@{file=$r.DocName;locator=$r.Location;title=$r.Title;previous_law_hints=@($md|Select-Object Title,Article,Branch,Paragraph,AsOf)}}
            }
        })|Select-Object -First 4)
        if(!$selected.Count){return $Payload}
        $p=$Payload|ConvertFrom-Json -ErrorAction Stop
        $hint='이 공사에서 이전에 연결한 법령 탐색 힌트입니다. 적용성·개정은 다시 확인하세요. '+($selected|ConvertTo-Json -Depth 6 -Compress)
        if($p.input -is [string]){$p.input+=([Environment]::NewLine+$hint)}
        elseif($p.input -is [array]){
            # Keep evidence images, chat history and typed context intact.
            $p.input=@($p.input)+@([ordered]@{role='user';content=@([ordered]@{type='input_text';text=$hint})})
        }else{return $Payload}
        return ($p|ConvertTo-Json -Depth 22 -Compress)
    }catch{return $Payload}
}

function SRU-LawCandidateRows($Requirement,$Doc) {
    $prepared=[ordered]@{}
    foreach($law in @(SL-CacheRows $Requirement.OfficialLaws)){
        $k=([string]$law.Title -replace '\s','')+'|'+[int]$law.Article+'|'+[int]$law.Branch+'|'+[int]$law.Paragraph
        $prepared[$k]=[pscustomobject]@{
            Label=[string]$law.Label; Url=[string]$law.Url; Notice=[string]$law.Notice; Reason=[string]$law.Reason
            DocId=[string]$Doc.Id; DocSha=[string]$Doc.Sha; Case=[string]$Doc.Case
            Verified=([string]$law.Status -ceq 'verified'); CanOpen=([string]$law.Url -and (SL-IsOfficialLink ([string]$law.Url)))
        }
    }
    foreach($hint in @($Requirement.Laws | Where-Object {$_ -and $_.Name} | Select-Object -First 4)){
        $name=SL-SafeText ([string]$hint.Name) 85
        $article=[string]$hint.Article
        if(!$name -or $article -notmatch '^제\s*([1-9]\d{0,3})\s*조(?:\s*의\s*([1-9]\d?))?$'){continue}
        $a=[int]$Matches[1];$b=if($Matches[2]){[int]$Matches[2]}else{0}
        $p=SL-ParagraphNumber ([string]$hint.Paragraph)
        $key=($name -replace '\s','')+'|'+$a+'|'+$b+'|'+$p
        if($prepared.Contains($key)){continue}
        $prepared[$key]=[pscustomobject]@{Label=(SL-LawLabel $name $a $b $p);Url='';Notice='법제처 원문 미확인 · 자동으로 열지 않아요.';Reason='AI가 제안한 후보입니다.';DocId=[string]$Doc.Id;DocSha=[string]$Doc.Sha;Case=[string]$Doc.Case;Verified=$false;CanOpen=$false}
    }
    $prepared.Values
}
function SRU-AddNodes($Root,$Doc,$Rows,[string]$Query){
    if(!$Rows.Count){return}
    $folder=$Root.Nodes.Add('검토 요구사항')
    $folder.BackColor=[Drawing.Color]::FromArgb(239,225,248)
    $folder.ForeColor=[Drawing.Color]::FromArgb(99,45,140)
    $folder.Tag=[pscustomobject]@{Doc=$Doc;ReviewGroup=$true;HintOnly=$true;Row=(ST-Row $folder.Text 0 '' '대항목별로 법제처를 조회합니다. 세부 항목은 원문 위치를 유지합니다.')}
    foreach($scope in @(SG-Groups $Rows)){
        $shown=@($scope.Members|Where-Object {!$Query -or ([string]$Doc.Name+' '+[string]$scope.Title+' '+[string]$_.Title+' '+[string]$_.Quote+' '+[string]$_.Summary).IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -ge 0})
        if(!$shown.Count){continue}
        $label=$(if($scope.Sheet -and $scope.Sheet -cne $scope.Title){$scope.Sheet+' · '}else{''})+$scope.Title
        $parent=$folder.Nodes.Add(($label+' ('+$shown.Count+')'))
        $parent.ForeColor=[Drawing.Color]::FromArgb(99,45,140)
        $parent.ToolTipText=(Format-ArtCraftToolTip $($scope.HeadingPath+' · '+$scope.Location))
        $groupRow=ST-Row $scope.Title 2 $scope.Location $scope.Quote
        $parent.Tag=[pscustomobject]@{Doc=$Doc;Row=$groupRow;Requirement=$scope;LawScope=$scope;SectionGroup=$true;ReviewGroup=$true;HintOnly=$true}
        foreach($r in $shown){
            $pos=[string]$r.Location
            $hint=(@($r.Article,$r.Paragraph)|Where-Object {$_}) -join ' '
            $snippet=([string]$r.Quote -replace '\s+',' ').Trim()
            if($snippet.Length -gt 58){$snippet=$snippet.Substring(0,57)+'…'}
            $title=if($hint){$hint+' · '+$snippet}elseif($snippet){$snippet}else{[string]$r.Title}
            if($title.Length -gt 105){$title=$title.Substring(0,104)+'…'}
            $base=ST-Row $title 3 $pos ([string]$r.Quote) ([int]$r.Page) ([string]$r.Sheet) ([string]$r.Cell)
            $node=$parent.Nodes.Add($title)
            $node.ToolTipText=(Format-ArtCraftToolTip $((@($r.Title,$r.Location)|Where-Object {$_}) -join ' · '))
            $node.Tag=[pscustomobject]@{Doc=$Doc;Row=$base;Requirement=$r;LawScope=$scope;Auto=$false;Law=$null}
            foreach($x in @(@('요지',$r.Summary),@('확인할 내용',$r.Detail))){
                if([string]::IsNullOrWhiteSpace([string]$x[1])){continue}
                $ch=$node.Nodes.Add(('[AI] '+$x[0]))
                $ch.ForeColor=[Drawing.Color]::FromArgb(105,62,152)
                $ar=ST-Row ([string]$x[0]) 4 $pos ([string]$x[1]) ([int]$r.Page) ([string]$r.Sheet) ([string]$r.Cell)
                $ch.Tag=[pscustomobject]@{Doc=$Doc;Row=$ar;Requirement=$r;LawScope=$scope;Auto=$true;Law=$null}
            }
        }
        if($Query){$parent.Expand()}
    }
    if($Query){$folder.Expand()}
}
