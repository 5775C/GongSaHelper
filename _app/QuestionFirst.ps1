#Requires -Version 5.1
function Get-QfTerms([string]$Question) {
    $terms=New-Object 'Collections.Generic.List[string]'
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($m in [regex]::Matches($Question,'[\x22\u201C\u2018\x27][^\x22\u201D\u2019\x27\r\n]{2,70}[\x22\u201D\u2019\x27]')){
        $s=$m.Value.Substring(1,$m.Value.Length-2).Trim()
        if($s.Length -ge 2 -and $seen.Add($s)){$terms.Add($s)}
    }
    # These are optional literal starting points, not discipline assignment or a limit on model tools.
    foreach($m in [regex]::Matches($Question,'(?<![A-Za-z0-9])[A-Z][A-Z0-9]{1,11}(?:[-_.][A-Z0-9]{1,12})?(?![A-Za-z0-9])')){
        if($seen.Add($m.Value)){$terms.Add($m.Value)}
    }
    $terms | Select-Object -First 4
}
function Find-QfDocuments([string]$Root,$Catalog,[string]$Case,[string]$Question) {
    $docs=@($Catalog | Where-Object {$_.Case -ceq $Case})
    if($docs.Count){E-SelectContext $Root @($docs | Select-Object -First 40) $Question -Session}
}
function Find-QfCad([int]$Port,$Binding,[string]$Case,[string]$Question) {
    if(!$Binding -or $Binding.Case -cne $Case -or $Binding.Port -ne $Port){return}
    $terms=@(Get-QfTerms $Question)
    if(!$terms.Count){return}
    if((Get-CraftIdentity $Port).fingerprint -cne $Binding.Fingerprint){throw '현재 공사에 연결한 도면이 바뀌었습니다. 다시 연결하세요.'}
    foreach($term in $terms){
        # Deliberately omit WorkRoot: never prepare, open, switch space, or save from a question.
        $result=Search-CraftEvidence -Port $Port -Search $term
        if($result.identity.fingerprint -cne $Binding.Fingerprint){throw '도면이 바뀌었습니다. 다시 연결하세요.'}
        if($result.lines.Count){return $result}
    }
}
function ConvertTo-QfSafeLabel([string]$s,[int]$Length=70) {
    $s=($s -replace '[\[\]|\r\n\t]',' ').Trim()
    if($s.Length -gt $Length){$s=$s.Substring(0,$Length)+'…'}
    $s
}
function New-QfLinks($Docs,$Cad,[string]$CadStatus,[string]$DocStatus) {
    $rows=New-Object 'Collections.Generic.List[string]'
    $rows.Add('## 직접 확인할 근거')
    if($Docs -and $Docs.Sources.Count){
        foreach($r in @($Docs.Records)){
            if($Docs.Sources.ContainsKey([string]$r.ref)){
                $label=ConvertTo-QfSafeLabel ([string]$r.file)
                $loc=ConvertTo-QfSafeLabel ([string](@($r.quoted)[0].location)) 35
                if($loc){$label+=' · '+$loc}
                $rows.Add(('- [[DOC:{0}|{1}]]' -f $r.ref,$label))
            }
        }
    }
    if($Cad -and $Cad.lines.Count){
        $rows.Add(('- 도면 검색: {0} · {1}개 후보 표시. 같은 글자도 서로 다른 위치일 수 있습니다.' -f (ConvertTo-QfSafeLabel $Cad.query),$Cad.lines.Count))
        foreach($line in $Cad.lines){
            if($line -notmatch '^\[(C[A-F0-9]{10}-\d{1,2})\]'){continue}
            $id=$Matches[1];$r=$Cad.references[$id].row
            $label=ConvertTo-QfSafeLabel ([string]$r.text) 65
            $rows.Add(('- [[REF:{0}|{1}]]' -f $id,$label))
        }
    }elseif($CadStatus -like '도면:*'){$rows.Add('- '+$CadStatus)}
    if($rows.Count -lt 2){return '현재 공사에 연결된 근거가 없습니다.'}
    $rows -join [Environment]::NewLine
}

