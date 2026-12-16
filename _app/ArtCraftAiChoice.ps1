#Requires -Version 5.1
# One approved route per request. A work selection never mutates the settings defaults.
function AIC-UsesAccount([string]$Kind,$Context,[bool]$LegacyAccount){
    if($Kind -cin 'PlanLogin','PlanLogout','ReviewModels','ReviewAccount'){return $true}
    if($Kind -cin 'ReviewApi','ReviewApiModels','LawOcCheck','LocalReviewInventory'){return $false}
    if($Context -and $Context.PSObject.Properties['AiRoute'] -and $Context.AiRoute){
        if($Context.AiRoute -cnotin 'ChatGPTPlan','ApiKey','Gemini','Claude'){throw 'AI 연결 경로가 올바르지 않아요.'}
        return ($Context.AiRoute -ceq 'ChatGPTPlan')
    }
    $LegacyAccount
}
function AIC-ApiConfigured {
    try{[bool](Get-KeyValue $key.Text)}catch{$false}
}
function AIC-AssertReviewRoute($Run){
    if(!$Run -or $Run.Route -cnotin 'account','api-review'){throw '이번 분석에서 선택한 AI 연결을 확인하지 못했어요.'}
    if($Run.Route -ceq 'account'){
        if(!(Get-ArtCraftSiwcStatus).Connected){throw 'ChatGPT 계정 연결이 끊겼어요. 다시 연결한 뒤 분석을 시작하세요.'}
    }else{
        $next=if($Run.AiRoute -cin 'Gemini','Claude'){Get-ArtCraftKeyIdentity (MPU-Active $Run.AiRoute)}else{Get-ArtCraftKeyIdentity (Get-KeyValue $key.Text)}
        if(!$next -or !$Run.ApiKeyIdentity -or $next -cne $Run.ApiKeyIdentity){throw '선택한 API 키가 바뀌었어요. 분석을 다시 시작하세요.'}
    }
}
function New-ClaudeChatCache {
    $box=[Windows.Forms.ComboBox]::new()
    $box.Name='ArtCraftClaudeChatCache';$box.AccessibleName='이번 질문의 Claude 캐시'
    $box.DropDownStyle='DropDownList';$box.Width=142
    $box.Margin=[Windows.Forms.Padding]::new(5,5,3,3)
    $box.Items.AddRange([object[]]@('캐시 요청 안 함','Claude 캐시 5분','Claude 캐시 1시간'))
    $box.SelectedIndex=0
    $box
}
function New-ArtCraftAiChoiceDialog($Owner,[string]$Title,[string]$DefaultRoute,$Routes){
    $dlg=[Windows.Forms.Form]::new()
    try{
        $dlg.Name='ArtCraftAiRouteChoice';$dlg.Text=$Title
        $dlg.StartPosition='CenterParent';$dlg.FormBorderStyle='FixedDialog'
        $dlg.MaximizeBox=$false;$dlg.MinimizeBox=$false;$dlg.ShowInTaskbar=$false
        if($Owner){$dlg.Font=$Owner.Font}
        $dlg.AutoScaleMode='Font';$dlg.AutoSize=$true;$dlg.AutoSizeMode='GrowAndShrink'
        $grid=[Windows.Forms.TableLayoutPanel]::new()
        $grid.Dock='Fill';$grid.AutoSize=$true;$grid.AutoSizeMode='GrowAndShrink'
        $grid.Padding=[Windows.Forms.Padding]::new(15);$grid.ColumnCount=1
        $grid.MinimumSize=[Drawing.Size]::new(468,0)
        $dlg.Controls.Add($grid)
        $head=UAP-Label '이번 작업의 AI 연결' $true
        $grid.Controls.Add($head)
        $choice=[Windows.Forms.ComboBox]::new()
        $choice.Name='ArtCraftTaskAiRoute';$choice.AccessibleName='이번 작업의 AI 연결'
        $choice.DropDownStyle='DropDownList';$choice.Width=385;$choice.DisplayMember='Label'
        $choice.Items.AddRange([object[]]$Routes)
        $grid.Controls.Add($choice)
        $hint=UAP-Label ''
        $hint.MaximumSize=[Drawing.Size]::new(428,0)
        $grid.Controls.Add($hint)
        $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.AutoSize=$true
        $ok=UAP-Button '모델 선택으로 계속' 'ArtCraftTaskAiApprove'
        Paint-Primary $ok
        $cancel=UAP-Button '취소' 'ArtCraftTaskAiCancel';$cancel.DialogResult='Cancel'
        $dlg.CancelButton=$cancel;$dlg.AcceptButton=$ok
        $buttons.Controls.AddRange(@($ok,$cancel));$grid.Controls.Add($buttons)
        MPU-Wire $choice
        $choice.Margin=[Windows.Forms.Padding]::new(0,6,0,10)
        $refresh={
            $ok.Enabled=[bool]$choice.SelectedItem.Ready
            $hint.Text=if($ok.Enabled){$choice.SelectedItem.Note+' · 이번 분석에만 적용됩니다.'}else{'설정 → 계정·API에서 등록한 연결을 선택하세요.'}
        }.GetNewClosure()
        $choice.Add_SelectedIndexChanged($refresh)
        for($i=0;$i -lt $Routes.Count;$i++){if($Routes[$i].Value -ceq $DefaultRoute -and $Routes[$i].Ready){$choice.SelectedIndex=$i;break}}
        & $refresh
        $ok.Add_Click({
            if(!$choice.SelectedItem.Ready){return}
            $dlg.Tag=[pscustomobject]@{Route=[string]$choice.SelectedItem.Value;Slug=''}
            $dlg.DialogResult=[Windows.Forms.DialogResult]::OK
        }.GetNewClosure())
        $dlg
    }catch{$dlg.Dispose();throw}
}
function AIC-Routes([switch]$Cached){
    $accountReady=$false
    if($Cached -and $script:mpUi){$accountReady=$script:mpUi.Connected}
    else{try{$accountReady=[bool](Get-ArtCraftSiwcStatus).Connected}catch{}}
    $apiReady=AIC-ApiConfigured
    $accountChoices=@(foreach($entry in $accountModel.Items){
        if(Test-ArtCraftVisibleOpenAiModel ([string]$entry.Slug)){
            [pscustomobject]@{Slug=[string]$entry.Slug;Label=[string]$entry.Label}
        }
    })
    # The account ComboBox is cleared and repopulated during catalog refresh.
    # Keep the current connected route usable while its display list is unavailable;
    # these local defaults are deliberately not marked as server-verified models.
    if($accountReady -and !$accountChoices.Count){
        $saved=if($script:appConfig){[string]$script:appConfig.AccountModel}else{''}
        if(Test-ArtCraftLegacySol $saved){$saved='gpt-6.2-sol'}
        $accountChoices=@(foreach($id in @($saved)+@(Get-ArtCraftStarterModels)|Where-Object {Test-ArtCraftVisibleOpenAiModel $_}|Select-Object -Unique){
            [pscustomobject]@{Slug=$id;Label=(Format-ArtCraftSolModel $id $id)+' · 접근 미확인'}
        })
    }
    $accountDefault=[string]$accountModel.SelectedItem.Slug
    if($accountChoices.Count -and $accountChoices.Slug -cnotcontains $accountDefault){$accountDefault=[string]$accountChoices[0].Slug}
    $manual=MP-ManualModels
    $apiDefault=$model.Text.Trim()
    $apiIds=@(@($apiDefault)+@($model.Items)+@($manual.ApiKey)|Where-Object {Test-ArtCraftVisibleOpenAiModel $_}|Select-Object -Unique)
    $apiChoices=@(foreach($item in $apiIds){[pscustomobject]@{Slug=[string]$item;Label=if($item -ceq $manual.ApiKey){(Format-ArtCraftSolModel $item $item)+' · 수동 등록'}else{Format-ArtCraftSolModel $item $item}}})
    $apiAstra=Get-ArtCraftLatest6Model @($model.Items) astra
    if($apiAstra){foreach($entry in $apiChoices){if($entry.Slug -ceq $apiAstra){$entry.Label+=' (권장)'}}}
    $routes=@(
        [pscustomobject]@{Value='ChatGPTPlan';Label='ChatGPT 계정';Ready=$accountReady;Models=$accountChoices;
          Default=$accountDefault;Unavailable='설정 → 계정·API에서 ChatGPT 계정을 먼저 연결하세요.';Note='계정의 Work·Codex 한도를 사용합니다.'}
        [pscustomobject]@{Value='ApiKey';Label='OpenAI API';Ready=$apiReady;Models=$apiChoices;
          Default=$apiDefault;Unavailable='설정 → 계정·API에서 OpenAI API 키를 입력하세요.';Note='OpenAI API로 요청합니다.'}
        foreach($vendor in 'Gemini','Claude'){
            $ready=[bool](MPU-Active $vendor)
            $ids=@(@(MP-Models $vendor)+@($manual[$vendor])|Where-Object {$_}|Select-Object -Unique)
            $items=@(foreach($slug in $ids){[pscustomobject]@{Slug=$slug;Label=if($slug -ceq $manual[$vendor]){$slug+' · 수동 등록'}else{$slug}}})
            [pscustomobject]@{Value=$vendor;Label="$vendor API";Ready=$ready;Models=$items;Default=$script:mpUi.Rows[$vendor].Model.Text
                Unavailable="설정 → 계정·API에서 $vendor 키를 확인하세요.";Note="$vendor API로 요청합니다."}
        }
    )
    $routes
}
function Show-ArtCraftAiChoice($Owner,[string]$Title){
    if(!$Owner){$Owner=$f}
    $routes=@(AIC-Routes)
    $route=if($script:mpUi){$script:mpUi.Desired}elseif($provider.SelectedIndex -eq 1){'ApiKey'}else{'ChatGPTPlan'}
    $dlg=New-ArtCraftAiChoiceDialog $Owner $Title $route $routes
    try{
        if($dlg.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK){return $dlg.Tag}
    }finally{$dlg.Dispose()}
}
