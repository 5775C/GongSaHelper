#Requires -Version 5.1
# Chat history contains display positions and revision-bound locators, never session actions or image bytes.
function ACP-Key($Value,[string]$Pattern){
    $Value -is [string] -and $Value -cmatch $Pattern
}
function ACP-CopyViewerRef($Source,$Dest){
    if($Source.ViewerRef -isnot [bool] -or !$Source.ViewerRef -or
       !(ACP-Key $Source.Layout '^[^\x00-\x1f]{1,170}$') -or !(ACP-Key $Source.Handle '^(?:-|[a-fA-F0-9]{1,16})$') -or
       @($Source.Bounds).Count -ne 4){return $false}
    foreach($x in $Source.Bounds){
        if(($x -isnot [double] -and $x -isnot [int] -and $x -isnot [long] -and $x -isnot [decimal]) -or
           [double]::IsNaN([double]$x) -or [math]::Abs([double]$x) -gt 1e12){return $false}
    }
    if($Source.Bounds[0] -gt $Source.Bounds[2] -or $Source.Bounds[1] -gt $Source.Bounds[3]){return $false}
    $Dest.ViewerRef=$true
    $Dest.Layout=$Source.Layout
    $Dest.Handle=$Source.Handle
    $Dest.Bounds=@($Source.Bounds)
    return $true
}

