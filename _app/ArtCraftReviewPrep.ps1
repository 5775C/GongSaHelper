#Requires -Version 5.1
function Get-ArtCraftPrepRoute([bool]$AccountReady,[bool]$HasApiKey){
    if($AccountReady){return 'account'}
    if($HasApiKey){return 'work-first'}
    'work-only'
}

function Get-ArtCraftPrepFile([string]$Path,[string]$Kind,[string]$Name='', [string]$ExpectedSha='',[string]$Role='',[switch]$DeferPdfPageCount,[scriptblock]$PdfCounter){
    $file=Get-Item -LiteralPath $Path -ErrorAction Stop
    if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '일반 파일만 선택할 수 있습니다.'}
    if($Kind -eq 'drawing' -and $file.Extension -notin '.dwg','.dxf'){throw 'DWG 또는 DXF만 선택하세요.'}
    $length=$file.Length
    $stamp=$file.LastWriteTimeUtc.Ticks
    $sha=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    $file.Refresh()
    if(!$file.Exists -or $file.Length -ne $length -or $file.LastWriteTimeUtc.Ticks -ne $stamp -or ($ExpectedSha -and $ExpectedSha -ine $sha)){throw '읽는 동안 자료가 바뀌었습니다. 다시 등록하거나 선택하세요.'}
    $pages=$null;$status='not-extracted'
    if($file.Extension -ieq '.pdf'){
        if($DeferPdfPageCount){$status='pdf-page-count-deferred'}
        else{
            try {
                $pages=if($PdfCounter){& $PdfCounter $file.FullName}else{Get-ArtCraftPdfPageCount $file.FullName}
                if($pages -le 0){throw 'PDF_PAGE_COUNT'}
            }catch{$pages=$null;$status='pdf-page-count-unavailable'}
        }
    }
    $file.Refresh()
    if(!$file.Exists -or $file.Length -ne $length -or $file.LastWriteTimeUtc.Ticks -ne $stamp){throw '목록을 만드는 동안 자료가 바뀌었습니다.'}
    [ordered]@{kind=$Kind;name=$(if($Name){$Name}else{$file.Name});path=$file.FullName;sha256=$sha;bytes=$length;pdfPages=$pages;status=$status;role=$(if($Kind -ceq "drawing"){"CAD 도면"}else{$Role})}
}

