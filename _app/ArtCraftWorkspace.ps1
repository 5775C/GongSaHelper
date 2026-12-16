
function Get-ArtCraftId([string]$Value) {
    E-Hash ([Text.Encoding]::UTF8.GetBytes($Value))
}

function Set-ArtCraftProject {
    if($script:artTabs){
        $caseKey=Get-ArtCraftId (Current-Case)
        $script:artTabs.LoadProject((Join-Path $script:root ('workspace\'+$caseKey+'.xml')))
    }
}

function Add-ArtCraftEvidence($Doc,$Record,[switch]$Archive) {
    if(-not $script:artTabs -or $Doc.Case -cne (Current-Case)){return}
    $item=New-Object ArtCraftItem
    $item.Title=$Doc.Name
    $item.Kind=if($Doc.LawUrl){'Law'}else{[string]$Doc.Ext}
    $item.DocumentId=$Doc.Id
    $item.Sha=$Doc.Sha
    $item.Locator=(@($Record.quoted | ForEach-Object {$_.location} | Select-Object -Unique) -join ' · ')
    $snap=if($Record){$Record | ConvertTo-Json -Depth 9 -Compress}else{''}
    $item.Id=Get-ArtCraftId ($item.DocumentId+'|'+$item.Sha+'|'+$snap)
    $details=@($Doc.Status,('SHA-256: '+$Doc.Sha))
    if($Doc.LawUrl){$details+=@($Doc.LawUrl,'등록 발췌 · 현행/시행일/부칙/별표는 공식 원문에서 확인하세요. 개별 적용은 검토가 필요합니다.')}
    if($Doc.Ext -in '.hwp','.hwpx'){$details+='본문 추출 · 원본 배치 미검증'}
    if($Record){
        if($Record.pdf_pages_without_text){$details+='텍스트 미확인 PDF 쪽: '+($Record.pdf_pages_without_text -join ', ')}
        if($Record.page_note){$details+=$Record.page_note}
        foreach($quote in $Record.quoted){$details+=@($quote.location,$quote.text,'')}
    }elseif(-not $Doc.Image){
        $details+=@(E-Parts $script:root $Doc | Select-Object -First 30 | ForEach-Object {$_.Location+[Environment]::NewLine+(E-Memo $_.Text 440)})
    }
    $item.Body=$details -join [Environment]::NewLine
    $item.Record=$snap
    if($Archive){$script:artTabs.StoreItem($item);return $item.Id}
    $script:artTabs.ShowItem($item)
}

function Find-ArtCraftDocument($Item) {
    if(-not $Item.DocumentId){return}
    $doc=$script:catalog | Where-Object {$_.Case -ceq (Current-Case) -and $_.Id -ceq $Item.DocumentId -and $_.Sha -ceq $Item.Sha} | Select-Object -First 1
    if($doc){
        try{$null=E-OriginalPath $script:root $doc;return $doc}catch{}
    }
}

function Initialize-ArtCraftTabs {
    $script:artTabs=New-Object ArtCraftTabs($f,$script:artShell)
    if($script:leftWorkspace){
        $script:artTabs.PreferIntegratedViews=$true
        Initialize-ArtCraftLeftWorkspace
    }
    $script:artTabs.add_OpeningResource({
        param($item)
        try {
            if($item.Kind -eq 'CAD'){if($script:leftWorkspace){Show-ArtCraftCadTab}else{Open-ArtCraftResources Cad};return}
            $doc=Find-ArtCraftDocument $item
            if(-not $doc){throw '이 근거의 원본 사본이 없거나 변경됐습니다. 보관한 발췌만 표시합니다.'}
            if($doc.LawUrl){Open-LawBrowser $doc.LawUrl;return}
            $raw=E-OriginalPath $script:root $doc
            if(-not $doc.Image){$null=E-Parts $script:root $doc}
            $record=if($item.Record){$item.Record | ConvertFrom-Json}
            Show-LocalEvidence $doc $record $raw $f
        }catch{Set-Status $_.Exception.Message}
    })
    $script:artTabs.add_Viewing({
        param($item)
        if($item.DocumentId -and -not (Find-ArtCraftDocument $item)){Set-Status '보관 근거 · 원본 사본 변경 또는 누락'}
    })
    Set-ArtCraftProject
}

function Select-ArtCraftProjectDocs([string]$Question) {
    $words=@([regex]::Matches($Question,'[\p{L}\p{N}]{2,30}') | ForEach-Object {$_.Value} | Select-Object -Unique -First 16)
    $ranked=@(foreach($doc in $script:catalog){
        if($doc.Case -cne (Current-Case) -or $doc.Image){continue}
        try{
            $null=E-OriginalPath $script:root $doc
            $parts=@(E-Parts $script:root $doc)
        }catch{continue}
        $score=0
        foreach($word in $words){
            if($doc.Name.IndexOf($word,[StringComparison]::OrdinalIgnoreCase) -ge 0){$score+=5}
            if($parts | Where-Object {$_.Text.IndexOf($word,[StringComparison]::OrdinalIgnoreCase) -ge 0} | Select-Object -First 1){$score++}
        }
        if($score){[PSCustomObject]@{Doc=$doc;Score=$score}}
    })
    $found=@($ranked | Sort-Object Score -Descending | ForEach-Object {$_.Doc})
    if(-not $found.Count){throw '현재 프로젝트에서 질문과 일치하는 로컬 문서를 찾지 못했습니다.'}
    $dialog=New-Object Windows.Forms.Form
    try{
        $dialog.Text='로컬 검색 결과 · 사용할 문서만 체크'
        $dialog.StartPosition='CenterParent';$dialog.Size=New-Object Drawing.Size(620,480)
        $list=New-Object Windows.Forms.CheckedListBox
        $list.Dock='Fill';$list.CheckOnClick=$true
        foreach($doc in $found){[void]$list.Items.Add(($doc.Name+' · '+$doc.Sha.Substring(0,10)))}
        $accept=New-Object Windows.Forms.Button
        $accept.Text='체크한 문서 사용';$accept.Dock='Bottom';$accept.DialogResult='OK'
        $dialog.Controls.Add($list);$dialog.Controls.Add($accept)
        if($dialog.ShowDialog($f) -ne 'OK'){throw '로컬 검색 근거 선택을 취소했습니다.'}
        foreach($index in $list.CheckedIndices){$found[$index]}
    }finally{$dialog.Dispose()}
}

function Get-ArtCraftQuestionContext([string]$Question) {
    if(-not $useDocs.Checked){return}
    $evidenceScope=CE-Scope
    $mode=if($script:artTabs -and !$evidenceScope.Restricted){$scope.SelectedIndex}else{0}
    $docs=@();$items=@()
    switch($mode){
        0 {if($evidenceScope.Documents.Count){E-SelectContext $script:root $evidenceScope.Documents $Question -Session};return}
        1 {$items=@($script:artTabs.Active | Where-Object {$_})}
        2 {$items=@($script:artTabs.Items | Where-Object Pinned)}
        3 {$docs=@(Select-ArtCraftProjectDocs $Question);if(-not $docs.Count){throw '검색 결과에서 사용할 문서를 선택하세요.'}}
    }
    if($mode -in 1,2){
        if(-not $items.Count){throw '선택한 범위에 작업공간 근거가 없습니다.'}
        $records=New-Object 'System.Collections.Generic.List[object]'
        $sources=@{}
        $images=New-Object 'System.Collections.Generic.List[object]'
        foreach($item in $items){
            if($records.Count -ge 12){throw '질문에 사용할 작업공간 근거는 최대 12개입니다.'}
            $ref='D'+($records.Count+1)
            $doc=Find-ArtCraftDocument $item
            if(-not $doc){
                $reason=if($item.DocumentId){'스냅샷 원본 변경 또는 누락 · 발췌 제외'}else{'이 탭은 문서 전송 범위에 포함되지 않음'}
                $records.Add([ordered]@{ref=$ref;file=$item.Title;extraction=$reason;quoted=@()})
                continue
            }
            $local=E-SelectContext $script:root @($doc) $Question
            $record=$local.Records[0]
            if($item.Record -and $local.Sources.Count -and -not $doc.Image){
                $record=$item.Record | ConvertFrom-Json
            }
            $record.ref=$ref
            $records.Add($record)
            if($local.Sources.Count){$sources[$ref]=$doc}
            foreach($img in $local.Images){
                if($images.Count -lt 3){$img.Ref=$ref;$images.Add($img)}
                else{$record.extraction='이미지 미전송 · 최대 3장'}
            }
        }
        return [pscustomobject]@{Records=$records.ToArray();Images=$images.ToArray();Sources=$sources;Selected=$items.Count}
    }
    if($docs.Count -gt 12){throw '기반 문서를 최대 12개까지 선택하세요.'}
    if($docs.Count){E-SelectContext $script:root $docs $Question}
}

function Add-ArtCraftAnswer($Metadata,[string]$Text) {
    if(-not $script:artTabs -or $Metadata.Case -cne (Current-Case)){return}
    $item=New-Object ArtCraftItem
    $item.Id=[guid]::NewGuid().ToString('N')
    $item.Kind='Answer'
    $item.Title='답변 · '+(E-Memo $Metadata.Question 40)
    $body=@($Metadata.Question,'',$Text,'','질문 당시 문서 근거')
    foreach($record in $Metadata.Documents.Records){
        if($Metadata.Documents.Sources.ContainsKey([string]$record.ref)){
            $id=Add-ArtCraftEvidence $Metadata.Documents.Sources[[string]$record.ref] $record -Archive
            if($id){$item.Related.Add($id)}
        }
        $body+=@(($record.ref+' · '+$record.file+' · '+$record.extraction),$record.source_sha256)
        foreach($part in $record.quoted){$body+=@($part.location,$part.text)}
    }
    if($Metadata.Cad){
        $body+=@('','질문 당시 CAD 근거',('작업 사본 SHA-256: '+$Metadata.Cad.work.CurrentSha))
        $body+=@($Metadata.Cad.lines)
    }
    $joined=$body -join [Environment]::NewLine
    $item.Body=$joined.Substring(0,[Math]::Min(28000,$joined.Length))
    $script:artTabs.ShowItem($item)
}
