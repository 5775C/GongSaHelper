#Requires -Version 5.1
# Successful HWP conversion becomes a regular PDF. The registered HWP copy is
# removed from active storage only after its independent byte-verified backup
# and the replacement catalog entry have both been committed.
function HPA-PdfPath([string]$Root,$Doc){
    if($Doc.Ext -cne '.pdf' -or $Doc.Id -cnotmatch '^[a-f0-9]{24}$' -or
       $Doc.PdfStorage -cne 'hancom-named-v1' -or !(Test-ArtCraftIntakeLeaf ([string]$Doc.Name)) -or
       [IO.Path]::GetExtension([string]$Doc.Name) -cne '.pdf'){throw 'PDF 저장 이름을 확인할 수 없어요.'}
    $p=Join-Path (Join-Path (Join-Path $Root 'originals') $Doc.Id) $Doc.Name
    CW-AssertNoReparse $p -AllowMissing
    $p
}
function HPA-HasOrigin($Doc){
    [bool]($Doc -and $Doc.Ext -ceq '.pdf' -and $Doc.PdfStorage -ceq 'hancom-named-v1' -and
      $Doc.HancomSource.Id -cmatch '^[a-f0-9]{24}$' -and $Doc.HancomSource.Sha -cmatch '^[a-f0-9]{64}$' -and
      $Doc.HancomSource.Ext -cin '.hwp','.hwpx' -and (Test-ArtCraftIntakeLeaf ([string]$Doc.HancomSource.Name)) -and
      [IO.Path]::GetExtension([string]$Doc.HancomSource.Name) -ieq $Doc.HancomSource.Ext -and
      $Doc.HancomSource.Run -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$')
}
function HPA-BackupPath([string]$Root,$Origin){
    if($Origin.Id -cnotmatch '^[a-f0-9]{24}$' -or $Origin.Ext -cnotin '.hwp','.hwpx' -or
       !(Test-ArtCraftIntakeLeaf ([string]$Origin.Name)) -or [IO.Path]::GetExtension([string]$Origin.Name) -ine $Origin.Ext){throw '한글 백업 이름이 올바르지 않아요.'}
    $p=Join-Path (Join-Path (Join-Path $Root '한글 원본 백업') $Origin.Id) $Origin.Name
    CW-AssertNoReparse $p -AllowMissing
    $p
}
function HPA-AtomicCopy([string]$From,[string]$To,[string]$Sha){
    CW-AssertNoReparse $From
    CW-AssertNoReparse $To -AllowMissing
    AP-EnsureDir (Split-Path -Parent $To)
    CW-AssertNoReparse $To -AllowMissing
    if([IO.File]::Exists($To)){
        if((CW-HashFile $To) -cne $Sha){throw '저장 위치에 다른 파일이 있어 덮어쓰지 않았어요.'}
        return
    }
    $tmp=Join-Path (Split-Path -Parent $To) ('.copy-'+[guid]::NewGuid().ToString('N')+'.tmp')
    try{
        [IO.File]::Copy($From,$tmp,$false)
        if((CW-HashFile $tmp) -cne $Sha){throw '저장한 사본이 원본과 달라 자료를 바꾸지 않았어요.'}
        [IO.File]::Move($tmp,$To)
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function HPA-Cleanup([string]$Root,$Doc,$Catalog){
    if(!(HPA-HasOrigin $Doc)){return}
    $old=$Doc.HancomSource
    if(@($Catalog|Where-Object Id -CEQ $old.Id).Count){return}
    $raw=Join-Path (Join-Path $Root 'originals') ($old.Id+$old.Ext)
    if(![IO.File]::Exists($raw)){return}
    $pdf=E-OriginalPath $Root $Doc
    if(!$pdf -or (CW-HashFile (HPA-BackupPath $Root $old)) -cne $old.Sha -or (CW-HashFile $raw) -cne $old.Sha){return}
    # This is only the duplicate app-managed registration copy. No external source or backup is deleted.
    [IO.File]::Delete($raw)
}
function HPA-MakeDoc($Project,$Heavy,$Derivative,$Tags){
    $oldName=[string]$Heavy.Name
    if(!(Test-ArtCraftIntakeLeaf $oldName)){throw '한글 파일 이름을 확인해 주세요.'}
    $name=[IO.Path]::GetFileNameWithoutExtension($oldName)+'.pdf'
    $run=Split-Path -Leaf $Derivative.Folder
    if($run -cnotmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$'){throw 'PDF 변환 기록을 확인하지 못했어요.'}
    $ref=E-Hash ([Text.Encoding]::UTF8.GetBytes(('hancom-named-v1|'+$Heavy.Id+'|'+$Derivative.Sha)))
    [pscustomobject]@{Id=$ref.Substring(0,24);Case=$Project.Case;Name=$name;Ext='.pdf';Sha=$Derivative.Sha;
        Origin='한글 PDF 변환';Description=[string]$Heavy.Description;Status='PDF · 한글 원본 백업 보존';Image=$false;PartCount=0;Version=$script:EVersion;
        IntakeRole=(Get-ArtCraftDocumentIntakeRole $Heavy $Tags);IntakeRoleSource=[string]$Heavy.IntakeRoleSource;
        PdfStorage='hancom-named-v1';HancomSource=[pscustomobject]@{Id=$Heavy.Id;Sha=$Heavy.Sha;Ext=$Heavy.Ext;Name=$oldName;Run=$run}}
}
function HPA-ConvertCatalog($Project,$Catalog,[string]$OnlyRun='',$Snapshot=$null){
    if($Project -and !$Snapshot){$Snapshot=E-CatalogSnapshot $Project.Path;$Catalog=@(E-ParseCatalog $Snapshot)}
    $keep=[Collections.Generic.List[object]]::new()
    foreach($d in $Catalog){if($d){$keep.Add($d)}}
    $made=[Collections.Generic.List[object]]::new();$bad=[Collections.Generic.List[string]]::new()
    if(!$Project){return [pscustomobject]@{Catalog=$keep.ToArray();Made=$made.ToArray();Failed=$bad.ToArray()}}
    $root=$Project.Path
    $tags=Get-ArtCraftIntakeTagMap $Project
    foreach($old in @($keep.ToArray()|Where-Object {$_.Case -ceq $Project.Case -and (HPAR-IsHancom $_)})){
        $derived=HPAR-Find $root $old
        if(!$derived -or ($OnlyRun -and $derived.Folder -ine $OnlyRun)){continue}
        try{
            $source=E-OriginalPath $root $old
            $s=CW-OpenRead $derived.Path
            try{
                $magic=New-Object byte[] 5
                if($s.Read($magic,0,5) -ne 5 -or [Text.Encoding]::ASCII.GetString($magic) -cne '%PDF-'){throw 'PDF 변환 파일이 올바르지 않아요.'}
            }finally{$s.Dispose()}
            $new=HPA-MakeDoc $Project $old $derived $tags
            if(@($keep.ToArray()|Where-Object Id -CEQ $new.Id).Count){throw '이미 다른 PDF 등록이 있어 기존 파일을 유지했어요.'}
            $backup=HPA-BackupPath $root $new.HancomSource
            $pdf=HPA-PdfPath $root $new
            HPA-AtomicCopy $source $backup $old.Sha
            HPA-AtomicCopy $derived.Path $pdf $new.Sha
            $null=E-OriginalPath $root $new
            E-WriteParts $root $new @()
            $slot=$keep.IndexOf($old)
            if($slot -lt 0){throw '자료 등록 상태가 바뀌었어요.'}
            $keep[$slot]=$new
            $made.Add($new)
        }catch{$bad.Add([string]$old.Name);Write-ArtCraftDiagnosticFailure Extract hancom_pdf_promote_failed '-' $_}
    }
    if($made.Count){
        # Cache files may be staged before this commit, but never hide or delete an old
        # original until the project catalog points to the new verified PDF.
        $committed=@(E-SaveCatalog $root $keep.ToArray() $Snapshot -PassThru)
        $keep.Clear();foreach($row in $committed){$keep.Add($row)}
    }
    foreach($d in $keep){
        try{HPA-Cleanup $root $d $keep.ToArray()}catch{Write-ArtCraftDiagnosticFailure Extract hancom_backup_cleanup_failed '-' $_}
    }
    [pscustomobject]@{Catalog=$keep.ToArray();Made=$made.ToArray();Failed=$bad.ToArray()}
}
function HPA-SourceMatches($Doc,$ManifestRow,$ReceiptRow,[string]$RunName){
    if(!(HPA-HasOrigin $Doc) -or !$ManifestRow -or !$ReceiptRow){return $false}
    $old=$Doc.HancomSource
    $historic='/originals/'+$old.Id+$old.Ext
    [bool]($old.Run -ceq $RunName -and $ManifestRow.kind -ceq 'document' -and $ManifestRow.name -ceq $old.Name -and
           $ManifestRow.sha256 -ceq $old.Sha -and ([string]$ManifestRow.path).Replace([char]92,'/').EndsWith($historic,[StringComparison]::OrdinalIgnoreCase) -and
           $ReceiptRow.sha256 -ceq $old.Sha -and $ReceiptRow.hancom_pdf_sha -ceq $Doc.Sha -and $ReceiptRow.source_reverified -eq $true)
}
function HPA-EffectiveSources($Project,$Catalog,$Sources,$Receipt,[string]$Folder){
    $run=Split-Path -Leaf $Folder
    $promoted=@($Catalog|Where-Object {HPA-HasOrigin $_})
    for($i=0;$i -lt $Sources.Count;$i++){
        $s=$Sources[$i]
        $new=@($promoted|Where-Object {HPA-SourceMatches $_ $s $Receipt.sources[$i] $run})
        if($new.Count -eq 1){
            $d=$new[0];$p=E-OriginalPath $Project.Path $d
            [pscustomobject]@{kind='document';role=[string]$s.role;name=$d.Name;sha256=$d.Sha;path=$p;bytes=(Get-Item -LiteralPath $p).Length}
        }else{$s}
    }
}
function HPA-Run($Run,$Receipt){
    if(!(UR-Same $Run) -or !@($Run.ReviewDocs|Where-Object {HPAR-IsHancom $_}).Count){return}
    $snapshot=E-CatalogSnapshot $Run.ProjectPath
    $catalog=@(E-ParseCatalog $snapshot)
    $final=HPA-ConvertCatalog $script:managedProject $catalog $Run.Packet.Path $snapshot
    $Run|Add-Member NoteProperty PdfPromotion $final -Force
    if(!$final.Made.Count){return}
    $script:catalog=$final.Catalog
    $ids=@{};foreach($p in $final.Made){$ids[$p.HancomSource.Id]=$p}
    $Run.ReviewDocs=@(foreach($doc in $Run.ReviewDocs){if($ids[$doc.Id]){$ids[$doc.Id]}else{$doc}})
    $Run.Picked.Documents=$Run.ReviewDocs
    $Run|Add-Member NoteProperty EffectiveSources @(HPA-EffectiveSources $script:managedProject $Run.ReviewDocs $Run.Packet.Sources $Receipt $Run.Packet.Path) -Force
    Refresh-DocList
}
function HPA-RunSources($Run){
    if($Run.PSObject.Properties['EffectiveSources'] -and $Run.EffectiveSources){$Run.EffectiveSources}else{$Run.Packet.Sources}
}