function New-ArtCraftPrepPacket([string]$Root,[string]$Case,$Documents,[string[]]$DrawingPaths,[string]$Route,$DrawingRows=$null,[string]$WorkFocus='',[string]$ReviewFocus='',$TagMap=$null,[switch]$DeferPdfPageCount,[scriptblock]$PdfCounter,$Progress=$null){
    if($Route -cnotin 'account','work-first','work-only','api-review'){throw 'PREP_ROUTE'}
    if(!$Documents.Count -and !$DrawingPaths.Count -and !$DrawingRows.Count){throw '자료나 도면을 한 개 이상 선택하세요.'}
    $rows=New-Object 'System.Collections.Generic.List[object]'
    $seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $done=0;$total=$Documents.Count+$DrawingRows.Count+$DrawingPaths.Count
    foreach($doc in $Documents){
        if($Progress){$done++;$Progress.Label=if($DeferPdfPageCount){"문서 개정 확인 중 · $done/$total"}else{"문서 개정과 쪽수 확인 중 · $done/$total"}}
        $path=E-OriginalPath $Root $doc
        if($seen.Add($path)){$rows.Add((Get-ArtCraftPrepFile $path 'document' ([string]$doc.Name) ([string]$doc.Sha) (Get-ArtCraftDocumentIntakeRole $doc $TagMap) -DeferPdfPageCount:$DeferPdfPageCount -PdfCounter $PdfCounter))}
    }
    foreach($entry in @($DrawingRows | Where-Object {$_})){
        if($Progress){$done++;$Progress.Label="등록 도면 개정 확인 중 · $done/$total"}
        $row=Get-ArtCraftPrepFile $entry.Path 'drawing' $entry.Name $entry.Sha
        if($seen.Add($row.path)){$rows.Add($row)}
    }
    foreach($path in $DrawingPaths){
        $row=Get-ArtCraftPrepFile $path 'drawing'
        if($seen.Add($row.path)){$rows.Add($row)}
    }
    $base=Join-Path $Root '검토 준비'
    [void][IO.Directory]::CreateDirectory($base)
    if((Get-Item -LiteralPath $base).Attributes -band [IO.FileAttributes]::ReparsePoint){throw '검토 준비 폴더가 연결 폴더입니다. 일반 프로젝트 폴더를 사용하세요.'}
    $id=([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,12))
    $folder=Join-Path $base $id
    $temp=Join-Path $base ('.partial-'+$id)
    [void][IO.Directory]::CreateDirectory($temp)
    $manifest=Join-Path $folder '검토자료.json'
    $resultFile=Join-Path $folder '검토결과.json'
    $utf=New-Object Text.UTF8Encoding($true)
    try{
        $packet=[ordered]@{schema='artcraft.review-prep.v1';project=$Case;routeHint=$Route;status='inventory-only';createdUtc=[DateTime]::UtcNow.ToString('o');sources=$rows.ToArray();notYetDone=@('DWG 객체·레이아웃·외부참조 전수 추출','PDF 본문 추출·OCR','시방서-도면 대조')}
        [IO.File]::WriteAllText((Join-Path $temp '검토자료.json'),($packet|ConvertTo-Json -Depth 8),$utf)
        [IO.Directory]::Move($temp,$folder)
        [pscustomobject]@{Path=$folder;Manifest=$manifest;Count=$rows.Count;Route=$Route;Sources=$rows.ToArray()}
    }finally{
        if([IO.Directory]::Exists($temp)){[IO.Directory]::Delete($temp,$true)}
    }
}

