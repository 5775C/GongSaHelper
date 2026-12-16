#Requires -Version 5.1

function VR-Stages { @('공사 전','공사 중','공사 후') }

function VR-DefaultQuestions([string]$Stage){
    switch -CaseSensitive ($Stage){
        '공사 전' {
            [pscustomobject]@{Title='기준본과 비교본';Ask='시방서·설계도면·내역서의 개정, 승인 근거와 적용 범위를 대조해 기준본과 비교본을 짚어줘. 기준본을 확정하려면 무엇이 더 필요한지도 알려줘.'}
            [pscustomobject]@{Title='시방서와 도면 대조';Ask='같은 공종·구간·설비에서 시방서와 도면의 규격, 치수, 자재, 시공방법과 위치를 비교해줘. 실제 차이와 적용조건을 확인해야 할 사항을 나눠줘.'}
            [pscustomobject]@{Title='내역 항목과 물량';Ask='내역서의 품명·규격·단위·수량을 같은 공종의 시방서·도면과 대조해줘. 공사비에 영향을 줄 차이와 산출 근거가 없어 판단할 수 없는 사항을 구분해줘.'}
            [pscustomobject]@{Title='착공 전 확인사항';Ask='착공 전에 해결해야 할 설계·시공 쟁점을 골라줘. 예상되는 영향과 결론을 내리려면 확인해야 할 자료나 협의 사항을 알려줘.'}
            break
        }
        '공사 중' {
            [pscustomobject]@{Title='승인 기준과 반입 자재';Ask='승인 시방서·도면과 자재승인원·제품사양서·반입기록을 대조해줘. 승인 규격과 반입품의 차이, 대체 자재의 승인 근거를 확인해줘.'}
            [pscustomobject]@{Title='시공상세도와 설치 범위';Ask='승인 도면과 시공상세도·시공계획서를 같은 구간에서 대조해줘. 설치 위치·치수·시공방법과 다른 공종과의 접점에서 먼저 확인할 사항을 짚어줘.'}
            [pscustomobject]@{Title='사진·검측·품질시험';Ask='같은 위치·시점·대상의 사진·검측·시험 결과를 시방서 기준과 대조해줘. 확인한 값과 현장에서 따로 확인해야 할 사항을 나눠줘.'}
            [pscustomobject]@{Title='시정조치와 재확인';Ask='지적사항과 시정·재검측 기록을 같은 항목끼리 대조해줘. 매몰·은폐나 다음 공정 전에 재확인할 위치와 필요한 증빙을 알려줘.'}
            break
        }
        '공사 후' {
            [pscustomobject]@{Title='승인 변경과 준공도면';Ask='최종 승인 설계와 변경 승인 기록을 준공도면에 대조해줘. 변경 미반영과 승인 근거 또는 준공도면 부족을 구분해줘.'}
            [pscustomobject]@{Title='최종 시험·검측 증빙';Ask='최종 시험성적서·검측기록을 시방서 요구와 비교해줘. 대상과 시험 조건을 맞춰 기준과 결과를 짚고, 재시험이 있으면 유효한 최종 결과를 확인해줘.'}
            [pscustomobject]@{Title='필수 제출서류 대조';Ask='시방서·계약문서에 명시된 준공 제출 요구와 실제 등록 자료를 대조해줘. 찾지 못한 서류와 서명·개정·내용을 확인해야 하는 서류를 구분해줘.'}
            [pscustomobject]@{Title='준공 전 현장 확인사항';Ask='준공검사 전에 직접 확인할 위치·기능·시공 상태와 필요한 증빙을 짚어줘. 문서로 확인한 사실과 현장에서 확인할 사항을 나눠줘.'}
            break
        }
    }
}
function VR-Questions([string]$Stage){
    try { ARP-Questions $Stage }catch{ VR-DefaultQuestions $Stage }
}
function VR-QuickReviewFormat {
    '결과는 「한 줄 결론 → 지금 할 일 → 남은 검토 범위」 순서로 간단히 써줘. 다음 확인은 누가 무엇을 어떤 자료에서 확인하면 되는지 적어줘. 관련 없는 법령 목록, 자료 반복 나열, 미확인 조문 번호는 빼줘.'
}
function VR-CommonEvidenceRules {
    @(
        '[공사 전·중·후 공통 검토 지침]'
        '쟁점마다 실제 읽은 원문 위치를 판단 문장 속 짧은 구절이나 바로 아래의 짧은 인용에 연결한다. 같은 근거를 한 쟁점에서 반복하지 않는다. 두 자료를 대조하면 양쪽에 각각 붙인다(시방서·도면·내역서의 물리 쪽/시트·셀/검증된 도면 위치). 원문을 읽어 받은 위치 ID만 사용한다. 근거를 답변 끝에만 몰거나, 파일명·목록·색인·미확인 쪽으로 대신하지 않는다. 한쪽만 확인했으면 확인한 쪽만 링크하고 다른 쪽은 무엇이 미확인인지 적는다.'
        '[확인된 불일치]는 같은 공종·구간·설비 및 적용 개정·조건·단위에서 양쪽 요구가 실제 상충할 때만 쓴다.'
        '[적용조건 확인]은 값이나 표기가 달라도 일반/특기 우선, 예외, 공용/전용 회로, 현장 위치·기준면·단위·설계 조건 등이 다르거나 어떤 규정이 적용되는지 미확정인 경우다. 표기는 그대로 적고, 결론을 바꿀 확인 조건과 확인할 원문/회신을 한 줄로 쓴다. 불일치 건수에 포함하지 않는다.'
        '[자료 부족]은 한쪽 원문 또는 같은 대상의 증빙을 못 읽었을 때, [현장 확인]은 실측·시점 등 문서만으로 확정할 수 없을 때 쓴다. 자동으로 적합·승인·위반 또는 전수 확인을 단정하지 않는다.'
    ) -join [Environment]::NewLine
}
function VR-BuildQuestion([string]$Stage,$Questions){
    if($Stage -cnotin @(VR-Stages) -or !@($Questions).Count){throw '공사 단계와 질문을 선택하세요.'}
    $parts=[Collections.Generic.List[string]]::new()
    $parts.Add("이 공사를 '$Stage' 관점에서 1차 검토해줘. 아래 선택 질문을 한 번에 훑어줘.")
    $i=0
    foreach($x in $Questions){$i++;$parts.Add(('{0}. {1}' -f $i,$x.Ask))}
    $parts.Add('')
    $parts.Add((VR-QuickReviewFormat))
    $parts.Add((VR-CommonEvidenceRules))
    $parts -join [Environment]::NewLine
}
function VR-SourceKeys($Items){
    foreach($r in @($Items)){
        if($r.kind -cnotin 'document','drawing' -or $r.sha256 -cnotmatch '^[a-f0-9]{64}$' -or !$r.name){throw 'REVIEW_SOURCE_INVALID'}
        ConvertTo-Json -Compress -InputObject @([string]$r.kind,[string]$r.name,[string]$r.sha256,(PRS-Role ([string]$r.kind) ([string]$r.role)))
    }
}
function VR-Inventory($Project,$Catalog){
    if(!$Project){return}
    $tags=Get-ArtCraftIntakeTagMap $Project
    foreach($d in @($Catalog|Where-Object {$_.Case -ceq $Project.Case -and !$_.VerifiedLaw -and !$_.GeneratedSpecOpinion})){
        [pscustomobject]@{kind='document';name=[string]$d.Name;sha256=[string]$d.Sha;role=(Get-ArtCraftDocumentIntakeRole $d $tags)}
    }
    foreach($d in @(Get-ArtCraftDrawingRegistry $Project)){
        [pscustomobject]@{kind='drawing';name=[string]$d.Name;sha256=[string]$d.Sha}
    }
}
function VR-Signature($Items){
    $rows=@(VR-SourceKeys $Items | Sort-Object -CaseSensitive)
    if(!$rows.Count){return ''}
    E-Hash ([Text.Encoding]::UTF8.GetBytes(($rows -join [char]31)))
}
function VR-FindReady($Project,[string]$Expected){
    if(!$Project -or !$Expected){return}
    $root=Join-Path $Project.Path '검토 준비'
    if(![IO.Directory]::Exists($root)){return}
    AP-AssertPlain $root
    $dirs=@(Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop |
        Where-Object {$_.Name -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-ArtCraftUnconfirmedPacket $_.FullName)} | Sort-Object Name -Descending | Select-Object -First 24)
    $catalog=@(E-Catalog $Project.Path)
    foreach($dir in $dirs){
        try{
            AP-AssertPlain $dir.FullName
            if(Test-ArtCraftUnconfirmedPacket $dir.FullName){continue}
            $m=AS-ReadJson (Join-Path $dir.FullName '검토자료.json') 4MB
            if($m.Data.schema -cne 'artcraft.review-prep.v1' -or $m.Data.project -cne $Project.Case ){continue}
            $p=Join-Path $dir.FullName '추출 자료'
            AP-AssertPlain $p
            $r=(AS-ReadJson (Join-Path $p 'coverage.json') 4MB).Data
            if($r.schema -cne 'artcraft.review-extract.v1' -or $r.manifest_sha256 -cne $m.Hash -or $r.status -cnotin 'partial','artifacts_ready' -or @($r.sources).Count -ne @($m.Data.sources).Count -or @($r.sources|Where-Object {$_.source_reverified -ne $true}).Count){continue}
            if((VR-Signature @(HPA-EffectiveSources $Project $catalog @($m.Data.sources) $r $dir.FullName)) -cne $Expected){continue}
            return [pscustomobject]@{Partial=($r.status -eq 'partial');Signature=$Expected}
        }catch{}
    }
}
function VR-GetReady {
    $p=$script:managedProject
    if(!$p){return}
    try{
        $sig=VR-Signature @(VR-Inventory $p $script:catalog)
        if(!$sig){return}
        $key=$p.Id+'|'+$p.Path+'|'+$sig
        if(!$script:vrCache -or $script:vrCache.Key -cne $key){
            $hit=VR-FindReady $p $sig
            $script:vrCache=[pscustomobject]@{Key=$key;Result=$hit}
        }
        $script:vrCache.Result
    }catch{}
}
function VR-MarkPrepared($Run,$Receipt){
    if(!(UR-Same $Run)){return}
    $script:vrCache=$null
    try{
        $p=$script:managedProject
        $sig=VR-Signature @(VR-Inventory $p $script:catalog)
        $msig=VR-Signature @(HPA-RunSources $Run)
        if($sig -and $sig -ceq $msig){
            $script:vrCache=[pscustomobject]@{Key=($p.Id+'|'+$p.Path+'|'+$sig);Result=[pscustomobject]@{Partial=($Receipt.status -eq 'partial');Signature=$sig}}
        }
    }catch{}
    VR-RefreshHome
}
function VR-RefreshHome {
    $entry=$script:vrHome
    if(!$entry){return}
    $r=VR-GetReady
    $entry.Panel.Visible=[bool]$r
    $entry.Stage.Enabled=[bool]$r
    $entry.Go.Enabled=([bool]$r -and $entry.Stage.SelectedIndex -ge 1)
    $entry.Note.Text=if(!$r){'현재 자료의 전처리 이후 사용 가능'}elseif($r.Partial){'일부 미처리 · 확인 가능한 자료만 검토'}else{'추천 질문을 고른 뒤 한 번에 검토'}
}
function VR-NewPicker {
    $panel=[Windows.Forms.FlowLayoutPanel]::new();$panel.Name='ArtCraftStageReviewStart';$panel.AutoSize=$true;$panel.WrapContents=$true
    $combo=[Windows.Forms.ComboBox]::new();$combo.Name='ArtCraftStageReviewStage';$combo.AccessibleName='검토할 공사 단계'
    $combo.DropDownStyle='DropDownList';$combo.Width=126
    $combo.Items.AddRange([object[]](@('공사 단계 선택')+@(VR-Stages)));$combo.SelectedIndex=0
    $panel.Controls.Add($combo)
    $go=Add-Button $panel '검토 시작';$go.Name='ArtCraftStartStageReview';Paint-Primary $go;$go.Enabled=$false
    $note=[Windows.Forms.Label]::new();$note.AutoSize=$true;$note.Margin=[Windows.Forms.Padding]::new(5,9,0,0);$panel.Controls.Add($note)
    $x=[pscustomobject]@{Panel=$panel;Stage=$combo;Go=$go;Note=$note}
    $combo.Tag=$x;$go.Tag=$x
    $combo.Add_SelectedIndexChanged({param($sender,$arg) $sender.Tag.Go.Enabled=($sender.Enabled -and $sender.SelectedIndex -ge 1)})
    $go.Add_Click({param($sender,$arg)
        try{VR-ShowQuestions ([string]$sender.Tag.Stage.SelectedItem)}catch{Set-Status $_.Exception.Message}
    })
    $x
}
function VR-AddResultPicker {
    $r=VR-GetReady
    if(!$r -or !$quick){return}
    $x=VR-NewPicker
    $x.Note.Text=if($r.Partial){'일부 자료 미처리'}else{'단계별 추천 질문'}
    $quick.Controls.Add($x.Panel)
    $chat.RowStyles[8].Height=[Math]::Max($chat.RowStyles[8].Height,42)
}
function VR-ApplyQuestionList($List,$State,$Questions,[switch]$PreserveChecks){
    $old=[Collections.Generic.Dictionary[string,bool]]::new([StringComparer]::Ordinal)
    if($PreserveChecks){
        for($i=0;$i -lt $State.Items.Count;$i++){$old[[string]$State.Items[$i].Title]=$List.GetItemChecked($i)}
    }
    $State.Items=@($Questions)
    $State.Refreshing=$true
    $List.BeginUpdate()
    try{
        $List.Items.Clear()
        foreach($it in $Questions){
            $checked=(!$old.ContainsKey([string]$it.Title) -or $old[[string]$it.Title])
            [void]$List.Items.Add($it.Title,[bool]$checked)
        }
    }finally{$List.EndUpdate();$State.Refreshing=$false}
    $selected=@(for($i=0;$i -lt $State.Items.Count;$i++){if($List.GetItemChecked($i)){$State.Items[$i]}})
    $State.Use.Enabled=[bool]$selected.Count
    $State.Preview.Text=if($selected.Count){VR-BuildQuestion $State.Stage $selected}else{''}
}
function VR-ShowQuestions([string]$Stage){
    if($script:job -or $script:agentRun -or $script:urRun){throw '지금 진행 중인 분석이 끝난 뒤 시작해 주세요.'}
    if($Stage -cnotin @(VR-Stages)){throw '공사 전·중·후 중 하나를 선택해 주세요.'}
    $ready=VR-GetReady
    if(!$ready){throw '현재 등록 자료의 전처리를 먼저 끝내 주세요.'}
    $project=$script:managedProject
    $questions=@(VR-Questions $Stage)
    $w=[Windows.Forms.Form]::new()
    $w.Name='ArtCraftStageReviewQuestions';$w.Text=$Stage+' · 추천 검토 질문'
    $w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(800,530);$w.MinimumSize=[Drawing.Size]::new(570,420);$w.Font=$f.Font
    $wrap=[Windows.Forms.TableLayoutPanel]::new();$wrap.Dock='Fill';$wrap.Padding=[Windows.Forms.Padding]::new(12);$wrap.ColumnCount=1;$wrap.RowCount=4
    foreach($h in 48,122,-1,47){[void]$wrap.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $w.Controls.Add($wrap)
    $head=[Windows.Forms.Label]::new();$head.Dock='Fill'
    $head.Text='포함할 질문을 체크하세요. 한 번에 대화 입력창에 넣고, 전송 전 수정할 수 있어요.'+$(if($ready.Partial){[Environment]::NewLine+"미처리 자료가 있으므로 답변에서 확인 범위를 구분합니다."}else{''})
    $wrap.Controls.Add($head,0,0)
    $list=[Windows.Forms.CheckedListBox]::new();$list.Name='ArtCraftStageReviewChecks';$list.Dock='Fill';$list.CheckOnClick=$true
    $wrap.Controls.Add($list,0,1)
    $preview=[Windows.Forms.TextBox]::new();$preview.Name='ArtCraftStageReviewPreview';$preview.Dock='Fill';$preview.ReadOnly=$true;$preview.Multiline=$true;$preview.ScrollBars='Vertical'
    $wrap.Controls.Add($preview,0,2)
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false
    $use=Add-Button $bar '선택 질문 넣기';Paint-Primary $use;$use.DialogResult=[Windows.Forms.DialogResult]::OK;$w.AcceptButton=$use
    $preset=Add-Button $bar '프리셋 편집…';$preset.Name='ArtCraftStageReviewPresetEdit'
    $close=Add-Button $bar '닫기';$close.DialogResult=[Windows.Forms.DialogResult]::Cancel;$w.CancelButton=$close
    $wrap.Controls.Add($bar,0,3)
    $list.Tag=[pscustomobject]@{Preview=$preview;Use=$use;Stage=$Stage;Items=@();Refreshing=$false}
    VR-ApplyQuestionList $list $list.Tag $questions
    $list.Add_ItemCheck({
        param($sender,$ev)
        $state=$sender.Tag
        if($state.Refreshing){return}
        $selected=@(for($i=0;$i -lt $state.Items.Count;$i++){
            if(($i -eq $ev.Index -and $ev.NewValue -eq 'Checked') -or ($i -ne $ev.Index -and $sender.GetItemChecked($i))){$state.Items[$i]}
        })
        $state.Use.Enabled=[bool]$selected.Count
        $state.Preview.Text=if($selected.Count){VR-BuildQuestion $state.Stage $selected}else{''}
    })
    $openPreset=${function:UAP-OpenPresetEditor}
    $readQuestions=${function:ARP-Questions}
    $refresh=${function:VR-ApplyQuestionList}
    $preset.Add_Click({
        try{
            $updated=& $openPreset $Stage $w
            if($updated){& $refresh $list $list.Tag @(& $readQuestions $Stage $updated) -PreserveChecks}
        }catch{[void][Windows.Forms.MessageBox]::Show($w,$_.Exception.Message,'프리셋 편집')}
    }.GetNewClosure())
    try{
        if($w.ShowDialog((CD-Owner)) -ne 'OK' -or !$preview.Text){return}
        $draft=$preview.Text
    }finally{$w.Dispose()}
    $now=VR-GetReady
    if(!$now -or $script:managedProject.Id -cne $project.Id -or $script:managedProject.Path -ine $project.Path -or $now.Signature -cne $ready.Signature){throw '공사나 자료 목록이 바뀌었어요. 현재 공사에서 다시 시작해 주세요.'}
    if($draft.Length -gt $q.MaxLength){throw '질문이 너무 길어요. 항목을 줄여 주세요.'}
    if($q.Text.Trim() -and $q.Text -cne $draft -and [Windows.Forms.MessageBox]::Show((CD-Owner),'작성 중인 질문을 선택한 검토 질문으로 바꿀까요?','검토 시작','YesNo','Question',[Windows.Forms.MessageBoxDefaultButton]::Button2) -ne 'Yes'){return}
    $q.Text=$draft
    if($workMode){$workMode.Checked=$false}
    CD-Present
    Set-Status '검토 질문을 넣었어요. 확인 후 전송하세요. 아직 AI에 보내지 않았습니다.'
}
