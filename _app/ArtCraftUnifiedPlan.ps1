#Requires -Version 5.1
# The direct preset editor saves the selected stage; inline editing remains run-only.
function UAP-Draft([string]$Stage,$Profile,$Rows,[string]$Common){
    $clean=@(foreach($r in $Rows){
        $title=([string]$r.Title).Trim()
        $ask=([string]$r.Ask).Trim() -replace '[\r\n\t]+',' '
        if([bool]$title -ne [bool]$ask){throw '사용할 질문에는 제목과 질문을 모두 입력하세요. 빼려면 둘 다 비워 주세요.'}
        if($title -and $ask){[pscustomobject]@{Title=$title;Ask=$ask}}
    })
    $sets=[ordered]@{}
    foreach($s in @(VR-Stages)){
        $sets[$s]=@(if($s -ceq $Stage){ARP-CheckStageRows $s $clean}else{ARP-Questions $s $Profile})
    }
    if($Stage -cnotin @(VR-Stages)){throw '검토 단계를 확인한 뒤 다시 시작하세요.'}
    [pscustomobject]@{Question=(ARP-Validate $Common);Work=[string]$Profile.Work;Presets=$sets}
}
function UAP-PlanLines($Picked){
    $run=$Picked.Run
    $np=[int]$run.PdfDrawingCount
    '검토 대상  ' + ($run.ReviewDocs.Count-$np) + '개 문서 · CAD 도면 ' + $run.Drawings.Count + '개 · PDF 도면 ' + $np + '개'
    if($run.Resume){'1. 저장된 로컬 전처리 결과를 재사용합니다. AI 답변 요청만 새로 시작합니다.'}
    else{'1. PC에서 원문과 도면을 읽고 검색 색인을 만듭니다.'}
    '2. PDF에서 읽기 어려운 쪽이 있으면, AI에 보낼지 따로 확인합니다.'
    '3. 아래 질문으로 AI 예비 검토를 하고, 채팅에 근거 링크를 표시합니다.'
    if($run.Drawings.Count){'CAD 도면은 외부참조를 열 수 있어요. 신뢰하는 도면인지 확인하세요.'}
}
function UAP-Label([string]$Text,[bool]$Bold=$false){
    $l=[Windows.Forms.Label]::new()
    $l.Text=$Text;$l.AutoSize=$true
    $l.Margin=[Windows.Forms.Padding]::new(0,3,2,2)
    if($Bold){$l.Font=[Drawing.Font]::new($l.Font,[Drawing.FontStyle]::Bold)}
    $l
}
function UAP-Button([string]$Text,[string]$Name){
    $b=[Windows.Forms.Button]::new()
    $b.Text=$Text;$b.Name=$Name;$b.AutoSize=$true;$b.MinimumSize=[Drawing.Size]::new(86,30)
    $b
}
function New-ArtCraftPresetEditor([string]$Stage,$Owner){
    if($Stage -cnotin @(VR-Stages)){throw '공사 단계를 먼저 선택하세요.'}
    $profile=ARP-Read
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Name='ArtCraftDirectPresetEditor';$dlg.Text=$Stage+' · 질문 프리셋 편집'
        $dlg.StartPosition='CenterParent';$dlg.AutoScaleMode='Font'
        if($Owner){$dlg.Font=$Owner.Font}
        $dlg.ClientSize=[Drawing.Size]::new(630,360);$dlg.MinimumSize=[Drawing.Size]::new(515,300)
        $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill';$grid.Padding=[Windows.Forms.Padding]::new(13)
        $grid.ColumnCount=1;$grid.RowCount=4
        foreach($style in @('AutoSize','Percent','AutoSize','AutoSize')){
            if($style -eq 'Percent'){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new($style,100))}
            else{[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new($style))}
        }
        $dlg.Controls.Add($grid)
        $head=UAP-Label '한 줄에 제목 | 질문을 입력하세요. 1~4개를 쓸 수 있어요.' $true
        $grid.Controls.Add($head,0,0)
        $box=[Windows.Forms.TextBox]::new()
        $box.Name='ArtCraftDirectPresetText';$box.AccessibleName=$Stage+' 질문 프리셋'
        $box.Multiline=$true;$box.AcceptsReturn=$true;$box.ScrollBars='Vertical';$box.Dock='Fill';$box.MaxLength=1080
        $box.Text=ARP-StageText $Stage $profile
        $grid.Controls.Add($box,0,1)
        $note=UAP-Label '선택한 단계만 저장합니다. 이후 같은 단계의 검토에도 적용됩니다.'
        $note.Name='ArtCraftDirectPresetStatus'
        $grid.Controls.Add($note,0,2)
        $row=[Windows.Forms.FlowLayoutPanel]::new();$row.Dock='Fill';$row.AutoSize=$true;$row.WrapContents=$false
        $ok=UAP-Button '적용하고 닫기' 'ArtCraftDirectPresetApply';Paint-Primary $ok
        $reset=UAP-Button '기본 질문 복원' 'ArtCraftDirectPresetReset'
        $cancel=UAP-Button '취소' 'ArtCraftDirectPresetCancel';$cancel.DialogResult='Cancel'
        $dlg.CancelButton=$cancel
        $row.Controls.Add($ok);$row.Controls.Add($reset);$row.Controls.Add($cancel)
        $grid.Controls.Add($row,0,3)
        $normal=$note.Text
        $defaultText=ARP-StageText $Stage (ARP-Defaults)
        $reset.Add_Click({$box.Text=$defaultText;$note.Text=$normal;$note.ForeColor=$head.ForeColor}.GetNewClosure())
        $writeStage=${function:ARP-WriteStage}
        $ok.Add_Click({
            try{
                $dlg.Tag=& $writeStage $Stage $box.Text
                $dlg.DialogResult=[Windows.Forms.DialogResult]::OK
            }catch{
                $note.Text=$_.Exception.Message;$note.ForeColor=[Drawing.Color]::Firebrick
            }
        }.GetNewClosure())
        $dlg.ActiveControl=$box
        $dlg
    }catch{$dlg.Dispose();throw}
}
function UAP-OpenPresetEditor([string]$Stage,$Owner){
    $dlg=New-ArtCraftPresetEditor $Stage $Owner
    try{
        if($dlg.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK){return $dlg.Tag}
    }finally{$dlg.Dispose()}
}
function UAP-ShowPlanRows($Rows,$Items,[bool]$Inline){
    for($i=0;$i -lt $Rows.Count;$i++){
        $has=$i -lt @($Items).Count
        $Rows[$i].Title.Text=if($has){$Items[$i].Title}else{''}
        $Rows[$i].Ask.Text=if($has){$Items[$i].Ask}else{''}
        $Rows[$i].Title.Visible=($has -or $Inline);$Rows[$i].Ask.Visible=($has -or $Inline)
    }
}
function UAP-ReviewRoutes {
    foreach($route in @(AIC-Routes)){
        if(!$route.Ready){continue}
        $models=@(Get-ArtCraftReviewModelChoices $route.Models -ApiMode:($route.Value -cne 'ChatGPTPlan'))
        if(!$models.Count){continue}
        [pscustomobject]@{Value=$route.Value;Label=$route.Label;Default=$route.Default;Models=$models}
    }
}
function UAP-ProviderLabel([string]$Route){
    switch -CaseSensitive ($Route){
        'ChatGPTPlan' {'ChatGPT 계정'}
        'ApiKey' {'OpenAI API'}
        'Gemini' {'Gemini API'}
        'Claude' {'Claude API'}
    }
}
function UAP-ReviewSelection([string]$Route,[string]$Slug){
    $entry=@(UAP-ReviewRoutes|Where-Object {$_.Value -ceq $Route})
    if($entry.Count -ne 1 -or $entry[0].Models.Slug -cnotcontains $Slug){throw '사용할 수 있는 연결과 분석 모델을 다시 선택하세요.'}
    MP-Assert $Route $Slug
    $mode=if($Route -ceq 'ChatGPTPlan'){'account'}else{'api-review'}
    $proof=if($Route -cin 'Gemini','Claude'){Get-ArtCraftKeyIdentity (MPU-Active $Route)}elseif($Route -ceq 'ApiKey'){Get-ArtCraftKeyIdentity (Get-KeyValue $key.Text)}else{''}
    if($mode -ceq 'api-review' -and !$proof){throw '선택한 API 키를 확인하지 못했어요.'}
    [pscustomobject]@{Route=$Route;Mode=$mode;Slug=$Slug;ApiKeyIdentity=$proof;ProviderIndex=[int]($mode -ceq 'api-review');Label=[string](@($entry[0].Models|Where-Object Slug -CEQ $Slug)[0].Label)}
}
function UAP-ApplyReviewSelection($Run,$Approved){
    if(!(UR-Same $Run) -or !$Approved){throw '공사 또는 승인 정보가 바뀌었어요. 다시 분석을 시작하세요.'}
    $choice=UAP-ReviewSelection ([string]$Approved.Route) ([string]$Approved.Slug)
    if($choice.ApiKeyIdentity -cne [string]$Approved.ApiKeyIdentity){throw '선택 후 API 키가 바뀌었어요. 다시 분석을 시작하세요.'}
    AIC-AssertReviewRoute ([pscustomobject]@{Route=$choice.Mode;AiRoute=$choice.Route;ApiKeyIdentity=$choice.ApiKeyIdentity})
    $Run.AiRoute=$choice.Route
    $Run.Route=$choice.Mode
    $Run.ProviderIndex=$choice.ProviderIndex
    $Run.ApiKeyIdentity=$choice.ApiKeyIdentity
    $Run.Model=$choice.Slug
    $Run.PreselectedModel=$choice.Slug
    $Run|Add-Member NoteProperty AiOptions (AIO-Resolve $choice.Route $choice.Slug $Approved.AiOptions -Initial) -Force
    $Run.PSObject.Properties.Remove('ExplicitAiModel')
    $Run|Add-Member NoteProperty PdfVisualRoleRouting $true -Force
    $visual=@(AVP-ProviderModels $choice.Route)
    if($choice.Route -ceq 'ApiKey' -and $script:hesApiProof.Passed -and $script:hesApiProof.Identity -ceq $choice.ApiKeyIdentity){
        $visual=@($script:hesApiProof.Models|Where-Object {Get-ArtCraftApiRates $_})
    }elseif($choice.Route -ceq 'ChatGPTPlan'){
        $reported=@($accountModel.Items|Where-Object {$_.Label -notlike '*접근 미확인*'}|ForEach-Object {$_.Slug})
        if($reported.Count){$visual=$reported}
    }
    $Run|Add-Member NoteProperty PdfVisualAllowedModels $visual -Force
}
function UAP-SelectReviewProvider($Owner,[string]$CurrentRoute,[string]$CurrentSlug){
    $routes=@(UAP-ReviewRoutes)
    if(!$routes.Count){throw '설정 → 계정·API에서 이용할 수 있는 연결을 먼저 확인하세요.'}
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Text='이번 분석의 서비스·모델 변경';$dlg.Name='ArtCraftReviewProviderChange'
        $dlg.StartPosition='CenterParent';$dlg.AutoSize=$true;$dlg.AutoSizeMode='GrowAndShrink'
        $dlg.FormBorderStyle='FixedDialog';$dlg.MinimizeBox=$false;$dlg.MaximizeBox=$false;$dlg.ShowInTaskbar=$false
        if($Owner){$dlg.Font=$Owner.Font}
        $body=[Windows.Forms.FlowLayoutPanel]::new();$body.FlowDirection='TopDown';$body.WrapContents=$false
        $body.AutoSize=$true;$body.Padding=[Windows.Forms.Padding]::new(14);$dlg.Controls.Add($body)
        $body.Controls.Add((UAP-Label 'AI 서비스' $true))
        $providerPick=[Windows.Forms.ComboBox]::new();$providerPick.Name='ArtCraftReviewChangeProvider'
        $providerPick.DropDownStyle='DropDownList';$providerPick.Width=380;$providerPick.DisplayMember='Label'
        $providerPick.Items.AddRange([object[]]$routes);$body.Controls.Add($providerPick)
        $body.Controls.Add((UAP-Label '분석 모델' $true))
        $modelPick=[Windows.Forms.ComboBox]::new();$modelPick.Name='ArtCraftReviewChangeModel'
        $modelPick.DropDownStyle='DropDownList';$modelPick.Width=380;$modelPick.DisplayMember='Label';$body.Controls.Add($modelPick)
        $body.Controls.Add((UAP-Label '이번 분석에만 적용합니다. 다음 화면에서 새 예상 요금을 확인하세요.'))
        $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.AutoSize=$true;$body.Controls.Add($bar)
        $ok=UAP-Button '적용' 'ArtCraftReviewApplyProvider'
        $cancel=UAP-Button '취소' 'ArtCraftReviewCancelProvider';$cancel.DialogResult='Cancel'
        $bar.Controls.Add($ok);$bar.Controls.Add($cancel);$dlg.AcceptButton=$ok;$dlg.CancelButton=$cancel
        $update={
            $modelPick.Items.Clear()
            $entry=$providerPick.SelectedItem
            if(!$entry){$ok.Enabled=$false;return}
            $modelPick.Items.AddRange([object[]]$entry.Models)
            $modelPick.SelectedIndex=0
            $prefer=if($entry.Value -ceq $CurrentRoute){$CurrentSlug}else{$entry.Default}
            for($i=0;$i -lt $modelPick.Items.Count;$i++){if($modelPick.Items[$i].Slug -ceq $prefer){$modelPick.SelectedIndex=$i;break}}
            $ok.Enabled=[bool]$modelPick.SelectedItem
        }.GetNewClosure()
        $providerPick.Add_SelectedIndexChanged($update)
        $at=0
        for($i=0;$i -lt $routes.Count;$i++){if($routes[$i].Value -ceq $CurrentRoute){$at=$i;break}}
        $providerPick.SelectedIndex=$at
        $ok.Add_Click({
            if(!$providerPick.SelectedItem -or !$modelPick.SelectedItem){return}
            $dlg.Tag=[pscustomobject]@{Route=[string]$providerPick.SelectedItem.Value;Slug=[string]$modelPick.SelectedItem.Slug}
            $dlg.DialogResult=[Windows.Forms.DialogResult]::OK
        }.GetNewClosure())
        if($dlg.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK -and $dlg.Tag){
            UAP-ReviewSelection $dlg.Tag.Route $dlg.Tag.Slug
        }
    }finally{$dlg.Dispose()}
}

