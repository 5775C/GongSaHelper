#Requires -Version 5.1
# The list remembers verified answer targets for this session, not browser tabs or arbitrary HWNDs.
$script:arOpened=[Collections.Generic.List[object]]::new()
function AR-Remember([string]$Kind,[string]$Label,[string]$Id,$Snapshot,[int]$Page){
    if(!$script:arMenu -or $script:arReopening -or !$Label){return}
    $case=Current-Case
    $d=$null;$c=$null;$key=''
    if($Id -cmatch '^V'){
        $v=$Snapshot.Docs.Locations[$Id]
        if($Kind -eq 'Cad'){$key='cad|'+$v.Kind+'|'+$v.DrawingId+'|'+$v.Sha+'|'+$v.Key}
        else{$key=$v.Kind+'|'+$v.Doc.Id+'|'+$v.Sha+'|'+$v.Page+'|'+$v.Sheet+'|'+$v.Cell}
        $d=[pscustomobject]@{Locations=@{};Records=@($Snapshot.Docs.Records|Where-Object ref -ceq $v.DocRef|Select-Object -First 1)}
        $d.Locations[$Id]=$v
    }elseif($Id -cmatch '^D'){
        $doc=$Snapshot.Docs.Sources[$Id]
        $key=$Kind+'|'+$doc.Id+'|'+$doc.Sha+'|'+$doc.LawUrl+'|'+$Page
        $d=[pscustomobject]@{Sources=@{};Records=@($Snapshot.Docs.Records|Where-Object ref -ceq $Id|Select-Object -First 1)}
        $d.Sources[$Id]=$doc
    }else{
        $ref=$Snapshot.Cad.references[$Id]
        $key='cad|'+$(if($ref.registration){$ref.registration.DrawingId+'|'+$ref.registration.Sha}else{$Snapshot.Cad.identity.fingerprint})+'|'+$ref.row.handle
        $c=[pscustomobject]@{port=$Snapshot.Cad.port;identity=$Snapshot.Cad.identity;work=$Snapshot.Cad.work;references=@{}}
        $c.references[$Id]=$Snapshot.Cad.references[$Id]
    }
    for($i=$script:arOpened.Count-1;$i -ge 0;$i--){$r=$script:arOpened[$i];if($r.Case -ceq $case -and $r.Key -ceq $key){$script:arOpened.RemoveAt($i)}}
    $script:arOpened.Insert(0,[pscustomobject]@{Kind=$Kind;Label=$Label;Id=$Id;Page=$Page;Case=$case;Key=$key;Snapshot=[pscustomobject]@{Case=$case;Docs=$d;Cad=$c}})
    if($script:arOpened.Count -gt 100){$script:arOpened.RemoveAt(100)}
    AR-Count
}
function AR-Count {
    if($script:arMenu){
        $n=@($script:arOpened|Where-Object Case -CEQ (Current-Case)).Count
        $script:arMenu.Text=if($n){'창 ('+$n+')'}else{'창'}
    }
}
function AR-UseReference { [bool]((AZ-HasReference) -or $script:arOpeningReference) }
function AR-PlaceReference($Window,[bool]$Here){
    if(!$Here){$zone=AZ-GetOpenZone 'Evidence';if($zone){$Window.Bounds=$zone;return}}
    $a=[Windows.Forms.Screen]::FromControl($f).WorkingArea
    $w=[Math]::Max(320,[int]($a.Width*.56));$h=[Math]::Max(300,[int]($a.Height*.90))
    $Window.Bounds=[Drawing.Rectangle]::new(($a.Left+[int]($a.Width*.03)),($a.Top+[int]($a.Height*.04)),([Math]::Min($w,$a.Width)),([Math]::Min($h,$a.Height)))
}
function AR-Recall($Entry,[bool]$Here){
    if($Entry.Case -cne (Current-Case) -or $script:agentRun -or $script:job){Set-Status '현재 공사에서 질문 처리가 끝난 뒤 다시 눌러주세요.';return}
    try{
        if($Entry.Kind -eq 'Doc' -and $Entry.Id -cmatch '^D'){
            $doc=$Entry.Snapshot.Docs.Sources[$Entry.Id]
            if(!@($script:catalog|Where-Object {$_.Case -ceq $Entry.Case -and $_.Id -ceq $doc.Id -and $_.Sha -ceq $doc.Sha}).Count){throw '현재 공사에 등록된 자료가 아닙니다.'}
        }
        $script:arReopening=$true
        $script:arReopened=$false
        Move-ToAnswerObject $Entry.Id $Entry.Snapshot $f $Entry.Page
        if(!$script:arReopened){return}
        if($Entry.Kind -eq 'Cad'){
            $t=AZ-CadTarget -WindowOnly
            if($Here){
                $screen=[Windows.Forms.Screen]::FromControl($f)
                $m=[ArtCraftCadDock]::PlaceZone($t.Port,$t.Exe,$t.Handle,$screen.DeviceName,3,4,56,90,$script:azCadLease)
                if($m.Lease){$script:azCadLease=$m.Lease}
                if($m.Status -cne 'zone_arranged'){Set-Status 'CADCraft 창이 최대화·최소화되어 있으면 먼저 일반 크기로 돌려주세요.'}
            }
            [void][ArtCraftCadDock]::RaiseVerified($t.Port,$t.Exe,$t.Handle)
        }elseif($Entry.Kind -eq 'Doc' -and $script:azReference -and !$script:azReference.Window.IsDisposed){
            $w=$script:azReference.Window
            if($w.WindowState -eq 'Minimized'){$w.WindowState='Normal'}
            if($Here){AR-PlaceReference $w $true}
            $w.Activate()
        }
    }catch{Set-Status $_.Exception.Message}
    finally{$script:arReopening=$false;$script:arReopened=$false}
}
function AR-Complete([string]$Kind,[string]$Label,[string]$Id,$Docs,$Cad,[int]$Page=0){
    if($script:arReopening){$script:arReopened=$true;return}
    if($Kind -eq 'Cad'){AZ-PlaceOnOpenCad}
    AR-Remember $Kind $Label $Id ([pscustomobject]@{Docs=$Docs;Cad=$Cad}) $Page
}
function AR-SelectWindowMenu {
    $m=$script:arMenu
    foreach($item in @($m.DropDownItems)){$m.DropDownItems.Remove($item);$item.Dispose()}
    $case=Current-Case
    if(MR-Enabled){
        if($script:detachedChat -and !$script:detachedChat.IsDisposed){[void]$m.DropDownItems.Add((MR-WindowAction '대화 창' {CD-Focus|Out-Null}))}
        $t=MR-CadWindow
        if($t){
            $cadTitle=if($t.Kind -ceq 'Custom'){'사용자 지정 CAD 창'}elseif($t.Controlled){'CADCraft 창'}else{'CADCraft 창 · 제어 미연결'}
            [void]$m.DropDownItems.Add((MR-WindowAction $cadTitle {MR-ActivateCadWindow}))
        }
        if(Get-Command Get-ArtCraftLivePdfWindows -ErrorAction SilentlyContinue){
            foreach($pdf in @(Get-ArtCraftLivePdfWindows)){
                $pdfTitle=if($pdf.Role -ceq 'Cad'){'PDF 도면 창'}else{'PDF 참고자료 창'}
                $item=MR-WindowAction ($pdfTitle+' · '+$pdf.Label) {param($sender,$evt);Invoke-ArtCraftPdfWindow $sender.Tag}
                $item.Tag=$pdf
                [void]$m.DropDownItems.Add($item)
            }
        }
    }
    $old=$m.DropDownItems.Count
    $enteredHistory=$false
    $history=@($script:arOpened|Where-Object Case -CEQ $case)
    $byRole=@{Cad=[Collections.Generic.List[object]]::new();Doc=[Collections.Generic.List[object]]::new();Law=[Collections.Generic.List[object]]::new()}
    $currentDocs=@{}
    foreach($doc in @($script:catalog)){if($doc -and $doc.Case -ceq $case){$currentDocs[[string]$doc.Id]=$doc}}
    $tagMap=Get-ArtCraftIntakeTagMap $script:managedProject
    foreach($row in $history){
        $key=[string]$row.Kind
        if($key -ceq 'Doc'){
            $oldDoc=if($row.Id -cmatch '^D'){$row.Snapshot.Docs.Sources[$row.Id]}else{$row.Snapshot.Docs.Locations[$row.Id].Doc}
            if($oldDoc -and $oldDoc.Id){
                $current=$currentDocs[[string]$oldDoc.Id]
                if($current -and $current.Sha -ceq $oldDoc.Sha -and (Get-ArtCraftPdfZoneRole $current $tagMap) -ceq 'Cad'){$key='Cad'}
            }
        }
        if($byRole.ContainsKey($key)){$byRole[$key].Add($row)}
    }
    foreach($group in @(@{Kind='Cad';Title='도면'},@{Kind='Doc';Title='참고자료'},@{Kind='Law';Title='법령 (브라우저)'})){
        $rows=$byRole[$group.Kind]
        if(!$rows.Count){continue}
        if($old -and !$enteredHistory){[void]$m.DropDownItems.Add([Windows.Forms.ToolStripSeparator]::new())}
        $enteredHistory=$true
        $header=[Windows.Forms.ToolStripMenuItem]::new([string]$group.Title)
        [void]$m.DropDownItems.Add($header)
        foreach($row in $rows){
            $title=[string]$row.Label
            $short=if($title.Length -gt 46){$title.Substring(0,45)+'…'}else{$title}
            $item=[Windows.Forms.ToolStripMenuItem]::new($short.Replace('&','&&'));$item.Tag=$row;$item.ToolTipText=(Format-ArtCraftToolTip $($title))
            $item.Add_Click({param($s,$e) AR-Recall $s.Tag $false})
            [void]$header.DropDownItems.Add($item)
        }
    }
    $movable=@($script:arOpened|Where-Object {$_.Case -ceq $case -and ($_.Kind -eq 'Cad' -or (!(MR-Enabled) -and $_.Kind -eq 'Doc'))})
    if($movable.Count){
        [void]$m.DropDownItems.Add([Windows.Forms.ToolStripSeparator]::new())
        $move=[Windows.Forms.ToolStripMenuItem]::new('이 화면으로 가져오기')
        foreach($row in $movable){
            $title=[string]$row.Label
            if($title.Length -gt 46){$title=$title.Substring(0,45)+'…'}
            $item=[Windows.Forms.ToolStripMenuItem]::new($title.Replace('&','&&'));$item.Tag=$row
            $item.Add_Click({param($s,$e) AR-Recall $s.Tag $true})
            [void]$move.DropDownItems.Add($item)
        }
        [void]$m.DropDownItems.Add($move)
    }
    if(!$m.DropDownItems.Count){
        $empty=[Windows.Forms.ToolStripMenuItem]::new('답변의 파란 링크로 연 자료가 여기에 표시됩니다.');$empty.Enabled=$false
        [void]$m.DropDownItems.Add($empty)
    }
    MR-AddWindowCommands $m
}
function AR-ShowHome {
    if(!$script:azActive){Show-ArtCraftHome;return}
    if(!$script:artHome){return}
    $before=$f.Bounds
    if($script:artShell.Compact){
        $script:artShell.SetCompact($false)
        $script:arHomeExpanded=$true
        if($before.Width -ge $f.MinimumSize.Width -and $before.Height -ge $f.MinimumSize.Height){$f.Bounds=$before}
    }
    $script:artTabs.ShowHome()
    Update-ArtCraftHome -RefreshList
}
function AR-ReturnToChat {
    if($script:arHomeExpanded -and $script:azActive){
        $before=$f.Bounds
        $script:artShell.SetCompact($true)
        if($script:azActive.Zones['Assistant']){$f.Bounds=$script:azActive.Zones['Assistant']}
        else{$f.Bounds=$before}
    }
    $script:arHomeExpanded=$false
    CD-Present
}
function Initialize-ArtCraftRibbon {
    if(!$script:artShell){return}
    if(MR-Enabled){Initialize-ArtCraftOrganizedRibbon;return}
    $s=$script:artShell
    $tabs.Appearance='FlatButtons';$tabs.ItemSize=[Drawing.Size]::new(1,1);$tabs.Padding=[Drawing.Point]::new(0,0);$tabs.TabStop=$false
    $layout.RowStyles[0].Height=0;$brand.Visible=$false
    $homeNav=$s.AddTab('공사','Home');$homeNav.Add_Click({$tabs.SelectedTab=$chatPage;AR-ShowHome})
    $ask=$s.AddTab('대화','Chat');$ask.Add_Click({AR-ReturnToChat})
    $files=$s.AddTab('자료','Files');$files.Add_Click({Open-ArtCraftResources Docs})
    $drawing=$s.AddTab('도면','Drawing');$drawing.Add_Click({Show-ArtCraftDrawingTools})
    $view=$s.AddTab('보기','View')
    $set=$s.AddTab('설정','Settings');$set.Add_Click({$tabs.SelectedTab=$settingsPage})
    $script:arMenu=$s.AddWindowsMenu()
    # ToolStrip needs a first child before its dropdown can raise Opening.
    [void]$script:arMenu.DropDownItems.Add([Windows.Forms.ToolStripMenuItem]::new('열어본 창'))
    $script:arMenu.Add_DropDownOpening({AR-SelectWindowMenu})
    $s.AddGroupedAction('Home','공사 목록').Add_Click({AR-ShowHome})
    $s.AddGroupedAction('Home','창 배치').Add_Click({try{Show-ArtCraftZonesEditor}catch{Set-Status $_.Exception.Message}})
    $s.AddGroupedAction('Chat','대화 목록').Add_Click({Open-ArtCraftThreadPicker})
    $s.AddGroupedAction('Chat','새 대화').Add_Click({Start-ArtCraftNewChat})
    $chatExport=$s.AddGroupedAction('Chat','내보내기…');$chatExport.Name='ArtCraftChatExport';$chatExport.ToolTipText=(Format-ArtCraftToolTip $('이 대화를 PDF 또는 Markdown으로 저장합니다.'));$chatExport.Add_Click({Open-ArtCraftChatExport})
    Add-ArtCraftWindowAction ($s.AddGroupedAction('Chat','대화를 새 창으로')) ({CD-Open})
    $s.AddGroupedAction('Files','참고자료').Add_Click({Open-ArtCraftResources Docs})
    $s.AddGroupedAction('Files','도면 연결').Add_Click({Open-ArtCraftResources Cad})
    $s.AddGroupedAction('Drawing','목록 갱신').Add_Click({DT-StartIndex})
    $s.AddGroupedAction('View','창 배치').Add_Click({try{Show-ArtCraftZonesEditor}catch{Set-Status $_.Exception.Message}})
    $s.AddGroupedAction('View','진행 기록').Add_Click({Show-ArtCraftDiagnostics $f})
    $s.AddGroupedAction('Settings','창 배치').Add_Click({try{Show-ArtCraftZonesEditor}catch{Set-Status $_.Exception.Message}})
    $s.SelectGroup('Chat')
    if(!$QuestionFirstSmoke){$chat.RowStyles[2].Height=0;$answerHeader.Visible=$false}
}
function AR-CadState {DT-SyncChromeToggle}

