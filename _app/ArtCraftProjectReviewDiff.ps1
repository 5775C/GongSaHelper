#Requires -Version 5.1
# Read-only inventory comparison for project-owned registration copies.
function PRS-Role([string]$Kind,[string]$Role) {
    if($Kind -ceq 'drawing'){return 'CAD 도면'}
    if($Role -cin '시방서','내역·수량','도면 PDF','표·시트','검토·공문','사진·이미지','참고자료'){return $Role}
    # Old snapshots have no role. Never infer their historical role from the current catalog.
    ''
}
function PRS-Row($Row) {
    if(!$Row){return}
    $kind=[string]$Row.Kind;$id=[string]$Row.Id;$name=[string]$Row.Name
    $sha=([string]$Row.Sha).ToLowerInvariant();$ext=([string]$Row.Ext).ToLowerInvariant()
    if(!$name -or $name.Length -gt 255 -or $name -match '[\\/\x00-\x1f]' -or $sha -cnotmatch '^[a-f0-9]{64}$'){throw 'PRS_INVALID_FILE'}
    if($kind -ceq 'document'){
        if($id -cnotmatch '^[a-f0-9]{24}$' -or $ext -cnotin '.md','.txt','.csv','.json','.pdf','.xlsx','.docx','.hwpx','.hwp','.png','.jpg','.jpeg'){throw 'PRS_INVALID_DOCUMENT'}
    }elseif($kind -ceq 'drawing'){
        if($id -cnotmatch '^G[a-f0-9]{32}$' -or $ext -cnotin '.dwg','.dxf'){throw 'PRS_INVALID_DRAWING'}
    }else{throw 'PRS_INVALID_KIND'}
    $named=if($Row.NamedPdf -eq $true -and $kind -ceq 'document' -and $ext -ceq '.pdf' -and (Test-ArtCraftIntakeLeaf $name) -and [IO.Path]::GetExtension($name) -ceq '.pdf'){$true}else{$false}
    [pscustomobject]@{Id=$id;Kind=$kind;Name=$name;Sha=$sha;Ext=$ext;NamedPdf=$named;Role=(PRS-Role $kind ([string]$Row.Role))}
}
function PRS-Index($Rows) {
    $map=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($x in @($Rows)){
        if($null -eq $x){continue}
        $r=PRS-Row $x
        if($map.ContainsKey($r.Id)){throw 'PRS_DUPLICATE_ID'}
        $map.Add($r.Id,$r)
    }
    ,$map
}
function PRS-Inventory($Project,$Catalog) {
    if(!$Project){return}
    if($PSBoundParameters.Count -eq 1){$Catalog=@(E-Catalog $Project.Path)}
    $tags=Get-ArtCraftIntakeTagMap $Project
    $rows=@(
        foreach($d in @($Catalog|Where-Object {$_.Case -ceq $Project.Case -and !$_.VerifiedLaw -and !$_.GeneratedSpecOpinion})){
            [pscustomobject]@{Id=$d.Id;Kind='document';Name=$d.Name;Sha=$d.Sha;Ext=$d.Ext;NamedPdf=($d.PdfStorage -ceq 'hancom-named-v1');Role=(Get-ArtCraftDocumentIntakeRole $d $tags)}
        }
        foreach($d in @(Get-ArtCraftDrawingRegistry $Project)){
            [pscustomobject]@{Id=$d.Id;Kind='drawing';Name=$d.Name;Sha=$d.Sha;Ext=$d.Ext}
        }
    )
    $map=PRS-Index $rows
    $map.Values | Sort-Object Kind,Name,Id -CaseSensitive
}
function PRS-Target($Project,$Row) {
    if(![IO.Path]::IsPathRooted([string]$Project.Path)){throw 'PRS_INVALID_ROOT'}
    $root=CW-FullPath ([string]$Project.Path)
    if($Row.Kind -ceq 'document'){
        $p=if($Row.NamedPdf -eq $true){HPA-PdfPath $root ([pscustomobject]@{Id=$Row.Id;Ext=$Row.Ext;Name=$Row.Name;PdfStorage='hancom-named-v1'})}
            else{Join-Path (Join-Path $root 'originals') ($Row.Id+$Row.Ext)}
    }
    else{$p=Join-Path (Join-Path (Join-Path $root '도면_작업본') $Row.Id.Substring(1)) ('drawing'+$Row.Ext)}
    CW-AssertNoReparse $p -AllowMissing
    $p
}
function PRS-TestDisk($Project,$Row){
    $p=$null
    try{
        $p=PRS-Target $Project $Row
        try{$attr=[IO.File]::GetAttributes($p)}
        catch [IO.FileNotFoundException]{return 'Missing'}
        catch [IO.DirectoryNotFoundException]{return 'Missing'}
        if(($attr -band [IO.FileAttributes]::Directory) -or ($attr -band [IO.FileAttributes]::ReparsePoint)){return 'Unverified'}
        if($Row.Kind -ceq 'document'){
            # Match E-OriginalPath's managed location and cap, with the existing
            # locked no-reparse/no-hardlink reader to distinguish bytes from access errors.
            $stream=$null
            try{
                $stream=CW-OpenRead $p
                $limit=if($Row.Ext -ieq '.pdf'){Get-ArtCraftPdfFileLimit}else{16MB}
                if($stream.Length -gt $limit){return 'Unverified'}
                if((CW-HashStream $stream) -cne $Row.Sha){return 'Changed'}
                return 'Unchanged'
            }finally{if($stream){$stream.Dispose()}}
        }
        $reg=[pscustomobject]@{Id=$Row.Id;Session=$Row.Id.Substring(1);Name=$Row.Name;Ext=$Row.Ext;Sha=$Row.Sha}
        try{$null=Get-ArtCraftRegisteredDrawingWork $Project $reg;return 'Unchanged'}catch{}
        # When the work-copy manifest/baseline cannot be verified, only call it changed
        # if the managed drawing bytes themselves are different.
        CW-AssertNoReparse $p
        if((CW-HashFile $p) -cne $Row.Sha){return 'Changed'}
        'Unverified'
    }catch {
        # A second lookup after a transient race must not follow a replaced parent/junction.
        if($p){try{CW-AssertNoReparse $p -AllowMissing;$null=[IO.File]::GetAttributes($p)}
               catch [IO.FileNotFoundException]{return 'Missing'}
               catch [IO.DirectoryNotFoundException]{return 'Missing'}
               catch{}}
        'Unverified'
    }
}
function PRS-GroupUnmatched($Rows,[string]$By) {
    $group=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($r in $Rows){
        $value=if($By -ceq 'content'){$r.Sha}else{$r.Name}
        $key=$r.Kind+'|'+$r.Ext+'|'+$value
        if(!$group.ContainsKey($key)){$group.Add($key,[Collections.Generic.List[object]]::new())}
        $group[$key].Add($r)
    }
    ,$group
}
function PRS-PairUnmatched($Before,$After,$State,[string]$By){
    $left=PRS-GroupUnmatched $Before.Values $By
    $right=PRS-GroupUnmatched $After.Values $By
    $allBefore=PRS-GroupUnmatched $State.AllBefore.Values $By
    $allAfter=PRS-GroupUnmatched $State.AllAfter.Values $By
    foreach($key in $left.Keys){
        if(!$right.ContainsKey($key) -or $left[$key].Count -ne 1 -or $right[$key].Count -ne 1){continue}
        # Do not infer replacements/renames across duplicate names or bytes,
        # including when another same-name registration is retained.
        if($allBefore[$key].Count -ne 1 -or $allAfter[$key].Count -ne 1){continue}
        $prior=$left[$key][0];$next=$right[$key][0]
        $State.Status[$next.Id]='Changed'
        [void]$Before.Remove($prior.Id);[void]$After.Remove($next.Id)
    }
}
function PRS-Diff($Baseline,$Current,$Project,[switch]$CheckDisk) {
    $a=PRS-Index $Baseline;$b=PRS-Index $Current
    $left=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $right=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $status=@{}
    foreach($r in $a.Values){
        if(!$b.ContainsKey($r.Id)){$left.Add($r.Id,$r);continue}
        $n=$b[$r.Id]
        if($n.Kind -cne $r.Kind -or $n.Name -cne $r.Name -or $n.Ext -cne $r.Ext -or $n.Sha -cne $r.Sha){$status[$n.Id]='Changed'}
        elseif($n.Kind -ceq 'document' -and !$r.Role -and $n.Role){$status[$n.Id]='RoleUnknown'}
        elseif($n.Kind -ceq 'document' -and $n.Role -cne $r.Role){$status[$n.Id]='RoleChanged'}
    }
    foreach($r in $b.Values){if(!$a.ContainsKey($r.Id)){$right.Add($r.Id,$r)}}
    $state=@{AllBefore=$a;AllAfter=$b;Status=$status}
    # Same-name revisions take precedence over inferring a rename solely from equal bytes.
    PRS-PairUnmatched $left $right $state 'name'
    PRS-PairUnmatched $left $right $state 'content'
    foreach($r in $right.Values){$status[$r.Id]='Added'}
    if($CheckDisk){
        if(!$Project){throw 'PRS_PROJECT_REQUIRED'}
        foreach($r in $b.Values){
            $disk=PRS-TestDisk $Project $r
            if($disk -cne 'Unchanged'){$status[$r.Id]=$disk}
        }
    }
    $result=[ordered]@{}
    foreach($name in 'Added','Removed','Changed','RoleChanged','RoleUnknown','Missing','Unverified'){
        $rs=if($name -ceq 'Removed'){$left.Values}else{$b.Values|Where-Object {$status[$_.Id] -ceq $name}}
        $result[$name]=@($rs|Where-Object {$_}|Sort-Object Kind,Name,Id -CaseSensitive)
    }
    [pscustomobject]$result
}