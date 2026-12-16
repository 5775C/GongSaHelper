#Requires -Version 5.1
. (Join-Path $PSScriptRoot ArtCraftReviewResume.ps1)
function UR-ShowSemanticHelp($Owner){
    $win=[Windows.Forms.Form]::new()
    try{
        $win.Text='의미 벡터 검색 도움말'
        $win.StartPosition='CenterParent';$win.ShowInTaskbar=$false
        $win.MinimizeBox=$false;$win.AutoScaleMode='Font'
        if($Owner){$win.Font=$Owner.Font}
        $win.ClientSize=[Drawing.Size]::new(760,625);$win.MinimumSize=[Drawing.Size]::new(460,320)
        $layout=[Windows.Forms.TableLayoutPanel]::new()
        $layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=2
        [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        $content=[Windows.Forms.Panel]::new();$content.Dock='Fill';$content.Margin=[Windows.Forms.Padding]::Empty
        $body=[Windows.Forms.RichTextBox]::new()
        $body.Name='ArtCraftSemanticHelpContent';$body.AccessibleName='의미 벡터 검색 도움말'
        $body.Dock='Fill';$body.ReadOnly=$true;$body.WordWrap=$true;$body.BorderStyle='None'
        $body.BackColor=[Drawing.Color]::White;$body.DetectUrls=$false
        $content.Controls.Add($body)
        try{$text=IA-ReadText Semantic}catch{$text='# 의미 벡터 검색 도움말'+[Environment]::NewLine+'설정 폴더에서 도움말 파일을 읽지 못했어요.'}
        IA-Fallback $body (IA-TextHelp $text)
        $null=IA-CreateHelpView $content $body $text '의미 벡터 검색 도움말' 'ArtCraftSemanticHelpTranscript'
        $close=[Windows.Forms.Button]::new()
        $close.Text='닫기';$close.AutoSize=$true;$close.Margin=[Windows.Forms.Padding]::new(5,7,4,6)
        $close.DialogResult='Cancel'
        $footer=[Windows.Forms.FlowLayoutPanel]::new()
        $footer.AutoSize=$true;$footer.WrapContents=$true;$footer.Dock='Fill'
        $footer.Padding=[Windows.Forms.Padding]::new(10,0,8,0)
        foreach($source in @(@{Label='E5 모델 공식 설명';Url='https://huggingface.co/intfloat/multilingual-e5-small'},@{Label='SQLite FTS5 공식 문서';Url='https://sqlite.org/fts5.html'})){
            $link=[Windows.Forms.LinkLabel]::new();$link.AutoSize=$true;$link.Text=$source.Label;$link.Tag=$source.Url
            $link.Margin=[Windows.Forms.Padding]::new(3,12,13,3)
            $link.Add_LinkClicked({
                param($sender,$eventArgs)
                try{
                    $open=[Diagnostics.ProcessStartInfo]::new()
                    $open.FileName=[string]$sender.Tag;$open.UseShellExecute=$true;$open.Verb='open'
                    [void][Diagnostics.Process]::Start($open)
                }catch{Set-Status '공식 문서 링크를 열지 못했어요.'}
            })
            $footer.Controls.Add($link)
        }
        $footer.Controls.Add($close)
        $layout.Controls.Add($content,0,0);$layout.Controls.Add($footer,0,1)
        $win.Controls.Add($layout);$win.CancelButton=$close
        if($Owner){[void]$win.ShowDialog($Owner)}else{[void]$win.ShowDialog()}
    }finally{$win.Dispose()}
}
function UR-Group([string]$Title,[string]$Name){
    $box=[Windows.Forms.GroupBox]::new()
    $box.Name=$Name;$box.Text=$Title;$box.AutoSize=$true;$box.AutoSizeMode='GrowAndShrink'
    $box.Margin=[Windows.Forms.Padding]::new(3,4,3,4)
    $box.Padding=[Windows.Forms.Padding]::new(9,6,9,7)
    $box.ForeColor=[Drawing.Color]::FromArgb(31,66,103)
    $content=[Windows.Forms.FlowLayoutPanel]::new()
    $content.AutoSize=$true;$content.AutoSizeMode='GrowAndShrink';$content.WrapContents=$false
    $content.FlowDirection='TopDown';$content.Dock='Top'
    $box.Controls.Add($content)
    @{Box=$box;Content=$content}
}
function UR-LayoutGroups($Ui,[int]$Width){
    $outer=[Math]::Max(230,$Width-42)
    $inner=[Math]::Max(205,$outer-26)
    foreach($group in $Ui.Groups){
        $group.Box.MinimumSize=[Drawing.Size]::new($outer,0)
        $group.Box.MaximumSize=[Drawing.Size]::new($outer,0)
        $group.Content.MaximumSize=[Drawing.Size]::new($inner,0)
        foreach($c in $group.Content.Controls){$c.MaximumSize=[Drawing.Size]::new($inner,0)}
    }
}
function UR-Init {
    $reviewGroup=UR-Group '검토 설정' 'ArtCraftAnalysisReviewGroup'
    $semanticGroup=UR-Group '로컬 검색 색인' 'ArtCraftAnalysisSemanticGroup'
    $runGroup=UR-Group '분석 실행' 'ArtCraftAnalysisRunGroup'
    $row=[Windows.Forms.FlowLayoutPanel]::new()
    $row.AutoSize=$true;$row.AutoSizeMode='GrowAndShrink';$row.WrapContents=$true
    $runGroup.Content.Controls.Add($row)
    $phaseRow=[Windows.Forms.FlowLayoutPanel]::new();$phaseRow.AutoSize=$true;$phaseRow.WrapContents=$false
    $phaseLabel=Make-Label '검토 단계';$phaseLabel.Margin=[Windows.Forms.Padding]::new(3,7,10,0)
    $phase=[Windows.Forms.ComboBox]::new();$phase.Name='ArtCraftPrepReviewStage';$phase.AccessibleName='자료 분석에 사용할 공사 단계';$phase.Width=125
    $phase.DropDownStyle='DropDownList';$phase.Items.AddRange([object[]]@(VR-Stages));$phase.SelectedIndex=0
    $phaseRow.Controls.Add($phaseLabel);$phaseRow.Controls.Add($phase);$reviewGroup.Content.Controls.Add($phaseRow)
    $aiRow=[Windows.Forms.FlowLayoutPanel]::new();$aiRow.AutoSize=$true;$aiRow.WrapContents=$true
    $aiRow.MaximumSize=[Drawing.Size]::new([Math]::Max(250,$docsTab.ClientSize.Width-42),0)
    $routeBox=[Windows.Forms.ComboBox]::new();$routeBox.Name='ArtCraftAnalysisProvider';$routeBox.AccessibleName='자료 분석 공급자'
    $routeBox.Width=180;$routeBox.DisplayMember='Label';$routeBox.DropDownStyle='DropDownList';MPU-Wire $routeBox
    $modelBox=[Windows.Forms.ComboBox]::new();$modelBox.Name='ArtCraftAnalysisModel';$modelBox.AccessibleName='자료 분석 모델'
    $modelBox.Width=168;$modelBox.DropDownWidth=290;$modelBox.DisplayMember='Label';$modelBox.DropDownStyle='DropDownList'
    $quote=[Windows.Forms.Label]::new();$quote.Name='ArtCraftAnalysisEstimate';$quote.AutoSize=$true
    $quote.MaximumSize=[Drawing.Size]::new([Math]::Max(230,$docsTab.ClientSize.Width-45),0)
    $aiRow.Controls.Add((Make-Label 'AI 서비스'));$aiRow.Controls.Add($routeBox)
    $aiRow.Controls.Add((Make-Label '모델'));$aiRow.Controls.Add($modelBox)
    $aiOptions=AIO-InlineNew 'ArtCraftAnalysisAiOptions' {param($next) $script:urUi.AiOptions=$next;UR-ShowAiEstimate}
    $aiRow.Controls.Add($aiOptions.Panel)
    $reviewGroup.Content.Controls.Add($aiRow);$reviewGroup.Content.Controls.Add($quote)
    $semRow=[Windows.Forms.FlowLayoutPanel]::new();$semRow.AutoSize=$true;$semRow.WrapContents=$true
    $semRow.MaximumSize=$aiRow.MaximumSize
    $sem=[Windows.Forms.CheckBox]::new();$sem.AutoSize=$true;$sem.Name='ArtCraftSemanticOptIn';$sem.Text='의미 벡터 검색'
    $fast=[Windows.Forms.CheckBox]::new();$fast.AutoSize=$true;$fast.Name='ArtCraftSemanticFast';$fast.Text='병렬 색인 구축 (CPU 멀티스레드)';$fast.Enabled=$false
    $fast.Checked=(SE-FastDefault (SPK-Preference 'FastBuild'))
    $fast.Add_CheckedChanged({
        param($sender,$eventArgs)
        SPK-Preference 'FastBuild' $(if($sender.Checked){'on'}else{'off'}) -Save
    })
    $semHelp=[Windows.Forms.Button]::new()
    $semHelp.Name='ArtCraftSemanticHelp';$semHelp.AccessibleName='의미 벡터 검색 도움말';$semHelp.Text='도움말';$semHelp.AutoSize=$true
    $semHelp.Add_Click({param($sender,$eventArgs) UR-ShowSemanticHelp ($sender.FindForm())})
    $semTip=[Windows.Forms.ToolTip]::new();$semTip.AutoPopDelay=12000;$semTip.ShowAlways=$true
    $sem.AccessibleDescription='추출한 본문과 도면 주석을 이 PC에서 의미 벡터로 색인합니다. 표현이 다른 근거 후보를 기존 검색에 추가하며, 정확한 도면번호·규격·수치는 기존 검색이 우선입니다.'
    $fast.AccessibleDescription='의미 벡터 색인을 구축할 때 CPU 논리 스레드를 더 사용합니다. 검색 품질은 그대로이며, 구축 시간은 줄 수 있지만 다른 작업이 느려질 수 있어요. 사용 가능한 논리 스레드가 8개 이상이면 기본으로 켜집니다. 직접 바꾼 값은 다음 실행에도 유지됩니다.'
    $semTip.SetToolTip($sem,(Format-ArtCraftToolTip ($sem.AccessibleDescription)))
    $semTip.SetToolTip($fast,(Format-ArtCraftToolTip ($fast.AccessibleDescription)))
    $semSummary=Make-Label '표현이 다른 근거 후보를 보탭니다. 병렬 구축은 색인 생성에만 영향을 줍니다.'
    $semSummary.AutoSize=$true
    $small=[Drawing.Font]::new($docsTab.Font.FontFamily,[single][Math]::Max(8,($docsTab.Font.SizeInPoints-1)))
    $semSummary.Font=$small;$semSummary.ForeColor=[Drawing.Color]::FromArgb(65,83,105)
    $semStatus=[Windows.Forms.Label]::new();$semStatus.AutoSize=$true;$semStatus.Font=$small
    $semStatus.ForeColor=[Drawing.Color]::FromArgb(55,86,120)
    $semanticGroup.Box.Add_Disposed({$semTip.Dispose();$small.Dispose()}.GetNewClosure())
    $sem.Enabled=$false;$semanticGroup.Box.Visible=$false
    $semStatus.Text='기존 검색 사용 · 저장된 의미 색인은 보존'
    $semRow.Controls.Add($sem);$semRow.Controls.Add($fast);$semRow.Controls.Add($semHelp)
    $semanticGroup.Content.Controls.Add($semRow);$semanticGroup.Content.Controls.Add($semSummary);$semanticGroup.Content.Controls.Add($semStatus)
    $sem.Add_CheckedChanged({
        if($script:spkReady -and !$script:spkApplyingChoice){SPK-Preference 'Enabled' $(if($script:urUi.Semantic.Checked){'on'}else{'off'}) -Save}
        if(!$script:urUi.Semantic.Checked){
            SE-StopBuild -Reason OPTION_DISABLED_DURING_RUN
            if($script:upCurrent){
                $run=$script:upCurrent.Run
                if($run -and $run.PSObject.Properties['SemanticOptIn']){$run.SemanticOptIn=$false}
                UP-Set $run Semantic skipped '의미 벡터: 의미 벡터 검색을 껐어요.' -SemanticCode 'OPTION_DISABLED_DURING_RUN'
            }
        }
        $script:urUi.SemanticFast.Enabled=$script:urUi.Semantic.Checked
        if($script:urUi.Semantic.Checked){$script:urUi.SemanticStatus.Text='다음 분석에서 구축 · 이미 색인이 있으면 다음 질문부터 사용'}
        else{$script:urUi.SemanticStatus.Text='기존 검색 사용 · 저장된 의미 색인은 보존'}
        HES-Refresh
    })
    $go=Add-Button $row '자료 분석 시작…'
    $go.Name='ArtCraftUnifiedAnalysis';$go.AutoSize=$false;$go.Width=182;$go.Height=40
    Paint-Primary $go
    $copy=[Windows.Forms.Button]::new();$copy.Enabled=$false;$copy.Visible=$false
    $script:upButton=Add-Button $row '진행 상황';$script:upButton.Name='ArtCraftAnalysisProgressOpen';$script:upButton.Enabled=$false
    $script:upButton.Add_Click({try{UP-Open}catch{Set-Status '진행 상황 창을 열지 못했어요.'}})
    $cancel=Add-Button $row '분석 중단';$cancel.Name='ArtCraftUnifiedAnalysisCancel';$cancel.Enabled=$false
    $cancel.Add_Click({UR-RequestCancel})
    $diag=Add-Button $row '자세히 보기'
    $draw=[Windows.Forms.Label]::new();$draw.Text='등록 도면 0개';$draw.AutoSize=$true
    $help=[Windows.Forms.Label]::new();$help.Text='시작 화면에서 할 일을 확인하고, 질문 프리셋을 저장하거나 이번 질문만 바꿀 수 있어요.';$help.AutoSize=$true
    $groups=@($reviewGroup,$semanticGroup,$runGroup)
    $runGroup.Content.Controls.Add($help)
    $script:urUi=[pscustomobject]@{Start=$go;Copy=$copy;Draw=$draw;Last=$null;ReviewStage=$phase;Cancel=$cancel;AiRow=$aiRow;AiRoute=$routeBox;AiModel=$modelBox;Quote=$quote;AiInline=$aiOptions;AiOptions=$null;AiSync=$false;DrawingCount=0;Semantic=$sem;SemanticFast=$fast;SemanticStatus=$semStatus;SemanticRow=$semanticGroup.Box;Groups=$groups}
    $docsTab.Controls.Add($draw)
    foreach($group in $groups){$docsTab.Controls.Add($group.Box)}
    $at=$docsTab.Controls.GetChildIndex($docList)+1
    $docsTab.Controls.SetChildIndex($draw,$at)
    for($i=0;$i -lt $groups.Count;$i++){$docsTab.Controls.SetChildIndex($groups[$i].Box,$at+1+$i)}
    $docsTab.Controls.SetChildIndex($docStatus,$at+4)
    $reviewState=PRST-NewDocRow
    $docsTab.Controls.Add($reviewState);$docsTab.Controls.SetChildIndex($reviewState,$at+5)
    UR-LayoutGroups $script:urUi $docsTab.ClientSize.Width
    SPK-RefreshUi
    $routeBox.Add_SelectedIndexChanged({UR-PickAiModels})
    $modelBox.Add_SelectedIndexChanged({UR-ShowAiEstimate})
    $docsTab.Add_VisibleChanged({param($sender,$eventArgs)
        if($sender.Visible){UR-RefreshAiChoices}
    })
    $docsTab.Add_ClientSizeChanged({param($sender,$eventArgs)
        if($script:urUi){UR-LayoutGroups $script:urUi $sender.ClientSize.Width}
    })
    UR-RefreshAiChoices
    $go.Add_Click({UR-Start})
    $diag.Add_Click({Show-ArtCraftDiagnostics $f})
}
function UR-PickAiModels([string]$Keep='',[switch]$DuringRefresh){
    $u=$script:urUi
    if(!$u -or !$u.AiModel -or ($u.AiSync -and !$DuringRefresh)){return}
    $r=$u.AiRoute.SelectedItem;$u.AiModel.Items.Clear()
    if($r -and $r.Ready){
        $options=@(if($r.Value -ceq 'ChatGPTPlan'){$r.Models}else{$r.Models|Where-Object {Get-ArtCraftApiRates $_.Slug}})
        if($options.Count){
            $u.AiModel.Items.AddRange([object[]]$options)
            if(!$Keep){$Keep=$r.Default}
            $u.AiModel.SelectedIndex=0
            for($i=0;$i -lt $options.Count;$i++){if($options[$i].Slug -ceq $Keep){$u.AiModel.SelectedIndex=$i;break}}
        }
    }
    UR-ShowAiEstimate
}
function UR-RefreshAiChoices([switch]$CatalogRefresh) {
    $u=$script:urUi
    if(!$u -or !$u.AiRoute -or $u.AiRoute.IsDisposed -or $u.AiSync){return}
    $u.AiSync=$true
    try{
        $previous=[string]$u.AiRoute.SelectedItem.Value
        $modelBefore=[string]$u.AiModel.SelectedItem.Slug
        $want=if($previous){$previous}elseif($script:mpUi.Desired){$script:mpUi.Desired}else{'ChatGPTPlan'}
        $routes=@(AIC-Routes -Cached);$u.AiRoute.Items.Clear();$u.AiRoute.Tag.Last=-1
        if($routes.Count){$u.AiRoute.Items.AddRange([object[]]$routes)}
        $first=-1;$matched=-1
        for($i=0;$i -lt $routes.Count;$i++){
            if(!$routes[$i].Ready){continue}
            if($first -lt 0){$first=$i}
            if($routes[$i].Value -ceq $want){$matched=$i}
        }
        $u.AiRoute.SelectedIndex=if($matched -ge 0){$matched}elseif(!$previous){$first}else{-1}
        if($CatalogRefresh -and $previous -cin 'ApiKey','ChatGPTPlan'){
            $before=Get-ArtCraft6ModelVersion $modelBefore
            $route=$u.AiRoute.SelectedItem
            if($before -and $before.Alias -and $route.Value -ceq $previous){
                $eligible=@(if($previous -ceq 'ApiKey'){$route.Models|Where-Object {Get-ArtCraftApiRates $_.Slug}}else{$route.Models})
                $best=Get-ArtCraftLatest6Model $eligible $before.Family
                if($best -and (Get-ArtCraft6ModelVersion $best).Minor -gt $before.Minor){$modelBefore=$best}
            }
        }
        UR-PickAiModels $(if($u.AiRoute.SelectedItem.Value -ceq $previous){$modelBefore}else{''}) -DuringRefresh
    }finally{$u.AiSync=$false}
    UR-ShowAiEstimate
}
function UR-ShowAiEstimate {
    $u=$script:urUi
    if(!$u -or !$u.Quote -or $u.AiSync){return}
    $route=$u.AiRoute.SelectedItem
    $u.Quote.Text=if(!$route -or !$u.AiModel.SelectedItem){'등록한 AI 연결과 모델을 선택하세요.'}
        elseif($route.Value -ceq 'ChatGPTPlan'){'ChatGPT 계정의 Work·Codex 사용 한도를 적용합니다.'}
        else{'다음 승인 화면에서 자료를 확인한 뒤 API 예상 요금을 표시합니다.'}
    AIO-InlineRefresh $u.AiInline ([string]$route.Value) ([string]$u.AiModel.SelectedItem.Slug) $u.AiOptions -Initial
    if($route -and $u.AiModel.SelectedItem){
        $choice=AIO-Resolve ([string]$route.Value) ([string]$u.AiModel.SelectedItem.Slug) $u.AiOptions -Initial
        $detail=AIO-Notice $choice
        if($detail){$u.Quote.Text+=' · '+$detail}
    }
}
function UR-Same($Run){
    [bool]($Run -and $script:managedProject -and $Run.ProjectId -ceq $script:managedProject.Id -and
        $Run.ProjectPath -ieq $script:managedProject.Path -and $Run.Case -ceq (Current-Case))
}
function UR-ShowDrawings($Entries){
    if(!$script:urUi){return}
    $names=@($Entries|ForEach-Object {$_.Caption})
    $project=$script:managedProject
    if($project){
        $tags=Get-ArtCraftIntakeTagMap $project
        $names+=@($script:catalog|Where-Object {$_.Case -ceq $project.Case -and (Test-ArtCraftPdfDrawing $_ $tags)}|ForEach-Object {$_.Name})
    }
    $script:urUi.DrawingCount=@($Entries).Count
    UR-ShowAiEstimate
    PRST-Queue
    VR-RefreshHome
    $script:urUi.Draw.Text='등록 도면 '+$names.Count+'개'+$(if($names.Count){' · '+(@($names|Select-Object -First 2) -join ' / ')+$(if($names.Count -gt 2){' 외 '+($names.Count-2)+'개'})})
    if(!(UR-Same $script:urUi.Last)){
        $script:urUi.Last=$null;$script:urUi.Copy.Enabled=$false
    }
}
function UR-Confirm([string]$Text,[string]$Title){
    [Windows.Forms.MessageBox]::Show($f,$Text,$Title,'YesNo','Question',[Windows.Forms.MessageBoxDefaultButton]::Button2) -eq [Windows.Forms.DialogResult]::Yes
}
# The local inventory reads registered revisions only. Credentials and AI prompt settings are not needed here.
function UR-PrepareInventory($Request,$Progress){
    if($Progress.TraceId){Write-ArtCraftDetailedDiagnostic Extract inventory_project_open $Progress.TraceId}
    $p=AP-OpenProject ([string]$Request.ProjectPath)
    if($p.Id -cne $Request.ProjectId -or $p.Case -cne $Request.Case){throw '공사가 바뀌었어요.'}
    if($Progress.TraceId){Write-ArtCraftDetailedDiagnostic Extract inventory_catalog_read $Progress.TraceId}
    $catalogSnapshot=E-CatalogSnapshot $p.Path
    $registrySnapshot=Get-ArtCraftDrawingRegistrySnapshot $p
    $tagPath=Join-Path $p.Path '파일_태그.json'
    $tagSnapshot=AD-CatalogSnapshot $tagPath
    $docs=@(E-ParseCatalog $catalogSnapshot|Where-Object {$_.Id -match '^[a-f0-9]{24}$' -and $_.Case -ceq $p.Case -and !$_.VerifiedLaw -and !$_.GeneratedSpecOpinion})
    $rows=@(Read-ArtCraftDrawingRegistry $p $registrySnapshot)
    if(!$docs.Count -and !$rows.Count){throw '도면이나 참고자료를 먼저 첨부하세요.'}
    $resume=$null;$packet=$null;$hash=''
    if(!$Request.SkipResume){
        $Progress.Label='이전 로컬 전처리 기록 확인 중'
        try{$resume=RSM-Find $p $docs}catch{$resume=[pscustomobject]@{Kind='unverified'};Write-ArtCraftDiagnosticFailure Extract resume_lookup_failed '-' $_}
    }
    if($resume){
        if($resume.Kind -ceq 'reuse'){$packet=$resume.Packet;$hash=$resume.ManifestHash}
    }else{
        $n=0
        $inputs=@(foreach($r in $rows){
            $n++;$Progress.Label="도면 작업본 개정 확인 중 · $n/$($rows.Count)"
            $w=Get-ArtCraftRegisteredDrawingWork $p $r -RepairMissingEmptyHistory
            if($w.HistoryRepaired -and $Progress.TraceId){Write-ArtCraftDetailedDiagnostic Extract inventory_drawing_history_recovered $Progress.TraceId -Number $n -Total $rows.Count}
            [pscustomobject]@{Path=$w.DrawingPath;Name=$r.Name;Sha=$r.Sha}
        })
        $tags=Get-ArtCraftIntakeTagMap $p
        if($Progress.TraceId){Write-ArtCraftDetailedDiagnostic Extract inventory_prepare_packet $Progress.TraceId -Number $docs.Count -Total ($docs.Count+$rows.Count)}
        $packet=New-ArtCraftPrepPacket $p.Path $p.Case $docs @() $Request.Route $inputs -TagMap $tags -PdfCounter {param($path);DN-PdfCountFile $path} -Progress $Progress
        $hash=(Get-FileHash -LiteralPath $packet.Manifest -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    }
    if($Progress.TraceId){Write-ArtCraftDetailedDiagnostic Extract inventory_verify_snapshot $Progress.TraceId}
    $Progress.Label='등록 목록과 준비 결과 확인 중'
    $current=AP-OpenProject $p.Path
    if($current.Id -cne $p.Id -or $current.Case -cne $p.Case -or
       (E-CatalogSnapshot $p.Path).Body -cne $catalogSnapshot.Body -or
       (Get-ArtCraftDrawingRegistrySnapshot $p).Body -cne $registrySnapshot.Body -or
       (AD-CatalogSnapshot $tagPath).Body -cne $tagSnapshot.Body){throw '분석 준비 중 자료 목록이 바뀌었어요. 목록을 다시 확인한 뒤 시작하세요.'}
    [pscustomobject]@{Packet=$packet;Hash=$hash;Documents=$docs;Drawings=$rows;Resume=$resume}
}
function UR-RequireAiRoute([int]$ProviderIndex){
    if($ProviderIndex -eq 0 -and (Get-ArtCraftSiwcStatus).Connected){return 'account'}
    if($ProviderIndex -eq 1 -and $key.Text.Trim()){return 'api-review'}
    if($ProviderIndex -eq 1){throw '설정에서 OpenAI API 키를 입력한 뒤 자료 분석을 시작하세요.'}
    throw '설정에서 ChatGPT 계정을 연결하거나 OpenAI API 키 방식을 선택한 뒤 자료 분석을 시작하세요.'
}
function UR-Start {
    if($script:job -or $script:agentRun -or $script:urRun -or (UP-Active)){return}
    try{
        $p=$script:managedProject
        if(!$p){$docStatus.Text='공사를 열거나 파일을 먼저 첨부하세요.';return}
        $case=Current-Case
        $stage=if($script:urUi.ReviewStage){[string]$script:urUi.ReviewStage.SelectedItem}else{'공사 전'}
        if($stage -cnotin @(VR-Stages)){$docStatus.Text='검토 단계를 먼저 선택하세요.';return}
        $selectedRoute=[string]$script:urUi.AiRoute.SelectedItem.Value
        $selectedModel=[string]$script:urUi.AiModel.SelectedItem.Slug
        $valid=@(AIC-Routes|Where-Object {$_.Value -ceq $selectedRoute -and $_.Ready -and $_.Models.Slug -ccontains $selectedModel})
        if(!$selectedRoute -or !$selectedModel -or !$valid.Count){throw 'AI 연결과 모델을 자료 분석 시작 버튼 위에서 선택하세요.'}
        MP-Assert $selectedRoute $selectedModel
        if($selectedRoute -cne 'ChatGPTPlan' -and !(Get-ArtCraftApiRates $selectedModel)){throw '예상 요금을 확인할 수 있는 분석 모델을 선택하세요.'}
        $aiChoice=@{Route=$selectedRoute;Slug=$selectedModel;AiOptions=(AIO-Resolve $selectedRoute $selectedModel $script:urUi.AiOptions -Initial)}
        $external=$aiChoice.Route -cin 'Gemini','Claude'
        $providerIndex=if($aiChoice.Route -cne 'ChatGPTPlan'){1}else{0}
        $route=if($external){'api-review'}else{UR-RequireAiRoute $providerIndex}
        $keyProof=if($external){Get-ArtCraftKeyIdentity (MPU-Active $aiChoice.Route)}elseif($providerIndex -eq 1){Get-ArtCraftKeyIdentity (Get-KeyValue $key.Text)}else{''}
        $request=[pscustomobject]@{Case=$case;ProjectId=$p.Id;ProjectPath=$p.Path;AiRoute=$aiChoice.Route;PreselectedModel=$aiChoice.Slug;AiOptions=$aiChoice.AiOptions;Route=$route;ReviewStage=$stage;ProviderIndex=$providerIndex;ApiKeyIdentity=$keyProof;SkipResume=$false}
        Start-ApiJob 'LocalReviewInventory' '' '' $request $request
        if(!$script:job -or $script:job.Kind -cne 'LocalReviewInventory'){throw '자료 확인 작업을 시작하지 못했어요.'}
        $docStatus.Text='원본 개정과 파일 목록을 확인하는 중…'
        Set-Status $docStatus.Text
    }catch{
        $docStatus.Text='분석을 시작하지 못했어요. '+$_.Exception.Message
        Write-ArtCraftDiagnosticFailure Extract unified_prepare_failed '-' $_
    }
}
function UR-InventoryReady($Request,$Prepared){
    if(!$Prepared){throw '분석 준비 결과를 확인하지 못했어요.'}
    if(!(UR-Same $Request) -or $script:agentRun -or $script:urRun -or (UP-Active)){throw '공사나 진행 중인 작업을 확인한 뒤 다시 시작하세요.'}
    AIC-AssertReviewRoute $Request
    if($script:urUi.ReviewStage -and [string]$script:urUi.ReviewStage.SelectedItem -cne $Request.ReviewStage){throw '검토 단계가 바뀌었어요. 다시 시작하세요.'}
    $resume=$Prepared.Resume
    if($resume){
        $makeNew=$false
        if($resume.Kind -ceq 'reuse'){
            $prompt=@('이전 로컬 전처리가 끝났지만 AI 답변은 완료되지 않았어요.','예: 저장된 전처리로 AI 검토만 다시 시작','아니요: 현재 자료로 전처리부터 새로 분석','취소: 아무 작업도 시작하지 않음','이전 AI 요청 도중부터는 복원하지 않으며 새 AI 요청은 다음 화면에서 별도로 승인합니다.') -join [Environment]::NewLine
            $choice=[Windows.Forms.MessageBox]::Show($f,$prompt,'자료 분석 이어하기','YesNoCancel','Question',[Windows.Forms.MessageBoxDefaultButton]::Button3)
            if($choice -eq [Windows.Forms.DialogResult]::Cancel){$docStatus.Text='분석을 시작하지 않았어요.';return}
            $makeNew=$choice -eq [Windows.Forms.DialogResult]::No
        }else{
            $prompt=if($resume.Kind -ceq 'changed'){
                (@('이전 전처리 이후 등록 자료가 바뀌었어요.')+@($resume.Changes)+@('현재 자료 전체로 전처리부터 새로 시작할까요? 아니요를 누르면 기존 결과를 유지하고 중단합니다.')) -join [Environment]::NewLine
            }else{'이전 자료의 전처리 결과를 안전하게 확인하지 못했어요. 현재 자료로 전처리부터 다시 시작할까요?'}
            if(!(UR-Confirm $prompt '이전 전처리 결과 확인')){$docStatus.Text='분석을 시작하지 않았어요. 기존 기록은 그대로입니다.';return}
            $makeNew=$true
        }
        if($makeNew){
            $Request.SkipResume=$true
            Start-ApiJob 'LocalReviewInventory' '' '' $Request $Request
            $docStatus.Text='현재 자료로 새 분석을 준비하는 중…'
            return
        }
    }
    if(!$Prepared.Packet -or $Prepared.Hash -cnotmatch '^[a-f0-9]{64}$'){throw '분석 준비 결과를 확인하지 못했어요.'}
    $route=[string]$Request.Route
    $packet=$Prepared.Packet;$docs=@($Prepared.Documents);$rows=@($Prepared.Drawings);$stage=$Request.ReviewStage;$case=$Request.Case
    $pdfDrawingCount=@($packet.Sources|Where-Object role -CEQ '도면 PDF').Count
    $profile=ARP-ReadForAnalysis
    $picked=[pscustomobject]@{Case=$case;Port=(Get-CadUiPort);Binding=$null;Documents=$docs;Unified=$true;Coverage='';LocalCoverageNotice='';SpecPacket=$null;PrepProfile=$profile.Value;PrepProfileNotice=$profile.Notice}
    $run=[pscustomobject]@{
        Packet=$packet;Hash=$Prepared.Hash;Resume=$resume;Case=$case;ProjectId=$Request.ProjectId;ProjectPath=$Request.ProjectPath;Drawings=$rows;PdfDrawingCount=$pdfDrawingCount;ReviewDocs=$docs;
        Picked=$picked;AiRoute=$Request.AiRoute;PreselectedModel=[string]$Request.PreselectedModel;AiOptions=$Request.AiOptions;Route=$route;ProviderIndex=$Request.ProviderIndex;ApiKeyIdentity=$Request.ApiKeyIdentity;Model='';Process=$null;Timer=$null;Clock=$null;ReviewStage=$stage;SectionReview=$null;
        DiagId=[Guid]::NewGuid().ToString('N').Substring(0,12);Stage='추출 도구 시작 중';LastLine='';ReadAt=-1;
        Output=(Join-Path $packet.Path '추출 자료')
    }
    $picked | Add-Member -NotePropertyName Run -NotePropertyValue $run
    $script:urUi.Last=$run;$script:urUi.Copy.Enabled=$false
    if($run.PreselectedModel){
        MP-Assert $run.AiRoute $run.PreselectedModel
        Show-ArtCraftAccountReviewPicker $picked @($run.PreselectedModel) -ApiMode:($route -ceq 'api-review') -UnverifiedCatalog
        return
    }
    if($route -eq 'account'){
        if(!(Get-ArtCraftSiwcStatus).Connected){throw 'ChatGPT 계정 연결 상태가 바뀌었어요. 다시 연결해 주세요.'}
        Start-ApiJob 'ReviewModels' '' '' $picked
        $docStatus.Text='ChatGPT 계정의 모델 목록을 불러오는 중…'
        return
    }
    if($route -ceq 'api-review'){
        if($Request.AiRoute -cin 'Gemini','Claude'){Show-ArtCraftAccountReviewPicker $picked @(MP-Models $Request.AiRoute) -ApiMode;return}
        Start-ApiJob 'ReviewApiModels' '' (Get-KeyValue $key.Text) $picked
        $docStatus.Text='이 API 키로 이용할 수 있는 분석 모델을 불러오는 중…'
        return
    }
    throw 'AI 연결 방식을 확인한 뒤 다시 시작하세요.'
}
function UR-StartLocal($Run){
    if($Run.Route -cnotin 'account','api-review' -or !$Run.Model){throw 'AI 분석 모델을 선택하고 승인한 뒤 시작하세요.'}
    AIC-AssertReviewRoute $Run
    if($script:job -or $script:agentRun -or $script:urRun -or !(UR-Same $Run)){throw '공사나 진행 중인 작업을 확인한 뒤 다시 시작하세요.'}
    if($Run.Route -ceq 'api-review' -and !$SmokeTest -and !$QuestionFirstSmoke){
        $owner=[Windows.Forms.Form]::ActiveForm
        if(!$owner -or $owner.IsDisposed -or !$owner.Visible){$owner=$f}
        $approval=APW-AuthorizeAnalysis $owner $Run
        if(!$approval){throw 'API 요청을 보내지 않았어요. 자료 분석을 시작하지 않았습니다.'}
        $Run|Add-Member -NotePropertyName ApiPasswordApproval -NotePropertyValue $approval -Force
    }
    $Run|Add-Member -NotePropertyName CancelRequested -NotePropertyValue $false -Force
    $Run|Add-Member -NotePropertyName StartupTimedOut -NotePropertyValue $false -Force
    $Run|Add-Member NoteProperty SemanticOptIn ([bool]($script:urUi.Semantic -and $script:urUi.Semantic.Checked)) -Force
    $Run|Add-Member NoteProperty SemanticFast ([bool]($script:urUi.SemanticFast -and $script:urUi.SemanticFast.Checked)) -Force
    $Run|Add-Member -NotePropertyName QuestionAt -NotePropertyValue ([DateTimeOffset]::UtcNow.ToString('o')) -Force
    if($Run.Resume){
        $resume=RSM-Verify $Run $script:managedProject
        if($resume.EffectiveSources){$Run|Add-Member NoteProperty EffectiveSources @($resume.EffectiveSources) -Force}
        UP-Begin $Run
        PRS-Record $Run begin
        UR-ContinueAfterLocal $Run $resume.Receipt $(if($resume.Receipt.status -ceq 'artifacts_ready'){0}else{3}) -Reused
        return
    }
    UP-Begin $Run
    try{
        $cad=Resolve-ArtCraftCadCraftCli -AppDir $script:appDir
        # PDFium is bundled; an empty legacy Poppler path must not gate extraction.
        $db=AD-ProjectDb $script:managedProject
        $hwpHash=if(@($Run.ReviewDocs|Where-Object {HPAR-IsHancom $_}).Count){$Run.Hash}else{''}
        $spec=New-ArtCraftExtractionCommand -AppDir $script:appDir -Manifest $Run.Packet.Manifest -Output $Run.Output -CadCliExecutable $cad -ProjectDb $db -HancomManifestSha $hwpHash
        [IO.File]::WriteAllText((Join-Path $Run.Packet.Path 'analysis-active.txt'),'pending',[Text.Encoding]::ASCII)
        $Run.Process=Start-ArtCraftOwnedExtraction $spec
        if(!$Run.Process){throw '추출 도구를 시작하지 못했어요.'}
        $Run.Timer=[Windows.Forms.Timer]::new();$Run.Timer.Interval=250
        $Run.Timer.Add_Tick({UR-Tick})
        $Run.Clock=[Diagnostics.Stopwatch]::StartNew()
        $script:urRun=$Run
        PRS-Record $Run begin
        Write-ArtCraftDiagnostic Extract started $Run.DiagId -Total ([int]$Run.Packet.Count)
        Set-ApiBusy $true
        $docStatus.Text='1. 로컬 처리 시작 · 아직 AI 요청 없음';Set-Status $docStatus.Text
        $Run.Timer.Start()
    }catch{
        if($Run.Process){$Run.Process.Dispose();$Run.Process=$null}
        if($Run.Timer){$Run.Timer.Stop();$Run.Timer.Dispose();$Run.Timer=$null}
        if([object]::ReferenceEquals($script:urRun,$Run)){$script:urRun=$null;Set-ApiBusy $false}
        UP-FailLocal $Run '로컬 추출을 시작하지 못했어요.'
        throw
    }
}
function UR-GetCancelTarget {
    if($script:urRun -and (UR-Same $script:urRun) -and !$script:urRun.CancelRequested -and !$script:urRun.StartupTimedOut){
        return @{Kind='local';Run=$script:urRun}
    }
    if($script:job){
        $j=$script:job
        if($j.Kind -ceq 'LocalReviewInventory' -and (UR-Same $j.Context) -and !$j.CancelRequested){return @{Kind='inventory';Job=$j}}
        if($j.Kind -cin 'ReviewModels','ReviewApiModels','ReviewAccount','ReviewApi' -and $j.Context.Run -and (UR-Same $j.Context.Run) -and !$j.CancelRequested){
            return @{Kind=$(if($j.Kind -cin 'ReviewAccount','ReviewApi'){'ai'}else{'models'});Run=$j.Context.Run;Job=$j}
        }
        return
    }
    $u=$script:upCurrent
    if($u -and !$u.Finished -and !$u.Cancelled -and (UR-Same $u.Run) -and
       ([object]::ReferenceEquals($u.Run,$script:sdlcJob.Run) -or [object]::ReferenceEquals($u.Run,$script:rfaRun.Run))){
        return @{Kind='remaining';Run=$u.Run}
    }
}
function UR-RefreshCancel {
    $enabled=[bool](UR-GetCancelTarget)
    if($script:urUi -and $script:urUi.Cancel -and !$script:urUi.Cancel.IsDisposed){$script:urUi.Cancel.Enabled=$enabled}
    if($script:upCurrent -and $script:upCurrent.Cancel -and !$script:upCurrent.Cancel.IsDisposed){$script:upCurrent.Cancel.Enabled=$enabled}
}
function UR-CancelRemaining($Run){
    if(!$Run){return}
    if([object]::ReferenceEquals($Run,$script:sdlcJob.Run)){SDLC-Cancel}
    if([object]::ReferenceEquals($Run,$script:rfaRun.Run)){$script:rfaRun.Sync.Stop=$true}
}
function UR-RequestCancel {
    $target=UR-GetCancelTarget
    if(!$target){return}
    $r=$target.Run
    try{
        if($r){SE-StopBuild $r -Reason USER_CANCELLED}
        if($target.Kind -ceq 'local'){
            # Write the marker before stopping. Even a completed-at-the-same-time receipt is not promoted.
            [IO.File]::WriteAllText((Join-Path $r.Packet.Path 'analysis-cancelled.txt'),'cancelled',[Text.Encoding]::ASCII)
            $r.CancelRequested=$true
            try{$r.Process.Stop()}catch{Write-ArtCraftDiagnosticFailure Extract cancel_signal_failed $r.DiagId $_}
            $docStatus.Text='로컬 처리 중단 요청 중…'
        }elseif($target.Job){
            $j=$target.Job
            $j.CancelRequested=$true
            $j.Progress.CancelRequested=$true
            $j.Progress.Label='분석 중단 요청 중'
            if($target.Kind -ceq 'ai'){UR-CancelRemaining $r}
            if(!$j.Pending.IsCompleted){
                try{$j.StopHandle=$j.Pipe.BeginStop($null,$null)}catch{Write-ArtCraftDiagnosticFailure $j.DiagRoute cancel_signal_failed $j.DiagId $_}
            }
            $docStatus.Text='분석 중단 요청 중…'
        }else{
            UR-CancelRemaining $r
            UP-CancelStages $r '남은 자동 작업을 중단했어요. 이미 저장한 결과는 그대로예요.'
            $docStatus.Text='분석 중단 · 저장된 결과는 유지했어요.'
            Write-ArtCraftDiagnostic Extract analysis_cancelled $r.DiagId
        }
        Set-Status $docStatus.Text
        UR-RefreshCancel
    }catch{
        $docStatus.Text='분석을 중단하지 못했어요. 자세히 보기를 확인하세요.'
        Set-Status $docStatus.Text
        Write-ArtCraftDiagnosticFailure Extract cancel_failed '-' $_
    }
}
function UR-CompleteCancelledJob($Job){
    if($Job.Kind -cin 'ReviewAccount','ReviewApi'){
        $run=$Job.Context.Run
        PRS-Record $run ai_cancelled
        $message='AI 예비 검토를 중단했어요. 저장한 로컬 결과는 유지했어요. 이미 전송한 요청은 사용량에 반영될 수 있어요.'
        UP-CancelStages $run $message
    }else{
        $message='분석 준비를 중단했어요. AI 예비 검토는 요청하지 않았어요.'
    }
    $docStatus.Text=$message
    Set-Status $message
    Write-ArtCraftDiagnostic $Job.DiagRoute analysis_cancelled $Job.DiagId ([int]$Job.Clock.ElapsedMilliseconds)
    UR-RefreshCancel
}
function UR-ApprovePdfVisual($Run,$Receipt,$Project){
    $Run.PSObject.Properties.Remove('PdfVisualApproval')
    if($Run.Route -cnotin 'account','api-review','work-only' -or !@($Run.ReviewDocs|Where-Object Ext -CEQ '.pdf').Count){return}
    try{
        $plan=AVP-Queue $Run $Receipt $Project $Run.PdfVisualAllowedModels
        $Run|Add-Member NoteProperty PdfVisualPlan $plan -Force
        $approved=AVP-Consent $plan {
            param($text,$title,$extra)
            if($null -eq $extra){return UR-Confirm $text $title}
            $opt=AIO-Resolve $Run.AiRoute $Run.Model $Run.AiOptions -Initial
            $estimate=AIO-Quote (RCE-ReviewQuote $Run.AiRoute $Run.Model $Run.Packet.Sources $Run.ReviewStage ([bool]($Run.Resume -or $opt.Effort -or $opt.Fast))) $opt
            $note=AIO-Notice $opt
            if($note){$text+=[Environment]::NewLine+'초기 검토에만 적용: '+$note}
            $pdfQuote=RCE-PdfQuote $Run.AiRoute $plan.Pages $extra
            if($pdfQuote.Samples){
                $text=$text.Replace(' · 추가분은 쪽당 입력 48,000 및 출력 8,000토큰 가정 · 청구 상한 아님',' · 추가분은 유사 쪽별 실측을 참고해 추정 · 청구 상한 아님')
            }
            $total=$estimate.Raw+$pdfQuote.Raw
            $sum=[pscustomobject]@{Usd=(ACQ-Round $total)}
            if($estimate.Samples -or $pdfQuote.Samples){
                $upper=$(if($estimate.Samples){$estimate.UpperRaw}else{$estimate.Raw})+$(if($pdfQuote.Samples){$pdfQuote.UpperRaw}else{$pdfQuote.Raw})
                $sum|Add-Member NoteProperty Upper (ACQ-Round $upper) -Force
                $text+=[Environment]::NewLine+('실측 표본 · 예비검토 {0}건 · PDF 유형·모델별 최소 {1}건. 기록 없는 항목은 사용량 예시로 추정합니다.' -f [int]$estimate.Samples,[int]$pdfQuote.Samples)
            }
            ACQ-Consent $f $title $text $total $pdfQuote.Raw -CombinedQuote $sum -ExtraQuote $pdfQuote
        }
        if($approved){$Run|Add-Member NoteProperty PdfVisualApproval ([string]$approved) -Force}
    }catch{Write-ArtCraftDiagnosticFailure Extract pdf_visual_queue_unavailable $Run.DiagId $_}
}
function UR-TestReceipt($Run,$Receipt,[int]$Code){
    if(!$Receipt -or $Code -notin 0,3 -or $Receipt.schema -cne 'artcraft.review-extract.v1' -or
       $Receipt.status -cne $(if($Code -eq 0){'artifacts_ready'}else{'partial'}) -or
       $Receipt.manifest_sha256 -cne $Run.Hash -or @($Receipt.sources).Count -ne $Run.Packet.Count -or
       @($Receipt.sources|Where-Object {$_.source_reverified -ne $true}).Count){
        throw '로컬 추출 결과 또는 원본 무결성을 확인하지 못했어요.'
    }
}
function UR-ResultSummary($Run,$Receipt){
    $sources=@($Receipt.sources)
    $cadDrawings=@($sources|Where-Object {[IO.Path]::GetExtension([string]$_.name) -in '.dwg','.dxf'})
    $pdfDrawings=@($sources|Where-Object {$_.role -ceq '도면 PDF' -and [IO.Path]::GetExtension([string]$_.name) -ieq '.pdf'})
    $drawings=$cadDrawings+$pdfDrawings
    $hwps=@($sources|Where-Object {[IO.Path]::GetExtension([string]$_.name) -in '.hwp','.hwpx'})
    $pdf=@($sources|Where-Object {[IO.Path]::GetExtension([string]$_.name) -eq '.pdf' -or $_.hancom_state -ceq 'converted'})
    $limited=@($sources|Where-Object {$_.status -cne 'artifacts_ready'}).Count
    $rows=[Collections.Generic.List[string]]::new()
    $rows.Add('**이번에 확인한 자료**')
    $rows.Add(('- 문서 {0}개 · CAD 도면 {1}개 · PDF 도면 {2}개' -f ($sources.Count-$drawings.Count),$cadDrawings.Count,$pdfDrawings.Count))
    if($Run.PSObject.Properties['PdfPromotion'] -and $Run.PdfPromotion){
        $toPdf=@($Run.PdfPromotion.Made)
        if($toPdf.Count){$rows.Add(('- 한글 {0}개를 PDF 등록 자료로 변경 · 원본은 한글 원본 백업에 보존' -f $toPdf.Count))}
        if(@($Run.PdfPromotion.Failed).Count){$rows.Add('- 일부 PDF를 등록 자료로 바꾸지 못해 기존 한글 자료를 그대로 유지했어요.')}
    }
    if($hwps.Count){
        $baked=@($hwps|Where-Object {$_.hancom_pdf_sha -cmatch '^[a-f0-9]{64}$'}).Count
        $read=@($hwps|Where-Object {$_.hancom_state -ceq 'converted' -and $_.status -ceq 'artifacts_ready'}).Count
        $rows.Add(('- 한글 HWP/HWPX {0}개: PDF 사본 {1}개 생성 · PDF 전처리 완료 {2}개 · 원본 보존' -f $hwps.Count,$baked,$read))
        $reason=[ordered]@{}
        $examples=[Collections.Generic.List[string]]::new()
        foreach($src in @($hwps|Where-Object {$_.status -cne 'artifacts_ready'})){
            $why=switch([string]$src.hancom_state){
                'unavailable' {'한글 미설치 또는 자동화 등록 없음'}
                'input_rejected' {'입력 형식 또는 열기 제한'}
                'blocked_or_failed' {'문서 보호 또는 PDF 변환 실패'}
                'timeout' {'변환 시간 초과'}
                'pdf_size_limit' {'변환 PDF 크기 제한'}
                'artifact_invalid' {'변환 PDF 무결성 검증 실패'}
                'extraction_failed' {'PDF 변환 후 본문 추출 실패'}
                'converted' {if($src.page_index){'PDF 일부 쪽 또는 본문 미추출'}else{'PDF 변환 후 본문 처리 안 됨'}}
                default {if($src.issues -contains 'source_integrity_failed'){'원본 변경 또는 검증 실패'}else{'미처리 사유 미확인'}}
            }
            $stageReason=switch -CaseSensitive ([string]$src.hancom_reason){
                'registration_not_usable' {'한글 설치 확인 · Windows에서 자동화 연결을 사용하지 못함'}
                'not_installed_or_registration_missing' {'지원 한글 설치 또는 자동화 등록을 찾지 못함'}
                'security_preflight' {'보호 또는 외부 연결이 있는 문서를 자동으로 열지 않음'}
                'local_path_or_worker' {'로컬 저장 경로 또는 실행 권한 확인 필요'}
                'worker_not_started' {'한글 변환 프로세스를 시작하지 못함'}
                'preflight' {'한글 설치와 문서 상태 점검 중 중단'}
                'activate' {'한글 자동화 연결 중 중단'}
                'new_document' {'한글에서 변환용 창을 만들지 못함'}
                'open_document' {'문서 여는 중 중단 · 한글의 접근 허용 창 확인'}
                'save_pdf' {'PDF 저장 중 중단 · 한글의 접근 허용 창 확인'}
                'closing_document' {'PDF 저장 후 한글 창 정리 지연'}
                'adapter_missing' {'한글 변환 구성 파일이 없음'}
                'worker_validation_failed' {'한글 원본 또는 결과 파일 검증 실패'}
                default {''}
            }
            if($stageReason){$why=$stageReason}
            if(!$reason.Contains($why)){$reason[$why]=0};$reason[$why]++
            if($examples.Count -lt 3){
                try{
                    $label=[IO.Path]::GetFileName([string]$src.name) -replace '[\p{Cc}\p{Cf}<>\[\]\x60|]',' '
                    if($label.Length -gt 72){$label=$label.Substring(0,71)+'…'}
                    if($label){$examples.Add($label+': '+$why)}
                }catch{}
            }
        }
        if($reason.Count){
            $rows.Add(('- 한글 미완료 사유: '+((@($reason.Keys|ForEach-Object {$_+' '+$reason[$_]+'개'})) -join ' · ')))
            if($examples.Count){$rows.Add(('- 확인할 파일: '+($examples -join ' / ')))}
            $rows.Add('- PDF 본문이 없는 한글 문서는 기존 발췌가 있을 때에만 참고할 수 있어요. 그 경우 표·쪽 위치는 미확인입니다.')
        }
    }
    if($pdf.Count){
        $pdfiumUsed=@($pdf|Where-Object {$_.pdf_engine -ceq 'pdfium'}).Count
        $unknown=$pdf.Count-$pdfiumUsed
        $actual=@(if($pdfiumUsed){'PDFium '+$pdfiumUsed+'개'};if($unknown){'실패 또는 엔진 미확인 '+$unknown+'개'})
        $rows.Add('- PDF 로컬 전처리: '+($actual -join ', ')+' · 판독이 약한 쪽은 AI 확인 후보')
    }
    $pages=@($pdf|Where-Object {$_.pages_processed -ne $null})
    if($pages.Count){
        $done=($pages|Measure-Object -Property pages_processed -Sum).Sum
        $total=($pages|Measure-Object -Property pages_expected -Sum).Sum
        if($total -gt 0){$rows.Add(('- 쪽수를 확인한 PDF {0}개: {1:N0}/{2:N0}쪽 처리 시도' -f $pages.Count,$done,$total))}
    }
    $spaces=@($drawings|Where-Object {$_.spaces_processed -ne $null})
    if($spaces.Count){
        $done=($spaces|Measure-Object -Property spaces_processed -Sum).Sum
        $total=($spaces|Measure-Object -Property spaces_expected -Sum).Sum
        if($total -gt 0){$rows.Add(('- 공간 수를 확인한 도면 {0}개: 모형·배치 {1:N0}/{2:N0}개 처리 시도' -f $spaces.Count,$done,$total))}
    }
    $xls=@($sources|Where-Object {$_.xlsx_rows -ne $null})
    if($xls.Count){
        $sheets=($xls|Measure-Object -Property xlsx_sheets -Sum).Sum
        $savedRows=($xls|Measure-Object -Property xlsx_rows -Sum).Sum
        $savedCells=($xls|Measure-Object -Property xlsx_cells -Sum).Sum
        $rows.Add(('- 엑셀 {0}개: 시트 {1:N0}개 · 행 {2:N0}개 · 셀 {3:N0}개를 공사 DB에 저장 (숨김 시트 구분, 수식 재계산 안 함)' -f $xls.Count,$sheets,$savedRows,$savedCells))
    }
    if($limited){$rows.Add(('- **미처리 범위가 있는 자료 {0}개.** 자료 화면에서 상태를 확인해 주세요.' -f $limited))}
    else{$rows.Add('- 추출 단계에서 보고된 미처리 범위는 없어요. 전수 대조를 마친 것은 아닙니다.')}
    $rows.Add('')
    $rows.Add('**이어서 쓰는 법**')
    if($Run.ReviewStage){$rows.Add('- 선택한 검토 단계: '+$Run.ReviewStage)}
    $rows.Add('- 검토 시작에서는 이어서 물어볼 추천 질문을 고를 수 있어요.')
    if($pdfDrawings.Count){$rows.Add('- PDF 도면은 검색의 도면 쪽에 표시돼요. 도면명·쪽·표기를 찾고, 링크를 두 번 눌러 원본 PDF 쪽을 열 수 있어요. CAD 객체 좌표는 제공하지 않습니다.')}
    if($cadDrawings.Count){$rows.Add('- CAD 도면에서 검색하거나 항목을 선택해 위치를 확인하세요. 질문에서 @로 CAD 도면 항목을 붙일 수 있어요.')}
    $rows.Add('- 질문에서 [[를 입력해 파일을 고르세요. 예: “이 시방서와 도면에서 표기가 다른 곳을 근거와 함께 찾아줘.”')
    $rows.Add('- 이어지는 AI 답변은 예비 검토입니다. 파란 근거 링크를 더블클릭해 원문이나 도면 위치를 확인하세요.')
    $rows -join [Environment]::NewLine
}
function UR-ShowResult($Run,$Receipt){
    if(!(UR-Same $Run)){return}
    $report=UR-ResultSummary $Run $Receipt
    $script:answerCase=$Run.Case
    VR-MarkPrepared $Run $Receipt
    Set-InteractiveAnswer $report $null $null '자료 준비 결과' -SystemTurn
    UP-ResultReady $Run
    VR-AddResultPicker
    Save-ArtCraftChatTurn 'Review' '자료 준비 결과' $report
    UP-Present
}
function UR-ProgressStage([string]$Stage,[int]$A=-1,[int]$B=-1,[int]$C=-1) {
    switch -CaseSensitive ($Stage){
        'hwp_convert' {return "한글 문서를 PDF로 만드는 중 · $A/$B"}
        'hwp_preflight' {return "한글 설치와 문서 상태 확인 중 · $A/$B"}
        'hwp_activate' {return "한글 자동화 연결 중 · $A/$B"}
        'hwp_new_document' {return "변환용 한글 창 여는 중 · $A/$B"}
        'hwp_open_document' {return "한글 문서 여는 중 · $A/$B (접근 허용 창이 뜨면 확인하세요)"}
        'hwp_save_pdf' {return "PDF 저장 중 · $A/$B (접근 허용 창이 뜨면 확인하세요)"}
        'hwp_closing_document' {return "변환 사본과 한글 창 정리 중 · $A/$B"}
        'hwp_handoff' {return '한글 PDF 준비 완료 · 자료 추출 도구 시작 중'}
        'source' {return "자료 $A/$B 읽는 중"}
        'pdf_page' {return "PDF $A/$B 쪽 읽는 중"}
        'pdf_ocr' {return "PDF $A/$B 쪽 글자 인식 중"}
        'xlsx_strings' {return ('엑셀 공유 문자열 {0:N0}개 읽음' -f $A)}
        'xlsx_rows' {return ('엑셀 시트 {0}/{1} · {2:N0}행 읽음' -f $A,$C,$B)}
        'cad_layout' {return "도면 공간 $A/$B 확인 중"}
        'cad_preview' {return "도면 공간 $A/$B 미리보기 만드는 중"}
        'cad_lengths' {return '도면 길이 계산 중'}
        {$_ -cin 'cad_entities','cad_texts'} {
            $what=if($Stage -ceq 'cad_entities'){'객체'}else{'문자'}
            $prefix=if($A -gt 0){"도면 공간 $A · $what"}else{"도면 $what"}
            if($C -gt 0 -and $B -ge 0 -and $B -le $C){return ('{0} {1:N0}/{2:N0} 추출' -f $prefix,$B,$C)}
            return "$prefix 추출 중"
        }
        'verify_source' {return "자료 $A/$B 원본 확인 중"}
        default {return '로컬 추출 결과 확인 중'}
    }
}
function UR-Tick {
    $r=$script:urRun
    if(!$r -or !$r.Process){return}
    $secs=[int][Math]::Floor($r.Clock.Elapsed.TotalSeconds)
    if(!$r.CancelRequested -and $secs -ne $r.ReadAt){
        $r.ReadAt=$secs
        try{
            $progress=Join-Path $r.Output 'progress.log'
            if(![IO.File]::Exists($progress)){$progress=Join-Path $r.Packet.Path 'hwp-progress.log'}
            $line=Get-Content -LiteralPath $progress -Tail 1 -Encoding ASCII -ErrorAction Stop
            if($line -cne $r.LastLine -and $line -cmatch '^[0-9T:+-]+ ([a-z_]+)(?: ([0-9]+)(?: ([0-9]+)(?: ([0-9]+))?)?)?$'){
                $r.LastLine=$line;$stage=$Matches[1];$n=if($Matches[2]){[int]$Matches[2]}else{-1};$m=if($Matches[3]){[int]$Matches[3]}else{-1}
                $last=if($Matches[4]){[int]$Matches[4]}else{-1}
                $r.Stage=UR-ProgressStage $stage $n $m $last
                UP-Set $r Extract running $r.Stage
                Write-ArtCraftDiagnostic Extract $stage $r.DiagId ([int]$r.Clock.ElapsedMilliseconds) '-' $n $m
            }
        }catch{}
    }
    if(!$r.CancelRequested){
        $docStatus.Text='1. 로컬 처리 · {0} · {1:hh\:mm\:ss}' -f $r.Stage,$r.Clock.Elapsed
        Set-Status $docStatus.Text
    }
    if(!$r.Process.HasExited){
        if(!$r.CancelRequested -and !$r.StartupTimedOut){
            if($secs -lt 60 -or $r.LastLine -or [IO.File]::Exists((Join-Path $r.Output 'coverage.json'))){return}
            $r.StartupTimedOut=$true
        }
        try{$r.Process.Stop()}catch{}
        return
    }
    $r.Timer.Stop();$r.Timer.Dispose()
    $code=$r.Process.ExitCode
    $r.Process.Dispose();$r.Process=$null
    $script:urRun=$null;Set-ApiBusy $false
    if($r.CancelRequested){
        $docStatus.Text='로컬 분석을 중단했어요. 기존 결과는 유지했고, AI 요청은 보내지 않았어요.'
        Set-Status $docStatus.Text
        UP-CancelStages $r $docStatus.Text
        PRS-Record $r local_cancelled
        Write-ArtCraftDiagnostic Extract analysis_cancelled $r.DiagId ([int]$r.Clock.ElapsedMilliseconds)
        return
    }
    if($r.StartupTimedOut){
        $script:urUi.Copy.Enabled=$true
        $docStatus.Text='로컬 추출을 시작하지 못했어요. 60초 동안 시작 기록이 없었습니다. 설치 폴더나 PC 실행 정책을 확인하세요. AI 요청은 보내지 않았어요.'
        Set-Status $docStatus.Text
        UP-FailLocal $r '60초 동안 추출 도구의 시작 기록이 없어요.'
        PRS-Record $r local_failed
        Write-ArtCraftDiagnostic Extract startup_timeout $r.DiagId ([int]$r.Clock.ElapsedMilliseconds)
        return
    }
    try{
        if(!(UR-Same $r)){throw '공사가 바뀌었어요.'}
        $receiptPath=Join-Path $r.Output 'coverage.json'
        if(!(Test-Path -LiteralPath $receiptPath -PathType Leaf)){throw ('로컬 추출 결과가 없어요. 종료 코드 '+$code)}
        $receipt=(AS-ReadJson $receiptPath 4MB).Data
        UR-TestReceipt $r $receipt $code
        if(@($r.ReviewDocs|Where-Object {HPAR-IsHancom $_}).Count){
            if((Get-FileHash -LiteralPath $r.Packet.Manifest -Algorithm SHA256 -ErrorAction Stop).Hash -ine $r.Hash){throw '자료 목록이 변경됐어요.'}
            HPA-Run $r $receipt
        }
        # Let background readers see this new packet only after local receipt checks.
        [IO.File]::Delete((Join-Path $r.Packet.Path 'analysis-active.txt'))
    }catch{
        UR-PostLocalFailed $r $_
        return
    }
    UR-ContinueAfterLocal $r $receipt $code
}
function UR-PostLocalFailed($r,$Record){
    $script:urUi.Copy.Enabled=$true
    $docStatus.Text='자동 진행 중단 · '+$Record.Exception.Message
    Set-Status $docStatus.Text
    if($r.LocalSaved){
        UP-Set $r AI failed 'AI 검토를 시작하거나 마치지 못했어요. 로컬 전처리 결과는 보존됐어요.'
        UP-Set $r Result failed '자료 분석 시작에서 저장된 전처리로 이어갈 수 있어요.'
    }else{
        UP-FailLocal $r '자동 분석이 중단됐어요. 자세히 보기를 확인하세요.'
        PRS-Record $r local_failed
    }
    PRS-Record $r ai_failed
    Write-ArtCraftDiagnosticFailure Extract unified_stopped $r.DiagId $Record
}
function UR-ContinueAfterLocal($r,$receipt,[int]$code,[switch]$Reused){
    try{
        if(!(UR-Same $r)){throw '공사가 바뀌었어요.'}
        $script:urUi.Copy.Enabled=$true
        $partial=@($receipt.sources|Where-Object {$_.status -ne 'artifacts_ready'}).Count
        UP-Set $r Extract $(if($partial){'partial'}else{'ok'}) $(if($Reused){'저장된 로컬 전처리 결과를 재사용했어요.'}elseif($partial){'미처리 범위가 있는 자료 '+$partial+'개'}else{'추출 결과와 원본을 확인했어요.'})
        UP-Set $r Organize running '시방서와 추출 결과를 정리하는 중'
        $specOk=$true
        Write-ArtCraftDiagnostic Extract $(if($partial){'partial_exit'}else{'completed'}) $r.DiagId ([int]$r.Clock.ElapsedMilliseconds) ('EXIT_'+$code)
        if(@($r.Drawings).Count){
            # The signal is specifically for CAD object-dependent AI grouping.
            $r|Add-Member -NotePropertyName CadAiIndex -NotePropertyValue (AICAD-NewSignal) -Force
        }
        # Ordinary PDF/Hancom documents also populate the persisted page-text
        # index used by unified search; don't wait for a registered drawing.
        $hasIndexedPdf=@($receipt.sources|Where-Object {$_.kind -ceq 'document' -and $_.page_index -ceq 'pages.json'}).Count -gt 0
        if(@($r.Drawings).Count -or $r.PdfDrawingCount -or $hasIndexedPdf){
            $pdfReceipts=@($receipt.sources|Where-Object {$_.role -ceq '도면 PDF' -and [IO.Path]::GetExtension([string]$_.name) -ieq '.pdf'})
            $r|Add-Member -NotePropertyName PdfDrawingReceipts -NotePropertyValue $pdfReceipts -Force
            DT-StartIndex -AfterReview -ReviewRun $r
        }else{UP-Set $r Drawing skipped '등록 도면이 없어요.';UP-Set $r Semantic skipped '의미 벡터: 색인할 PDF 본문이나 DWG가 없어요.' -SemanticCode 'NO_PDF_OR_DWG'}
        try{
            $r.Picked.SpecPacket=SRU-Prepare $r
            $allSpec=@(SRU-Read $script:managedProject $r.ReviewDocs)
            $oc=Get-ArtCraftActiveLawOc
            $r.SectionReview=SVR-Begin $r $script:managedProject $allSpec ([bool]$oc)
        }catch{$specOk=$false;Write-ArtCraftDiagnosticFailure Extract spec_requirements_failed $r.DiagId $_}
        PRS-Record $r local $receipt
        $r|Add-Member NoteProperty LocalSaved $true -Force
        try{RSM-Save $r}catch{Write-ArtCraftDiagnosticFailure Extract resume_checkpoint_failed $r.DiagId $_}
        UP-Set $r Organize $(if($specOk){'ok'}else{'partial'}) $(if(!$specOk){'시방서 항목 일부를 정리하지 못했어요.'})
        if($Reused){UP-ResultReady $r}else{UR-ShowResult $r $receipt}
        if((Get-FileHash -LiteralPath $r.Packet.Manifest -Algorithm SHA256 -ErrorAction Stop).Hash -ine $r.Hash){throw '자료 목록이 변경됐어요.'}
        $now=@(Get-ArtCraftDrawingRegistry $script:managedProject)
        if($now.Count -ne @($r.Drawings).Count){throw '등록 도면이 변경됐어요.'}
        foreach($d in @($r.Drawings)){
            if(@($now|Where-Object {$_.Id -ceq $d.Id -and $_.Sha -ceq $d.Sha}).Count -ne 1){throw '등록 도면의 개정이 변경됐어요.'}
        }
        foreach($s in @(HPA-RunSources $r)){
            if((Get-FileHash -LiteralPath $s.path -Algorithm SHA256 -ErrorAction Stop).Hash -ine $s.sha256){throw '자료 원본의 개정이 변경됐어요.'}
        }
        $summary=if($partial){' · 미처리 범위 포함 '+$partial+'개'}else{''}
        $notice=if($partial){
            '로컬 추출 당시 '+@($receipt.sources).Count+'개 자료 중 '+$partial+'개에 미처리 범위가 있었어요. 이 답변은 전수 확인 결과가 아닙니다.'
        }else{''}
        $r.Picked.LocalCoverageNotice=$notice
        $r.Picked.Coverage='로컬 변환 결과: '+$receipt.source_count+'개 중 '+$partial+'개에 미처리 범위가 있음. 원문 도구로 보완하되 접근 실패 시 근거 누락으로 명시할 것.'
        SDLC-Start $r $oc
        if(!(UP-Same $r) -or ($script:upCurrent.Rows['Law'].State -ceq 'pending')){
            UP-Set $r Law skipped '법령 후보를 조회할 시방서가 없어요.'
        }
        UP-Set $r AI running 'AI 예비 검토 요청 준비 중'
        # Additional PDF page transfers require an exact post-extraction approval, even with an existing account connection.
        UR-ApprovePdfVisual $r $receipt $script:managedProject
        if(!(UR-Same $r)){throw '공사가 바뀌었어요.'}
        if($Reused -and @(RSM-Changes (PRS-Diff $r.Resume.Inventory @(PRS-Inventory $script:managedProject) $script:managedProject)).Count){
            throw '확인한 뒤 등록 자료가 바뀌었어요. 자료 분석을 다시 열어 주세요.'
        }
        if($r.SemanticOptIn){
            $r|Add-Member NoteProperty SemanticPdfReady $true -Force
            try{SE-TryBuild $r}catch{}
        }
        if($r.Route -eq 'account'){
            AIC-AssertReviewRoute $r
            Start-ArtCraftInitialReview $r.Picked $r.Model
        }else{
            Start-ArtCraftInitialReview $r.Picked $r.Model -ApiMode
        }
        if(!$script:job){throw 'AI 요청을 시작하지 못했어요.'}
        $docStatus.Text='2. AI 분석 요청 중'+$summary+$(if($script:sdlcJob){' · 문서별 관련 법령 후보 준비 중'}else{''})
        Set-Status $docStatus.Text
    }catch{
        if(!$r.SemanticPdfReady){UP-Set $r Semantic skipped '의미 벡터: 원문 준비가 끝나지 않았어요.' -SemanticCode 'PDF_PREP_NOT_READY'}
        UR-PostLocalFailed $r $_
    }
}
