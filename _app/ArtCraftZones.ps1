#Requires -Version 5.1
# Applying layout remains opt-in. Move our own forms and previously verified viewer windows only.
function AZ-Screens {
    foreach($s in [Windows.Forms.Screen]::AllScreens){
        [pscustomobject]@{Device=$s.DeviceName;Primary=$s.Primary;Work=$s.WorkingArea;Bounds=$s.Bounds;
           Caption=('{0} · {1}×{2}{3}' -f $s.DeviceName,$s.Bounds.Width,$s.Bounds.Height,$(if($s.Primary){' · 주 화면'}))}
    }
}
function AZ-NewZone([string]$Role,[string]$Device,[int]$X,[int]$Y,[int]$W,[int]$H){
    [pscustomobject]@{Role=$Role;Device=$Device;X=$X;Y=$Y;W=$W;H=$H}
}
function AZ-Preset([string]$Kind,$Screens){
    $main=@($Screens|Where-Object {$_.Bounds.Width -eq 1920 -and $_.Bounds.Height -eq 1080}|Sort-Object Primary -Descending|Select-Object -First 1)[0]
    if(!$main){$main=@($Screens|Where-Object Primary|Select-Object -First 1)[0]}
    if(!$main){$main=$Screens[0]}
    if(!$main){throw '모니터를 찾지 못했습니다.'}
    $extra=@($Screens|Where-Object {$_.Device -ine $main.Device -and $_.Bounds.Width -eq 1280 -and $_.Bounds.Height -eq 1024}|Select-Object -First 1)[0]
    if(!$extra){$extra=@($Screens|Where-Object {$_.Device -ine $main.Device}|Select-Object -First 1)[0]}
    if($Kind -ceq 'dual'){
        if(!$extra){throw '보조 모니터가 없습니다. 한 화면 프리셋을 고르거나 직접 설정하세요.'}
        $right=@($Screens|Where-Object {$_.Device -ine $main.Device -and $_.Bounds.Left -ge $main.Bounds.Right}|
            Sort-Object @{Expression={($_.Bounds.Width -eq 1280 -and $_.Bounds.Height -eq 1024)};Descending=$true},@{Expression={$_.Bounds.Left}}|
            Select-Object -First 1)[0]
        if($right){$extra=$right}
        # Screenshot: the A4 portrait reference window is about 37% of the 1920-pixel screen.
        # Split against each monitor's WorkingArea so taskbars and negative monitor origins are respected.
        $cadWidth=63
        $referenceWidth=100-$cadWidth
        # Keep a usable reference pane if the fallback main monitor is substantially narrower.
        if($main.Work.Width -gt 0 -and ($main.Work.Width*$referenceWidth/100.0) -lt 320){
            $referenceWidth=[int][Math]::Min(50,[Math]::Ceiling(32000.0/$main.Work.Width))
            $cadWidth=100-$referenceWidth
        }
        return @(
            (AZ-NewZone 'Cad' $main.Device 0 0 $cadWidth 100),
            (AZ-NewZone 'Evidence' $main.Device $cadWidth 0 $referenceWidth 100),
            (AZ-NewZone 'Assistant' $extra.Device 0 0 100 100),
            (AZ-NewZone 'Chat' '' 0 0 100 100)
        )
    }
    @( (AZ-NewZone 'Cad' $main.Device 0 0 58 100),
        (AZ-NewZone 'Evidence' '' 0 0 100 100),(AZ-NewZone 'Assistant' $main.Device 58 0 42 100),(AZ-NewZone 'Chat' '' 0 0 100 100))
}
function AZ-Resolve($Zones,$Screens){
    $result=[ordered]@{}
    foreach($z in @($Zones)){
        if($z.Role -cnotin 'Cad','Evidence','Assistant','Chat' -or $result.Contains($z.Role)){throw '창 배치 항목을 확인하세요.'}
        $result[$z.Role]=$null
        if(!$z.Device){continue}
        if($z.X -lt 0 -or $z.Y -lt 0 -or $z.W -lt 10 -or $z.H -lt 10 -or ($z.X+$z.W) -gt 100 -or ($z.Y+$z.H) -gt 100){throw '위치와 크기는 모니터 안에서 끝나야 합니다.'}
        $s=@($Screens|Where-Object Device -CEQ $z.Device)
        if($s.Count -ne 1){throw '저장한 모니터가 현재 연결되어 있지 않습니다. 배치를 다시 지정하세요.'}
        $a=$s[0].Work
        $left=[int][Math]::Floor($a.Width*$z.X/100.0)
        $top=[int][Math]::Floor($a.Height*$z.Y/100.0)
        $right=[int][Math]::Floor($a.Width*($z.X+$z.W)/100.0)
        $bottom=[int][Math]::Floor($a.Height*($z.Y+$z.H)/100.0)
        $rect=[Drawing.Rectangle]::new(($a.X+$left),($a.Y+$top),($right-$left),($bottom-$top))
        if($z.Role -ceq 'Chat'){
            if($rect.Width -lt 420 -or $rect.Height -lt 360){throw '채팅 구역은 가로 420, 세로 360픽셀 이상으로 지정하세요.'}
        }elseif($rect.Width -lt 320 -or $rect.Height -lt 300){throw '구역이 너무 작습니다. 가로 320, 세로 300픽셀 이상으로 지정하세요.'}
        $result[$z.Role]=$rect
    }
    foreach($role in 'Cad','Evidence','Assistant'){
        if(!$result.Contains($role)){throw '도면·참고자료·도우미 배치를 확인하세요.'}
    }
    # Saved three-window settings remain valid and never start a chat on their own.
    if(!$result.Contains('Chat')){$result['Chat']=$null}
    $result
}
function AZ-AsZone([string]$Role,[Drawing.Rectangle]$Rect,$Screens){
    $best=$null;$score=0
    foreach($s in $Screens){
        $hit=[Drawing.Rectangle]::Intersect($s.Work,$Rect)
        if($hit.Width*$hit.Height -gt $score){$score=$hit.Width*$hit.Height;$best=$s}
    }
    if(!$best){return}
    $a=$best.Work;$part=[Drawing.Rectangle]::Intersect($a,$Rect)
    $x=[int][Math]::Round(100.0*($part.X-$a.X)/$a.Width);$y=[int][Math]::Round(100.0*($part.Y-$a.Y)/$a.Height)
    $right=[int][Math]::Round(100.0*($part.Right-$a.X)/$a.Width);$bottom=[int][Math]::Round(100.0*($part.Bottom-$a.Y)/$a.Height)
    if($right-$x -lt 10 -or $bottom-$y -lt 10){return}
    AZ-NewZone $Role $best.Device $x $y ($right-$x) ($bottom-$y)
}
function AZ-PreferencesPath {Join-Path (Split-Path -Parent $script:appDir) '설정\창_배치.json'}
function AZ-ReadPrefs {
    $data=AP-Read (AZ-PreferencesPath) 32768
    if(!$data){return}
    if($data.Schema -cne 'artcraft-window-zones-1'){throw '저장된 창 배치 형식을 확인하지 못했습니다.'}
    $data
}
function AZ-RequestOnOpen($Pref){
    if(!$Pref){return $true}
    if($Pref -is [System.Collections.IDictionary]){
        if($Pref.Contains('RequestOnOpen')){return [bool]$Pref['RequestOnOpen']}
    }elseif($Pref.PSObject.Properties['RequestOnOpen']){return [bool]$Pref.RequestOnOpen}
    $true
}
function AZ-SetSavedOpenLayout($Pref){
    $script:azSavedOpen=$null
    $script:azOpenAllowed=AZ-RequestOnOpen $Pref
    if($Pref -and $Pref.Rows -and $script:azOpenAllowed){
        try{$script:azSavedOpen=[pscustomobject]@{Rows=@($Pref.Rows);Zones=(AZ-Resolve @($Pref.Rows) @(AZ-Screens))}}
        catch{Write-ArtCraftDiagnosticFailure App saved_open_layout_unavailable '-' $_}
    }
}
function AZ-ReadStartupLayout {
    $p=AZ-ReadPrefs
    AZ-SetSavedOpenLayout $p
    [bool]($p -and $p.ShowOnStartup -eq $true)
}
function AZ-GetOpenZones {
    if($script:azOpenAllowed -eq $false){return}
    if($script:azActive){if($script:azActive.OpenLayout){return $script:azActive.OpenLayout.Zones};return $script:azActive.Zones}
    if($script:azSavedOpen){return $script:azSavedOpen.Zones}
}
function AZ-GetOpenZone([string]$Role){
    $z=AZ-GetOpenZones
    if($z){$z[$Role]}
}
function AZ-PlaceOnOpenCad {
    if(!(AZ-GetOpenZone 'Cad')){return}
    $state=if($script:azActive){if($script:azActive.OpenLayout){$script:azActive.OpenLayout}else{$script:azActive}}else{$script:azSavedOpen}
    $r=@($state.Rows|Where-Object Role -CEQ 'Cad')[0]
    if(!$r -or !$r.Device){return}
    try{
        $t=AZ-CadTarget -WindowOnly
        if(![ArtCraftCadDock]::RestoreMinimizedForZone($t.Port,$t.Exe,$t.Handle)){return}
        $m=[ArtCraftCadDock]::PlaceZone($t.Port,$t.Exe,$t.Handle,$r.Device,$r.X,$r.Y,$r.W,$r.H,$script:azCadLease)
        if($m.Lease){$script:azCadLease=$m.Lease}
    }catch{}
}
# The layout checkbox is for the original standalone viewer only. This does not
# change drawing controls or the generic CAD zone used for all selected viewers.
function AZ-IsStockCadViewer($Viewer){
    if(!$Viewer -or $Viewer.Kind -cne 'CADCraft' -or !$Viewer.Path){return $false}
    try{
        $exe=[IO.Path]::GetFullPath([string]$Viewer.Path)
        $runtime=[IO.Path]::GetFullPath((Join-Path $script:appDir 'runtime')).TrimEnd([char]92,[char]47)+[IO.Path]::DirectorySeparatorChar
        [bool]([IO.Path]::GetFileName($exe) -ieq 'CADCraft.exe' -and !$exe.StartsWith($runtime,[StringComparison]::OrdinalIgnoreCase))
    }catch{$false}
}
function AZ-CurrentStock {
    try{AZ-IsStockCadViewer (CVX-Current)}catch{$false}
}
function AZ-NewLayoutChrome([bool]$Stock){
    $chrome=[Windows.Forms.CheckBox]::new()
    $chrome.Text='적용할 때 CADCraft 메뉴·도구·좌우 팔레트 숨기기'
    $chrome.Name='ArtCraftZoneHideCadChrome';$chrome.AutoSize=$true
    $chrome.Margin=[Windows.Forms.Padding]::new(4,10,0,0)
    $chrome.Visible=$Stock;$chrome.Enabled=$Stock
    $chrome
}
function AZ-LayoutChromePreference($State,$Saved){
    if($State.StockCadCraft -and (AZ-CurrentStock)){return [bool]$State.Chrome.Checked}
    # A layout save under a different viewer does not change the original viewer's preference.
    if($Saved){return [bool]$Saved.HideChrome}
    $false
}
function AZ-RestoreLayoutChrome {
    if(!$script:azLayoutChrome -or ![object]::ReferenceEquals($script:azLayoutChrome,$script:azChrome)){return}
    AZ-RestoreCadTools
    $script:azLayoutChrome=$null
}
function AZ-ApplyLayoutChrome($Target,[bool]$HideChrome){
    $viewer=try{CVX-Current}catch{return ''}
    if(!(AZ-IsStockCadViewer $viewer) -or !(AZ-IsStockCadViewer $Target) -or $Target.Exe -ine $viewer.Path){return ''}
    if(!$Target.Controlled){return ' CADCraft 창만 배치했어요. 도구 숨김은 제어 연결 후 사용할 수 있어요.'}
    if($HideChrome){
        if($script:azChrome -and ![object]::ReferenceEquals($script:azLayoutChrome,$script:azChrome)){return ''}
        $notice=''
        try{AZ-HideCadTools $Target}catch{$notice=' CADCraft 도구 숨김은 확인하지 못했어요.'}
        if($script:azChrome -and $script:azChrome.Port -eq $Target.Port -and
           $script:azChrome.Handle -eq $Target.Handle -and $script:azChrome.Exe -ieq $Target.Exe){$script:azLayoutChrome=$script:azChrome}
        return $notice
    }elseif($script:azChrome -and $script:azChrome.Port -eq $Target.Port -and
          $script:azChrome.Handle -eq $Target.Handle -and $script:azChrome.Exe -ieq $Target.Exe){
        try{AZ-RestoreLayoutChrome}catch{}
    }
    ''
}
function AZ-CadTarget([switch]$WindowOnly) {
    $p=Get-CadUiPort
    $viewer=CVX-Current
    if(!$viewer){throw '이 공사에 선택한 도면 뷰어가 없어요.'}
    if($WindowOnly -and $viewer.Kind -ceq 'Custom'){
        $exe=$viewer.Path
        $check=[ArtCraftCadDock]::InspectZone(0,$exe)
        if($check.Status -cne 'zone_window_found'){throw '배치할 사용자 지정 CAD 창을 하나로 확인하지 못했어요.'}
        return [pscustomobject]@{Kind='Custom';Port=0;ControlPort=0;Controlled=$false;Exe=$exe;Handle=$check.WindowHandle;Zone=$check.Zone;Device=$check.ZoneDevice;Bounds=[Drawing.Rectangle]::new([int]$check.Bounds[0],[int]$check.Bounds[1],[int]$check.Bounds[2],[int]$check.Bounds[3])}
    }
    $exe=$viewer.Path
    if(!$exe -or !(Test-Path -LiteralPath $exe -PathType Leaf)){
        if($WindowOnly -and !(AZ-IsStockCadViewer $viewer)){throw '설정에서 도면 뷰어 경로를 확인하세요.'}
        throw '설정에서 CADCraft 실행 경로를 확인하세요.'
    }
    $check=[ArtCraftCadDock]::InspectZone($p,$exe)
    $controlPort=$p
    $isControlled=($check.Status -ceq 'zone_window_found' -and [IO.File]::Exists((Get-CraftTokenPath -Port $p -AppDir $script:appDir)))
    if(!$isControlled){
        if(!$WindowOnly){
            if($check.Status -ceq 'zone_window_found'){throw '열린 CADCraft의 제어 토큰을 찾지 못했어요. 작업을 저장한 뒤 CADCraft를 닫고 다시 연결하세요.'}
            throw '현재 제어 포트에 연결된 CADCraft 창을 확인하지 못했어요. CADCraft를 일반 실행했다면 작업을 저장한 뒤 닫고 다시 연결하세요.'
        }
        $check=[ArtCraftCadDock]::InspectZone(0,$exe)
        $p=0
    }
    if($check.Status -cne 'zone_window_found'){
        if($WindowOnly -and !(AZ-IsStockCadViewer $viewer)){throw '배치할 도면 창을 하나로 확인하지 못했어요.'}
        throw '배치할 CADCraft 창을 하나로 확인하지 못했어요.'
    }
    [pscustomobject]@{Kind='CADCraft';Path=$exe;Port=$p;ControlPort=$controlPort;Controlled=$isControlled;Exe=$exe;Handle=$check.WindowHandle;Zone=$check.Zone;Device=$check.ZoneDevice;Bounds=[Drawing.Rectangle]::new([int]$check.Bounds[0],[int]$check.Bounds[1],[int]$check.Bounds[2],[int]$check.Bounds[3])}
}
function AZ-HasReference { [bool]($script:azActive -and $script:azActive.Zones['Evidence']) }
function AZ-EnsureReferenceWindow {
    if($script:azReference -and !$script:azReference.Window.IsDisposed){return $script:azReference}
    $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftReferenceZone';$w.Text='검토 참고자료'
    $w.StartPosition='Manual';$w.Size=[Drawing.Size]::new(780,690);$w.MinimumSize=[Drawing.Size]::new(320,300);$w.Font=$f.Font
    $hostPanel=[Windows.Forms.Panel]::new();$hostPanel.Dock='Fill';$hostPanel.Name='ArtCraftReferenceZoneContent'
    $bar=[Windows.Forms.Panel]::new();$bar.Dock='Top';$bar.Height=42;$bar.Padding=[Windows.Forms.Padding]::new(8)
    $pick=[Windows.Forms.ComboBox]::new();$pick.Name='ArtCraftReferenceZoneSources';$pick.Dock='Top';$pick.DropDownStyle='DropDownList';$pick.DisplayMember='Label'
    $bar.Controls.Add($pick);$w.Controls.Add($hostPanel);$w.Controls.Add($bar)
    $state=[pscustomobject]@{Window=$w;Panel=$hostPanel;Picker=$pick;Refreshing=$false;Case=''}
    $script:azReference=$state;$w.Tag=$state
    $pick.Tag=$state
    $pick.Add_SelectionChangeCommitted({param($sender,$evt)
        $doc=$sender.SelectedItem.Doc
        if(!$doc -or $doc.Case -cne (Current-Case)){return}
        try{
            if($doc.Ext -ceq '.pdf'){[void](Open-ArtCraftPdfTab $doc $null 1)}
            else{AZ-ShowReferenceDocument $doc $null}
        }catch{Set-Status '참고자료를 열지 못했어요. 등록 원본을 확인해 주세요.'}
    })
    $w.Add_FormClosed({param($sender,$evt)
        if($script:azReference -and [object]::ReferenceEquals($sender,$script:azReference.Window)){$script:azReference=$null}
    })
    $state
}
function AZ-ReferencePicker($State,[string]$Selected=''){
    $State.Case=Current-Case
    $State.Picker.BeginUpdate()
    try{
        $State.Picker.Items.Clear()
        [void]$State.Picker.Items.Add([pscustomobject]@{Label='참고자료를 선택하거나 답변의 파란 링크를 누르세요';Doc=$null})
        $State.Picker.SelectedIndex=0
        foreach($doc in @($script:catalog|Where-Object {$_.Case -ceq $State.Case -and !$_.VerifiedLaw})){
            $label=E-DisplayName $doc $script:catalog
            $i=$State.Picker.Items.Add([pscustomobject]@{Label=$label;Doc=$doc})
            if($Selected -ceq [string]$doc.Id){$State.Picker.SelectedIndex=$i}
        }
    }finally{$State.Picker.EndUpdate()}
}
function AZ-SetReferenceControl($Control,[string]$Title,[string]$SourceId=''){
    $s=AZ-EnsureReferenceWindow
    $first=!$s.Window.Visible
    foreach($c in @($s.Panel.Controls)){$c.Dispose()}
    AZ-ReferencePicker $s $SourceId
    $s.Window.Text=$Title
    $Control.Dock='Fill';$s.Panel.Controls.Add($Control)
    if($first){
        AR-PlaceReference $s.Window $false
        $s.Window.Show($f)
    }
}
function AZ-ShowReferenceItem($Item){
    $doc=Find-ArtCraftDocument $Item
    if(!$doc){throw '현재 공사에 등록된 자료인지 확인하세요.'}
    $null=E-OriginalPath $script:root $doc
    $control=Get-ArtCraftTabContent $Item
    if(!$control){throw '참고자료를 표시할 도구를 확인하세요.'}
    AZ-SetReferenceControl $control ('참고자료 · '+$doc.Name+' · '+$Item.Page+'쪽') $doc.Id
}
function AZ-ShowReferenceDocument($Doc,$Record){
    if(MR-Enabled){MR-OpenRegisteredOriginal $Doc;return}
    if($Doc.Case -cne (Current-Case)){throw '현재 공사의 근거가 아닙니다.'}
    $raw=E-OriginalPath $script:root $Doc
    if($Doc.Image){
        $box=[Windows.Forms.PictureBox]::new();$box.SizeMode='Zoom'
        try{Set-ArtCraftPreviewBitmap $box ([IO.File]::ReadAllBytes($raw))}
        catch{$box.Dispose();throw}
        $box.Add_Disposed({param($sender,$evt);if($sender.Image){$sender.Image.Dispose()}})
        AZ-SetReferenceControl $box ('참고자료 · '+$Doc.Name) $Doc.Id
        return
    }
    $lines=if($Record -and $Record.quoted){$Record.quoted}else{@(E-Parts $script:root $Doc|Select-Object -First 80)}
    $box=[Windows.Forms.TextBox]::new()
    $box.Multiline=$true;$box.ReadOnly=$true;$box.ScrollBars='Vertical';$box.Font=$f.Font
    $box.Text=@(foreach($part in $lines){$part.Location;$part.Text;''}) -join [Environment]::NewLine
    if(!$box.Text.Trim()){$box.Text='이 파일에서 표시할 본문을 추출하지 못했어요.'}
    AZ-SetReferenceControl $box ('참고자료 · '+$Doc.Name) $Doc.Id
}
function AZ-ResetReference {
    if(!$script:azReference -or $script:azReference.Window.IsDisposed -or !$script:azReference.Window.Visible){return}
    $l=[Windows.Forms.Label]::new();$l.Text='선택한 공사의 참고자료를 표시할 수 있어요.';$l.Padding=[Windows.Forms.Padding]::new(12)
    AZ-SetReferenceControl $l '검토 참고자료'
}
function AZ-Apply($Zones,[bool]$HideChrome,[bool]$RequestOnOpen=$true){
    $screens=@(AZ-Screens)
    $layout=AZ-Resolve $Zones $screens
    $maximizeAssistant=$false
    if($layout['Assistant'] -and !$layout['Chat']){
        $a=@($Zones|Where-Object Role -CEQ 'Assistant')[0]
        $maximizeAssistant=($a.X -eq 0 -and $a.Y -eq 0 -and $a.W -eq 100 -and $a.H -eq 100)
    }
    $cadWarning=''
    $placedViewer=if($layout['Cad']){MR-CadWindow}
    if($placedViewer){
        try{
            $t=$placedViewer;$r=@($Zones|Where-Object Role -CEQ 'Cad')[0]
            if((MR-Enabled) -and ![ArtCraftCadDock]::RestoreMinimizedForZone($t.Port,$t.Exe,$t.Handle)){throw '도면 창을 배치할 수 없어요. 최대화를 해제한 뒤 다시 적용하세요.'}
            $m=[ArtCraftCadDock]::PlaceZone($t.Port,$t.Exe,$t.Handle,$r.Device,$r.X,$r.Y,$r.W,$r.H,$script:azCadLease)
            if($m.Lease){$script:azCadLease=$m.Lease}
            if($m.Status -cne 'zone_arranged'){throw '도면 창 배치를 아직 확인하지 못했어요. 최대화를 풀고 다시 적용해 보세요.'}
            $cadWarning=AZ-ApplyLayoutChrome $t $HideChrome
        }catch{$cadWarning=' '+$_.Exception.Message}
    }
    if(!$layout['Cad']){
        try{AZ-RestoreLayoutChrome}catch{}
        if($script:azCadLease){try{[void][ArtCraftCadDock]::Restore($script:azCadLease)}catch{};$script:azCadLease=$null}
    }
    if(!$script:azActive){
        $previousState=if($f.WindowState -eq 'Minimized'){'Normal'}else{$f.WindowState}
        $previousBounds=if($f.WindowState -eq 'Normal'){$f.Bounds}else{$f.RestoreBounds}
        $script:azBefore=[pscustomobject]@{Bounds=$previousBounds;WindowState=$previousState;Minimum=$f.MinimumSize;Compact=$(if($script:artShell){$script:artShell.Compact}else{$false})}
    }
    $script:azActive=[pscustomobject]@{Zones=$layout;Rows=@($Zones);OpenLayout=$null}
    $script:azOpenAllowed=$RequestOnOpen
    if($layout['Assistant']){
        if($script:artShell){$script:artShell.LeaveFullscreen();$script:artShell.SetCompact($true)}
        $f.WindowState='Normal'
        if($f.MinimumSize.Width -gt $layout['Assistant'].Width -or $f.MinimumSize.Height -gt $layout['Assistant'].Height){
            $f.MinimumSize=[Drawing.Size]::new([Math]::Min($f.MinimumSize.Width,$layout['Assistant'].Width),[Math]::Min($f.MinimumSize.Height,$layout['Assistant'].Height))
        }
        $f.Bounds=$layout['Assistant']
        if($maximizeAssistant){$f.WindowState='Maximized'}
    }
    if($layout['Chat']){
        if(!$script:detachedChat -or $script:detachedChat.IsDisposed){CD-Open | Out-Null}
        if($script:detachedChat -and !$script:detachedChat.IsDisposed){CD-ApplyZone $script:detachedChat $layout['Chat']}
        else{$cadWarning+=' 채팅 창은 열지 못했어요. 상단 채팅에서 다시 열 수 있어요.'}
    }else{
        CD-RestoreZone
        if($maximizeAssistant -and $script:detachedChat -and !$script:detachedChat.IsDisposed){CD-Dock}
    }
    if($layout['Evidence'] -and !(MR-Enabled)){
        if(!$script:azReference -or $script:azReference.Window.IsDisposed -or !$script:azReference.Window.Visible){
            $l=[Windows.Forms.Label]::new();$l.Text='참고자료를 선택하거나 답변에 표시된 위치를 눌러주세요.';$l.Padding=[Windows.Forms.Padding]::new(12)
            AZ-SetReferenceControl $l '검토 참고자료'
        }
        $script:azReference.Window.WindowState='Normal'
        $script:azReference.Window.Bounds=$layout['Evidence']
    }elseif($script:azReference -and !$script:azReference.Window.IsDisposed){$script:azReference.Window.Close()}
    AR-CadState
    if(MR-Enabled){MR-PositionExistingPdf -Force}
    '배치를 적용했어요.'+$cadWarning
}
function AZ-Clear {
    $script:azOpenAllowed=$false
    if(!$script:azActive){
        CD-RestoreZone
        if($script:azCadLease){try{[void][ArtCraftCadDock]::Restore($script:azCadLease)}catch{};$script:azCadLease=$null}
        return
    }
    $before=$script:azBefore;$script:azActive=$null;$script:azBefore=$null
    CD-RestoreZone
    if($script:azReference -and !$script:azReference.Window.IsDisposed){$script:azReference.Window.Close()}
    try{AZ-RestoreLayoutChrome}catch{}
    if($script:azCadLease){try{[void][ArtCraftCadDock]::Restore($script:azCadLease)}catch{};$script:azCadLease=$null}
    if($before){
        if($script:artShell){$script:artShell.SetCompact([bool]$before.Compact)}
        $f.WindowState='Normal'
        $f.MinimumSize=$before.Minimum
        if(@(AZ-Screens|Where-Object {$_.Work.IntersectsWith($before.Bounds)}).Count){$f.Bounds=$before.Bounds}
        $f.WindowState=$before.WindowState
    }
    AR-CadState
}