function New-ArtCraftUnifiedPlanDialog($Picked,$Choices,[bool]$ApiMode,[bool]$UnverifiedCatalog,[string]$CurrentSlug){
    $run=$Picked.Run
    $stage=[string]$run.ReviewStage
    $profile=$Picked.PrepProfile
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Name='ArtCraftUnifiedPlan';$dlg.Text='자료 분석 계획'
        $dlg.StartPosition='CenterParent';$dlg.AutoScaleMode='Font'
        $dlg.ClientSize=[Drawing.Size]::new(720,720);$dlg.MinimumSize=[Drawing.Size]::new(660,460)
        if($f){$dlg.Font=$f.Font}
        $frame=[Windows.Forms.TableLayoutPanel]::new()
        $frame.Dock='Fill';$frame.Padding=[Windows.Forms.Padding]::new(15)
        $frame.ColumnCount=1;$frame.RowCount=3
        [void]$frame.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
        [void]$frame.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        [void]$frame.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
        [void]$frame.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        $dlg.Controls.Add($frame)

        $head=[Windows.Forms.FlowLayoutPanel]::new()
        $head.Dock='Fill';$head.AutoSize=$true;$head.WrapContents=$false;$head.FlowDirection='TopDown'
        $frame.Controls.Add($head,0,0)
        $headLabel=UAP-Label '' $true
        $head.Controls.Add($headLabel)
        foreach($line in @(UAP-PlanLines $Picked)){
            $head.Controls.Add((UAP-Label $line))
        }
        if($Picked.PrepProfileNotice){$head.Controls.Add((UAP-Label $Picked.PrepProfileNotice $true))}

        $questionArea=[Windows.Forms.TableLayoutPanel]::new()
        $questionArea.Dock='Fill';$questionArea.ColumnCount=1;$questionArea.RowCount=2
        $questionArea.Margin=[Windows.Forms.Padding]::new(0,9,0,5)
        [void]$questionArea.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        [void]$questionArea.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
        $frame.Controls.Add($questionArea,0,1)
        $bar=[Windows.Forms.FlowLayoutPanel]::new()
        $bar.Dock='Fill';$bar.AutoSize=$true;$bar.WrapContents=$false
        $bar.Controls.Add((UAP-Label '검토 질문  ·  이 단계의 프리셋' $true))
        $preset=UAP-Button '프리셋 편집…' 'ArtCraftPlanPresetEdit'
        $edit=UAP-Button '이번 질문만 편집' 'ArtCraftPlanEdit'
        $reset=UAP-Button '편집 전으로 되돌리기' 'ArtCraftPlanReset'
        $reset.Visible=$false
        $bar.Controls.Add($preset);$bar.Controls.Add($edit);$bar.Controls.Add($reset)
        $questionArea.Controls.Add($bar,0,0)

        $scroll=[Windows.Forms.Panel]::new()
        $scroll.Dock='Fill';$scroll.AutoScroll=$true
        $questionArea.Controls.Add($scroll,0,1)
        $fields=[Windows.Forms.TableLayoutPanel]::new()
        $fields.AutoSize=$true;$fields.AutoSizeMode='GrowAndShrink';$fields.Dock='Top'
        $fields.ColumnCount=2;$fields.RowCount=6
        [void]$fields.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',155))
        [void]$fields.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
        $scroll.Controls.Add($fields)
        $items=@(ARP-Questions $stage $profile)
        $questionsState=[pscustomobject]@{Profile=$profile;Items=$items;Inline=$false}
        $rows=@(for($i=0;$i -lt 4;$i++){
            [void]$fields.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
            $title=[Windows.Forms.TextBox]::new()
            $title.Name='ArtCraftPlanTitle'+($i+1);$title.AccessibleName=($i+1).ToString()+'번 질문 제목'
            $title.MaxLength=45;$title.Dock='Top';$title.ReadOnly=$true
            $ask=[Windows.Forms.TextBox]::new()
            $ask.Name='ArtCraftPlanQuestion'+($i+1);$ask.AccessibleName=($i+1).ToString()+'번 질문'
            $ask.MaxLength=205;$ask.Multiline=$true;$ask.Height=61;$ask.Dock='Top';$ask.ScrollBars='Vertical';$ask.ReadOnly=$true
            if($i -lt $items.Count){$title.Text=$items[$i].Title;$ask.Text=$items[$i].Ask}
            else{$title.Visible=$false;$ask.Visible=$false}
            $fields.Controls.Add($title,0,$i);$fields.Controls.Add($ask,1,$i)
            [pscustomobject]@{Title=$title;Ask=$ask}
        })
        [void]$fields.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        $common=[Windows.Forms.TextBox]::new()
        $common.Name='ArtCraftPlanCommon';$common.AccessibleName='공통 참고사항';$common.MaxLength=900
        $common.Multiline=$true;$common.Height=58;$common.Dock='Top';$common.ScrollBars='Vertical';$common.ReadOnly=$true
        $common.Text=[string]$profile.Question
        $fields.Controls.Add((UAP-Label '공통 참고사항 (선택)'),0,4);$fields.Controls.Add($common,1,4)
        [void]$fields.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
        $hint=UAP-Label '프리셋은 저장되고, 이번 질문만 편집한 내용은 이번 분석에만 적용됩니다.'
        $fields.Controls.Add($hint,0,5);$fields.SetColumnSpan($hint,2)

        $bottom=[Windows.Forms.FlowLayoutPanel]::new()
        $bottom.Dock='Fill';$bottom.AutoSize=$true;$bottom.WrapContents=$false;$bottom.FlowDirection='TopDown'
        $frame.Controls.Add($bottom,0,2)
        $modelRow=[Windows.Forms.FlowLayoutPanel]::new()
        $modelRow.AutoSize=$true;$modelRow.WrapContents=$false
        $modelRow.Controls.Add((UAP-Label '분석 모델' $true))
        $modelLabel=UAP-Label '';$modelLabel.Name='ArtCraftPlanModel'
        $switchProvider=UAP-Button '서비스·모델 변경…' 'ArtCraftPlanChangeProvider'
        $modelLabel.MaximumSize=[Drawing.Size]::new(175,0)
        $modelRow.Controls.Add($modelLabel);$modelRow.Controls.Add($switchProvider)
        $bottom.Controls.Add($modelRow)
        $bottom.Controls.Add((UAP-Label '이 연결과 모델은 이번 분석에만 적용합니다. PDF 추가 판독은 별도로 승인합니다.'))
        $cost=UAP-Label '';$bottom.Controls.Add($cost)
        $basis=UAP-Label '';$bottom.Controls.Add($basis)
        $paintQuote=ACQ-Bind $cost
        $estimate=${function:RCE-ReviewQuote}
        $fxNote=${function:AFX-Note}
        $labelProvider=${function:UAP-ProviderLabel}
        $optResolve=${function:AIO-Resolve};$optQuote=${function:AIO-Quote}
        $optNotice=${function:AIO-Notice};$optRefresh=${function:AIO-InlineRefresh}
        $chooseProvider=${function:UAP-SelectReviewProvider}
        $startChoice=if($run.PreselectedModel){[string]$run.PreselectedModel}elseif($Choices.Slug -ccontains $CurrentSlug){$CurrentSlug}else{[string]$Choices[0].Slug}
        $initial=@($Choices|Where-Object Slug -CEQ $startChoice)
        if($initial.Count -ne 1){throw '분석 모델을 확인하지 못했어요.'}
        $selectionState=[pscustomobject]@{
            Choice=[pscustomobject]@{Route=[string]$run.AiRoute;Mode=[string]$run.Route;Slug=$startChoice;ApiKeyIdentity=[string]$run.ApiKeyIdentity;Label=[string]$initial[0].Label;AiOptions=(& $optResolve ([string]$run.AiRoute) $startChoice $run.AiOptions -Initial)}
        }
        $sources=$run.Packet.Sources
        $bottom.Controls.Add((UAP-Label '모델 접근 권한은 실제 요청에서 확인합니다. 최종 판단은 근거 원문을 확인하세요.'))
        $errorLabel=UAP-Label '' $true
        $errorLabel.Name='ArtCraftPlanError';$errorLabel.ForeColor=[Drawing.Color]::Firebrick
        $bottom.Controls.Add($errorLabel);$errorLabel.Visible=$false
        $actions=[Windows.Forms.FlowLayoutPanel]::new();$actions.AutoSize=$true;$actions.WrapContents=$false
        $approve=UAP-Button $(if($run.Resume){'승인하고 AI 검토 재시도'}else{'승인하고 분석 시작'}) 'ArtCraftPlanApprove'
        Paint-Primary $approve
        $cancel=UAP-Button '취소' 'ArtCraftPlanCancel';$cancel.DialogResult='Cancel';$dlg.CancelButton=$cancel
        $actions.Controls.Add($approve);$actions.Controls.Add($cancel);$bottom.Controls.Add($actions)
        $optState=@{Ui=$null}
        $refreshEstimate={
            $selected=$selectionState.Choice
            $headLabel.Text='이번 분석  |  '+$stage+'  ·  '+(& $labelProvider $selected.Route)
            $modelLabel.Text=$selected.Label
            $opt=$selected.AiOptions
            & $optRefresh $optState.Ui $selected.Route $selected.Slug $opt -Initial
            $detail=& $optNotice $opt
            if($selected.Mode -ceq 'account'){
                $cost.Visible=$false
                $basis.Text='ChatGPT 계정의 Work·Codex 사용 한도를 적용합니다.'+$(if($detail){[Environment]::NewLine+$detail})
                $approve.Enabled=$true
            }else{
                $value=try{& $optQuote (& $estimate $selected.Route $selected.Slug $sources $stage ([bool]($run.Resume -or $opt.Effort -or $opt.Fast))) $opt}catch{$null}
                $cost.Visible=$true
                & $paintQuote $value $(if($value.Samples){'분석 예상 · 실측 참고'}else{'분석 예상 · 사용량 예시'})
                $basis.Text=if($value){
                    $(if($value.Samples){'유사 완료 분석 '+$value.Samples+'건 참고 · PDF 추가 판독 별도 · 청구 상한 아님'}else{'유사 완료 기록 부족 · 약 '+$value.Rounds+'회 가정 · PDF 추가 판독 별도 · 청구 상한 아님'})+$(if($fxNote){[Environment]::NewLine+(& $fxNote)})
                }else{'예상 요금을 확인할 수 있는 모델을 선택하세요.'}
                if($detail){$basis.Text+=[Environment]::NewLine+$detail}
                $approve.Enabled=[bool]$value
            }
        }.GetNewClosure()
        $switchProvider.Add_Click({
            try{
                $next=& $chooseProvider $dlg $selectionState.Choice.Route $selectionState.Choice.Slug
                if(!$next){return}
                $next|Add-Member NoteProperty AiOptions (& $optResolve $next.Route $next.Slug $selectionState.Choice.AiOptions -Initial) -Force
                $selectionState.Choice=$next
                $errorLabel.Visible=$false
                & $refreshEstimate
                $dlg.PerformLayout()
            }catch{$errorLabel.Text=$_.Exception.Message;$errorLabel.Visible=$true}
        }.GetNewClosure())
        $optState.Ui=AIO-InlineNew 'ArtCraftPlanAiOptions' ({
            param($next)
            $selectionState.Choice.AiOptions=$next
            & $refreshEstimate
            $dlg.PerformLayout()
        }.GetNewClosure())
        $modelRow.Controls.Add($optState.Ui.Panel)
        & $refreshEstimate
        $openPreset=${function:UAP-OpenPresetEditor}
        $paintRows=${function:UAP-ShowPlanRows}
        $readQuestions=${function:ARP-Questions}
        $preset.Add_Click({
            try{
                $next=& $openPreset $stage $dlg
                if(!$next){return}
                $questionsState.Profile=$next
                $questionsState.Items=@(& $readQuestions $stage $next)
                & $paintRows $rows $questionsState.Items $questionsState.Inline
                $hint.Text='프리셋을 저장하고 표시된 질문을 갱신했어요. 분석은 아직 시작하지 않았어요.'
                $errorLabel.Visible=$false
            }catch{$errorLabel.Text=$_.Exception.Message;$errorLabel.Visible=$true}
        }.GetNewClosure())
        $edit.Add_Click({
            $questionsState.Inline=$true
            foreach($r in $rows){$r.Title.Visible=$true;$r.Ask.Visible=$true;$r.Title.ReadOnly=$false;$r.Ask.ReadOnly=$false}
            $common.ReadOnly=$false;$reset.Visible=$true;$edit.Enabled=$false;$preset.Enabled=$false
            $hint.Text='이번 분석에만 적용됩니다. 제목과 질문을 모두 비우면 제외합니다.'
            [void]$rows[0].Ask.Focus()
        }.GetNewClosure())
        $reset.Add_Click({
            & $paintRows $rows $questionsState.Items $false
            foreach($r in $rows){$r.Title.ReadOnly=$true;$r.Ask.ReadOnly=$true}
            $questionsState.Inline=$false
            $common.Text=[string]$questionsState.Profile.Question;$common.ReadOnly=$true
            $edit.Enabled=$true;$preset.Enabled=$true;$reset.Visible=$false
            $hint.Text='프리셋은 저장되고, 이번 질문만 편집한 내용은 이번 분석에만 적용됩니다.' 
            $errorLabel.Visible=$false
        }.GetNewClosure())
        $makeDraft=${function:UAP-Draft}
        $approve.Add_Click({
            try{
                if(!$selectionState.Choice -or !$approve.Enabled){throw '연결과 분석 모델을 선택하세요.'}
                $plain=@(foreach($r in $rows){[pscustomobject]@{Title=$r.Title.Text;Ask=$r.Ask.Text}})
                $next=& $makeDraft $stage $questionsState.Profile $plain $common.Text
                $errorLabel.Visible=$false
                $dlg.Tag=[pscustomobject]@{Slug=[string]$selectionState.Choice.Slug;Selection=$selectionState.Choice;Profile=$next}
                $dlg.DialogResult=[Windows.Forms.DialogResult]::OK
            }catch{$errorLabel.Text=$_.Exception.Message;$errorLabel.Visible=$true}
        }.GetNewClosure())
        # Fit once after WinForms applies the actual font/DPI. The middle keeps its
        # scrollbar if the monitor cannot fit all questions with the footer.
        $dlg.Add_Shown({
            $dlg.PerformLayout()
            $work=[Windows.Forms.Screen]::FromControl($dlg).WorkingArea
            $chrome=$dlg.Height-$dlg.ClientSize.Height
            $preferred=$dlg.ClientSize.Height-$scroll.ClientSize.Height+$fields.Height+8
            $target=[Math]::Max($dlg.MinimumSize.Height-$chrome,[Math]::Min($preferred,$work.Height-$chrome-16))
            if($target -ne $dlg.ClientSize.Height){
                $dlg.ClientSize=[Drawing.Size]::new($dlg.ClientSize.Width,$target)
                $dlg.Top=[Math]::Max($work.Top,[Math]::Min($dlg.Top,$work.Bottom-$dlg.Height))
            }
        }.GetNewClosure())
        $dlg
    }catch{$dlg.Dispose();throw}
}
