#Requires -Version 5.1
# Local intake only. A file name is a suggestion, not a document classification authority.
$intakeHancomAdapter=Join-Path $PSScriptRoot 'ArtCraftHancomPdf.ps1'
if([IO.File]::Exists($intakeHancomAdapter)){. $intakeHancomAdapter}
$script:ArtCraftIntakeRoles=@('시방서','내역·수량','도면 PDF','표·시트','검토·공문','사진·이미지','참고자료')
function Get-ArtCraftSuggestedIntakeRole([string]$Name){
    $ext=[IO.Path]::GetExtension($Name).ToLowerInvariant()
    if($ext -in '.dwg','.dxf'){return 'CAD 도면'}
    if($ext -in '.png','.jpg','.jpeg'){return '사진·이미지'}
    $n=[IO.Path]::GetFileNameWithoutExtension($Name) -replace '[_\-.]',' '
    $hits=@(
        if($n -match '시방|사양서|\bspec(?:s|ification)?\b'){'시방서'}
        if($n -match '산출|내역|수량|물량|일위대가|\bboq\b'){'내역·수량'}
        if($ext -eq '.pdf' -and $n -match '도면|평면도|배치도|계통도|단면도|상세도|입면도|전개도|설계도|\bdrawings?\b|\bfloor\s*plan\b|\bdetail\s*sheet\b'){'도면 PDF'}
        if($n -match '검토서|검토\s*의견|보고서|공문|회의록|감리일지'){'검토·공문'}
    )
    if($hits.Count -eq 1){return $hits[0]}
    if($hits.Count -gt 1){return '참고자료'}
    if($ext -in '.xlsx','.csv'){return '표·시트'}
    '참고자료'
}
function Get-ArtCraftDocumentIntakeRole($Doc,$TagMap=$null){
    if(!$Doc){return}
    if($Doc.GeneratedSpecOpinion -or $Doc.VerifiedLaw){return '참고자료'}
    $pdf=[string]$Doc.Ext -ieq '.pdf'
    $known=$Doc.IntakeRole -cin $script:ArtCraftIntakeRoles -and ($pdf -or $Doc.IntakeRole -cne '도면 PDF')
    if($known -and $Doc.IntakeRoleSource -ceq 'user'){return [string]$Doc.IntakeRole}
    $hint=Get-ArtCraftSuggestedIntakeRole ([string]$Doc.Name)
    # A clear local file role should not be overturned by an AI tag produced during preliminary review.
    if($pdf -and (($known -and $Doc.IntakeRole -ceq '도면 PDF') -or $hint -ceq '도면 PDF')){return '도면 PDF'}
    if($Doc.Ext -cin '.pdf','.hwp','.hwpx','.docx','.xlsx','.txt','.md'){
        $tag=if($null -ne $TagMap){$TagMap['D'+$Doc.Id]}
        $same=($tag -and $tag.Sha -ceq $Doc.Sha)
        $specTag=($same -and @($tag.Tags|Where-Object {$_ -match '^(?i)(?:(?:표준|특기|일반)?\s*시방서|시공\s*기준|spec(?:ification)?s?)$'}).Count)
        # Require an explicit document-type tag; a bare discipline/equipment label is insufficient.
        $drawTag=($pdf -and $same -and @($tag.Tags|Where-Object {$_ -match '^(?i)(?:(?:PDF\s*)?도면(?:\s*PDF)?|(?:설계|시공|준공)\s*도면|평면도|배치도|계통도|단면도|상세도|입면도|drawing|floor\s*plan)$'}).Count)
        if($Doc.Name -match '(?i)시방서|시공[ _-]?기준|specifications?|^KCS[ _-]?\d'){return '시방서'}
        if($drawTag -and !$specTag -and (!$known -or $Doc.IntakeRole -ceq '참고자료') -and $hint -ceq '참고자료'){return '도면 PDF'}
        if($specTag -and !$drawTag){return '시방서'}
    }
    if($known){return [string]$Doc.IntakeRole}
    $hint
}
function Test-ArtCraftPdfDrawing($Doc,$TagMap=$null){
    [bool]($Doc -and $Doc.Ext -ieq '.pdf' -and !$Doc.VerifiedLaw -and (Get-ArtCraftDocumentIntakeRole $Doc $TagMap) -ceq '도면 PDF')
}
function Get-ArtCraftIntakeTagMap($Project){
    try{if($Project){return (Get-ArtCraftTagsForProject $Project)}}catch{}
    @{}
}
function Set-ArtCraftStoredDocumentRole([string]$Root,[string]$Case,$Doc,[string]$Role){
    if(!$Doc -or $Doc.Case -cne $Case -or $Doc.VerifiedLaw){throw '현재 공사에서 등록한 문서를 선택하세요.'}
    $snapshot=E-CatalogSnapshot $Root
    $catalog=@(E-ParseCatalog $snapshot)
    $current=@($catalog|Where-Object {$_.Case -ceq $Case -and $_.Id -ceq $Doc.Id -and $_.Sha -ceq $Doc.Sha -and !$_.VerifiedLaw})
    if($current.Count -ne 1){throw '파일 목록이나 개정이 바뀌었습니다.'}
    if([string]$current[0].IntakeRole -cne [string]$Doc.IntakeRole -or [string]$current[0].IntakeRoleSource -cne [string]$Doc.IntakeRoleSource){throw '다른 창에서 같은 파일 분류를 변경했습니다. 목록을 새로고침한 뒤 다시 시도하세요.'}
    Set-ArtCraftDocumentIntakeRole $current[0] $Role -UserSelected
    $catalog=@(E-SaveCatalog $Root $catalog $snapshot -PassThru)
    # The catalog is authoritative. A failure to update the auxiliary Markdown is not a rollback.
    try{E-UpdateMd $Root $current[0]}catch{}
    [pscustomobject]@{Catalog=$catalog;Document=$current[0]}
}
function Set-ArtCraftDocumentIntakeRole($Doc,[string]$Role,[switch]$UserSelected){
    if($Role -cnotin $script:ArtCraftIntakeRoles -or ($Role -ceq '도면 PDF' -and $Doc.Ext -ine '.pdf')){throw '지원하지 않는 파일 분류입니다.'}
    $Doc|Add-Member NoteProperty IntakeRole $Role -Force
    $Doc|Add-Member NoteProperty IntakeRoleSource $(if($UserSelected){'user'}else{'filename_hint'}) -Force
}
function Test-ArtCraftIntakeLeaf([string]$Name){
    $Name -and $Name.Length -le 180 -and $Name -notmatch '[\\/:*?"<>|\x00-\x1f]' -and
        $Name -notmatch '[. ]$|^(?:\.{1,2}|CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'
}
function Get-ArtCraftIntakeQueue([string[]]$Paths,[hashtable]$Counters){
    $queue=[Collections.Generic.Queue[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $files=[Collections.Generic.List[object]]::new()
    $scanned=0
    foreach($p in $Paths){if($p){if($queue.Count -ge 300){$Counters.Limited++;break};$queue.Enqueue(@($p,0))}}
    while($queue.Count -gt 0){
        if($scanned++ -ge 1600 -or $files.Count -ge 300){$Counters.Limited++;break}
        $pair=$queue.Dequeue()
        try{
            $item=Get-Item -LiteralPath ([string]$pair[0]) -Force -ErrorAction Stop
            if(-not $seen.Add($item.FullName)){continue}
            if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){$Counters.Unsupported++;continue}
            if(!$item.PSIsContainer){$files.Add($item);continue}
            if($item.Name -ceq '한글 원본 백업'){continue}
            if($pair[1] -ge 5){$Counters.Limited++;continue}
            # Do not enumerate an entire drive/share root when a folder was intended.
            if($item.FullName.TrimEnd('\','/') -ieq ([IO.Path]::GetPathRoot($item.FullName)).TrimEnd('\','/')){$Counters.Unsupported++;continue}
            foreach($child in [IO.Directory]::EnumerateFileSystemEntries($item.FullName)){
                if($queue.Count -ge 500){$Counters.Limited++;break}
                $queue.Enqueue(@($child,([int]$pair[1]+1)))
            }
        }catch{$Counters.Failed++}
    }
    $files.ToArray()
}

function Show-ArtCraftIntakePhase($State,[string]$Stage,[string]$Detail='',[string]$File=''){
    if(!$State.Progress){return}
    $st=$State.Stats
    $fileName=if($File){$File}else{[string]$State.File}
    $snapshot=[pscustomobject]@{Stage=$Stage;Current=[int]$State.Current;Total=[int]$State.Total;Processed=[int]$State.Processed;
        File=$fileName;Detail=$Detail;Registered=($st.Documents+$st.Drawings);Failed=($st.Failed+$st.HancomNeedsPdf);
        Converted=[int]$st.ConvertedHancom;NeedsPdf=[int]$st.HancomNeedsPdf}
    $State.Progress['Attachment']=$snapshot
    $count=(' · {0}/{1}' -f $snapshot.Current,$snapshot.Total)
    $State.Progress.Label=switch -CaseSensitive ($Stage){
        'inventory' {'첨부 목록 정리 중'}
        'register' {'첨부 파일 분류·등록 중'+$count}
        'convert' {'첨부 파일 한글 → PDF 변환 중'+$count}
        'finalize' {'일괄등록 저장 중'+$count}
    }
}
function Add-ArtCraftHancomNeedsPdf($State,[string]$Name,[string]$Reason){
    $State.Stats.HancomNeedsPdf++
    $State.HancomNeedsPdf.Add([pscustomobject]@{Name=$Name;Reason=$Reason})
}
function Test-ArtCraftHancomInputUnmarked([string]$SourcePath){
    # A byte-staged HWP or ZIP entry cannot prove the source was unmarked.
    # Do not convert if Windows marks the original container, or if the mark cannot be assessed.
    try{
        CW-AssertNoReparse $SourcePath
        $items=@(Get-Item -LiteralPath $SourcePath -Stream '*' -ErrorAction Stop)
        [bool](@($items|Where-Object {$_.Stream -in ':$DATA','$DATA'}).Count -and
               !@($items|Where-Object {$_.Stream -ieq 'Zone.Identifier'}).Count)
    }catch{$false}
}
function Add-ArtCraftIntakeHancom($State,[string]$Name,[byte[]]$Bytes,[string]$SourcePath){
    $ext=[IO.Path]::GetExtension($Name).ToLowerInvariant()
    if(!$State.Project){Add-ArtCraftHancomNeedsPdf $State $Name '한글 원본을 백업할 공사가 필요해요.';return}
    $hash=E-Hash $Bytes
    $registeredPrior=@($State.Docs|Where-Object {$_.Case -ceq $State.Case -and (HPA-HasOrigin $_) -and
        $_.HancomSource.Name -ceq $Name -and $_.HancomSource.Sha -ceq $hash})
    foreach($prior in $registeredPrior){
        try{
            $null=E-OriginalPath $State.Root $prior
            $backup=HPA-BackupPath $State.Root $prior.HancomSource
            if((CW-HashFile $backup) -cne $hash){throw 'HANCOM_BACKUP_CHANGED'}
            $State.Stats.Duplicate++;return
        }catch{}
    }
    if($registeredPrior.Count){Add-ArtCraftHancomNeedsPdf $State $Name '기존에 변환한 PDF나 원본 백업을 확인하지 못했어요. 기존 자료는 그대로 뒀어요.';return}
    $priorHwp=@($State.Docs|Where-Object {$_.Case -ceq $State.Case -and $_.Name -ceq $Name -and $_.Sha -ceq $hash -and $_.Ext -cin '.hwp','.hwpx'})
    if($priorHwp.Count -gt 1){Add-ArtCraftHancomNeedsPdf $State $Name '같은 한글 원본의 등록이 여러 개예요.';return}
    if(!$priorHwp.Count -and $State.Docs.Count -ge 130){$State.Stats.Limited++;return}
    if(!(Get-Command HP-ResolveInstallation -CommandType Function -ErrorAction SilentlyContinue) -or
       !(Get-Command HP-ConvertLocalPdf -CommandType Function -ErrorAction SilentlyContinue)){
        Add-ArtCraftHancomNeedsPdf $State $Name '사용할 수 있는 한글 PDF 변환 도구를 찾지 못했어요.';return
    }
    if(!$State.HancomInstall){$State.HancomInstall=HP-ResolveInstallation}
    if($State.HancomInstall.Status -cne 'ready'){
        $reason=if($State.HancomInstall.Status -ceq 'unregistered'){'설치된 한글의 자동 변환 기능을 사용할 수 없어요.'}else{'사용할 수 있는 한글 PDF 변환 도구를 찾지 못했어요.'}
        Add-ArtCraftHancomNeedsPdf $State $Name $reason
        return
    }
    if(!(Test-ArtCraftHancomInputUnmarked $SourcePath)){
        Add-ArtCraftHancomNeedsPdf $State $Name '다운로드 보안 표시가 있거나 원본의 보안 표시를 확인할 수 없어요.'
        return
    }
    Show-ArtCraftIntakePhase $State 'convert' $State.Detail $Name
    try{
        $run=([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,12))
        $slot=Join-Path $State.Stage $run
        CW-AssertNoReparse $slot -AllowMissing
        AP-EnsureDir $slot
        $local=Join-Path $slot ('source'+$ext)
        $pdf=Join-Path $slot 'converted.pdf'
        [IO.File]::WriteAllBytes($local,$Bytes)
        $result=HP-ConvertLocalPdf -Source $local -Destination $pdf -ExpectedSha $hash
        if($result.Status -cne 'converted' -or !(HP-PdfReady $pdf)){
            $reason=switch -CaseSensitive ([string]$result.Status){
                'unavailable' {'한글 PDF 변환 도구를 사용할 수 없어요.'}
                'timeout' {'한글의 PDF 저장 응답 시간이 초과됐어요.'}
                'input_rejected' {'보호·스크립트·외부 연결 또는 파일 형식을 확인해야 해요.'}
                default {'한글에서 유효한 PDF를 저장하지 못했어요.'}
            }
            Add-ArtCraftHancomNeedsPdf $State $Name $reason
            return
        }
        if((Get-Item -LiteralPath $pdf -ErrorAction Stop).Length -gt (Get-ArtCraftPdfFileLimit)){
            Add-ArtCraftHancomNeedsPdf $State $Name ('변환된 PDF가 첨부 한도({0}MiB)를 넘어요. PDF를 나눠서 첨부해 주세요.' -f ((Get-ArtCraftPdfFileLimit)/1MB))
            return
        }
        if($priorHwp.Count){$heavy=$priorHwp[0]}else{
            $id=(E-Hash ([Text.Encoding]::UTF8.GetBytes($State.Case+[char]10+$Name+[char]10+$hash))).Substring(0,24)
            $heavy=[pscustomobject]@{Id=$id;Case=$State.Case;Name=$Name;Ext=$ext;Sha=$hash;Description=''}
        }
        $derivative=[pscustomobject]@{Path=$pdf;Folder=$slot;Sha=(CW-HashFile $pdf)}
        $doc=HPA-MakeDoc $State.Project $heavy $derivative $State.Tags
        if(!$priorHwp.Count){Set-ArtCraftDocumentIntakeRole $doc (Get-ArtCraftSuggestedIntakeRole $doc.Name)}
        if(@($State.Docs|Where-Object Id -CEQ $doc.Id).Count){throw 'HANCOM_DESTINATION_CONFLICT'}
        HPA-AtomicCopy $local (HPA-BackupPath $State.Root $doc.HancomSource) $hash
        HPA-AtomicCopy $pdf (HPA-PdfPath $State.Root $doc) $doc.Sha
        $path=E-OriginalPath $State.Root $doc
        Show-ArtCraftIntakePhase $State 'register' '변환한 PDF 본문과 원본 백업을 확인하는 중…' $Name
        try{$parts=E-GetParts $path '.pdf' $State.ToolDir (Join-Path $State.Root 'scratch')}
        catch{$parts=[pscustomobject]@{Status='PDF 본문 추출 실패';Parts=@();Image=$false}}
        $doc.Status=[string]$parts.Status+' · 한글 원본 백업 보존'
        $doc.PartCount=@($parts.Parts).Count
        E-WriteParts $State.Root $doc $parts.Parts
        if($priorHwp.Count){$State.Docs[$State.Docs.IndexOf($heavy)]=$doc}else{$State.Docs.Add($doc)}
        $State.Promoted.Add($doc)
        $State.Stats.Documents++
        $State.Stats.ConvertedHancom++
        $role=Get-ArtCraftDocumentIntakeRole $doc $State.Tags
        $State.Roles[$role]=[int]$State.Roles[$role]+1
        if(!$doc.PartCount){$State.Stats.UnreadText++}
        try{E-UpdateMd $State.Root $doc}catch{$State.Stats.MdFailed++}
    }catch{
        Write-ArtCraftDiagnosticFailure Intake hancom_conversion_failed '-' $_
        Add-ArtCraftHancomNeedsPdf $State $Name '변환한 PDF 또는 원본 백업을 안전하게 저장할 수 없어요.'
    }
}

function Add-ArtCraftIntakeDocument($State,[string]$Name,[byte[]]$Bytes,[string]$Origin,[string]$ExcelSourcePath='',[string]$HancomSourcePath=''){
    if($Bytes.Length -lt 1){$State.Stats.Failed++;return}
    if([IO.Path]::GetExtension($Name) -in '.hwp','.hwpx'){
        try{Add-ArtCraftIntakeHancom $State $Name $Bytes $HancomSourcePath}catch{
            Write-ArtCraftDiagnosticFailure Intake hancom_intake_failed '-' $_
            Add-ArtCraftHancomNeedsPdf $State $Name '한글 원본이나 변환 설정을 확인하지 못했어요.'
        }
        return
    }
    if($State.Docs.Count -ge 130){$State.Stats.Limited++;return}
    $doc=E-StoreDoc $State.Root $State.Case $Name $Bytes $State.ToolDir $Origin $State.Docs $ExcelSourcePath
    Add-ArtCraftIntakeStoredDoc $State $Name $doc
}
function Add-ArtCraftIntakePdf($State,[string]$Name,$Source,[long]$Length,[string]$Origin){
    if($State.Docs.Count -ge 130){$State.Stats.Limited++;return}
    $doc=E-StorePdfStream $State.Root $State.Case $Name $Source $Length $State.ToolDir $Origin $State.Docs
    Add-ArtCraftIntakeStoredDoc $State $Name $doc
}
function Add-ArtCraftIntakeOversizePdf($State,[string]$Name){
    $State.Stats.Limited++
    $State.Stats.PdfOversize++
    if($State.PdfOversize.Count -lt 20){$State.PdfOversize.Add($Name)}
}
function Add-ArtCraftIntakeStoredDoc($State,[string]$Name,$Doc){
    if(!$Doc){$State.Stats.Duplicate++;return}
    $role=Get-ArtCraftSuggestedIntakeRole $Name
    Set-ArtCraftDocumentIntakeRole $doc $role
    $State.Docs.Add($doc)
    $State.Stats.Documents++
    $State.Roles[$role]=[int]$State.Roles[$role]+1
    if(!$doc.Image -and !$doc.PartCount -and $doc.Ext -ne '.xlsx'){$State.Stats.UnreadText++}
    try{E-UpdateMd $State.Root $doc}catch{$State.Stats.MdFailed++}
}
function Add-ArtCraftIntakeCad($State,[string]$Path){
    if(!$State.Project){$State.Stats.CadNeedsProject++;return}
    $v=Add-ArtCraftRegisteredDrawings $State.Project @($Path)
    $State.Stats.Drawings+=[int]$v.Added
    $State.Stats.Duplicate+=[int]$v.Duplicate
    $State.Stats.Failed+=[int]$v.Failed
}
function Import-ArtCraftIntake($Request,$Progress=$null){
    $root=[string]$Request.Root
    $project=if($Request.Project){AP-OpenProject ([string]$Request.Project.Path)}else{$null}
    if($project -and ($project.Id -cne $Request.Project.Id -or $project.Case -cne $Request.Case -or $project.Path -ine $root)){throw '공사가 바뀌었습니다. 다시 첨부하세요.'}
    $stats=@{Documents=0;Drawings=0;Duplicate=0;Unsupported=0;Limited=0;Failed=0;UnreadText=0;MdFailed=0;CadNeedsProject=0;ConvertedHancom=0;HancomNeedsPdf=0;PdfOversize=0}
    Show-ArtCraftIntakePhase @{Progress=$Progress;Stats=$stats} 'inventory' '첨부 파일과 폴더를 확인하는 중…'
    $queued=@(Get-ArtCraftIntakeQueue ([string[]]$Request.Paths) $stats)
    E-Root $root
    $docs=[Collections.Generic.List[object]]::new()
    $snapshot=E-CatalogSnapshot $root
    foreach($doc in @(E-ParseCatalog $snapshot)){$docs.Add($doc)}
    $stage=Join-Path ([IO.Path]::GetTempPath()) ('artcraft-intake-'+[Guid]::NewGuid().ToString('N'))
    $state=@{Root=$root;Case=[string]$Request.Case;Project=$project;ToolDir=[string]$Request.ToolDir;Docs=$docs;Stats=$stats;Roles=[ordered]@{};
        Stage=$stage;Progress=$Progress;Current=0;Total=$queued.Count;Processed=0;File='';Detail='';HancomInstall=$null;Tags=(Get-ArtCraftIntakeTagMap $project);
        HancomNeedsPdf=[Collections.Generic.List[object]]::new();PdfOversize=[Collections.Generic.List[string]]::new();Promoted=[Collections.Generic.List[object]]::new()}
    $bytesProcessed=[long]0
    $memberCount=0
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $privateRoot=if($project -and (Get-Command PV-Root -ErrorAction SilentlyContinue)){PV-Root $project}
    $blocked=if($privateRoot -and (Get-Command PM-Hashes -ErrorAction SilentlyContinue)){PM-Hashes $project}else{@{}}
    $protect=($privateRoot -and ($blocked.Count -or (Test-Path -LiteralPath $privateRoot -ErrorAction Stop)))
    try{
        for($i=0;$i -lt $queued.Count;$i++){
            $f=$queued[$i]
            if($privateRoot -and (PV-InVault $f)){$stats.Unsupported++;continue}
            if($protect){
                $check=[IO.File]::OpenRead($f.FullName)
                try{if(PV-Protected $privateRoot $check $blocked){$stats.Unsupported++;continue}}finally{$check.Dispose()}
            }
            $state.Current=$i+1;$state.File=if(Test-ArtCraftIntakeLeaf $f.Name){$f.Name}else{''};$state.Detail=''
            Show-ArtCraftIntakePhase $state 'register'
            try{
                $ext=$f.Extension.ToLowerInvariant()
                if(!(Test-ArtCraftIntakeLeaf $f.Name)){$stats.Unsupported++;continue}
                if($ext -eq '.zip'){
                    if($f.Length -le 0 -or $f.Length -gt 128MB){$stats.Limited++;continue}
                    $archive=[IO.Compression.ZipFile]::OpenRead($f.FullName)
                    try{
                        $inArchive=0
                        foreach($entry in $archive.Entries){
                            if($inArchive++ -ge 200 -or $memberCount++ -ge 350){$stats.Limited++;break}
                            if(!$entry.Name){continue}
                            $leaf=$entry.Name
                            if($entry.FullName -match '^(?:[\\/]|[A-Za-z]:)|(?:^|[\\/])\.\.(?:[\\/]|$)' -or
                                ((($entry.ExternalAttributes -shr 16) -band 0xF000) -eq 0xA000) -or !(Test-ArtCraftIntakeLeaf $leaf)){
                                $stats.Unsupported++;continue
                            }
                            $kind=[IO.Path]::GetExtension($leaf).ToLowerInvariant()
                            $cad=$kind -in '.dwg','.dxf'
                            if(!$cad -and $kind -notin $script:EAllowed){$stats.Unsupported++;continue}
                            $hancom=$kind -cin '.hwp','.hwpx'
                            $pdf=$kind -ceq '.pdf'
                            $fileLimit=if($pdf){Get-ArtCraftPdfFileLimit}elseif($cad -or $hancom){128MB}else{16MB}
                            if($pdf -and $entry.Length -gt $fileLimit){Add-ArtCraftIntakeOversizePdf $state $leaf;continue}
                            if($entry.Length -le 0 -or $entry.Length -gt $fileLimit -or $bytesProcessed+$entry.Length -gt 512MB){
                                if($hancom){Add-ArtCraftHancomNeedsPdf $state $leaf '원본의 크기 또는 일괄등록 용량을 확인해 주세요.'}else{$stats.Limited++}
                                continue
                            }
                            if($protect){
                                $check=$entry.Open()
                                try{if(PV-Protected $privateRoot $check $blocked){$stats.Unsupported++;continue}}finally{$check.Dispose()}
                            }
                            $state.Detail=('압축파일 항목 {0}/{1}' -f $inArchive,$archive.Entries.Count)
                            Show-ArtCraftIntakePhase $state 'register' $state.Detail $leaf
                            $bytesProcessed+=$entry.Length
                            try{
                                $stream=$entry.Open()
                                try{
                                    if($cad){
                                        if(!$project){$stats.CadNeedsProject++;continue}
                                        $folder=Join-Path $stage ([Guid]::NewGuid().ToString('N'))
                                        $null=[IO.Directory]::CreateDirectory($folder)
                                        $target=Join-Path $folder $leaf
                                        $out=[IO.File]::Open($target,[IO.FileMode]::CreateNew)
                                        try{
                                            $buffer=New-Object byte[] 65536;$written=[long]0
                                            while(($read=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
                                                $written+=$read
                                                if($written -gt $entry.Length -or $written -gt $fileLimit){throw 'ZIP member exceeded declared length'}
                                                $out.Write($buffer,0,$read)
                                            }
                                            if($written -ne $entry.Length){throw 'ZIP member length mismatch'}
                                        }finally{$out.Dispose()}
                                        Add-ArtCraftIntakeCad $state $target
                                    }elseif($pdf){
                                        Add-ArtCraftIntakePdf $state $leaf $stream $entry.Length ($f.Name+' / '+$leaf)
                                    }else{
                                        $bytes=E-ReadStream $stream $fileLimit
                                        if($bytes.Length -ne $entry.Length){throw 'ZIP member length mismatch'}
                                        Add-ArtCraftIntakeDocument $state $leaf $bytes ($f.Name+' / '+$leaf) -HancomSourcePath $f.FullName
                                    }
                                }finally{$stream.Dispose()}
                            }catch{
                                if($hancom){Add-ArtCraftHancomNeedsPdf $state $leaf '압축파일에서 한글 원본을 읽지 못했어요.'}else{$stats.Failed++}
                            }
                        }
                    }finally{$archive.Dispose()}
                    continue
                }
                $cad=$ext -in '.dwg','.dxf'
                if(!$cad -and $ext -notin $script:EAllowed){$stats.Unsupported++;continue}
                $hancom=$ext -cin '.hwp','.hwpx'
                $pdf=$ext -ceq '.pdf'
                $limit=if($pdf){Get-ArtCraftPdfFileLimit}elseif($cad -or $hancom){128MB}else{16MB}
                if($pdf -and $f.Length -gt $limit){Add-ArtCraftIntakeOversizePdf $state $f.Name;continue}
                if($f.Length -le 0 -or $f.Length -gt $limit -or $bytesProcessed+$f.Length -gt 512MB){
                    if($hancom){Add-ArtCraftHancomNeedsPdf $state $f.Name '원본의 크기 또는 일괄등록 용량을 확인해 주세요.'}else{$stats.Limited++}
                    continue
                }
                $bytesProcessed+=$f.Length
                if($cad){Add-ArtCraftIntakeCad $state $f.FullName}
                elseif($pdf){
                    CW-AssertNoReparse $f.FullName
                    $src=[IO.File]::Open($f.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
                    try{Add-ArtCraftIntakePdf $state $f.Name $src $f.Length $f.Name}finally{$src.Dispose()}
                }else{
                    $src=[IO.File]::Open($f.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
                    try{$bytes=E-ReadStream $src $limit}finally{$src.Dispose()}
                    Add-ArtCraftIntakeDocument $state $f.Name $bytes $f.Name $f.FullName -HancomSourcePath $f.FullName
                }
            }catch{
                if($state.File -and $f.Extension -in '.hwp','.hwpx'){Add-ArtCraftHancomNeedsPdf $state $state.File '한글 원본을 읽지 못했어요.'}else{$stats.Failed++}
            }
            finally{$state.Processed=$i+1}
        }
        Show-ArtCraftIntakePhase $state 'finalize' '등록 목록을 저장하는 중…'
        if($stats.Documents){
            $final=$docs.ToArray()
            $final=@(E-SaveCatalog $root $final $snapshot -PassThru)
            foreach($doc in $state.Promoted){
                try{HPA-Cleanup $root $doc $final}catch{Write-ArtCraftDiagnosticFailure Intake hancom_backup_cleanup_failed '-' $_}
            }
        }
        [pscustomobject]@{Stats=[pscustomobject]$stats;Roles=$state.Roles;Case=$state.Case;HancomNeedsPdf=$state.HancomNeedsPdf.ToArray();PdfOversize=$state.PdfOversize.ToArray()}
    }finally{
        if([IO.Directory]::Exists($stage)){Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