function AZ-CadRequest([int]$Port,[string]$Method,[hashtable]$Params){
    $token=Read-CraftNavigationToken $Port Inspect $script:appDir
    Invoke-CraftTransport -Port $Port -Action Inspect -Request @{id=1;token=$token;method=$Method;params=$Params}
}
function AZ-HideCadTools($Target){
    if($script:azChrome -and ($script:azChrome.Port -ne $Target.Port -or $script:azChrome.Handle -ne $Target.Handle)){try{AZ-RestoreCadTools}catch{$script:azChrome=$null}}
    $u=(AZ-CadRequest $Target.Port 'ui.inspect' @{}).ui
    $old=@{};$hide=@{}
    foreach($key in 'showToolsets','showPalettes','showToolbar','inWindowMenu'){
        if($u.PSObject.Properties[$key] -and $u.$key -is [bool]){$old[$key]=$u.$key;$hide[$key]=$false}
    }
    if($hide.Count -lt 3){throw 'CADCraft 도구 상태를 확인하지 못했습니다.'}
    if(!$script:azChrome){$script:azChrome=[pscustomobject]@{Port=$Target.Port;Handle=$Target.Handle;Exe=$Target.Exe;Settings=$old}}
    $null=AZ-CadRequest $Target.Port 'ui.set' $hide
    $got=(AZ-CadRequest $Target.Port 'ui.inspect' @{}).ui
    foreach($key in $hide.Keys){if($got.$key -ne $false){throw 'CADCraft 도구 상태를 확인하지 못했습니다.'}}
}
function AZ-RestoreCadTools {
    $c=$script:azChrome
    if(!$c){return}
    $check=[ArtCraftCadDock]::InspectZone($c.Port,$c.Exe)
    if($check.WindowHandle -ne $c.Handle -or $check.Status -cne 'zone_window_found'){throw '이전에 숨긴 CADCraft 창을 확인할 수 없습니다.'}
    $now=(AZ-CadRequest $c.Port 'ui.inspect' @{}).ui
    $reset=@{}
    foreach($k in $c.Settings.Keys){if($now.$k -eq $false -and $c.Settings[$k] -eq $true){$reset[$k]=$true}}
    if($reset.Count){
        $null=AZ-CadRequest $c.Port 'ui.set' $reset
        $got=(AZ-CadRequest $c.Port 'ui.inspect' @{}).ui
        foreach($k in $reset.Keys){if($got.$k -ne $true){throw 'CADCraft 도구가 돌아왔는지 확인하지 못했어요.'}}
    }
    $script:azChrome=$null
}
function AZ-EditorZones($State) {
    foreach($k in 'Cad','Evidence','Assistant','Chat'){
        $g=$State.Rows[$k]
        $device=if($g.Device.SelectedItem){$g.Device.SelectedItem.Device}else{''}
        AZ-NewZone $k $device ([int]$g.Values[0].Value) ([int]$g.Values[1].Value) ([int]$g.Values[2].Value) ([int]$g.Values[3].Value)
    }
}
function AZ-PutEditor($State,$Zones){
    foreach($z in @($Zones)){
        if(!$State.Rows.ContainsKey([string]$z.Role)){continue}
        $g=$State.Rows[$z.Role];$wanted=[string]$z.Device
        if($wanted -and $g.Device.Items.Device -cnotcontains $wanted){
            [void]$g.Device.Items.Add([pscustomobject]@{Device=$wanted;Caption='연결 안 됨 · '+$wanted})
        }
        for($i=0;$i -lt $g.Device.Items.Count;$i++){
            if($g.Device.Items[$i].Device -ceq $wanted){$g.Device.SelectedIndex=$i;break}
        }
        $arr=@($z.X,$z.Y,$z.W,$z.H)
        for($i=0;$i -lt 4;$i++){$g.Values[$i].Value=[Math]::Max(0,[Math]::Min(100,[int]$arr[$i]))}
    }
    $State.Preview.Invalidate()
}
function AZ-Capture($State){
    $a=@(AZ-EditorZones $State)
    $mainZone=AZ-AsZone 'Assistant' $f.Bounds $State.Screens
    if($mainZone){$a[2]=$mainZone}
    if($script:detachedChat -and !$script:detachedChat.IsDisposed -and $script:detachedChat.Visible){
        $w=$script:detachedChat
        $cb=if($w.WindowState -eq 'Normal'){$w.Bounds}else{$w.RestoreBounds}
        $chatZone=AZ-AsZone 'Chat' $cb $State.Screens
        if($chatZone){$a[3]=$chatZone}
    }
    if($script:azReference -and !$script:azReference.Window.IsDisposed){
        $e=AZ-AsZone 'Evidence' $script:azReference.Window.Bounds $State.Screens
        if($e){$a[1]=$e}
    }
    try{
        $t=AZ-CadTarget -WindowOnly
        if($t.Device -and $t.Zone.Count -eq 4 -and $t.Zone[2] -ge 10 -and $t.Zone[3] -ge 10){
            $a[0]=AZ-NewZone 'Cad' $t.Device $t.Zone[0] $t.Zone[1] $t.Zone[2] $t.Zone[3]
        }
    }catch{}
    AZ-PutEditor $State @($a|Where-Object {$_})
    $State.Message.Text='열려 있는 창의 위치를 읽었어요. 없는 창의 설정은 그대로 뒀어요.'
}
function Show-ArtCraftZonesEditor {
    param([switch]$Startup,$StartupSplashState=$null)
    if($script:job -or $script:agentRun -or $script:urRun){return}
    $screens=@(AZ-Screens)
    $dlg=[Windows.Forms.Form]::new();$dlg.Name='ArtCraftZonesDialog';$dlg.Text='검토 창 배치'
    $dlg.Size=[Drawing.Size]::new(800,658);$dlg.StartPosition='CenterParent';$dlg.Font=$f.Font
    $dlg.MinimumSize=[Drawing.Size]::new(720,594)
    try{
        $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill';$grid.ColumnCount=1;$grid.RowCount=7;$grid.Padding=[Windows.Forms.Padding]::new(12)
        foreach($height in 38,182,150,48,31,44){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,$height))}
        [void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100))
        $dlg.Controls.Add($grid)
        $intro=[Windows.Forms.Label]::new();$intro.Dock='Fill'
        $intro.Text='지금 열린 창은 배치 적용으로 이동합니다. 시작과 새 창 옵션은 내 배치 저장으로 기억합니다.'
        $grid.Controls.Add($intro,0,0)
        $preview=[Windows.Forms.Panel]::new();$preview.Name='ArtCraftZonesPreview';$preview.Dock='Fill';$preview.BackColor=[Drawing.Color]::FromArgb(235,242,249)
        $grid.Controls.Add($preview,0,1)
        $table=[Windows.Forms.TableLayoutPanel]::new();$table.ColumnCount=6;$table.RowCount=5;$table.Dock='Fill'
        foreach($width in 105,275,68,68,68,68){[void]$table.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Absolute,$width))}
        $grid.Controls.Add($table,0,2)
        $header=@('창','모니터','왼쪽 %','위 %','너비 %','높이 %')
        for($i=0;$i -lt 6;$i++){$l=[Windows.Forms.Label]::new();$l.Text=$header[$i];$l.AutoSize=$true;$table.Controls.Add($l,$i,0)}
        $labels=@{Cad='도면';Evidence='참고자료';Assistant='도우미';Chat='채팅'}
        $rows=@{};$row=1
        foreach($key in 'Cad','Evidence','Assistant','Chat'){
            $l=[Windows.Forms.Label]::new();$l.Text=$labels[$key];$l.AutoSize=$true;$table.Controls.Add($l,0,$row)
            $combo=[Windows.Forms.ComboBox]::new();$combo.Name='ArtCraftZone'+$key+'Monitor';$combo.DropDownStyle='DropDownList';$combo.DisplayMember='Caption';$combo.Dock='Fill'
            [void]$combo.Items.Add([pscustomobject]@{Device='';Caption='이 창은 배치하지 않음'})
            $combo.Items.AddRange([object[]]$screens);$table.Controls.Add($combo,1,$row)
            $nums=@()
            for($i=0;$i -lt 4;$i++){
                $t=[Windows.Forms.NumericUpDown]::new();$t.Width=58
                $t.Name='ArtCraftZone'+$key+@('X','Y','W','H')[$i]
                $t.Minimum=0;$t.Maximum=100;$t.Value=if($i -lt 2){0}else{100}
                $table.Controls.Add($t,($i+2),$row);$nums+=@($t)
            }
            $rows[$key]=[pscustomobject]@{Device=$combo;Values=$nums};$row++
        }
        $actions=[Windows.Forms.FlowLayoutPanel]::new();$actions.Dock='Fill';$grid.Controls.Add($actions,0,3)
        $dual=Add-Button $actions '24+19인치 추천';$dual.Name='ArtCraftZonesDual'
        $dual.AccessibleDescription='큰 화면: 도면과 세로 A4 참고자료, 보조 화면: 도우미 최대화(분석·채팅)'
        $single=Add-Button $actions '한 화면 추천';$single.Name='ArtCraftZonesSingle'
        $capture=Add-Button $actions '현재 위치 가져오기';$capture.Name='ArtCraftZonesCapture'
        $stock=AZ-CurrentStock
        $chrome=AZ-NewLayoutChrome $stock
        $actions.Controls.Add($chrome)
        $opts=[Windows.Forms.FlowLayoutPanel]::new();$opts.Dock='Fill';$opts.WrapContents=$false;$grid.Controls.Add($opts,0,4)
        $startupBox=[Windows.Forms.CheckBox]::new();$startupBox.Name='ArtCraftZonesShowOnStartup';$startupBox.Text='시작할 때 배치 설정 열기';$startupBox.AutoSize=$true;$opts.Controls.Add($startupBox)
        $requestBox=[Windows.Forms.CheckBox]::new();$requestBox.Name='ArtCraftZonesRequestOnOpen';$requestBox.Text='새로 여는 창에도 매번 지정 위치 적용';$requestBox.AutoSize=$true;$requestBox.Checked=$true;$opts.Controls.Add($requestBox)
        $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.Dock='Fill';$grid.Controls.Add($buttons,0,5)
        $apply=Add-Button $buttons '배치 적용';$apply.Name='ArtCraftZonesApply';Paint-Primary $apply
        $save=Add-Button $buttons '내 배치 저장';$save.Name='ArtCraftZonesSave'
        $clear=Add-Button $buttons '배치 해제';$clear.Name='ArtCraftZonesClear'
        $dismiss=Add-Button $buttons $(if($Startup){'이번에는 건너뛰기'}else{'닫기'})
        $dismiss.Name='ArtCraftZonesDismiss';$dismiss.DialogResult=[Windows.Forms.DialogResult]::Cancel
        $dlg.CancelButton=$dismiss
        $msg=[Windows.Forms.Label]::new();$msg.Dock='Fill';$grid.Controls.Add($msg,0,6)
        if($stock){
            try{
                $cadWindow=AZ-CadTarget -WindowOnly
                if(!$cadWindow.Controlled){$msg.Text='열린 CADCraft 창은 배치할 수 있어요. 도구를 숨기려면 먼저 CADCraft 제어를 연결하세요.'}
            }catch{}
        }
        $s=[pscustomobject]@{Screens=$screens;Rows=$rows;Preview=$preview;Message=$msg;Chrome=$chrome;StockCadCraft=$stock;Saved=$null;ShowOnStartup=$startupBox;RequestOnOpen=$requestBox}
        $dlg.Tag=$s;$preview.Tag=$s
        foreach($g in $rows.Values){
            $g.Device.Tag=$s;$g.Device.Add_SelectedIndexChanged({param($sender,$e);$sender.Tag.Preview.Invalidate()})
            foreach($v in $g.Values){$v.Tag=$s;$v.Add_ValueChanged({param($sender,$e);$sender.Tag.Preview.Invalidate()})}
        }
        $preview.Add_Paint({
            param($sender,$evt)
            $e=$sender.Tag
            if(!$e.Screens.Count){return}
            $minX=($e.Screens.Work.Left|Measure-Object -Minimum).Minimum;$minY=($e.Screens.Work.Top|Measure-Object -Minimum).Minimum
            $maxX=($e.Screens.Work.Right|Measure-Object -Maximum).Maximum;$maxY=($e.Screens.Work.Bottom|Measure-Object -Maximum).Maximum
            $scale=[Math]::Min(($sender.Width-36)/[double]($maxX-$minX),($sender.Height-20)/[double]($maxY-$minY))
            if($scale -le 0){return}
            $gg=$evt.Graphics
            foreach($sc in $e.Screens){
                $w=$sc.Work
                $x=[int](18+($w.X-$minX)*$scale);$y=[int](10+($w.Y-$minY)*$scale)
                $gg.DrawRectangle([Drawing.Pens]::SlateGray,$x,$y,[int]($w.Width*$scale),[int]($w.Height*$scale))
            }
            try{$zones=AZ-Resolve @(AZ-EditorZones $e) $e.Screens}catch{return}
            $brush=@{Cad=[Drawing.Brushes]::LightSkyBlue;Evidence=[Drawing.Brushes]::PaleGreen;Assistant=[Drawing.Brushes]::Wheat;Chat=[Drawing.Brushes]::Thistle}
            $word=@{Cad='도면';Evidence='참고자료';Assistant='도우미';Chat='채팅'}
            foreach($key in $zones.Keys){
                $r=$zones[$key];if(!$r){continue}
                $x=[int](18+($r.X-$minX)*$scale);$y=[int](10+($r.Y-$minY)*$scale)
                $gg.FillRectangle($brush[$key],$x,$y,[Math]::Max(1,[int]($r.Width*$scale)-1),[Math]::Max(1,[int]($r.Height*$scale)-1))
                $gg.DrawString($word[$key],$sender.Font,[Drawing.Brushes]::MidnightBlue,[single]($x+4),[single]($y+4))
            }
        })
        foreach($b in $dual,$single,$capture,$apply,$save,$clear){$b.Tag=$s}
        $dual.Add_Click({param($b,$e)
            try{AZ-PutEditor $b.Tag @(AZ-Preset 'dual' $b.Tag.Screens);$b.Tag.Chrome.Checked=[bool]$b.Tag.StockCadCraft;$b.Tag.Message.Text='큰 화면: 도면·세로 A4 참고자료. 보조 화면: 도우미 최대화. 분석과 채팅은 같은 창에서 열립니다.'}catch{$b.Tag.Message.Text=$_.Exception.Message}
        })
        $single.Add_Click({param($b,$e);try{AZ-PutEditor $b.Tag @(AZ-Preset 'single' $b.Tag.Screens);$b.Tag.Chrome.Checked=$false}catch{$b.Tag.Message.Text=$_.Exception.Message}})
        $capture.Add_Click({param($b,$e);AZ-Capture $b.Tag})
        $apply.Add_Click({param($b,$e);try{$b.Tag.Message.Text=AZ-Apply @(AZ-EditorZones $b.Tag) ($b.Tag.StockCadCraft -and $b.Tag.Chrome.Checked) ([bool]$b.Tag.RequestOnOpen.Checked);Set-Status $b.Tag.Message.Text}catch{$b.Tag.Message.Text=$_.Exception.Message}})
        $save.Add_Click({param($b,$e)
            try{
                $z=@(AZ-EditorZones $b.Tag);$null=AZ-Resolve $z @(AZ-Screens)
                $next=[ordered]@{Schema='artcraft-window-zones-1';Rows=$z;HideChrome=(AZ-LayoutChromePreference $b.Tag $b.Tag.Saved);ShowOnStartup=[bool]$b.Tag.ShowOnStartup.Checked;RequestOnOpen=[bool]$b.Tag.RequestOnOpen.Checked}
                AP-Write (AZ-PreferencesPath) $next
                AZ-SetSavedOpenLayout $next
                if($script:azActive -and $script:azSavedOpen){$script:azActive.OpenLayout=$script:azSavedOpen}
                $b.Tag.Saved=$next
                $b.Tag.Message.Text='이 PC의 내 배치로 저장했어요.'
            }catch{$b.Tag.Message.Text=$_.Exception.Message}
        })
        $clear.Add_Click({param($b,$e);AZ-Clear;$b.Tag.Message.Text='사용자 배치를 해제했어요.'})
        $pref=$null
        try{$pref=AZ-ReadPrefs}catch{$msg.Text=$_.Exception.Message}
        $s.Saved=$pref
        $startupBox.Checked=[bool]($pref -and $pref.ShowOnStartup -eq $true)
        $requestBox.Checked=AZ-RequestOnOpen $pref
        if($pref -and $pref.Rows.Count -in 3,4){AZ-PutEditor $s $pref.Rows;$chrome.Checked=($stock -and [bool]$pref.HideChrome)}
        elseif($screens.Count -ge 2){AZ-PutEditor $s @(AZ-Preset 'dual' $screens);$chrome.Checked=$stock}
        else{AZ-PutEditor $s @(AZ-Preset 'single' $screens)}
        if($Startup -and $StartupSplashState -and !$StartupSplashState.Stop){
            $dlg.Tag|Add-Member NoteProperty LaunchSplash $StartupSplashState -Force
            $dlg.Add_Shown({
                param($sender,$e)
                Confirm-ArtCraftStartupSurface $sender.Tag.LaunchSplash $sender 'layout'
            })
        }
        [void]$dlg.ShowDialog($f)
    }finally{$dlg.Dispose()}
}
