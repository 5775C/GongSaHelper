#Requires -Version 5.1
function Show-ArtCraftIndexedSearchResult($Result,$Context){
    if(!$script:managedProject -or $script:managedProject.Id -cne $Context.Project.Id -or
      $script:managedProject.Path -ine $Context.Project.Path){throw '다른 공사의 검색 결과입니다.'}
    $state=@{Locations=@{};LocationKeys=@{};Case=(Current-Case)}
    $docs=@{};$records=[Collections.Generic.List[object]]::new();$seen=@{}
    $drawings=@(Get-ArtCraftDrawingRegistry $script:managedProject)
    $lines=[Collections.Generic.List[string]]::new()
    $lines.Add('## 로컬 유사어 근거 검색')
    $lines.Add(('검색한 파일 {0}개 · 미색인 {1}개 · 부분 판독 {2}개 · AI 호출 없음' -f $Result.IndexedFiles,$Result.SkippedFiles,$Result.PartialFiles))
    if($Result.MissingDrawingFiles.Count){$lines.Add('문자 색인이 없는 도면은 자료·도면에서 로컬 추출을 다시 실행하면 검색에 포함돼요.')}
    foreach($hit in @($Result.Hits)){
        $name=ConvertTo-QfSafeLabel ([string]$hit.Name) 65
        $loc=ConvertTo-QfSafeLabel ([string]$hit.Location) 50
        $text=ConvertTo-QfSafeLabel ([string]$hit.Excerpt) 165
        if($hit.Kind -ceq 'document' -and $hit.SourceId -cmatch '^D([a-f0-9]{24})$'){
            $docId=$Matches[1]
            $choices=@($script:catalog|Where-Object {$_.Id -ceq $docId -and $_.Sha -ceq $hit.Sha -and $_.Case -ceq $state.Case})
            if($choices.Count -ne 1){continue}
            $doc=$choices[0]
            if(!$seen.ContainsKey($docId)){$seen[$docId]='D'+($docs.Count+1)}
            $ref=$seen[$docId];$docs[$ref]=$doc
            $records.Add([pscustomobject]@{ref=$ref;file=$doc.Name;quoted=@([pscustomobject]@{location=$loc;text=$text});requested_pdf_pages=@($hit.Page)})
            if($doc.Ext -ceq '.pdf' -and [int]$hit.Page -ge 1){
                $id=Add-ArtCraftVerifiedLocation $state $ref $doc 'pdf' ([int]$hit.Page)
                $lines.Add(('- [[LOC:{0}|{1} · {2}쪽]]: {3}' -f $id,$name,$hit.Page,$text))
            }else{$lines.Add(('- [[DOC:{0}|{1}]] · {2}: {3}' -f $ref,$name,$loc,$text))}
        }elseif($hit.Kind -ceq 'drawing'){
            $matches=@($drawings|Where-Object {$_.Id -ceq $hit.SourceId -and $_.Sha -ceq $hit.Sha})
            if($matches.Count -ne 1){continue}
            $id='V'+($state.Locations.Count+1)
            $state.Locations[$id]=[pscustomobject]@{Kind='cad-file';Case=$state.Case;Sha=$hit.Sha;
                DrawingId=$matches[0].Id;ProjectId=$script:managedProject.Id}
            $lines.Add(('- [[LOC:{0}|{1} 열기]]: {2}' -f $id,$name,$text))
        }
    }
    if(!$Result.Hits.Count){$lines.Add('일치하는 원문을 찾지 못했어요. 자료에 없다고 단정할 수는 없어요.')}
    $lines.Add('파일과 위치를 찾는 기능입니다. 결과는 검토 판단이나 전수 확인이 아니에요.')
    $script:answerCase=$state.Case
    $ctx=[pscustomobject]@{Sources=$docs;Records=$records.ToArray();Locations=$state.Locations}
    Set-InteractiveAnswer ($lines -join [Environment]::NewLine) $null $ctx ('로컬 근거: '+$Context.Question)
    Set-Status '로컬 유사어 근거 검색 완료 · AI 호출 없음'
}
function Start-ArtCraftIndexedSearchUI([string]$Question){
    if($script:job -or $script:agentRun){return}
    if(!$script:managedProject){Set-Status '먼저 공사를 열어주세요.';return}
    $question=$Question.Trim()
    if(!$question -or $question.Length -gt 500){Set-Status '찾을 내용을 질문칸에 1~500자로 적어주세요.';return}
    $ctx=[pscustomobject]@{Project=$script:managedProject;Catalog=$script:catalog;Question=$question;EvidenceScope=(CE-Scope)}
    CD-Present
    Set-Status '로컬 자료에서 찾는 중…'
    Start-ApiJob 'LocalSemantic' $question '' $ctx $ctx
}
