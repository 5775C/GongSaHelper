#Requires -Version 5.1
# The active catalog is the only source of AI-visible registrations. Move rows and
# their revision IDs together in the project database, keeping local files intact.
function PM-Rows($Project){
    if(!$Project){return}
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return}
    foreach($r in @(AD-Query $db "SELECT key,body,changed_utc FROM ac_records WHERE kind='private_material' ORDER BY changed_utc,key;" -ReadOnly)){
        $group=ConvertFrom-Json -InputObject $r.body -ErrorAction Stop
        if($group.Project -cne $Project.Id -or $group.Kind -cnotin 'documents','drawings' -or $group.Sha -cnotmatch '^[a-f0-9]{64}$' -or
          $r.key -cne ('private_material/'+$group.Kind+'/'+$group.Sha) -or !$group.Rows.Count){throw 'PRIVATE_STATE_INVALID'}
        $group|Add-Member NoteProperty ChangedAt ([DateTimeOffset]::Parse($r.changed_utc)) -Force
        $group
    }
}
function PM-Hashes($Project,$Cutoff=$null){
    $h=@{}
    foreach($set in PM-Rows $Project){
        if($Cutoff -and $set.ChangedAt -gt $Cutoff.Value){$Cutoff.Value=$set.ChangedAt}
        $h[$set.Sha]=$true
        foreach($d in $set.Rows){if($d.HancomSource.Sha){$h[$d.HancomSource.Sha]=$true}}
    }
    $h
}
function PM-History($Scope,$History,[string]$Case){
    if($Scope.Restricted){return}
    foreach($turn in $History){
        if($turn.Case -cne $Case){continue}
        if($Scope.HasPrivate){
            $when=[DateTimeOffset]::MinValue
            if(![DateTimeOffset]::TryParse([string]$turn.QuestionAt,[ref]$when) -or $when -le $Scope.PrivateSince){continue}
        }
        $turn
    }
}
function PM-Toggle($Project,$Entry,[bool]$Drawing,[bool]$Protect,[int]$Position){
    if(!$Project -or $Entry.Sha -cnotmatch '^[a-f0-9]{64}$'){throw 'PRIVATE_TARGET'}
    $db=AD-ProjectDb $Project
    if($Drawing){
        $kind='drawings';$max=80
        $snap=Get-ArtCraftDrawingRegistrySnapshot $Project
        $live=@(Read-ArtCraftDrawingRegistry $Project $snap)
    }else{
        $kind='documents';$max=130
        $snap=E-CatalogSnapshot $Project.Path
        $live=@(E-ParseCatalog $snap)
    }
    if(!$snap.Scope -or $snap.Scope.Db -ine $db -or $snap.Scope.Id -cne $Project.Id -or $null -eq $snap.Body){throw 'PRIVATE_PROJECT_CHANGED'}
    $k=AD-Literal ('private_material/'+$kind+'/'+$Entry.Sha)
    $id=AD-Literal $Project.Id
    $key=AD-Literal $snap.Scope.Key
    $prior=AD-Literal $snap.Body
    $stamp=AD-Literal ([DateTime]::UtcNow.ToString('o'))
    $same=@($live|Where-Object Sha -CEQ $Entry.Sha)
    if($Protect){
        if(@($same|Where-Object Id -CEQ $Entry.Id).Count -ne 1){throw 'PRIVATE_CHANGED'}
        $group=[ordered]@{Project=$Project.Id;Kind=$kind;Sha=$Entry.Sha;Position=$Position;Rows=$same}
        $body=AD-Literal (ConvertTo-Json -InputObject $group -Depth 18 -Compress)
        $next=@($live|Where-Object Sha -CNE $Entry.Sha)
        $change="INSERT INTO ac_records(key,kind,body,changed_utc) SELECT $k,'private_material',$body,$stamp WHERE changes()=1;"
    }else{
        $row=@(AD-Query $db "SELECT body FROM ac_records WHERE key=$k AND kind='private_material';" -ReadOnly)
        if($row.Count -ne 1 -or $same.Count){throw 'PRIVATE_CHANGED'}
        $group=ConvertFrom-Json -InputObject $row[0].body -ErrorAction Stop
        if($group.Project -cne $Project.Id -or $group.Kind -cne $kind -or $group.Sha -cne $Entry.Sha -or
            @($group.Rows|Where-Object Id -CEQ $Entry.Id).Count -ne 1 -or ($live.Count+$group.Rows.Count) -gt $max){throw 'PRIVATE_CHANGED'}
        $next=@($live)
        foreach($d in $group.Rows){
            if($d.Sha -cne $Entry.Sha -or @($next|Where-Object Id -CEQ $d.Id).Count){throw 'PRIVATE_CHANGED'}
            if($Drawing){$null=Get-ArtCraftRegisteredDrawingWork $Project $d}
            else{
                if($d.Case -cne $Project.Case){throw 'PRIVATE_CHANGED'}
                $null=E-OriginalPath $Project.Path $d
            }
            $at=[Math]::Min($next.Count,[Math]::Max(0,[int]$group.Position))
            $ordered=[Collections.Generic.List[object]]::new()
            foreach($current in $next){$ordered.Add($current)}
            $ordered.Insert($at,$d);$next=$ordered.ToArray()
            $group.Position++
        }
        $old=AD-Literal $row[0].body
        $change="DELETE FROM ac_records WHERE key=$k AND kind='private_material' AND body=$old AND changes()=1;"
    }
    if($Drawing){
        $payload=[ordered]@{Schema='artcraft-project-drawings-1';ProjectId=$Project.Id;Rows=@($next|ForEach-Object {[ordered]@{Session=$_.Session;Sha=$_.Sha;Ext=$_.Ext;Name=$_.Name}})}
    }else{$payload=@($next)}
    $raw=ConvertTo-Json -InputObject $payload -Depth 16 -Compress
    if([Text.Encoding]::UTF8.GetByteCount($raw) -gt $snap.Limit){throw 'PRIVATE_LIMIT'}
    $value=AD-Literal $raw
    # A failed second write must roll back the first one as well. SQLite runs in -bail mode.
    $mark=if($Protect){"INSERT INTO ac_state(name,value) VALUES('privacy_last_protect_utc',$stamp) ON CONFLICT(name) DO UPDATE SET value=excluded.value;"}else{''}
    $sql=@"
BEGIN IMMEDIATE;
CREATE TEMP TABLE pm_check(n INTEGER CHECK(n=1));
UPDATE ac_records SET body=$value,changed_utc=$stamp WHERE key=$key AND kind='$kind' AND body=$prior
 AND EXISTS(SELECT 1 FROM ac_state WHERE name='project_id' AND value=$id);
$change
INSERT INTO pm_check VALUES(changes());
$mark
COMMIT;
"@
    AD-Exec $db $sql
    try{ADH-MarkProjectDate $Project.Path $Project.Id ([DateTime]::UtcNow.ToString('o'))}catch{}
}
function PM-AddRows($List,$Project){
    foreach($group in @(PM-Rows $Project|Sort-Object Position)){
        $i=[Math]::Min([Math]::Max(0,[int]$group.Position),$List.Items.Count)
        foreach($entry in $group.Rows){
            $item=[Windows.Forms.ListViewItem]::new([string]$entry.Name)
            $item.Name=if($group.Kind -eq 'drawings'){'PrivateDrawing'}else{'PrivateDocument'}
            $item.Tag=$entry
            $role=if($group.Kind -eq 'drawings'){'CAD 도면'}else{Get-ArtCraftSuggestedIntakeRole $entry.Name}
            [void]$item.SubItems.Add($role)
            [void]$item.SubItems.Add('민감자료 · AI 제외')
            [void]$item.SubItems.Add('로컬 전용')
            $item.ForeColor=[Drawing.Color]::FromArgb(148,65,14)
            $item.ToolTipText=(Format-ArtCraftToolTip $($entry.Name+[Environment]::NewLine+'체크 해제 시 AI 분석·채팅 근거에 다시 포함됩니다. 같은 내용의 파일은 함께 변경됩니다.'))
            [void]$List.Items.Insert($i,$item);$item.Checked=$true;$i++
        }
    }
}
function PM-ShowNotice($Owner){
    [void][Windows.Forms.MessageBox]::Show($Owner,'이 파일은 AI가 분석하지 않습니다.','민감자료','OK','Information')
}
function PM-Notice($Owner){
    if($script:pmNoticeShown){return}
    $marker=Join-Path (PV-Home) 'notice-v1.seen'
    if([IO.File]::Exists($marker)){$script:pmNoticeShown=$true;return}
    PM-ShowNotice $Owner
    $script:pmNoticeShown=$true
    try{[void][IO.Directory]::CreateDirectory((PV-Home));[IO.File]::WriteAllText($marker,'1')}catch{}
}
function PM-Attach($List){
    $List.CheckBoxes=$true
    $List.Columns[0].Text='민감자료 ☑  /  파일'
    $List.AccessibleDescription='파일 앞 체크박스 선택 시 AI 분석과 채팅 근거에서 제외합니다.'
    $List.Add_ItemCheck({
        param($sender,$ev)
        if($script:refreshing -or $ev.Index -lt 0){return}
        $want=($ev.NewValue -eq [Windows.Forms.CheckState]::Checked)
        $item=$sender.Items[$ev.Index]
        $ev.NewValue=$ev.CurrentValue
        if($script:pmChanging -or !$script:managedProject -or !$item.Tag -or $want -eq ($item.Name -like 'Private*')){return}
        if([Windows.Forms.Control]::MouseButtons -band [Windows.Forms.MouseButtons]::Left){
            $point=$sender.PointToClient([Windows.Forms.Control]::MousePosition)
            if(!($sender.HitTest($point).Location -band [Windows.Forms.ListViewHitTestLocations]::StateImage)){return}
        }
        if((Get-ArtCraftAttachmentBusy) -or (UP-Active)){$docStatus.Text='진행 중인 작업이 끝난 뒤 민감자료 설정을 바꿔 주세요.';return}
        $script:pmChanging=$true
        try{
            PM-Toggle $script:managedProject $item.Tag ($item.Name -in 'PrivateDrawing','RegisteredDrawing') $want $ev.Index
            $ev.NewValue=if($want){[Windows.Forms.CheckState]::Checked}else{[Windows.Forms.CheckState]::Unchecked}
            $script:pmAfter=@{Project=$script:managedProject.Id;Check=$want;Id=$item.Tag.Id}
            $script:catalog=@()
            $script:qfBinding=$null;$script:answerContext=$null;$script:agentLease=$null
            if($script:urUi){$script:urUi.Last=$null;$script:urUi.Copy.Enabled=$false}
            if($script:dtUi){$script:dtUi.Snapshot=$null}
            [void]$sender.BeginInvoke([Action]{
                $pending=$script:pmAfter
                try{
                    if($pending.Project -cne $script:managedProject.Id){return}
                    $script:catalog=@(E-Catalog $script:root)
                    Refresh-DocList
                    foreach($row in $docList.Items){if($row.Tag.Id -ceq $pending.Id){$row.Selected=$true;$row.EnsureVisible();break}}
                    if($pending.Check){PM-Notice $f}
                    Refresh-ArtCraftDocumentRoleRoutes
                    $docStatus.Text=if($pending.Check){'민감자료로 설정했습니다. AI 분석·채팅 근거에서 제외됩니다.'}else{'민감자료를 해제했습니다. AI 분석·채팅 근거에 포함할 수 있습니다.'}
                }catch{$docStatus.Text='설정은 저장했지만 목록 갱신에 실패했습니다. 공사를 다시 열어 주세요.'}
                finally{$script:pmChanging=$false;$script:pmAfter=$null}
            })
        }catch{
            $script:pmChanging=$false
            $docStatus.Text='민감자료 설정을 변경하지 못했습니다. 파일 상태와 등록 한도를 확인하고 공사를 다시 열어 주세요.'
        }
    })
}