function Initialize-ArtCraftOrganizedRibbon {
    $s=$script:artShell
    $layout.RowStyles[0].Height=0;$brand.Visible=$false
    $navHome=$s.AddTab('홈','Home');$navHome.Name='ArtCraftRibbonHome';$navHome.Add_Click({Show-ArtCraftHome})
    $navFiles=$s.AddTab('자료','Files');$navFiles.Name='ArtCraftRibbonFiles';$navFiles.Add_Click({Open-ArtCraftResources Docs})
    $navSettings=$s.AddTab('설정','Settings');$navSettings.Name='ArtCraftRibbonSettings';$navSettings.Add_Click({MR-ShowSettings})
    $script:arMenu=$s.AddWindowsMenu()
    $infoMenu=$s.AddInfoMenu()
    $null=$s.AddTopMostToggle($pin)
    $helpItem=$infoMenu.DropDownItems.Add('도움말');$helpItem.Name='ArtCraftRibbonHelp'
    $aboutItem=$infoMenu.DropDownItems.Add('프로그램 정보');$aboutItem.Name='ArtCraftRibbonProgramInfo'
    $helpItem.Add_Click({IA-Show 'Help'})
    $aboutItem.Add_Click({IA-Show 'About'})
    $licenseItem=$infoMenu.DropDownItems.Add('라이선스');$licenseItem.Name='ArtCraftRibbonLicense'
    $licenseItem.Add_Click({IA-Show 'License'})
    $diagItem=$infoMenu.DropDownItems.Add('진단 로그');$diagItem.Name='ArtCraftRibbonDiagnostics'
    $diagItem.Add_Click({Show-ArtCraftDiagnostics $f})
    $pin.Add_CheckedChanged({param($sender,$e) AR-SaveMainPin ([bool]$sender.Checked)})
    $navChat=$s.AddRightChatTab('채팅 (Ctrl+T)','Chat',(Join-Path $script:appDir 'ribbon-chatgpt-card.png'))
    $navChat.Add_Click({CD-Present -MainNavigation})
    $navChat.ToolTipText=(Format-ArtCraftToolTip $('채팅 (Ctrl+T) · OpenAI 연결 (공식 ChatGPT 앱이 아님)'))
    $navAnalysis=$s.AddRightAnalysisTab('검색 (Ctrl+F)','Analysis')
    $navAnalysis.ToolTipText=(Format-ArtCraftToolTip $('검색 (Ctrl+F) · 문서·도면 원본과 통합검색'))
    $navAnalysis.Add_Click({Show-ArtCraftSpecTree})
    $navMemo=$s.AddRightMemoAction('메모 (Ctrl+Q)')
    $navMemo.ToolTipText=(Format-ArtCraftToolTip $('메모 (Ctrl+Q) · 별도 창에서 포스트잇과 화면 캡처'))
    $navMemo.Add_Click({Show-ArtCraftPostitWorkspace})
    $script:arShortcutActions=@{Q=$navMemo;F=$navAnalysis;T=$navChat}
    $f.KeyPreview=$true
    $f.Add_KeyDown({param($sender,$evt)
        if(!$evt.Handled -and $evt.Modifiers -eq [Windows.Forms.Keys]::Control -and $evt.KeyCode -in 'Q','F','T' -and (AR-RunShortcut ([string]$evt.KeyCode))){
            $evt.SuppressKeyPress=$true
        }
    })
    [void]$script:arMenu.DropDownItems.Add([Windows.Forms.ToolStripMenuItem]::new('열어본 창'))
    $script:arMenu.Add_DropDownOpening({AR-SelectWindowMenu})
    $s.AddGroupedAction('Home','공사 폴더…').Add_Click({Open-ArtCraftProjectManager})
    $s.AddGroupedAction('Files','첨부·분석').Add_Click({Open-ArtCraftResources Docs})
    $drawingAction=$s.AddGroupedAction('Files','도면')
    $drawingAction.Name='ArtCraftFilesDrawing'
    $drawingAction.ToolTipText=(Format-ArtCraftToolTip $('공사에 등록한 도면의 항목을 찾아봅니다.'))
    $drawingAction.Add_Click({Show-ArtCraftDrawingTools})
    $dbAction=$s.AddGroupedAction('Files','데이터베이스')
    $dbAction.Name='ArtCraftFilesDatabase';$dbAction.ToolTipText=(Format-ArtCraftToolTip $('공사 자료의 SQLite를 읽기 전용으로 조회합니다.'))
    $dbAction.Add_Click({DBQ-Show})
    $s.AddGroupedAction('Chat','대화 목록').Add_Click({Open-ArtCraftThreadPicker})
    $s.AddGroupedAction('Chat','새 대화').Add_Click({Start-ArtCraftNewChat})
    $chatExport=$s.AddGroupedAction('Chat','내보내기…');$chatExport.Name='ArtCraftChatExport';$chatExport.ToolTipText=(Format-ArtCraftToolTip $('이 대화를 PDF 또는 Markdown으로 저장합니다.'));$chatExport.Add_Click({Open-ArtCraftChatExport})
    $more=$s.AddGroupedAction('Chat','대화를 새 창으로')
    Add-ArtCraftWindowAction $more ({CD-Open})
    $script:mrExpandAnswer=$more
    foreach($opt in @(@{Key='Account';Label='계정·API'},@{Key='Prompt';Label='프롬프트'},@{Key='Display';Label='화면'},@{Key='Tools';Label='파일·도구'})){
        $action=$s.AddGroupedAction('Settings',$opt.Label)
        $action.Tag=$opt.Key
        $script:mrSettingActions[$opt.Key]=$action
        $action.Add_Click({param($sender,$eventArgs);MR-ShowSettings ([string]$sender.Tag)})
    }
    $tabs.Add_SelectedIndexChanged({MR-SyncRibbon})
    $resourceTabs.Add_SelectedIndexChanged({MR-SyncRibbon})
    $chat.RowStyles[2].Height=0;$answerHeader.Visible=$false
    MR-SyncRibbon
}

function AR-SaveMainPin([bool]$Checked){
    if($SmokeTest -or $QuestionFirstSmoke){return}
    try{
        $dir=$script:appDir
        Invoke-ArtCraftApiVaultLock $dir {
            $disk=Read-CadAskConfig -AppDir $dir
            $disk.TopMost=$Checked
            Save-CadAskConfig -AppDir $dir -Config $disk
        }
        $script:appConfig.TopMost=$Checked
    }catch{Set-Status '항상 위 배치는 이번 실행에 적용했어요. 설정 저장 위치를 확인해 주세요.'}
}

function AR-RunShortcut([string]$Key){
    if($Key -cnotin 'Q','F','T' -or !$script:arShortcutActions -or $f.IsDisposed -or !$f.Enabled){return $false}
    $button=$script:arShortcutActions[$Key]
    if(!$button -or !$button.Enabled){return $false}
    if($Key -ceq 'F'){$f.Activate()}
    $button.PerformClick()
    return $true
}