function Test-ArtCraftVisibleOpenAiModel([string]$Slug){
    if($Slug -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$' -or $Slug -match '^(gemini|claude)-' -or (Test-ArtCraftLegacySol $Slug)){return $false}
    if($Slug -match '^(?:chat)?gpt-?([0-9]{1,3})(?:[a-z]|[.-]|$)'){return ([int]$Matches[1] -ge 6)}
    if($Slug -match '^o[1-5](?:[.-]|$)'){return $false}
    $true
}
function Get-ArtCraft6ModelVersion([string]$Slug){
    if($Slug -cmatch '^gpt-6(?:\.([0-9]{1,8}))?-(astra|sol)(?:-(\d{4}-\d{2}-\d{2}))?$'){
        [pscustomobject]@{Slug=$Slug;Minor=[int]$Matches[1];Family=$Matches[2];Alias=!$Matches[3];Date=[string]$Matches[3]}
    }
}
function Get-ArtCraftLatest6Model($Models,[ValidateSet('astra','sol')][string]$Family){
    $parsed=foreach($m in @($Models)){
        $id=if($m -is [string]){$m}else{[string]$m.Slug}
        if(!(Test-ArtCraftVisibleOpenAiModel $id)){continue}
        $v=Get-ArtCraft6ModelVersion $id
        if($v -and $v.Family -ceq $Family){$v}
    }
    $best=$parsed|Sort-Object @{Expression='Minor';Descending=$true},@{Expression='Alias';Descending=$true},@{Expression='Date';Descending=$true},Slug|Select-Object -First 1
    if($best){$best.Slug}
}
function Format-ArtCraftSolModel([string]$Slug,[string]$Fallback){
    $v=Get-ArtCraft6ModelVersion $Slug
    if(!$v){return $Fallback}
    $suffix=if($Fallback.EndsWith(' · 접근 미확인',[StringComparison]::Ordinal)){' · 접근 미확인'}else{''}
    $name=if($v.Family -ceq 'astra'){'Astra'}else{'Sol'}
    $label='GPT-6'+$(if($v.Minor){'.'+$v.Minor})+' '+$name
    if($v.Date){$label+=' · '+$v.Date}
    $label+$suffix
}
function Get-ArtCraftReviewModelChoices($Models,[switch]$ApiMode){
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $allowed=@(foreach($m in @($Models)){
        $slug=if($m -is [string]){[string]$m}else{[string]$m.Slug}
        if(!(Test-ArtCraftVisibleOpenAiModel $slug) -and $slug -cnotmatch '^(gemini|claude)-[A-Za-z0-9._:-]{1,89}$'){continue}
        if(!$seen.Add($slug) -or ($ApiMode -and !(Get-ArtCraftApiRates $slug))){continue}
        [pscustomobject]@{Slug=$slug;Label=$(if($m -isnot [string] -and $m.Label){[string]$m.Label}else{$slug})}
    })
    $astra=Get-ArtCraftLatest6Model $allowed astra
    $sol=Get-ArtCraftLatest6Model $allowed sol
    $ranked=foreach($m in $allowed){
        $label=Format-ArtCraftSolModel $m.Slug $m.Label
        $rank=if($m.Slug -ceq $astra){3}elseif($m.Slug -ceq $sol){2}elseif(Get-ArtCraft6ModelVersion $m.Slug){1}else{0}
        if($rank -eq 3){$label+=' (권장)'}
        [pscustomobject]@{Slug=$m.Slug;Label=$label;Rank=$rank}
    }
    $ranked|Sort-Object @{Expression='Rank';Descending=$true},Label
}
function Get-ArtCraftStarterModels { 'gpt-6.3-astra';'gpt-6.2-sol' }
function Set-ArtCraftOpenAiModelList($Box,[string]$Saved,$Available,[switch]$Account,[switch]$SkipUpgrade){
    if(Test-ArtCraftLegacySol $Saved){$Saved='gpt-6.2-sol'}
    $starter=@(Get-ArtCraftStarterModels)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $server=@{}
    foreach($m in @($Available)){
        $slug=if($m -is [string]){$m}else{[string]$m.Slug}
        if(Test-ArtCraftVisibleOpenAiModel $slug){$server[$slug]=$m}
    }
    $listed=@(foreach($m in @($Available)){
        $slug=if($m -is [string]){$m}else{[string]$m.Slug}
        if(Test-ArtCraftVisibleOpenAiModel $slug){$m}
    })
    $astra=Get-ArtCraftLatest6Model $listed astra
    $sol=Get-ArtCraftLatest6Model $listed sol
    $rows=@(foreach($m in @($astra,$sol)+@($listed)+@($starter)+@($Saved)){
        $slug=if($m -is [string]){$m}else{[string]$m.Slug}
        if(!(Test-ArtCraftVisibleOpenAiModel $slug) -or !$seen.Add($slug)){continue}
        # Do not present unavailable starter models as reported by a successful server list.
        if($listed.Count -and !$server.ContainsKey($slug) -and $slug -cne $Saved){continue}
        $label=Format-ArtCraftSolModel $slug $(if($server[$slug].Label){[string]$server[$slug].Label}else{$slug})
        if($Account -and !$server.ContainsKey($slug)){$label+=' · 접근 미확인'}
        if($Account -and $slug -ceq $astra){$label+=' (권장)'}
        [pscustomobject]@{Slug=$slug;Label=$label}
    })
    $v=Get-ArtCraft6ModelVersion $Saved
    $preferred=$Saved
    if(!$SkipUpgrade -and $v -and $v.Alias){
        $live=if($v.Family -ceq 'astra'){$astra}else{$sol}
        if($live -and (!( $server.ContainsKey($Saved)) -or (Get-ArtCraft6ModelVersion $live).Minor -gt $v.Minor)){$preferred=$live}
    }
    if($rows.Slug -cnotcontains $preferred){$preferred=$rows[0].Slug}
    $Box.Items.Clear()
    if($Account){$Box.Items.AddRange([object[]]$rows)}
    else{$Box.Items.AddRange([object[]]$rows.Slug)}
    for($i=0;$i -lt $rows.Count;$i++){if($rows[$i].Slug -ceq $preferred){$Box.SelectedIndex=$i;break}}
}
