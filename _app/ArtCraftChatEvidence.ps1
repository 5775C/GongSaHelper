#Requires -Version 5.1
# Per-project selection for this app run. Missing selection means all current and future registrations.
$script:ChatEvidenceSelections=@{}
function CE-Key {
    ([string]$script:root)+'|'+([string](Current-Case))+'|'+([string]$script:managedProject.Id)
}
function CE-EntryKey([string]$Kind,$Row){
    $Kind+':'+([string]$Row.Id)+':'+([string]$Row.Sha)
}
function CE-Scope {
    $case=Current-Case
    $choice=$script:ChatEvidenceSelections[(CE-Key)]
    $cutoff=[DateTimeOffset]::MinValue
    $private=if($script:managedProject){PM-Hashes $script:managedProject ([ref]$cutoff)}else{@{}}
    $docs=@($script:catalog|Where-Object {$_.Case -ceq $case -and !$private[$_.Sha]})
    $drawings=@();$registryError=$false
    if($script:managedProject){
        try{$drawings=@(Get-ArtCraftDrawingRegistry $script:managedProject)}
        catch{$registryError=$true}
    }
    $allowedDocs=@($docs|Where-Object {$null -eq $choice -or $choice.Contains((CE-EntryKey 'D' $_))})
    $allowedDrawings=@($drawings|Where-Object {$null -eq $choice -or $choice.Contains((CE-EntryKey 'G' $_))})
    [pscustomobject]@{Case=$case;Key=(CE-Key);HasPrivate=[bool]$private.Count;PrivateSince=$cutoff;Restricted=($null -ne $choice);Documents=$allowedDocs;Drawings=$allowedDrawings;AllDocuments=$docs;AllDrawings=$drawings;RegistryError=$registryError;EnabledKeys=$choice}
}
function CE-Caption($Scope){
    $count=$Scope.Documents.Count+$Scope.Drawings.Count
    $all=$Scope.AllDocuments.Count+$Scope.AllDrawings.Count
    if($Scope.Restricted){return ('답변에 사용할 자료 선택 ({0}/{1})…' -f $count,$all)}
    '답변에 사용할 자료 선택…'
}
function CE-Guidance {
    @('기본은 전체 자료입니다. 질문에 필요한 부분만 가져옵니다.'
      '토큰 절약용이 아닙니다. 다른 개정본처럼 판단을 흐릴 자료가 있을 때만 범위를 좁히세요.'
      '필요한 근거까지 빼면 비교하거나 확인할 수 없습니다.')
}
function CE-RefreshLabels($Scope=$null){
    if(!$Scope){$Scope=CE-Scope}
    if($script:ic){$script:ic.Scope=$Scope;IC-Later}
    $caption=CE-Caption $Scope
    if(!$chatEvidence){return}
    $chatEvidence.Text=$caption
    $chatEvidence.AccessibleName='답변에 사용할 자료 선택'
    $chatEvidence.AccessibleDescription=if($Scope.Restricted){'선택한 파일만 새 질문의 근거로 사용합니다. 이전 대화 내용은 새 질문에 보내지 않습니다.'}else{(CE-Guidance) -join ' '}
}
function CE-Commit($Before,[bool]$All,$CheckedKeys){
    if($Before.Key -cne (CE-Key)){throw '다른 공사로 전환됐어요. 근거 파일을 다시 고르세요.'}
    if($All){[void]$script:ChatEvidenceSelections.Remove($Before.Key);return}
    $new=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($key in @($CheckedKeys)){if($key){[void]$new.Add([string]$key)}}
    $script:ChatEvidenceSelections[$Before.Key]=$new
}
function CE-Show($Owner){
    if(Get-ArtCraftAttachmentBusy){return}
    $s=CE-Scope
    if($s.RegistryError){throw '도면 목록을 확인하지 못해요. 공사를 다시 연 뒤 근거 범위를 설정하세요.'}
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Name='ArtCraftChatEvidencePicker';$dlg.Text='답변에 사용할 자료 선택';$dlg.StartPosition='CenterParent'
        $dlg.Size=[Drawing.Size]::new(680,490);$dlg.MinimumSize=[Drawing.Size]::new(535,385);$dlg.Font=$f.Font
        $main=[Windows.Forms.TableLayoutPanel]::new();$main.Dock='Fill';$main.ColumnCount=1;$main.RowCount=4
        $main.Padding=[Windows.Forms.Padding]::new(12)
        foreach($h in 115,45,0,45){
            if($h){[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',$h))}
            else{[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))}
        }
        $dlg.Controls.Add($main)
        $noteText=(@(('공사: '+$(if($script:managedProject){$script:managedProject.Name}else{$s.Case}))) + @(CE-Guidance)) -join [Environment]::NewLine
        $note=Make-Label $noteText
        $note.Dock='Fill';$main.Controls.Add($note,0,0)
        $mode=[Windows.Forms.FlowLayoutPanel]::new();$mode.Dock='Fill';$mode.WrapContents=$false
        $main.Controls.Add($mode,0,1)
        $all=[Windows.Forms.RadioButton]::new();$all.Name='ArtCraftEvidenceAll';$all.Text='전체 파일 (기본)';$all.AutoSize=$true
        $only=[Windows.Forms.RadioButton]::new();$only.Name='ArtCraftEvidenceOnly';$only.Text='선택한 파일만';$only.AutoSize=$true
        $mode.Controls.AddRange(@($all,$only))
        $list=[Windows.Forms.ListView]::new();$list.Name='ArtCraftEvidenceFiles';$list.Dock='Fill';$list.View='Details'
        $list.CheckBoxes=$true;$list.FullRowSelect=$true;$list.ShowItemToolTips=$true
        [void]$list.Columns.Add('파일',320);[void]$list.Columns.Add('유형',86);[void]$list.Columns.Add('개정',100)
        $main.Controls.Add($list,0,2)
        $rows=@(foreach($d in $s.AllDocuments){[pscustomobject]@{Item=$d;Kind='D'}}
            foreach($g in $s.AllDrawings){[pscustomobject]@{Item=$g;Kind='G'}})
        foreach($r in @($rows|Sort-Object {$_.Item.Name},{$_.Item.Sha})){
            $item=[Windows.Forms.ListViewItem]::new([string]$r.Item.Name)
            $item.Tag=CE-EntryKey $r.Kind $r.Item
            $item.ToolTipText=(Format-ArtCraftToolTip $($r.Item.Name))
            [void]$item.SubItems.Add($(if($r.Kind -ceq 'G'){'도면'}else{([string]$r.Item.Ext).TrimStart('.')}))
            [void]$item.SubItems.Add(([string]$r.Item.Sha).Substring(0,10))
            $item.Checked=(!$s.Restricted -or $s.EnabledKeys.Contains([string]$item.Tag))
            [void]$list.Items.Add($item)
        }
        $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false;$main.Controls.Add($bar,0,3)
        $apply=Add-Button $bar '적용';$apply.Name='ArtCraftEvidenceApply';$apply.DialogResult='OK'
        $cancel=Add-Button $bar '취소';$cancel.Name='ArtCraftEvidenceCancel';$cancel.DialogResult='Cancel'
        $select=Add-Button $bar '모두 체크';$select.Name='ArtCraftEvidenceCheckAll'
        $clear=Add-Button $bar '모두 해제';$clear.Name='ArtCraftEvidenceClear'
        $dlg.CancelButton=$cancel
        $update={
            $list.Enabled=$only.Checked;$clear.Enabled=$only.Checked;$select.Enabled=$only.Checked
            $note.Text=$noteText+$(if($only.Checked){[Environment]::NewLine+'선택한 파일만 사용하며, 이전 대화 내용은 보내지 않습니다.'}else{''})
        }.GetNewClosure()
        $only.Add_CheckedChanged($update)
        $select.Add_Click({foreach($r in $list.Items){$r.Checked=$true}}.GetNewClosure())
        $clear.Add_Click({foreach($r in $list.Items){$r.Checked=$false}}.GetNewClosure())
        $all.Checked=!$s.Restricted;$only.Checked=$s.Restricted
        & $update
        if($dlg.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK){
            CE-Commit $s $all.Checked @($list.CheckedItems|ForEach-Object {$_.Tag})
            CE-RefreshLabels
            if($script:amInputs){foreach($st in $script:amInputs.Values){if($st){AM-Hide $st}}}
        }
    }finally{$dlg.Dispose()}
}
function CE-Open($Owner){
    try{CE-Show $Owner}
    catch{
        Write-ArtCraftDiagnosticFailure App evidence_scope_failed '-' $_
        [void][Windows.Forms.MessageBox]::Show($Owner,$_.Exception.Message,'대화 근거 파일')
    }
}
function CE-AllowsActive($Scope,$Active){
    if(!$Scope.Restricted -and !$Scope.HasPrivate){return $true}
    if(!$Active -or !$Active.info.path){return $false}
    try{
        $path=Get-CraftCanonicalPath ([string]$Active.info.path)
        foreach($d in $Scope.Drawings){
            $expected=Join-Path (Join-Path (Join-Path $script:managedProject.Path '도면_작업본') $d.Session) ('drawing'+$d.Ext)
            if($path -ine (Get-CraftCanonicalPath $expected)){continue}
            $w=Get-ArtCraftRegisteredDrawingWork $script:managedProject $d
            return ($w.DrawingPath -ieq $path)
        }
    }catch{}
    $false
}
function CE-CheckMentions($Scope,$Mentions){
    if(!$Scope.Restricted -and !$Scope.HasPrivate){return}
    foreach($m in @($Mentions)){
        if(!$m){continue}
        $found=if($m.Kind -ceq 'document'){
            @($Scope.Documents|Where-Object {$_.Id -ceq $m.Doc.Id -and $_.Sha -ceq $m.Doc.Sha})
        }else{
            $id=[string]$m.Binding.DrawingId
            if(!$id -and $m.Drawing){$id=$m.Drawing.Id}
            @($Scope.Drawings|Where-Object {$_.Id -ceq $id -and $_.Sha -ceq $m.Binding.Sha})
        }
        if(!@($found | Where-Object { $null -ne $_ }).Count){throw '질문에서 지정한 파일이 근거 범위에 없어요. 「근거 파일」에서 포함한 뒤 보내세요.'}
    }
}
