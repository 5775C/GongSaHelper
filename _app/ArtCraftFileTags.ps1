#Requires -Version 5.1
function Test-ArtCraftFileTag([string]$Value){
    $Value -cmatch '^[\p{L}\p{Nd}][\p{L}\p{Nd} ._/#()+·-]{0,27}$' -and $Value -notmatch 'https?\b|^(?:[A-Za-z0-9_-]{20,})$'
}
function ConvertTo-ArtCraftFileTags($Values){
    if($null -eq $Values -or @($Values).Count -gt 4){throw '태그는 파일당 최대 4개입니다.'}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($v in $Values){
        if($v -isnot [string] -or !(Test-ArtCraftFileTag $v.Trim())){throw '태그는 28자 이내의 짧은 단어로 입력하세요.'}
        $label=$v.Trim()
        if($seen.Add($label)){$label}
    }
}
function Get-ArtCraftTagsForProject($Project){
    $map=@{}
    if(!$Project){return $map}
    $r=AP-Read (Join-Path $Project.Path '파일_태그.json')
    if(!$r){return $map}
    if($r.Schema -cne 'artcraft-file-tags-1' -or $r.ProjectId -cne $Project.Id -or @($r.Rows).Count -gt 300){throw '파일 태그 저장 형식을 확인하지 못했습니다.'}
    foreach($x in @($r.Rows|Where-Object {$_})){
        if($x.Key -cnotmatch '^(?:D[a-f0-9]{24}|G[a-f0-9]{32})$' -or $x.Sha -cnotmatch '^[a-f0-9]{64}$' -or
          $x.Source -cnotin 'ai','user' -or $map.ContainsKey([string]$x.Key)){throw '파일 태그의 원본 식별값을 확인하지 못했습니다.'}
        $list=@()
        if(@($x.Tags).Count){$list=@(ConvertTo-ArtCraftFileTags $x.Tags)}
        $map[[string]$x.Key]=[pscustomobject]@{Key=[string]$x.Key;Sha=[string]$x.Sha;Source=[string]$x.Source;Tags=$list}
    }
    $map
}
function Save-ArtCraftTagMap($Project,$Map){
    $rows=@($Map.Values | Sort-Object Key)
    if($rows.Count -gt 300){throw '저장할 파일 태그 수 제한을 넘었습니다.'}
    AP-Write (Join-Path $Project.Path '파일_태그.json') ([ordered]@{Schema='artcraft-file-tags-1';ProjectId=$Project.Id;Rows=$rows})
}
function Get-ArtCraftFileTagInventory($Project,$Docs,$Drawings){
    foreach($d in @($Docs)){
        if($d -and !$d.VerifiedLaw -and $d.Case -ceq $Project.Case -and $d.Id -cmatch '^[a-f0-9]{24}$' -and $d.Sha -cmatch '^[a-f0-9]{64}$'){
            [pscustomobject]@{Key=('D'+$d.Id);Name=[string]$d.Name;Sha=[string]$d.Sha;Kind='document';Doc=$d;Drawing=$null}
        }
    }
    foreach($d in @($Drawings)){
        if($d -and $d.Id -cmatch '^G[a-f0-9]{32}$' -and $d.Sha -cmatch '^[a-f0-9]{64}$'){
            [pscustomobject]@{Key=$d.Id;Name=$d.Name;Sha=$d.Sha;Kind='drawing';Doc=$null;Drawing=$d}
        }
    }
}
function New-ArtCraftFileTagScope($Project,$Docs,$Drawings){
    if(!$Project){return}
    $map=Get-ArtCraftTagsForProject $Project
    $entries=[ordered]@{}
    foreach($r in @(Get-ArtCraftFileTagInventory $Project $Docs $Drawings)){
        if($map.ContainsKey($r.Key) -and $map[$r.Key].Sha -ceq $r.Sha){continue}
        $entries['T'+($entries.Count+1)]=$r
    }
    [pscustomobject]@{ProjectId=$Project.Id;Entries=$entries;TagMap=$map}
}
function Get-ArtCraftFileTagSeed($Scope,[string]$Root,$SourceMap=$null){
    $ids=@{}
    if($SourceMap){foreach($key in $SourceMap.Keys){$ids['D'+$SourceMap[$key].Id]=$key}}
    if(!$Scope){return}
    foreach($id in $Scope.Entries.Keys){
        $r=$Scope.Entries[$id]
        $excerpt=''
        if($r.Doc){
            try{
                # Existing extracted snippet only. Unexpected source errors are not sent as metadata.
                $types=@(E-Parts $Root $r.Doc | Where-Object {$_.Text} | Select-Object -First 2)
                $excerpt=ConvertTo-QfSafeLabel (($types|ForEach-Object {$_.Text}) -join ' ') 210
            }catch{}
        }
        [ordered]@{id=$id;file=(ConvertTo-QfSafeLabel $r.Name 120);kind=$r.Kind;
            hint=$(if($r.Doc){Get-ArtCraftDocumentIntakeRole $r.Doc $Scope.TagMap}else{'CAD 도면'});
            source_ref=$(if($r.Kind -ceq 'drawing'){$r.Key}else{$ids[$r.Key]});snippet=$excerpt
        }
    }
}
function Read-ArtCraftModelTagLines([string]$Text,$Scope){
    $valid=@{};$repeated=@{};$body=[Collections.Generic.List[string]]::new()
    foreach($line in ($Text -split '\r?\n')){
        if($line -notmatch '^\s*\[\[TAG:'){$body.Add($line);continue}
        if($line -cmatch '^\s*\[\[TAG:(T[1-9][0-9]{0,2})\|([^\[\]\r\n]{1,120})\]\]\s*$'){
            $id=$Matches[1];$csv=$Matches[2]
            if(!$Scope -or !$Scope.Entries.Contains($id) -or $repeated.ContainsKey($id)){continue}
            if($valid.ContainsKey($id)){$valid.Remove($id);$repeated[$id]=$true;continue}
            try{$labels=@(ConvertTo-ArtCraftFileTags ($csv -split ','));if($labels.Count){$valid[$id]=$labels}}catch{}
        }
    }
    [pscustomobject]@{Text=($body -join [Environment]::NewLine).Trim();Tags=$valid}
}
function Confirm-ArtCraftTagRevision($Project,$Row){
    if($Row.Kind -ceq 'drawing'){$null=Get-ArtCraftRegisteredDrawingWork $Project $Row.Drawing}
    elseif($Row.Doc.Sha -ceq $Row.Sha){$null=E-OriginalPath $Project.Path $Row.Doc}
    else{throw '파일의 개정이 달라졌습니다.'}
}
function Update-ArtCraftGeneratedFileTags($Project,$Scope,$Tags,$Docs){
    if(!$Project -or !$Scope -or $Scope.ProjectId -cne $Project.Id){throw '다른 공사의 태그 결과입니다.'}
    $project=AP-OpenProject $Project.Path
    if($project.Id -cne $Scope.ProjectId){throw '공사가 바뀌었습니다.'}
    $map=Get-ArtCraftTagsForProject $project
    $live=@{}
    foreach($row in @(Get-ArtCraftFileTagInventory $project $Docs @(Get-ArtCraftDrawingRegistry $project))){$live[$row.Key]=$row}
    $saved=0;$stale=0;$kept=0
    foreach($id in $Tags.Keys){
        if(!$Scope.Entries.Contains($id)){continue}
        $expected=$Scope.Entries[$id];$current=$live[$expected.Key]
        if(!$current -or $current.Sha -cne $expected.Sha){$stale++;continue}
        if($map.ContainsKey($current.Key) -and $map[$current.Key].Sha -ceq $current.Sha){$kept++;continue}
        try{
            $v=@(ConvertTo-ArtCraftFileTags $Tags[$id])
            if(!$v.Count){continue}
            Confirm-ArtCraftTagRevision $project $current
        }catch{$stale++;continue}
        $map[$current.Key]=[pscustomobject]@{Key=$current.Key;Sha=$current.Sha;Source='ai';Tags=$v}
        $saved++
    }
    if($saved){Save-ArtCraftTagMap $project $map}
    [pscustomobject]@{Saved=$saved;Stale=$stale;Kept=$kept;Pending=[Math]::Max(0,$Scope.Entries.Count-$saved-$kept)}
}
function Set-ArtCraftManualFileTags($Project,$Row,[string]$Csv,$Docs){
    $p=AP-OpenProject $Project.Path
    if($p.Id -cne $Project.Id){throw '공사가 바뀌었습니다.'}
    $found=@(Get-ArtCraftFileTagInventory $p $Docs @(Get-ArtCraftDrawingRegistry $p)|Where-Object {$_.Key -ceq $Row.Key -and $_.Sha -ceq $Row.Sha})
    if($found.Count -ne 1){throw '파일 목록 또는 개정이 바뀌었습니다.'}
    Confirm-ArtCraftTagRevision $p $found[0]
    $list=@()
    if($Csv.Trim()){$list=@(ConvertTo-ArtCraftFileTags ($Csv -split ','))}
    $map=Get-ArtCraftTagsForProject $p
    $map[$Row.Key]=[pscustomobject]@{Key=$Row.Key;Sha=$Row.Sha;Source='user';Tags=$list}
    Save-ArtCraftTagMap $p $map
}

