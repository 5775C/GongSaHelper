#Requires -Version 5.1
. (Join-Path $PSScriptRoot ArtCraftToolsGrouping.ps1)
. (Join-Path $PSScriptRoot ArtCraftAccountLayout.ps1)
function MR-Enabled { [bool]($script:artShell -and $script:projectUiEnabled -and !$QuestionFirstSmoke) }
function MR-Title($Stack,[string]$Title,[string]$Text=''){
    $h=[Windows.Forms.Label]::new()
    $h.AutoSize=$true;$h.Text=$Title;$h.Margin=[Windows.Forms.Padding]::new(3,9,3,4)
    $h.Font=[Drawing.Font]::new($f.Font.FontFamily,15,[Drawing.FontStyle]::Bold)
    $h.ForeColor=[Drawing.Color]::FromArgb(32,61,92)
    $Stack.Controls.Add($h)
    if($Text){Add-Label $Stack $Text}
}
function MR-NewSettingsPanel([string]$Key){
    $stack=[Windows.Forms.FlowLayoutPanel]::new()
    $stack.Name='ArtCraftSettings'+$Key;$stack.Dock='Fill';$stack.AutoScroll=$true
    $stack.Padding=[Windows.Forms.Padding]::new(16,11,16,8)
    $stack.FlowDirection='TopDown';$stack.WrapContents=$false;$stack.Visible=$false
    $stack.Add_SizeChanged({param($sender,$eventArgs);Resize-AppStack $sender})
    $script:mrSettingsHost.Controls.Add($stack)
    $script:mrSettings[$Key]=$stack
    return ,$stack
}
function MR-Place($Stack,$Controls){
    foreach($c in @($Controls)){if($c -and $c -is [Windows.Forms.Control]){$Stack.Controls.Add($c)}}
}
function MR-ActionRow($Stack,$Controls){
    $row=[Windows.Forms.FlowLayoutPanel]::new()
    $row.AutoSize=$true;$row.AutoSizeMode='GrowAndShrink';$row.FlowDirection='LeftToRight'
    $row.WrapContents=$true;$row.Margin=[Windows.Forms.Padding]::new(0,4,0,5)
    $Stack.Controls.Add($row)
    MR-Place $row $Controls
    return ,$row
}
function MR-ShowSettings([string]$Key=''){
    if(!$script:mrSettings){$tabs.SelectedTab=$settingsPage;return}
    if(!$Key){$Key=$script:mrSettingKey}
    $showLaw=$Key -ceq 'Law'
    if($showLaw){$Key='Account'}elseif($Key -cin 'Prep','Advanced'){$Key='Prompt'}
    if(!$script:mrSettings.ContainsKey($Key)){$Key='Account'}
    if($script:mrSettingKey -ne $Key){$settingsStatus.Text=''}
    $script:mrSettingKey=$Key
    $settingsStatus.TextAlign=if($Key -ceq 'Account'){'MiddleRight'}else{'MiddleLeft'}
    $settingsStatus.ForeColor=MAC-ResultColor 'pending'
    foreach($k in $script:mrSettings.Keys){$script:mrSettings[$k].Visible=($k -eq $Key)}
    $panel=$script:mrSettings[$Key];$panel.BringToFront()
    $tabs.SelectedTab=$settingsPage
    if($Key -eq 'Account'){MAC-Header;MAC-Reflow $script:mpUi.Body;MPU-Refresh -CheckAccount}else{Resize-AppStack $panel}
    if($showLaw){MAC-ScrollLaw $panel}
    foreach($k in $script:mrSettingActions.Keys){$script:mrSettingActions[$k].Checked=($k -eq $Key)}
}
function MR-OpenApiKeyGuide {
    try{Start-Process -FilePath 'https://help.openai.com/ko-kr/articles/4936850-where-do-i-find-my-openai-api-key' -ErrorAction Stop}
    catch{$settingsStatus.Text='공식 안내를 열지 못했어요. 기본 브라우저 설정을 확인해 주세요.'}
}
function MR-NewApiGuideLink {
    $link=[Windows.Forms.LinkLabel]::new()
    $link.Name='ArtCraftApiKeyHelp';$link.Text='API 키 발급 안내 (한국어)'
    $link.AccessibleName=$link.Text;$link.AutoSize=$true;$link.TabStop=$true;$link.Anchor='Left'
    Add-ArtCraftWindowAction $link ({MR-OpenApiKeyGuide})
    $link
}
function MR-SettingsLayout {
    if(!(MR-Enabled)){return}
    $all=@($settings.Controls)
    $named=@{}
    foreach($c in $all){if($c -is [Windows.Forms.Label]){$named[$c.Text]=$c}}
    $script:mrSettings=@{}
    $script:mrSettingKey='Account'
    $script:mrSettingActions=@{}
    $script:mrSettingsHost=[Windows.Forms.Panel]::new();$script:mrSettingsHost.Dock='Fill';$script:mrSettingsHost.Name='ArtCraftSettingsSections'
    $footer=[Windows.Forms.TableLayoutPanel]::new();$footer.Dock='Bottom';$footer.Height=46;$footer.Padding=[Windows.Forms.Padding]::new(10,4,8,0)
    $footer.ColumnCount=2
    [void]$footer.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$footer.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',110))
    $seqStatus=[string]$settingsStatus.Text;$settingsStatus.Text=''
    $settingsStatus.AutoSize=$false;$settingsStatus.MaximumSize=[Drawing.Size]::Empty;$settingsStatus.Dock='Fill';$settingsStatus.TextAlign='MiddleLeft';$settingsStatus.AutoEllipsis=$true
    $settingsStatus.Name='ArtCraftSettingsSharedStatus'
    $save.Dock='Fill';$save.Text='저장';$save.Name='ArtCraftSettingsSave';Paint-Primary $save
    $footer.Controls.Add($settingsStatus,0,0);$footer.Controls.Add($save,1,0)
    $settings.Visible=$false
    $settingsPage.Controls.Add($script:mrSettingsHost);$settingsPage.Controls.Add($footer)
    $account=[Windows.Forms.Panel]::new();$account.Name='ArtCraftSettingsAccount'
    $account.Visible=$false;$account.Dock='Fill';$script:mrSettingsHost.Controls.Add($account)
    $script:mrSettings['Account']=$account
    $connectPlan.Text='ChatGPT 연결…'
    $cancelPlan.Text='로그인 취소'
    $loginProbe.Text='로컬 연결 확인'
    $disconnectPlan.Text='로그아웃'
    $accountLoadModels.Text='모델 목록'
    $apiTestConnection.Text='OpenAI 연결 확인·저장'
    $lawTestButton.Text='법제처 연결 확인·저장'
    $apiGuide=MR-NewApiGuideLink
    MAC-Settings $account @{
        Connect=$connectPlan;Cancel=$cancelPlan;Probe=$loginProbe;Trace=$loginTrace;Disconnect=$disconnectPlan
        AccountModel=$accountModel;AccountModels=$accountLoadModels;Key=$key;Remember=$rememberApiKey
        ApiGuide=$apiGuide;ApiTest=$apiTestConnection;ApiModel=$model;LawOc=$lawOc;LawTest=$lawTestButton
    } $seqStatus
    $promptPage=MR-NewSettingsPanel Prompt
    MR-Title $promptPage '프롬프트'
    MR-Title $promptPage '답변 설정' '일반 채팅 답변에 적용합니다. 아래 전처리 질문과는 별개입니다.'
    MR-Place $promptPage @($keepReview,$named['답변 프롬프트'],$prompt,
      $named['사전지식 (입력되어 있으면 질문에 포함, 파일에는 저장하지 않음)'],$notes)
    ARP-SettingsUI $promptPage
    $display=MR-NewSettingsPanel Display
    MR-Title $display '화면'
    MR-Title $display '답변 글꼴' '채팅의 답변 본문에 적용합니다.'
    $script:acAnswerAppearance=AF-Settings $display $script:appConfig
    MR-Title $display '창 배치 및 도면 이동'
    MR-Place $display @($zonesButton,$named['도면 바로가기 링크 실행 시 확대 비율 (%)'],$cadLinkZoom)
    Add-Label $display '기본값은 15%입니다. 숫자가 낮을수록 찾은 위치 주변을 넓게 표시합니다.' 
    $files=MR-NewSettingsPanel Tools
    MR-Title $files '파일·도구'
    $toolsUI=MRG-ToolsLayout $files $script:appConfig $named @{
        Data=$dataFolder;Work=$workingFolder;Poppler=$pdfFolder
        CadExe=$cadExecutable;Port=$portField;Token=$cadTokenFolder;CadConfig=$cadConfigFolder;BindOpen=$qfBind
    }
    $script:cadViewerSettings=$toolsUI.Cad
    $script:pdfViewerSettings=$toolsUI.PdfViewer
    $script:pdfExtractSettings=$toolsUI.PdfExtract
    MR-Title $files '추가 도구'
    $help=Add-Button $files 'CADCraft 사용법';$help.Add_Click({try{Open-CadCraftKnowledgeWindow}catch{Set-Status $_.Exception.Message}})
    Add-Label $files '도면 바로가기는 확인한 작업 사본에서 해당 위치를 엽니다.'
    $export=Add-Button $files 'Work로 내보내기…'
    $export.Name='ArtCraftWorkExport';$export.Add_Click({Open-ArtCraftWorkExport})
    $account.Visible=$true
}
function MR-PaintAttachmentIcon($G,[string]$Kind,[int]$X,[int]$Y,[int]$Size){
    $state=$G.Save()
    $pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(54,103,152),1.55)
    try{
        $G.SmoothingMode='AntiAlias';$pen.StartCap='Round';$pen.EndCap='Round';$pen.LineJoin='Round'
        $G.TranslateTransform([single]$X,[single]$Y);$scale=[single]($Size/20.0);$G.ScaleTransform($scale,$scale)
        switch($Kind){
            'File' {
                $G.DrawLines($pen,[Drawing.Point[]]@([Drawing.Point]::new(9,2),[Drawing.Point]::new(4,2),[Drawing.Point]::new(4,18),[Drawing.Point]::new(16,18),[Drawing.Point]::new(16,7),[Drawing.Point]::new(11,2),[Drawing.Point]::new(11,7),[Drawing.Point]::new(16,7)))
                $G.DrawLine($pen,7,12,13,12);$G.DrawLine($pen,10,9,10,15)
            }
            'Folder' {
                $G.DrawLines($pen,[Drawing.Point[]]@([Drawing.Point]::new(2,16),[Drawing.Point]::new(2,4),[Drawing.Point]::new(8,4),[Drawing.Point]::new(10,6),[Drawing.Point]::new(17,6),[Drawing.Point]::new(17,9)))
                $G.DrawPolygon($pen,[Drawing.Point[]]@([Drawing.Point]::new(2,17),[Drawing.Point]::new(6,9),[Drawing.Point]::new(19,9),[Drawing.Point]::new(16,17)))
            }
            'Exclude' {
                $G.DrawEllipse($pen,2,2,16,16);$G.DrawLine($pen,6,10,14,10)
            }
            'Archive' {
                $G.DrawRectangle($pen,2,3,16,5);$G.DrawRectangle($pen,3,8,14,9);$G.DrawLine($pen,8,11,12,11)
            }
            'Private' {
                $G.DrawRectangle($pen,4,8,12,10);$G.DrawArc($pen,7,3,6,9,180,180)
                $G.DrawEllipse($pen,9,11,2,2);$G.DrawLine($pen,10,13,10,15)
            }
            'Drop' {
                $G.DrawLines($pen,[Drawing.Point[]]@([Drawing.Point]::new(2,11),[Drawing.Point]::new(2,17),[Drawing.Point]::new(18,17),[Drawing.Point]::new(18,11)))
                $G.DrawLine($pen,10,2,10,12);$G.DrawLine($pen,6,8,10,12);$G.DrawLine($pen,14,8,10,12)
            }
        }
    }finally{$G.Restore($state);$pen.Dispose()}
}
function MR-SetAttachmentIcon($Button,[string]$Kind){
    $bmp=[Drawing.Bitmap]::new(20,20)
    $g=[Drawing.Graphics]::FromImage($bmp)
    try{MR-PaintAttachmentIcon $g $Kind 0 0 20}finally{$g.Dispose()}
    $Button.Image=$bmp;$Button.TextImageRelation='ImageBeforeText'
    $Button.AccessibleName=$Button.Text
    $Button.Add_Disposed({param($sender,$eventArgs) if($sender.Image){$sender.Image.Dispose()}})
}
function MR-UpdateAttachmentEmpty {
    $zone=$script:artAttachmentEmpty
    if(!$zone -or $zone.IsDisposed){return}
    $empty=$docList.Items.Count -eq 0
    $zone.Visible=$empty;$docList.Visible=!$empty
}
function MR-NewAttachmentEmpty($Stack,$List){
    $zone=[Windows.Forms.Panel]::new()
    $zone.Name='ArtCraftAttachmentDropZone';$zone.Cursor=[Windows.Forms.Cursors]::Hand
    $zone.AccessibleName='파일이나 폴더를 여기에 끌어다 놓으세요'
    $zone.BackColor=[Drawing.Color]::FromArgb(244,249,255)
    $zone.Size=$List.Size;$zone.AllowDrop=$true
    $Stack.Controls.Add($zone);$Stack.Controls.SetChildIndex($zone,$Stack.Controls.GetChildIndex($List))
    $zone.Add_SizeChanged({param($sender,$e) $sender.Invalidate()})
    $zone.Add_Paint({param($sender,$e)
        $g=$e.Graphics;$w=$sender.ClientSize.Width;$h=$sender.ClientSize.Height
        if($w -lt 40 -or $h -lt 80){return}
        $pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(145,177,212),1)
        try{$pen.DashStyle='Dash';$g.DrawRectangle($pen,5,5,$w-11,$h-11)}finally{$pen.Dispose()}
        $size=[Math]::Max(36,[Math]::Min(56,$sender.Font.Height*3))
        $top=[Math]::Max(8,[int](($h-$size-$sender.Font.Height*4)/2))
        MR-PaintAttachmentIcon $g 'Drop' ([int](($w-$size)/2)) $top $size
        $rect=[Drawing.Rectangle]::new(14,($top+$size+5),($w-28),[int]($sender.Font.Height*2.5))
        $flags=[Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::NoPrefix
        $font=[Drawing.Font]::new($sender.Font,[Drawing.FontStyle]::Bold)
        try{[Windows.Forms.TextRenderer]::DrawText($g,$sender.AccessibleName,$font,$rect,[Drawing.Color]::FromArgb(31,61,92),$flags)}finally{$font.Dispose()}
        $hint=[Drawing.Rectangle]::new(14,$rect.Bottom,($w-28),[int]($sender.Font.Height*2.5))
        [Windows.Forms.TextRenderer]::DrawText($g,'또는 파일 첨부 / 폴더 첨부를 눌러 불러오세요.',$sender.Font,$hint,[Drawing.Color]::FromArgb(79,102,131),$flags)
    })
    $zone.Add_Click({Show-ArtCraftAttachmentPicker})
    $zone.Add_DragEnter($artIntakeDragEffect);$zone.Add_DragOver($artIntakeDragEffect)
    $zone.Add_DragDrop({param($sender,$ev) if($ev.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)){Start-ArtCraftIntakeUI ([string[]]$ev.Data.GetData([Windows.Forms.DataFormats]::FileDrop))}})
    $script:artAttachmentEmpty=$zone
    MR-UpdateAttachmentEmpty
}
function MR-OrganizePages {
    if(!(MR-Enabled)){return}
    foreach($c in $addLaw,$goAsk,$openProjectHome,$cadHelp,$regAdd){$c.Visible=$false}
    $docActions.Controls.Remove($prepareReview)
    $docActions.Height=40;$docActions.MaximumSize=[Drawing.Size]::new([Math]::Max(260,$docsTab.ClientSize.Width-42),0);$docActions.AutoSize=$true;$docActions.AutoSizeMode='GrowAndShrink';$docActions.WrapContents=$true
    $docsPage.Text='자료'
    # Keep legacy controls for old smoke/workflow paths, but do not expose another visible drawing page.
    if($resourceTabs.TabPages.Contains($cadPage)){$resourceTabs.TabPages.Remove($cadPage)}
    $intro.Text='공사 자료'
    $addDocs.Text='파일 첨부';MR-SetAttachmentIcon $addDocs File
    $addDocs.BackColor=[Drawing.Color]::White;$addDocs.ForeColor=[Drawing.Color]::FromArgb(31,61,92)
    $addDocs.FlatAppearance.BorderSize=1
    $docList.Height=212
    $cases.Visible=$false
    $docStatus.Text=''
    $docsTab.Controls.SetChildIndex($docList,$docsTab.Controls.GetChildIndex($cases)+1)
    UR-Init
    $addFolder=Add-Button $docActions '폴더 첨부';MR-SetAttachmentIcon $addFolder Folder
    $addFolder.Add_Click({
        if($script:job -or $script:agentRun -or $script:urRun){return}
        $dlg=[Windows.Forms.FolderBrowserDialog]::new()
        try{
            $dlg.Description='자료를 가져올 폴더를 선택하세요';$dlg.ShowNewFolderButton=$false
            if($dlg.ShowDialog($f) -eq [Windows.Forms.DialogResult]::OK){Start-ArtCraftIntakeUI @($dlg.SelectedPath)}
        }finally{$dlg.Dispose()}
    })
    $beforeImport=[Windows.Forms.Button]::new();$beforeImport.Text='첨부 전 민감 지정…';$beforeImport.AutoSize=$true
    $beforeImport.Add_Click({Show-ArtCraftAttachmentPicker -BeforeImport})
    $local=Add-Button $docActions '민감자료 보관함 열기';MR-SetAttachmentIcon $local Private
    $removeAttachment.Text='선택 파일 제외';MR-SetAttachmentIcon $removeAttachment Exclude
    $openFolder.Text='첨부 보관함 경로 열기';MR-SetAttachmentIcon $openFolder Archive
    MR-Place $docActions @($addDocs,$addFolder,$removeAttachment,$openFolder,$local)
    foreach($part in @($addDocs,$addFolder,$removeAttachment,$openFolder,$local)){
        $docActions.Controls.SetChildIndex($part,$docActions.Controls.Count-1)
    }
    MR-NewAttachmentEmpty $docsTab $docList
    $local.Add_Click({
        try{
            $vault=PV-Root $script:managedProject
            AP-EnsureDir $vault
            Invoke-Item -LiteralPath $vault -ErrorAction Stop
        }catch{[void][Windows.Forms.MessageBox]::Show($f,'공사를 열고 로컬 보관함 경로를 확인해 주세요.')}
    })
    $more=Add-Button $docsTab '자료 도구 펼치기'
    $details=@($docsTab.Controls|Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -in '선택한 파일 분류·설명 (필요할 때만 변경)','근거 미리보기'})
    $rest=[Windows.Forms.FlowLayoutPanel]::new();$rest.Height=40;$rest.WrapContents=$true
    $docsTab.Controls.Add($rest)
    $qfPreview.Text='현재 질문의 근거 찾기';$semantic.Text='유사어 찾기'
    $descSave.Text='분류·설명 저장'
    $dline.Height=37;$pline.Height=39
    MR-Place $rest @($descSave,$docTags,$qfPreview,$semantic,$importReview,$beforeImport)
    $details+=@($docRole,$docDescription,$rest,$dline,$pline)
    $details=@($details|Where-Object {$_})
    $more.Tag=[pscustomobject]@{Open=$false;Controls=$details}
    $details|ForEach-Object {$_.Visible=$false}
    $docsTab.Controls.SetChildIndex($more,$docsTab.Controls.GetChildIndex($docStatus)+1)
    $more.Add_Click({
        param($sender,$eventArgs)
        $sender.Tag.Open=!$sender.Tag.Open
        $sender.Text=if($sender.Tag.Open){'자료 도구 접기'}else{'자료 도구 펼치기'}
        foreach($ctrl in $sender.Tag.Controls){$ctrl.Visible=$sender.Tag.Open}
    })
    Resize-AppStack $docsTab
    if($SmokeTest){$actions.Controls.AddRange(@($workMode,$includeSpot))}
    $keepReview.Visible=$true
    $actions.WrapContents=$true
}
function MR-ShowPrep {
    Open-ArtCraftResources Docs
}
function MR-SyncRibbon {
    if(!$script:arMenu -or !(MR-Enabled)){return}
    $group=switch -Exact ($tabs.SelectedTab.Name){
        'ArtCraftProjectPage' {'Home';break}
        'ArtCraftChatPage' {'Chat';break}
        'ArtCraftSettingsPage' {'Settings';break}
        'ArtCraftDrawingTools' {'Files';break}
        'ArtCraftDatabasePage' {'Files';break}
        'ArtCraftSpecTreePage' {'Analysis';break}
        'ArtCraftInfoHelp' {'Info';break}
        'ArtCraftInfoAbout' {'Info';break}
        'ArtCraftInfoLicense' {'Info';break}
        'ArtCraftResourcesPage' {'Files';break}
        default {'Home'}
    }
    $script:artShell.SelectGroup($group)
}
function MR-WindowAction([string]$Name,[scriptblock]$Action){
    $item=[Windows.Forms.ToolStripMenuItem]::new($Name)
    $item.Add_Click($Action)
    $item
}
function MR-AddWindowCommands($Menu){
    if(!(MR-Enabled)){return}
    if($Menu.DropDownItems.Count){[void]$Menu.DropDownItems.Add([Windows.Forms.ToolStripSeparator]::new())}
    [void]$Menu.DropDownItems.Add((MR-WindowAction '저장한 배치 적용' {
        try{
            $saved=AZ-ReadPrefs
            if(!$saved){MR-ShowSettings Display;Show-ArtCraftZonesEditor;return}
            Set-Status (AZ-Apply @($saved.Rows) ([bool]$saved.HideChrome) (AZ-RequestOnOpen $saved))
        }catch{[void][Windows.Forms.MessageBox]::Show($f,$_.Exception.Message,'창 배치','OK','Information')}
    }))
    $clear=MR-WindowAction '배치 해제' {AZ-Clear}
    $clear.Enabled=[bool]($script:azActive -or (AZ-GetOpenZones))
    [void]$Menu.DropDownItems.Add($clear)
    [void]$Menu.DropDownItems.Add((MR-WindowAction '전체 화면 (F11)' {$script:artShell.ToggleFullView()}))
    [void]$Menu.DropDownItems.Add((MR-WindowAction '현재 모니터에 맞추기' {$script:artShell.FitCurrentWorkArea()}))
}
function MR-HomeColumns($Container,$Grid,$LeftControls,$RightControls){
    if(!(MR-Enabled)){return}
    $hostGrid=[Windows.Forms.TableLayoutPanel]::new()
    $hostGrid.Dock='Top';$hostGrid.AutoSize=$true;$hostGrid.AutoSizeMode='GrowAndShrink'
    $hostGrid.ColumnCount=2;$hostGrid.RowCount=2
    [void]$hostGrid.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',55))
    [void]$hostGrid.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',45))
    $Container.Controls.Add($hostGrid)
    $panels=@(foreach($group in @(@{Items=$LeftControls},@{Items=$RightControls})){
        $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Top';$g.AutoSize=$true;$g.AutoSizeMode='GrowAndShrink';$g.ColumnCount=1
        foreach($c in @($group.Items)){
            if(!$c){continue}
            [void]$g.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
            $g.Controls.Add($c,0,$g.RowCount);$g.RowCount++
        }
        $g
    })
    if($panels.Count -ne 2){throw '공사 홈 영역을 만들지 못했습니다.'}
    $hostGrid.Controls.Add($panels[0],0,0);$hostGrid.Controls.Add($panels[1],1,0)
    $Container.Controls.Remove($Grid);$Grid.Dispose()
    $Container.Tag=[pscustomobject]@{Root=$hostGrid;Left=$panels[0];Right=$panels[1];Wide=$true}
    $Container.Add_SizeChanged({param($sender,$eventArgs)
        $s=$sender.Tag;if(!$s){return}
        $t=($sender.ClientSize.Width -ge 860)
        if($t -eq $s.Wide){return}
        $s.Wide=$t;$s.Root.SuspendLayout()
        try{
            if($t){
                $s.Root.SetColumnSpan($s.Left,1)
                $s.Root.SetColumnSpan($s.Right,1)
                $s.Root.SetCellPosition($s.Right,[Windows.Forms.TableLayoutPanelCellPosition]::new(1,0))
                $s.Right.Padding=[Windows.Forms.Padding]::new(14,0,0,0)
            }else{
                $s.Root.SetCellPosition($s.Right,[Windows.Forms.TableLayoutPanelCellPosition]::new(0,1))
                $s.Root.SetColumnSpan($s.Left,2)
                $s.Root.SetColumnSpan($s.Right,2)
                $s.Right.Padding=[Windows.Forms.Padding]::new(0,12,0,0)
            }
        }finally{$s.Root.ResumeLayout()}
    })
}
function MR-CadWindow {
    try{AZ-CadTarget -WindowOnly}catch{return}
}
function MR-ActivateCadWindow {
    try {
        AZ-PlaceOnOpenCad
        $t=AZ-CadTarget -WindowOnly
        if([ArtCraftCadDock]::RaiseVerified($t.Port,$t.Exe,$t.Handle)){return}
        if($t.Controlled){$null=Invoke-Craft $t.Port FocusWindow}
    }catch{[void][Windows.Forms.MessageBox]::Show($f,'선택한 CAD 뷰어 창을 찾지 못했어요. 실행 중인지 확인하세요.','CAD 뷰어','OK','Information')}
}
function MR-IsRegisteredPdfDrawing($Doc) {
    if(!$Doc -or $Doc.Ext -cne '.pdf' -or $Doc.VerifiedLaw){return $false}
    $tags=if($script:managedProject -and $script:managedProject.Case -ceq $Doc.Case){Get-ArtCraftIntakeTagMap $script:managedProject}
    (Get-ArtCraftPdfZoneRole $Doc $tags) -ceq 'Cad'
}
function MR-OpenPdfDrawingItem($Doc,[int]$Page,[string]$Term){
    $originalError='';$previewError='';$original=$null
    try{$original=Open-ArtCraftExternalPdf $script:root $Doc $Page -PreferSumatra -WithPreview}
    catch{$originalError=$_.Exception.Message}
    try{
        if(!(EP-PdfBackend $script:appDir).Ready){throw 'PDFium을 사용할 수 없어요.'}
        Open-ArtCraftPdfEvidencePopup $Doc $Page $Term -PreferSumatra -DrawingPair
    }catch{$previewError=$_.Exception.Message}
    if($originalError -and $previewError){throw ('원본과 강조 미리보기를 열지 못했어요. '+$originalError+' '+$previewError)}
    if($originalError){Set-Status ('미리보기만 열었어요. SumatraPDF: '+$originalError)}
    elseif($previewError){Set-Status ('SumatraPDF 원본만 열었어요. 미리보기: '+$previewError)}
    elseif($original.Message){Set-Status ($original.Message+' PDFium 미리보기도 열었어요.')}
}
function MR-OpenRegisteredOriginal($Doc,[int]$Page=0,[string[]]$HighlightText=$null,[switch]$SpecificPdfItem){
    if(!$Doc -or $Doc.Case -cne (Current-Case)){throw '현재 공사에 등록된 자료를 다시 선택하세요.'}
    if($Doc.Ext -ceq '.pdf' -or ($Page -gt 0 -and (HPAR-IsHancom $Doc))){
        $term=if($Page -gt 0){
            $HighlightText|ForEach-Object {if($_){$_.Trim()}}|Where-Object {$_ -and $_.Length -le 100 -and $_ -notmatch '[\p{Cc}]'}|Select-Object -First 1
        }
        if($Page -gt 0 -and $Doc.Id -and ($term -or $SpecificPdfItem) -and (MR-IsRegisteredPdfDrawing $Doc)){
            MR-OpenPdfDrawingItem $Doc $Page ([string]$term)
            return
        }
        if($term -and $Doc.Id -and (EP-PdfBackend $script:appDir).Ready){Open-ArtCraftPdfEvidencePopup $Doc $Page ([string]$term);return}
        $x=Open-ArtCraftExternalPdf $script:root $Doc $Page $HighlightText
        if($x.Message){Set-Status $x.Message}
        return
    }
    if([string]$Doc.Ext -cnotin '.md','.txt','.csv','.json','.xlsx','.docx','.hwpx','.hwp','.png','.jpg','.jpeg'){throw '이 형식은 원본 앱으로 열 수 없어요.'}
    $path=E-OriginalPath $script:root $Doc
    if($Doc.Ext -ceq '.xlsx'){
        $artCraftExcelTrace=New-ArtCraftExcelTrace 'DOCUMENT_OPEN'
        $result=Open-ArtCraftExcelOriginal ([pscustomobject]@{Doc=$Doc;Raw=$path;OpenOnly=$true})
        Set-Status (Show-ArtCraftExcelLocationStatus $result)
        Show-ArtCraftExcelProtectionNotice $result $Doc
        return
    }
    Invoke-Item -LiteralPath $path -ErrorAction Stop
}

