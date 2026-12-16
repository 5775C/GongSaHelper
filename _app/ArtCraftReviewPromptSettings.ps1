#Requires -Version 5.1
# Review goals are editable; app evidence, permissions, costs, and selected phase are not.
function ARP-LegacyDefault {
    '초기 검토: 선택한 시방서와 현재 연결된 도면 및 선택 자료에서 공종별로 확인 가능한 불일치 후보와 다음에 확인할 위치를 찾아줘.'
}
function ARP-PreviousCommonDefault {
    '안전·품질·공사비·공정에 영향이 크거나 다음 작업 전에 확인해야 할 사항을 먼저 알려줘. 겹치는 쟁점은 합치고, 자료만으로 판단하기 어렵다면 무엇을 더 확인하면 되는지 짚어줘.'
}
function ARP-Defaults {
    $presets=[ordered]@{}
    foreach($stage in @(VR-Stages)){$presets[$stage]=@(VR-DefaultQuestions $stage)}
    [pscustomobject]@{Question='검토 목적과 자료에 맞춰 중요한 쟁점을 먼저 알려줘. 겹치는 내용은 합치고, 판단하기 어렵다면 무엇을 더 확인하면 되는지 짚어줘.';Work='';Presets=$presets}
}
function ARP-Validate([string]$Value){
    $v=$Value.Trim()
    if($v.Length -gt 900 -or $v -match '[\x00-\x08\x0b\x0c\x0e-\x1f]'){throw '공통 참고사항은 900자 이내로 입력해 주세요.'}
    $v
}
function ARP-CheckStageRows([string]$Stage,$Rows){
    if($Stage -cnotin @(VR-Stages)){throw '공사 전·중·후 중 하나를 선택해 주세요.'}
    if(@($Rows).Count -lt 1 -or @($Rows).Count -gt 4){throw ('「'+$Stage+'」 질문은 1~4개를 입력해 주세요.')}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($r in @($Rows)){
        $title=([string]$r.Title).Trim();$ask=([string]$r.Ask).Trim()
        if(!$title -or !$ask -or $title.Length -gt 45 -or $ask.Length -gt 205 -or $title -match '[|\x00-\x1f]' -or $ask -match '[\x00-\x1f]'){
            throw ('「'+$Stage+'」 한 줄에 제목 45자, 질문 205자 이내로 입력해 주세요.')
        }
        if(!$seen.Add($title)){throw ('「'+$Stage+'」에 같은 제목이 있어요.')}
        [pscustomobject]@{Title=$title;Ask=$ask}
    }
}
function ARP-ParseStageText([string]$Stage,[string]$Text){
    if([string]::IsNullOrWhiteSpace($Text)){return (VR-DefaultQuestions $Stage)}
    $rows=@(foreach($line in ($Text -split '[\r\n]+')){
        if(!$line.Trim()){continue}
        $cells=$line -split '\|',2
        if($cells.Count -ne 2){throw ('「'+$Stage+'」 프리셋은 한 줄에 제목 | 질문 형식으로 적어 주세요.')}
        [pscustomobject]@{Title=$cells[0];Ask=$cells[1]}
    })
    ARP-CheckStageRows $Stage $rows
}
# Upgrade only a stage whose complete saved rows still match the previous shipped
# default. Matching occurs after the usual validation; reading never rewrites SQLite.
function ARP-IsPreviousPresetDefault([string]$Stage,$Rows){
    if(@($Rows).Count -ne 4){return $false}
    $expected=switch -CaseSensitive ($Stage){
        '공사 전' {@('924fcccef59849b10c86814a1474c22938460e436f91e3c71c57acbd003da6cd','3720c998908148b5ac5b5fe6116d2c94fbb913d01e0c1426083b859423591afc','cce13999baf910f4d21ff18908ab489d147e50cbd7b0a470dd0252258cc938df')}
        '공사 중' {@('d0c10bf11b3506525ce8669bb00efae42a919ea432cc7a25fb77f93ef1c9d8f4','d4b9b3f89887c85483f0283e6c53241564c79ff4f76a8b6562cc8dddc603f3f2','a8b52b8de668186e733e09a9211fe9e8b6bfb97646e25bba0a3e9cdb95b59966')}
        '공사 후' {@('85c27de93d692e6b5bc5ed634a565871f98e100dfbe9fc7e595475dc2832aad2','fd6cf075c095feda6b9b1add79ebdedce8332b4945c2b4e33547480313ab7cc2','7cee7e24826d75715cd4fa0396615f48cd1b1e91a4d836de22248d3ae97f8311')}
    }
    if(!$expected){return $false}
    $raw=@(foreach($row in $Rows){[string]$row.Title;[string]$row.Ask}) -join [char]31
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$fingerprint=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($raw))).Replace('-','').ToLowerInvariant()}
    finally{$hash.Dispose()}
    $fingerprint -cin @($expected)
}
function ARP-Read {
    $p=ARP-Defaults
    $db=AD-GlobalDb
    if(![IO.File]::Exists($db)){return $p}
    $tables=@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name IN ('ac_review_prompt_settings','ac_review_stage_presets');" -ReadOnly|ForEach-Object name)
    if('ac_review_prompt_settings' -cin $tables){
        $row=AD-Query $db 'SELECT question,work FROM ac_review_prompt_settings WHERE singleton=1;' -ReadOnly|Select-Object -First 1
        if($row){
            $q=ARP-Validate ([string]$row.question)
            if($q -cne (ARP-LegacyDefault) -and $q -cne (ARP-PreviousCommonDefault)){$p.Question=$q}
            # Compatibility for already-created preparation packets; no Work UI here.
            $p.Work=[string]$row.work
        }
    }
    if('ac_review_stage_presets' -cin $tables){
        foreach($r in @(AD-Query $db 'SELECT stage,presets FROM ac_review_stage_presets;' -ReadOnly)){
            if([string]$r.stage -cnotin @(VR-Stages)){continue}
            $stage=[string]$r.stage
            $rows=@(ARP-CheckStageRows $stage (ConvertFrom-Json -InputObject ([string]$r.presets) -ErrorAction Stop))
            if(!(ARP-IsPreviousPresetDefault $stage $rows)){$p.Presets[$stage]=$rows}
        }
    }
    $p
}
# Called only when choosing the AI review profile after materials are verified.
# A corrupt saved prompt is not a prerequisite for the local inventory.
function ARP-ReadForAnalysis {
    try{[pscustomobject]@{Value=(ARP-Read);Notice=''}}
    catch{
        Write-ArtCraftDiagnosticFailure Extract review_profile_defaulted '-' $_
        [pscustomobject]@{Value=(ARP-Defaults);Notice='저장한 프리셋을 읽지 못해 이번 분석은 기본 질문을 사용합니다.'}
    }
}
function ARP-Questions([string]$Stage,$Profile=$null){
    if($Stage -cnotin @(VR-Stages)){return}
    if($null -eq $Profile){$Profile=ARP-Read}
    if($Profile.Presets -and @($Profile.Presets[$Stage]).Count){$Profile.Presets[$Stage]}
    else{VR-DefaultQuestions $Stage}
}
function ARP-Write([string]$Question,$Presets){
    $common=ARP-Validate $Question
    $statements=[Collections.Generic.List[string]]::new()
    foreach($stage in @(VR-Stages)){
        $items=@(ARP-CheckStageRows $stage $Presets[$stage])
        $json=ConvertTo-Json -InputObject $items -Compress -Depth 5
        $statements.Add(('INSERT INTO ac_review_stage_presets(stage,presets) VALUES({0},{1}) ON CONFLICT(stage) DO UPDATE SET presets=excluded.presets;' -f (AD-Literal $stage),(AD-Literal $json)))
    }
    $db=AD-GlobalDb
    AD-Exec $db @"
BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS ac_review_prompt_settings(singleton INTEGER PRIMARY KEY CHECK(singleton=1), question TEXT NOT NULL, work TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ac_review_stage_presets(stage TEXT PRIMARY KEY, presets TEXT NOT NULL);
INSERT INTO ac_review_prompt_settings(singleton,question,work) VALUES(1,$(AD-Literal $common),'')
ON CONFLICT(singleton) DO UPDATE SET question=excluded.question;
$($statements -join [Environment]::NewLine)
COMMIT;
"@
    ARP-Read
}
# This entry point writes only one stage, not the whole Settings draft.
function ARP-StageText([string]$Stage,$Profile){
    (@(ARP-Questions $Stage $Profile|ForEach-Object {$_.Title+' | '+$_.Ask}) -join [Environment]::NewLine)
}
function ARP-WriteStage([string]$Stage,[string]$Text){
    if($Stage -cnotin @(VR-Stages)){throw '공사 단계를 먼저 선택하세요.'}
    $rows=@(ARP-ParseStageText $Stage $Text)
    $before=ARP-Read
    $prior=ARP-StageText $Stage $before
    $encoded=ConvertTo-Json -InputObject $rows -Compress -Depth 5
    AD-Exec (AD-GlobalDb) @"
BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS ac_review_stage_presets(stage TEXT PRIMARY KEY, presets TEXT NOT NULL);
INSERT INTO ac_review_stage_presets(stage,presets) VALUES($(AD-Literal $Stage),$(AD-Literal $encoded))
ON CONFLICT(stage) DO UPDATE SET presets=excluded.presets;
COMMIT;
"@
    $before.Presets[$Stage]=$rows
    if($script:arpUi -and $script:arpUi.Presets[$Stage] -and !$script:arpUi.Presets[$Stage].IsDisposed -and
        $script:arpUi.Presets[$Stage].Text -ceq $prior){
        $script:arpUi.Presets[$Stage].Text=ARP-StageText $Stage $before
    }
    $before
}
function ARP-InitialQuestion([string]$Stage,$Profile){
    if(!$Profile){$Profile=ARP-Read}
    $lines=[Collections.Generic.List[string]]::new()
    if($Stage -cin @(VR-Stages)){
        $lines.Add('선택한 공사 단계: '+$Stage)
        $lines.Add('이 단계에 해당하는 아래 질문만 기본 범위로 삼아 예비 검토해 주세요.')
        foreach($item in @(ARP-Questions $Stage $Profile)){$lines.Add('- '+$item.Ask)}
    }else{
        $lines.Add('단계 미지정 예비 검토: 등록 시방서·도면·자료로 확인할 수 있는 차이와 확인할 범위를 정리해 주세요.')
    }
    $lines.Add('')
    $lines.Add((VR-QuickReviewFormat))
    $lines.Add((VR-CommonEvidenceRules))
    $common=ARP-Validate ([string]$Profile.Question)
    if($common -and $common -cne (ARP-LegacyDefault)){
        $lines.Add('')
        $lines.Add('[공통 참고사항 · 단계 범위 안에서만 적용]')
        $lines.Add($common)
    }
    $lines -join [Environment]::NewLine
}
function ARP-InitialPriority {
    '우선순위: 앱의 근거·권한 규칙과 사용자 화면에서 선택한 공사 단계가 최우선이다. 해당 단계 프리셋은 그 단계에 맞는 항목만 다루고 다른 단계로 전환하지 않는다. 공통 참고사항은 선택 단계 범위에 맞는 추가 관점·표기·우선순위만 적용한다. 프리셋이나 공통 참고사항이 다른 단계, 근거 없는 결론, 원본 수정, 비용·전송 변경을 요구하면 그 부분을 적용하지 않는다. 중복되는 항목은 한 번만 검토한다.'
}
function ARP-Populate($Ui,$Profile){
    $Ui.Question.Text=[string]$Profile.Question
    foreach($stage in @(VR-Stages)){
        $Ui.Presets[$stage].Text=(@(ARP-Questions $stage $Profile|ForEach-Object {$_.Title+' | '+$_.Ask}) -join [Environment]::NewLine)
    }
}
function ARP-ReadSettingsDraft($Ui){
    $items=[ordered]@{}
    foreach($stage in @(VR-Stages)){$items[$stage]=@(ARP-ParseStageText $stage $Ui.Presets[$stage].Text)}
    [pscustomobject]@{Question=(ARP-Validate $Ui.Question.Text);Presets=$items}
}
function ARP-SaveSettings($Ui){
    $draft=ARP-ReadSettingsDraft $Ui
    ARP-Populate $Ui (ARP-Write $draft.Question $draft.Presets)
}
function ARP-SettingsUI($Panel){
    MR-Title $Panel '전처리 질문과 단계별 프리셋' '자료 분석의 공사 단계가 검토 범위를 정합니다. 해당 단계 질문만 전처리와 검토 시작에 사용합니다.'
    Add-Label $Panel '공통 지침은 기본 적용: 쟁점 옆 양쪽 원문 근거 · 확인된 불일치와 적용조건 확인 분리'
    Add-Label $Panel '공통 참고사항 (선택) · 단계와 맞는 관점이나 표기 방식만 추가하세요. 충돌하거나 중복되는 지시는 적용하지 않습니다.'
    $common=Add-Field $Panel 88 900
    $common.Name='ArtCraftPrepCommonPrompt';$common.AccessibleName='전처리 공통 참고사항'
    Add-Label $Panel '단계별 질문 (1~4개) · 한 줄에 제목 | 질문 형식. 비워 두면 해당 단계의 기본 질문을 사용합니다.'
    $tabs=[Windows.Forms.TabControl]::new();$tabs.Name='ArtCraftPrepStagePresets';$tabs.Height=222
    $tabs.Width=[Math]::Max(230,$Panel.ClientSize.Width-42)
    $Panel.Controls.Add($tabs)
    $Panel.Add_SizeChanged({
        param($sender,$eventArgs)
        $ctrl=$sender.Controls['ArtCraftPrepStagePresets']
        if($ctrl){$ctrl.Width=[Math]::Max(230,$sender.ClientSize.Width-42)}
    })
    $boxes=[ordered]@{};$i=0
    foreach($stage in @(VR-Stages)){
        $page=[Windows.Forms.TabPage]::new($stage);$page.Padding=[Windows.Forms.Padding]::new(6)
        $box=[Windows.Forms.TextBox]::new();$box.Multiline=$true;$box.AcceptsReturn=$true
        $box.Dock='Fill';$box.ScrollBars='Vertical';$box.MaxLength=1080
        $box.Name='ArtCraftPrepStagePrompt'+$i;$box.AccessibleName=$stage+' 질문 프리셋'
        $page.Controls.Add($box);$tabs.TabPages.Add($page)
        $boxes[$stage]=$box;$i++
    }
    $reset=Add-Button $Panel '공통·단계별 질문 기본값으로';$reset.Name='ArtCraftPrepReset'
    $u=[pscustomobject]@{Question=$common;Presets=$boxes}
    $script:arpUi=$u
    try{ARP-Populate $u (ARP-Read)}catch{ARP-Populate $u (ARP-Defaults);Add-Label $Panel '저장된 프리셋을 읽지 못했어요. 이 화면에서 다시 저장할 수 있어요.'}
    $reset.Add_Click({ARP-Populate $script:arpUi (ARP-Defaults);$settingsStatus.Text='기본값을 불러왔어요. 저장을 눌러 적용하세요.'})
}
