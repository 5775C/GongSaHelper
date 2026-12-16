#Requires -Version 5.1
# Resume from the local boundary, not from an in-flight server request.
function RSM-Eligible($Row){
    [bool]($Row -and $Row.run_id -cmatch '^[a-f0-9]{32}$' -and
      $Row.local_state -cin 'complete','partial' -and $Row.ai_state -cin 'failed','cancelled','running','pending' -and
      $Row.route -cin 'account','api-review')
}
function RSM-Last($Project){
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return}
    if(!@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_material_review_state';" -ReadOnly).Count){return}
    $row=@(AD-Query $db "SELECT * FROM ac_material_review_state WHERE local_state IN ('complete','partial') ORDER BY seq DESC LIMIT 1;" -ReadOnly)[0]
    if(RSM-Eligible $row){$row}
}
function RSM-Changes($Delta){
    @(
        foreach($k in 'Added','Changed','RoleChanged','RoleUnknown','Removed','Missing','Unverified'){
            $list=@($Delta.$k|Where-Object {$_})
            if(!$list.Count){continue}
            $label=switch($k){Added{'추가'} Changed{'변경'} RoleChanged{'분류 변경'} RoleUnknown{'분류 확인 필요'} Removed{'등록 해제'} Missing{'사본 누락'} Unverified{'확인 불가'}}
            $label+' '+$list.Count+'개: '+(@($list|Select-Object -First 3|ForEach-Object {$_.Name}) -join ' · ')+$(if($list.Count -gt 3){' 외 '+($list.Count-3)+'개'})
        }
    )
}
function RSM-Save($Run){
    if($Run.MaterialReviewRun -cnotmatch '^[a-f0-9]{32}$' -or $Run.Hash -cnotmatch '^[a-f0-9]{64}$'){return}
    $folder=[string]$Run.Packet.Path
    AP-AssertPlain $folder
    $coverage=AS-ReadJson (Join-Path $Run.Output 'coverage.json') 4MB
    if($coverage.Data.manifest_sha256 -cne $Run.Hash -or $coverage.Data.status -cnotin 'artifacts_ready','partial'){return}
    $checkpoint=[ordered]@{schema='artcraft.review-resume.v1';project=[string]$Run.ProjectId;run=[string]$Run.MaterialReviewRun;
        manifest=[string]$Run.Hash;coverage=[string]$coverage.Hash}
    $target=Join-Path $folder ('resume-'+$Run.MaterialReviewRun+'.json')
    $tmp=$target+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject $checkpoint -Compress),[Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp,$target)
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function RSM-ReadPacket($Project,$Inventory,$Docs,$Row,[string]$Folder,[switch]$Legacy){
    AP-AssertPlain $Folder
    if(Test-ArtCraftUnconfirmedPacket $Folder){return}
    $out=Join-Path $Folder '추출 자료'
    $man=Join-Path $Folder '검토자료.json'
    $receiptPath=Join-Path $out 'coverage.json'
    AP-AssertPlain $out
    $m=AS-ReadJson $man 4MB
    $rr=AS-ReadJson $receiptPath 4MB
    if($Legacy){
        if($m.Data.routeHint -cne $Row.route){return}
        $begin=[DateTimeOffset]::Parse([string]$Row.started_utc)
        $end=[DateTimeOffset]::Parse([string]$Row.updated_utc)
        $observed=[DateTimeOffset]([IO.File]::GetLastWriteTimeUtc($receiptPath))
        if($observed -lt $begin.AddSeconds(-2) -or $observed -gt $end.AddSeconds(2)){return}
    }else{
        $pin=(AS-ReadJson (Join-Path $Folder ('resume-'+$Row.run_id+'.json')) 4096).Data
        if($pin.schema -cne 'artcraft.review-resume.v1' -or $pin.run -cne $Row.run_id -or $pin.project -cne $Project.Id -or
           $pin.manifest -cne $m.Hash -or $pin.coverage -cne $rr.Hash){return}
    }
    $r=$rr.Data
    $s=@($m.Data.sources)
    if(!$s.Count -or $m.Data.schema -cne 'artcraft.review-prep.v1' -or $m.Data.project -cne $Project.Case -or
       $r.schema -cne 'artcraft.review-extract.v1' -or $r.manifest_sha256 -cne $m.Hash -or
       $r.status -cne $(if($Row.local_state -ceq 'complete'){'artifacts_ready'}else{'partial'}) -or
       $r.source_count -ne $s.Count -or $s.Count -ne @($Inventory).Count -or $s.Count -ne @($r.sources).Count){return}
    $effective=@(HPA-EffectiveSources $Project $Docs $s $r $Folder)
    if($effective.Count -ne $s.Count){return}
    $expected=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($a in $Inventory){$expected.Add((PRS-Target $Project $a),$a)}
    for($i=0;$i -lt $s.Count;$i++){
        $x=$s[$i];$a=$effective[$i];$c=$r.sources[$i]
        $sub='source-{0:D3}' -f ($i+1)
        if($c.id -cne ('S'+($i+1)) -or $c.folder -cne $sub -or $c.source_reverified -ne $true -or
           $c.sha256 -cne $x.sha256 -or $c.kind -cne $x.kind -or $c.name -cne $x.name -or
           $c.status -cnotin 'artifacts_ready','partial' -or !$expected.ContainsKey([string]$a.path)){return}
        $v=$expected[[string]$a.path]
        if($a.name -cne $v.Name -or $a.kind -cne $v.Kind -or $a.sha256 -cne $v.Sha -or (PRS-Role $a.kind $a.role) -cne $v.Role){return}
        [void]$expected.Remove([string]$a.path)
        $dir=Join-Path $out $sub
        AP-AssertPlain $dir
        if($c.page_index -ceq 'pages.json'){
            if($c.page_index_sha256 -cnotmatch '^[a-f0-9]{64}$'){return}
            $idx=Join-Path $dir 'pages.json'
            AP-AssertPlain $idx
            if((Get-FileHash -LiteralPath $idx -Algorithm SHA256 -ErrorAction Stop).Hash -ine $c.page_index_sha256){return}
        }
    }
    if($expected.Count){return}
    [pscustomobject]@{Kind='reuse';Row=$Row;Inventory=@($Inventory);CoverageHash=$rr.Hash;ManifestHash=$m.Hash;Receipt=$r;
      EffectiveSources=$effective;Legacy=[bool]$Legacy;Packet=[pscustomobject]@{Path=$Folder;Manifest=$man;Count=$s.Count;Route=[string]$m.Data.routeHint;Sources=$s}}
}
function RSM-Find($Project,$Docs){
    $row=RSM-Last $Project
    if(!$row){return}
    $current=@(PRS-Inventory $Project $Docs)
    if(!$row.snapshot_json -or $row.snapshot_json.Length -gt 1048576){return [pscustomobject]@{Kind='unverified'}}
    $snap=ConvertFrom-Json -InputObject $row.snapshot_json -ErrorAction Stop
    $changes=@(RSM-Changes (PRS-Diff @($snap) $current $Project -CheckDisk))
    if($changes.Count){return [pscustomobject]@{Kind='changed';Changes=$changes}}
    $base=Join-Path $Project.Path '검토 준비'
    if(![IO.Directory]::Exists($base)){return [pscustomobject]@{Kind='unverified'}}
    AP-AssertPlain $base
    $folders=@(Get-ChildItem -LiteralPath $base -Directory | Where-Object {$_.Name -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint)}|Sort-Object Name -Descending|Select-Object -First 40)
    $pins=@($folders|Where-Object {[IO.File]::Exists((Join-Path $_.FullName ('resume-'+$row.run_id+'.json')))})
    if($pins.Count){
        if($pins.Count -eq 1){
            $hit=try{RSM-ReadPacket $Project $current $Docs $row $pins[0].FullName}catch{}
            if($hit){return $hit}
        }
        return [pscustomobject]@{Kind='unverified'}
    }
    # Older installations wrote the project state and receipt but no link between them.
    # Allow only one exact, time-bounded match; never select a probable result.
    $legacy=@(foreach($dir in $folders){try{RSM-ReadPacket $Project $current $Docs $row $dir.FullName -Legacy}catch{}})
    if($legacy.Count -eq 1){return $legacy[0]}
    [pscustomobject]@{Kind='unverified'}
}
function RSM-Verify($Run,$Project){
    $checkpoint=$Run.Resume
    $current=@(PRS-Inventory $Project)
    $changes=@(RSM-Changes (PRS-Diff $checkpoint.Inventory $current $Project -CheckDisk))
    if($changes.Count){throw '기존 결과를 확인한 뒤 자료가 바뀌었어요. 자료 분석을 다시 열어 주세요.'}
    $docs=@(E-Catalog $Project.Path|Where-Object {!$_.VerifiedLaw -and !$_.GeneratedSpecOpinion -and $_.Case -ceq $Project.Case})
    $rechecked=RSM-ReadPacket $Project $current $docs $checkpoint.Row $Run.Packet.Path -Legacy:$checkpoint.Legacy
    if(!$rechecked -or $rechecked.CoverageHash -cne $checkpoint.CoverageHash -or $rechecked.ManifestHash -cne $Run.Hash){
        throw '이전 전처리 결과가 바뀌었어요. 새로 분석해 주세요.'
    }
    $rechecked
}