function MR-StartCad {
    $view=CVX-Current
    if(!$view){throw '설정 → 파일·도구에서 CAD 뷰어를 선택하고 앱을 다시 열어주세요.'}
    if($view.Kind -ceq 'Custom'){CVX-StartCustom $view.Path}else{CVX-EnsureCraft}
}

$script:mrPdfPendingById=@{}
function MR-PdfDrawingPairBounds($Zones=(AZ-GetOpenZones)) {
    if(!$Zones){return}
    $cad=$Zones['Cad'];$e=$Zones['Evidence']
    if(!$cad -or ($e -and !$cad.IntersectsWith($e))){return [pscustomobject]@{Cad=$cad;Preview=$e}}
    # A single-screen preset has no evidence zone. Split only the CAD slot,
    # never take the assistant's or chat's rectangle.
    if($cad.Width -ge 880 -and $cad.Height -ge 300){
        $w=[int][Math]::Min([Math]::Floor($cad.Width*.67),$cad.Width-320)
        return [pscustomobject]@{
            Cad=[Drawing.Rectangle]::new($cad.X,$cad.Y,$w,$cad.Height)
            Preview=[Drawing.Rectangle]::new($cad.X+$w,$cad.Y,$cad.Width-$w,$cad.Height)
        }
    }
    if($cad.Height -ge 600 -and $cad.Width -ge 320){
        $h=[int][Math]::Min([Math]::Floor($cad.Height*.65),$cad.Height-300)
        return [pscustomobject]@{
            Cad=[Drawing.Rectangle]::new($cad.X,$cad.Y,$cad.Width,$h)
            Preview=[Drawing.Rectangle]::new($cad.X,$cad.Y+$h,$cad.Width,$cad.Height-$h)
        }
    }
    [pscustomobject]@{Cad=$cad;Preview=$null}
}
function MR-PlacePdfPreview($Frame,[bool]$DrawingPair,[switch]$Force){
    $zones=if($Force -and $script:azActive){$script:azActive.Zones}else{AZ-GetOpenZones}
    if(!$zones -or !$Frame -or $Frame.IsDisposed){return $false}
    $slot=if($DrawingPair){(MR-PdfDrawingPairBounds $zones).Preview}else{$zones['Evidence']}
    if(!$slot){return $false}
    $Frame.StartPosition='Manual'
    $Frame.WindowState='Normal'
    $Frame.MinimumSize=[Drawing.Size]::new([Math]::Min(400,$slot.Width),[Math]::Min(380,$slot.Height))
    $Frame.Bounds=$slot
    $true
}
function MR-PdfPositionZone([string]$Role,[bool]$PairedPreview=$false,[switch]$Force){
    $zones=if($Force -and $script:azActive){$script:azActive.Zones}else{AZ-GetOpenZones}
    if($Role -cin 'Cad','Evidence' -and $zones){
        if($Role -ceq 'Cad' -and $PairedPreview){return (MR-PdfDrawingPairBounds $zones).Cad}
        $zones[$Role]
    }
}
function MR-StopPdfPosition([int]$Id){
    if(!$script:mrPdfPendingById.ContainsKey($Id)){return}
    $p=$script:mrPdfPendingById[$Id]
    $script:mrPdfPendingById.Remove($Id)
    $p.Timer.Stop();$p.Timer.Dispose()
}
function MR-SchedulePdfPosition($Tracked,[switch]$Force){
    if(!$Tracked -or !(Get-Command Move-ArtCraftLivePdfWindow -ErrorAction SilentlyContinue)){return}
    $id=[int]$Tracked.Id
    MR-StopPdfPosition $id
    $target=MR-PdfPositionZone $Tracked.Role ([bool]$Tracked.PairedPreview) -Force:$Force
    if(!$target){return}
    $timer=[Windows.Forms.Timer]::new()
    $timer.Interval=120
    $script:mrPdfPendingById[$id]=[pscustomobject]@{Timer=$timer;Tracked=$Tracked;Zone=$target;Force=[bool]$Force;Deadline=[DateTime]::UtcNow.AddSeconds(5)}
    $timer.Add_Tick({param($sender,$evt)
        $p=@($script:mrPdfPendingById.Values | Where-Object {[object]::ReferenceEquals($sender,$_.Timer)} | Select-Object -First 1)[0]
        if(!$p){return}
        $now=MR-PdfPositionZone $p.Tracked.Role ([bool]$p.Tracked.PairedPreview) -Force:$p.Force
        $stop=(!$now -or !$p.Zone.Equals($now) -or [DateTime]::UtcNow -gt $p.Deadline)
        if(!$stop){
            try{
                $safe=@(Get-ArtCraftLivePdfWindows|Where-Object {$_.Id -eq $p.Tracked.Id -and $_.Start -eq $p.Tracked.Start -and $_.Role -ceq $p.Tracked.Role}|Select-Object -First 1)[0]
                if($safe){$stop=Move-ArtCraftLivePdfWindow $safe $p.Zone}
            }catch{$stop=$true}
        }
        if($stop){MR-StopPdfPosition ([int]$p.Tracked.Id)}
    })
    $timer.Start()
}
function MR-PositionExistingPdf([switch]$Force) {
    $preview=$script:mrPdfPreview
    if($preview -and !$preview.IsDisposed){[void](MR-PlacePdfPreview $preview ([bool]$preview.Tag.DrawingPair) -Force:$Force)}
    if(!(Get-Command Get-ArtCraftLivePdfWindows -ErrorAction SilentlyContinue)){return}
    foreach($safe in @(Get-ArtCraftLivePdfWindows)){MR-SchedulePdfPosition $safe -Force:$Force}
}