function ACP-Target($Snapshot,[string]$Id,[string[]]$Secrets){
    $case=[string]$Snapshot.Case
    $docs=$Snapshot.Docs
    if($Id -cmatch '^D[1-9][0-9]{0,8}$' -and $docs -and $docs.Sources){
        $d=$docs.Sources[$Id]
        if(!$d -or $d.Case -cne $case -or $d.GeneratedSpecOpinion){return}
        if($d.VerifiedLaw){
            $url=E-LawUrl ([string]$d.LawUrl)
            if($url -and (AP-SafeText $url $Secrets) -ceq $url){return @{Kind='law';Url=$url}}
            return
        }
        if(!(ACP-Key $d.Id '^[a-f0-9]{24}$') -or !(ACP-Key $d.Sha '^[a-f0-9]{64}$')){return}
        $page=0
        if($d.Ext -ceq '.pdf'){
            $rec=$docs.Records|Where-Object ref -CEQ $Id|Select-Object -First 1
            $first=$rec.requested_pdf_pages|Where-Object {$_}|Select-Object -First 1
            if([string]$first -cmatch '^[1-9][0-9]{0,8}$'){$page=[int]$first}
            elseif([string](@($rec.quoted)[0].location) -cmatch '^PDF ([1-9][0-9]{0,8})쪽'){$page=[int]$Matches[1]}
        }
        return @{Kind='document';DocId=$d.Id;Sha=$d.Sha;Page=$page}
    }
    if($Id -cmatch '^V[1-9][0-9]{0,8}$' -and $docs -and $docs.Locations){
        $t=$docs.Locations[$Id]
        if(!$t -or $t.Case -cne $case -or !(ACP-Key $t.Sha '^[a-f0-9]{64}$')){return}
        if($t.Kind -cin 'cad-file','tree-object'){
            if(!$script:managedProject -or $t.ProjectId -cne $script:managedProject.Id -or !(ACP-Key $t.DrawingId '^G[a-f0-9]{32}$')){return}
            $v=@{Kind=[string]$t.Kind;DrawingId=$t.DrawingId;Sha=$t.Sha}
            if($t.Kind -ceq 'cad-file' -and $t.ViewerRef){
                if(!(ACP-CopyViewerRef $t $v) -or (AP-SafeText $t.Layout $Secrets) -cne $t.Layout){return}
            }
            if($t.Kind -ceq 'tree-object'){
                if(!(ACP-Key $t.Key '^[A-Za-z0-9|:/_.-]{8,320}$')){return}
                $v.Key=$t.Key
            }
            return $v
        }
        if(!$t.Doc -or !(ACP-Key $t.Doc.Id '^[a-f0-9]{24}$') -or $t.Doc.Sha -cne $t.Sha -or $t.Doc.Case -cne $case){return}
        if($t.Kind -ceq 'pdf' -and [string]$t.Page -cmatch '^[1-9][0-9]{0,8}$'){
            if($t.DerivedSha -and !(ACP-Key $t.DerivedSha '^[a-f0-9]{64}$')){return}
            return @{Kind='pdf';DocId=$t.Doc.Id;Sha=$t.Sha;Page=[int]$t.Page;DerivedSha=[string]$t.DerivedSha}
        }
        if($t.Kind -ceq 'xlsx' -and (ACP-Key $t.Cell '^[A-Z]{1,3}[1-9][0-9]{0,6}$') -and
            (ACP-Key $t.Sheet '^[^\x00-\x1f]{1,31}$') -and (AP-SafeText $t.Sheet $Secrets) -ceq $t.Sheet){
            return @{Kind='xlsx';DocId=$t.Doc.Id;Sha=$t.Sha;Sheet=$t.Sheet;Cell=$t.Cell}
        }
    }
    if($Id -cmatch '^C[A-F0-9]{10}-[0-9]{1,2}$' -and $script:managedProject -and $Snapshot.Cad -and $Snapshot.Cad.references){
        $h=$Snapshot.Cad.references[$Id];$reg=$h.registration
        if(!$reg -or $reg.ProjectId -cne $script:managedProject.Id -or !(ACP-Key $reg.DrawingId '^G[a-f0-9]{32}$') -or
            !(ACP-Key $reg.Sha '^[a-f0-9]{64}$') -or !(ACP-Key $h.query '^[^\x00-\x1f]{1,240}$')){return}
        $row=(Get-ArtCraftCadRowKey $h.row)
        if(!$row -or $row.Length -gt 1800 -or (AP-SafeText $row $Secrets) -cne $row -or (AP-SafeText $h.query $Secrets) -cne $h.query){return}
        return @{Kind='cad-hit';DrawingId=$reg.DrawingId;Sha=$reg.Sha;Query=$h.query;RowKey=$row}
    }
}
function ACP-Pack($Rendered,[string[]]$Secrets){
    $snap=$Rendered.Snapshot
    if(!$snap -or $snap.Case -cne (Current-Case)){return}
    $body=[Text.StringBuilder]::new()
    $links=[Collections.Generic.List[object]]::new()
    foreach($s in $Rendered.Segments){
        $txt=AP-SafeText ([string]$s.Text) $Secrets
        if($s.ID -and $txt -ceq $s.Text -and $txt.Length -le 200 -and $txt -notmatch '[\[\]\x00-\x1f]'){
            $t=ACP-Target $snap $s.ID $Secrets
            if($t){$links.Add(@{At=$body.Length;Length=$txt.Length;Target=$t})}
        }
        [void]$body.Append($txt)
    }
    $display=$body.ToString()
    if(!$links.Count -or (AP-SafeText $display $Secrets) -cne $display){return}
    $project=if($script:managedProject){[string]$script:managedProject.Id}else{''}
    [pscustomobject]@{Display=$display;Evidence=@{Schema=1;Case=[string]$snap.Case;Project=$project;Links=$links.ToArray()}}
}
function ACP-RestoreTarget($Stored,[string]$Case,$Scope,$DocIndex,[ref]$DrawingIndex){
    $kind=[string]$Stored.Kind
    if($kind -ceq 'law'){
        $url=E-LawUrl ([string]$Stored.Url)
        if($url){return @{Kind='chat-law';LawUrl=$url;Case=$Case}}
        return
    }
    if(!(ACP-Key $Stored.Sha '^[a-f0-9]{64}$')){return}
    if($kind -cin 'cad-file','tree-object','cad-hit'){
        if(!$Scope -or !(ACP-Key $Stored.DrawingId '^G[a-f0-9]{32}$')){return}
        if($null -eq $DrawingIndex.Value){
            $DrawingIndex.Value=@{}
            try{foreach($r in @(Get-ArtCraftDrawingRegistry $script:managedProject)){
                $id=[string]$r.Id
                if($DrawingIndex.Value.ContainsKey($id)){$DrawingIndex.Value[$id]=$null}else{$DrawingIndex.Value[$id]=$r}
            }}catch{$DrawingIndex.Value=@{}}
        }
        $reg=$DrawingIndex.Value[$Stored.DrawingId]
        if(!$reg -or $reg.Sha -cne $Stored.Sha){return}
        $v=@{Kind=$kind;Case=$Case;Scope=$Scope;ProjectId=$Scope.Id;DrawingId=$Stored.DrawingId;Sha=$Stored.Sha}
        if($kind -ceq 'cad-file' -and $Stored.ViewerRef -and !(ACP-CopyViewerRef $Stored $v)){return}
        if($kind -ceq 'tree-object'){
            if(!(ACP-Key $Stored.Key '^[A-Za-z0-9|:/_.-]{8,320}$')){return}
            $v.Key=$Stored.Key
        }
        if($kind -ceq 'cad-hit'){
            if(!(ACP-Key $Stored.Query '^[^\x00-\x1f]{1,240}$') -or !(ACP-Key $Stored.RowKey '^[^\x00-\x1f]{1,1800}$')){return}
            $v.Kind='chat-cad-hit';$v.Query=$Stored.Query;$v.RowKey=$Stored.RowKey
        }
        return $v
    }
    if(!(ACP-Key $Stored.DocId '^[a-f0-9]{24}$')){return}
    $d=$DocIndex[$Stored.DocId]
    if(!$d -or $d.Sha -cne $Stored.Sha -or $d.Case -cne $Case){return}
    $v=@{Kind=$kind;Case=$Case;Doc=$d;Sha=$d.Sha}
    switch -CaseSensitive ($kind){
        'document' {
            if([string]$d.Ext -cnotin '.pdf','.md','.txt','.csv','.json','.xlsx','.docx','.hwpx','.hwp','.png','.jpg','.jpeg'){return}
            if([string]$Stored.Page -cnotmatch '^(0|[1-9][0-9]{0,8})$'){return}
            $v.Kind='chat-document';$v.Page=[int]$Stored.Page
        }
        'pdf' {
            if([string]$Stored.Page -cnotmatch '^[1-9][0-9]{0,8}$'){return}
            if($d.Ext -cne '.pdf' -and (!(HPAR-IsHancom $d) -or !(ACP-Key $Stored.DerivedSha '^[a-f0-9]{64}$'))){return}
            if($Stored.DerivedSha -and !(ACP-Key $Stored.DerivedSha '^[a-f0-9]{64}$')){return}
            $v.Page=[int]$Stored.Page;$v.DerivedSha=[string]$Stored.DerivedSha
        }
        'xlsx' {
            if($d.Ext -cne '.xlsx' -or !(ACP-Key $Stored.Sheet '^[^\x00-\x1f]{1,31}$') -or
                !(ACP-Key $Stored.Cell '^[A-Z]{1,3}[1-9][0-9]{0,6}$')){return}
            $v.Sheet=$Stored.Sheet;$v.Cell=$Stored.Cell
        }
        default {return}
    }
    $v
}
function ACP-RestoreTurn($Turn,[string]$Case,$Scope,$DocIndex,[ref]$DrawingIndex){
    $raw=[string]$Turn.Display
    $result=[pscustomobject]@{Raw=$raw;Docs=$null}
    $e=$Turn.Evidence
    $project=if($Scope){[string]$Scope.Id}else{''}
    if(!$e -or [string]$e.Schema -cne '1' -or $e.Case -cne $Case -or [string]$e.Project -cne $project){return $result}
    $locations=@{};$edits=[Collections.Generic.List[object]]::new();$end=0
    foreach($link in $e.Links){
        if([string]$link.At -cnotmatch '^(0|[1-9][0-9]{0,8})$' -or [string]$link.Length -cnotmatch '^[1-9][0-9]{0,2}$'){continue}
        $pos=[int]$link.At;$len=[int]$link.Length
        if($pos -lt $end -or $len -gt 200 -or ($pos+$len) -gt $raw.Length){continue}
        $label=$raw.Substring($pos,$len)
        if($label -match '[\[\]\x00-\x1f]'){continue}
        $end=$pos+$len
        try{$t=ACP-RestoreTarget $link.Target $Case $Scope $DocIndex $DrawingIndex}catch{continue}
        if(!$t){continue}
        # A CAD suffix can exceed the live caption length; keep the entire visible label on replay.
        $id='V'+($locations.Count+1)
        $locations[$id]=[pscustomobject]$t
        $edits.Add(@{At=$pos;Length=$len;Text=('[[LOC:{0}|{1}]]' -f $id,$label)})
    }
    if($edits.Count){
        $b=[Text.StringBuilder]::new($raw)
        for($i=$edits.Count-1;$i -ge 0;$i--){
            $x=$edits[$i];[void]$b.Remove($x.At,$x.Length).Insert($x.At,$x.Text)
        }
        $result.Raw=$b.ToString()
        $result.Docs=[pscustomobject]@{Locations=$locations;Sources=@{};Records=@();HistoryReplay=$true}
    }
    $result
}
function ACP-OpenLocal($Target,[string]$Id,$Snapshot,$Owner,[switch]$ChatOriginal){
    if($Target.Case -cne (Current-Case)){throw '답변을 만든 공사에서 근거를 다시 열어 주세요.'}
    switch -CaseSensitive ($Target.Kind){
        'chat-law' {Open-LawBrowser $Target.LawUrl;Set-Status '국가법령정보센터 원문을 열었습니다.'}
        'chat-document' {
            $d=@($script:catalog|Where-Object {$_.Case -ceq $Target.Case -and $_.Id -ceq $Target.Doc.Id -and $_.Sha -ceq $Target.Sha})
            if($d.Count -ne 1){throw '등록된 자료가 없거나 개정이 달라졌습니다.'}
            $null=E-OriginalPath $script:root $d[0]
            if($d[0].Ext -ceq '.pdf'){
                if($ChatOriginal){Open-ArtCraftChatPdfPreview $d[0] $Target.Page;return}
                $r=Open-ArtCraftExternalPdf $script:root $d[0] $Target.Page -PreferSumatra
                if($r.Message){Set-Status $r.Message}
            }else{MR-OpenRegisteredOriginal $d[0]}
        }
        'chat-cad-hit' {
            if(!(AM-SameScope $Target.Scope (AM-Scope))){throw '답변을 만든 공사에서 도면을 다시 열어 주세요.'}
            $reg=Get-ArtCraftVerifiedDrawingRegistration $script:managedProject $Target
            $found=@(Find-ArtCraftRegisteredDrawingText $script:managedProject $reg (Get-ArtCraftProjectDrawingCli) $Target.Query)
            if($found.Count -ne 1){throw '등록 도면의 해당 위치를 다시 확인하지 못했습니다.'}
            $matched=@($found[0].references.Keys|Where-Object {(Get-ArtCraftCadRowKey $found[0].references[$_].row) -ceq $Target.RowKey})
            if($matched.Count -ne 1){throw '등록 도면의 해당 위치를 다시 확인하지 못했습니다.'}
            $found[0]|Add-Member NoteProperty port (Get-CadUiPort) -Force
            $fresh=[pscustomobject]@{Case=$Target.Case;Cad=$found[0];Docs=$Snapshot.Docs}
            Move-ToAnswerObject $matched[0] $fresh $Owner -ChatOriginal
        }
    }
}