function QF-ReviewCadObjectKey($Hit,[string]$ProjectId){
    $reg=$Hit.registration
    $handle=[string]$Hit.row.handle
    if(!$reg -or !$ProjectId -or $reg.ProjectId -cne $ProjectId -or
       [string]$reg.DrawingId -cnotmatch '^G[a-f0-9]{32}$' -or [string]$reg.Sha -cnotmatch '^[a-f0-9]{64}$' -or
       $handle -cnotmatch '^[A-Fa-f0-9]{1,16}$'){return}
    # These registered CAD evidence references are produced by the Model-space read path.
    $reg.ProjectId+'|'+$reg.DrawingId+'|'+$reg.Sha+'|MODEL|'+$handle.ToUpperInvariant()
}
function QF-ReviewCitation([string]$Id,$Docs,$Cad,[string]$Case,[string]$ProjectId){
    if($Id.StartsWith('C')){
        $k=if($Cad -and $Cad.references){QF-ReviewCadObjectKey $Cad.references[$Id] $ProjectId}
        return $(if($k){$k}else{''})
    }
    if($Id.StartsWith('V')){
        $v=if($Docs -and $Docs.Locations){$Docs.Locations[$Id]}
        if(!$v -or !$v.EvidenceRead -or $v.Case -cne $Case -or [string]$v.Sha -cnotmatch '^[a-f0-9]{64}$'){return ''}
        $d=if($Docs.Sources){$Docs.Sources[[string]$v.DocRef]}
        if(!$d -or $d.Case -cne $Case -or !$v.Doc -or $d.Id -cne $v.Doc.Id -or $d.Sha -cne $v.Sha){return ''}
        if($v.Kind -ceq 'pdf' -and [int]$v.Page -gt 0){return $Id}
        if($v.Kind -ceq 'xlsx' -and $v.Sheet -and [string]$v.Cell -cmatch '^[A-Z]{1,3}[1-9][0-9]{0,6}$'){return $Id}
        return ''
    }
    # Non-PDF/non-workbook source references retain the existing document-level citation.
    $doc=if($Docs -and $Docs.Sources){$Docs.Sources[$Id]}
    if(!$doc -or $doc.Case -cne $Case -or $doc.Ext -in '.pdf','.xlsx' -or (HPAR-IsHancom $doc)){return ''}
    if(@($Docs.Records|Where-Object {$_.ref -ceq $Id -and @($_.quoted|Where-Object {$_.text}).Count}).Count){return $Id}
    ''
}
function QF-ReviewCitationLink([string]$Id,$Docs,$Cad){
    if($Id.StartsWith('C')){
        $label=ConvertTo-QfSafeLabel ([string]$Cad.references[$Id].row.text) 65
        if($label){return ('- [[REF:{0}|{1}]]' -f $Id,$label)}
        return
    }
    if(!$Id.StartsWith('V')){return} # Document-level references are not exact locations.
    $v=$Docs.Locations[$Id]
    $name=ConvertTo-QfSafeLabel ([string]$v.Doc.Name) 43
    $where=if($v.Kind -ceq 'pdf'){'PDF '+[int]$v.Page+'쪽'}else{
        (ConvertTo-QfSafeLabel ([string]$v.Sheet) 40)+' · '+$v.Cell
    }
    $label=if($name){$name+' · '+$where}else{$where}
    '- [[LOC:{0}|{1}]]' -f $Id,$label
}
function QF-ReviewEvidence([string]$Text,$Docs,$Cad,[string]$Case,[string]$ProjectId){
    $citations=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $drawings=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $appendixKeys=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $appendix=[Collections.Generic.List[string]]::new()
    $lines=[Collections.Generic.List[string]]::new()
    $fence='';$invalid=0;$modelAppendix=$false
    $pattern='\[\[(?:REF:(C[A-F0-9]{10}-[0-9]{1,2})|DOC:(D[1-9][0-9]{0,8})|LOC:(V[1-9][0-9]{0,8}))(?:\\|\u20A9)?\|([^\[\]\r\n]{1,100})\]\]'
    foreach($line in ($Text -split '\r?\n')){
        if(APG-CitationFence $line ([ref]$fence)){
            if(!$modelAppendix){$lines.Add($line)}
            continue
        }
        # This app-owned section is rebuilt from the preceding/following narrative only.
        if($line -match '^ {0,3}(?:#{1,6}[ \t]+직접 확인할 근거(?:[ \t]+#+)?|\*\*직접 확인할 근거\*\*)[ \t]*$'){
            $modelAppendix=$true
            continue
        }
        if($modelAppendix){
            if($line -notmatch '^ {0,3}#{1,6}[ \t]+'){continue}
            $modelAppendix=$false
        }
        $masked=APG-MaskCitationCode $line
        $hits=@([regex]::Matches($masked,$pattern));$out=[Text.StringBuilder]::new($line)
        $rejected=[Collections.Generic.List[object]]::new()
        foreach($m in $hits){
            $id=if($m.Groups[1].Success){$m.Groups[1].Value}elseif($m.Groups[2].Success){$m.Groups[2].Value}else{$m.Groups[3].Value}
            $cite=QF-ReviewCitation $id $Docs $Cad $Case $ProjectId
            if($cite){
                [void]$citations.Add($id)
                if($id.StartsWith('C')){[void]$drawings.Add($cite)}
                if($appendixKeys.Add($cite)){
                    $link=QF-ReviewCitationLink $id $Docs $Cad
                    if($link){$appendix.Add($link)}
                }
            }else{
                $invalid++
                $rejected.Add($m)
            }
        }
        for($i=$rejected.Count-1;$i -ge 0;$i--){
            $m=$rejected[$i]
            [void]$out.Remove($m.Index,$m.Length)
            [void]$out.Insert($m.Index,(ConvertTo-QfSafeLabel $m.Groups[4].Value 100))
        }
        $lines.Add($out.ToString())
    }
    $tail=[Collections.Generic.List[string]]::new()
    if(!$citations.Count -or $invalid){
        $tail.Add($(if(!$citations.Count){'본문에 확인된 원문 위치 링크가 없습니다. 다음 검토에서 해당 원문을 확인하세요.'}else{'본문에서 확인되지 않은 일부 링크는 위치를 추정하지 않고 일반 문구로 남겼습니다.'}))
    }
    if($appendix.Count){
        $tail.Add('## 직접 확인할 근거')
        $tail.Add(($appendix -join [Environment]::NewLine))
    }
    $candidates=[Collections.Generic.List[string]]::new()
    if($Cad -and $Cad.references){
        foreach($line in @($Cad.lines)){
            if($line -cnotmatch '^\[(C[A-F0-9]{10}-[0-9]{1,2})\]'){continue}
            $id=$Matches[1];$hit=$Cad.references[$id];$k=QF-ReviewCadObjectKey $hit $ProjectId
            if(!$k -or !$drawings.Add($k)){continue}
            $label=ConvertTo-QfSafeLabel ([string]$hit.row.text) 65
            if($label){$candidates.Add(('- [[REF:{0}|{1}]]' -f $id,$label))}
        }
    }
    if($candidates.Count){
        $tail.Add('## 참고 후보 · 답변에 인용하지 않음')
        foreach($candidate in $candidates){$tail.Add($candidate)}
    }
    [pscustomobject]@{Text=($lines -join [Environment]::NewLine);Tail=($tail -join ([Environment]::NewLine+[Environment]::NewLine));Cited=$citations.Count;Filtered=$invalid;Candidates=$candidates.Count}
}

function Add-ArtCraftConversationContext([string]$Payload,$History,[string]$Case){
    $request=ConvertFrom-Json -InputObject $Payload -ErrorAction Stop
    $older=@($History | Where-Object {$_.Case -ceq $Case} | Select-Object -Last 6)
    if(!$older.Count){return $Payload}
    $messages=New-Object 'Collections.Generic.List[object]'
    foreach($t in $older){
        $messages.Add(@{role='user';content=[string]$t.Question})
        $messages.Add(@{role='assistant';content=[string]$t.Answer})
    }
    if($request.input -is [string]){$messages.Add(@{role='user';content=$request.input})}
    else{foreach($m in $request.input){$messages.Add($m)}}
    $request.input=$messages.ToArray()
    $request|ConvertTo-Json -Depth 18 -Compress
}
