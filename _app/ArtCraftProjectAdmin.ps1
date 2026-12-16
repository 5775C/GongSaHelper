#Requires -Version 5.1
# Project administration. Paths, IDs, Case, existing catalog/chat files and CAD
# binding stay fixed when changing a display name. No network/provider work.
function AP-ProjectDisplay($Manifest,[string]$FolderName){
    $override=$Manifest.PSObject.Properties['DisplayName']
    if($override){
        try{
            $normalized=AP-Name ([string]$override.Value)
            if($normalized -ceq [string]$override.Value){return $normalized}
        }catch{}
    }
    $FolderName
}

function AP-AdminProjects([string]$DataRoot,[string]$Query='', [switch]$RecentOnly,[ValidateRange(1,160)][int]$MaxCount=20,[switch]$CachedOnly){
    if(Get-Command ADH-List -ErrorAction SilentlyContinue){
        ADH-List $DataRoot $Query ([bool]$RecentOnly) $MaxCount -CachedOnly:$CachedOnly
        return
    }
    $index=AP-ReadIndex $DataRoot
    $search=([string]$Query).Trim().Normalize([Text.NormalizationForm]::FormC)
    if($search.Length -gt 148){return}
    $tokens=@($search -split '[\s_]+'|Where-Object {$_})
    $seen=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $recent=New-Object 'Collections.Generic.List[object]'
    $added=New-Object 'Collections.Generic.List[object]'
    foreach($entry in @($index.Path)+@($index.Recent)){
        if(!$entry){continue}
        try{
            $row=AP-OpenProject ([string]$entry)
            if($seen.Add($row.Path)){$recent.Add($row)}
        }catch{}
    }
    if(!$RecentOnly){
        $projectHome=AP-Home $DataRoot
        if([IO.Directory]::Exists($projectHome)){
            AP-AssertPlain $projectHome
            foreach($item in @(Get-ChildItem -LiteralPath $projectHome -Directory | Sort-Object Name)){
                try{
                    $row=AP-OpenProject $item.FullName
                    if($seen.Add($row.Path)){$added.Add($row)}
                }catch{}
            }
        }
    }
    $count=0
    foreach($p in @($recent.ToArray())+@($added.ToArray())){
        if($count -ge $MaxCount){return}
        $label=$p.Name+' '+$p.FolderName+' '+$p.Case
        $ok=$true
        foreach($token in $tokens){
            if($label.IndexOf($token,[StringComparison]::OrdinalIgnoreCase) -lt 0){$ok=$false;break}
        }
        if($ok){$p;$count++}
    }
}

function AP-AssertProjectLabelAvailable([string]$DataRoot,[string]$Label,[string]$IgnorePath=''){
    foreach($other in @(AP-Projects $DataRoot)){
        if(![string]::Equals($other.Path,$IgnorePath,[StringComparison]::OrdinalIgnoreCase) -and
           ($Label -ieq $other.Name -or $Label -ieq $other.FolderName -or $Label -ieq $other.Case)){
            throw '같은 이름을 쓰는 프로젝트가 있습니다. 다른 이름을 입력하세요.'
        }
    }
}

function AP-RenameProject([string]$DataRoot,$Project,[string]$Name){
    if(!$Project -or ([string]$Project.Id) -cnotmatch '^[a-f0-9]{32}$'){throw '이름을 바꿀 프로젝트를 선택하세요.'}
    $label=AP-Name $Name
    $current=AP-OpenProject ([string]$Project.Path)
    if($current.Id -cne $Project.Id -or $current.Case -cne $Project.Case){throw '선택한 프로젝트가 바뀌었습니다. 목록을 새로 고치세요.'}
    if($current.Name -ceq $label){return $current}
    AP-AssertProjectLabelAvailable $DataRoot $label $current.Path
    $path=Join-Path $current.Path '프로젝트.json'
    $m=AP-Read $path
    if(!$m -or $m.Schema -cne 'artcraft-project-1' -or $m.Id -cne $current.Id -or $m.Case -cne $current.Case){throw '선택한 프로젝트 정보가 바뀌었습니다. 다시 시도하세요.'}
    if($m.PSObject.Properties['DisplayName']){
        if(([string](AP-ProjectDisplay $m $current.FolderName)) -cne $current.Name){throw '프로젝트 이름이 이미 바뀌었습니다. 목록에서 다시 선택하세요.'}
        $m.DisplayName=$label
    }else{$m|Add-Member -NotePropertyName 'DisplayName' -NotePropertyValue $label}
    $m|Add-Member -Force -NotePropertyName 'ModifiedUtc' -NotePropertyValue ([DateTime]::UtcNow.ToString('o'))
    AP-Write $path $m
    # The recent index already points to the same path. Renaming a different project
    # never changes which project reopens next.
    $renamed=AP-OpenProject $current.Path
    if(Get-Command ADH-Register -ErrorAction SilentlyContinue){ADH-Register $DataRoot $renamed}
    $renamed
}