function Show-ArtCraftFileTagEditor($Project,$Docs,$Owner,[string]$SelectKey=''){
    if(!$Project){throw '공사를 먼저 열어주세요.'}
    $entries=@(Get-ArtCraftFileTagInventory $Project $Docs @(Get-ArtCraftDrawingRegistry $Project))
    if(!$entries.Count){throw '먼저 자료를 첨부해 주세요.'}
    $map=Get-ArtCraftTagsForProject $Project
    $dlg=[Windows.Forms.Form]::new();$dlg.Text='공사 파일 태그';$dlg.Name='ArtCraftTagEditor'
    $dlg.Size=[Drawing.Size]::new(610,262);$dlg.StartPosition='CenterParent';$dlg.Font=$Owner.Font
    try{
        $panel=[Windows.Forms.FlowLayoutPanel]::new();$panel.Dock='Fill';$panel.Padding=[Windows.Forms.Padding]::new(12)
        $panel.FlowDirection='TopDown';$panel.WrapContents=$false
        $dlg.Controls.Add($panel)
        Add-Label $panel '초기 AI 분석에서 붙인 태그를 수정할 수 있어요. 쉼표로 구분해 최대 4개.'
        $choose=[Windows.Forms.ComboBox]::new();$choose.Name='ArtCraftTagSource';$choose.Width=550
        $choose.DisplayMember='Label';$choose.DropDownStyle='DropDownList';$panel.Controls.Add($choose)
        $state=[Windows.Forms.Label]::new();$state.AutoSize=$true;$panel.Controls.Add($state)
        $edit=[Windows.Forms.TextBox]::new();$edit.Name='ArtCraftTagEdit';$edit.Width=550;$edit.MaxLength=120
        $panel.Controls.Add($edit)
        $save=Add-Button $panel '태그 저장';$save.Name='ArtCraftTagSave';Paint-Primary $save
        $dialogState=[pscustomobject]@{Project=$Project;Docs=$Docs;Choose=$choose;Edit=$edit;Status=$state;Map=$map}
        $choose.Tag=$dialogState;$save.Tag=$dialogState
        $index=0
        foreach($r in $entries){
            $label=$r.Name
            if(@($entries|Where-Object Name -IEQ $r.Name).Count -gt 1){$label+=' · 개정 '+$r.Sha.Substring(0,8)}
            $n=$choose.Items.Add([pscustomobject]@{Label=$label;Row=$r})
            if($r.Key -ceq $SelectKey){$index=$n}
        }
        $choose.Add_SelectedIndexChanged({param($sender,$evt)
            $c=$sender.Tag
            $r=$sender.SelectedItem.Row
            $tag=$c.Map[$r.Key]
            if($tag -and $tag.Sha -ceq $r.Sha){
                $c.Edit.Text=$tag.Tags -join ', '
                $c.Status.Text=if($tag.Source -ceq 'user'){'직접 수정 · AI가 덮어쓰지 않아요.'}else{'AI 제안'}
            }else{$c.Edit.Text='';$c.Status.Text='아직 태그 없음'}
        })
        $save.Add_Click({param($sender,$evt)
            $c=$sender.Tag
            try{
                Set-ArtCraftManualFileTags $c.Project $c.Choose.SelectedItem.Row $c.Edit.Text $c.Docs
                $c.Map=Get-ArtCraftTagsForProject $c.Project
                $c.Status.Text='저장됨 · AI가 덮어쓰지 않아요.'
            }catch{$c.Status.Text=$_.Exception.Message}
        })
        $choose.SelectedIndex=$index
        [void]$dlg.ShowDialog($Owner)
    }finally{$dlg.Dispose()}
}
function Update-ArtCraftWorkFileTags($Project,$Bundle,$RawTags,$Catalog){
    if(!$Project -or !$RawTags){return}
    $scope=New-ArtCraftFileTagScope $Project $Catalog @(Get-ArtCraftDrawingRegistry $Project)
    if(!$scope -or !$scope.Entries.Count){return}
    $items=@{}
    foreach($s in $Bundle.Rows){$items[$s.Id]=$s}
    $tags=@{};$seen=@{}
    foreach($x in @($RawTags)){
        if($x.sourceId -cnotmatch '^S[1-9][0-9]{0,3}$' -or !$items.ContainsKey([string]$x.sourceId)){continue}
        $source=$items[[string]$x.sourceId]
        $matches=@($scope.Entries.Keys|Where-Object {
            $r=$scope.Entries[$_]
            $r.Kind -ceq $source.Kind -and $r.Name -ceq $source.Name -and $r.Sha -ceq $source.Sha
        })
        if($matches.Count -ne 1){continue}
        $id=$matches[0]
        if($seen.ContainsKey($id)){$tags.Remove($id);continue}
        $seen[$id]=$true
        try{
            if($x.tags -isnot [array]){continue}
            $v=@(ConvertTo-ArtCraftFileTags $x.tags)
            if($v.Count){$tags[$id]=$v}
        }catch{}
    }
    Update-ArtCraftGeneratedFileTags $Project $scope $tags $Catalog
}
