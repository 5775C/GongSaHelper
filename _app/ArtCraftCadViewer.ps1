#Requires -Version 5.1
function CVX-Path([string]$Value,[string]$AppDir) {
    if(!$Value){return}
    try{
        $path=Resolve-CadAskPath -AppDir $AppDir -Value $Value
        if(Test-ArtCraftLocalCadExe $path){$path}
    }catch{}
}
function CVX-ViewerChoice([string]$Mode,[string]$AppDir,$Config){
    $path=switch -CaseSensitive ($Mode){
        'Custom' {CVX-Path ([string]$Config.CadViewerCustomExe) $AppDir}
        'CADCraft' {Resolve-ArtCraftCadCraftExecutable -AppDir $AppDir}
    }
    if($path){[pscustomobject]@{Kind=$Mode;Path=$path}}
}
function CVX-ProjectKey($Project){
 if(!$Project){return 'session'}
 [string]$Project.Id+'|'+[string]$Project.Path
}
function CVX-ReadPreference($Project){
 if(!$Project){return $script:cvxSessionViewer}
 $db=AD-ProjectDb $Project
 if(![IO.File]::Exists($db)){return}
 if(!@(AD-Query $db "SELECT 1 AS ok FROM sqlite_schema WHERE type='table' AND name='ac_cad_viewer_choice_public';" -ReadOnly).Count){return}
 $row=@(AD-Query $db 'SELECT viewer FROM ac_cad_viewer_choice_public WHERE slot=1;' -ReadOnly)
 if($row.Count -eq 1 -and $row[0].viewer -cin 'Custom','CADCraft'){[string]$row[0].viewer}
}
function CVX-Preference {
 $key=CVX-ProjectKey $script:managedProject
 if($script:cvxPreferenceKey -cne $key){
    $script:cvxPreference=CVX-ReadPreference $script:managedProject
    $script:cvxPreferenceKey=$key
    $script:cvxSpec=$null
 }
 $script:cvxPreference
}
function CVX-WritePreference($Project,[string]$Mode,[switch]$First){
 if($Mode -cnotin 'Custom','CADCraft'){throw '공사에서 사용할 도면 뷰어를 확인해 주세요.'}
 $key=CVX-ProjectKey $Project
 if($key -cne (CVX-ProjectKey $script:managedProject)){throw '공사가 바뀌었어요. 도면 뷰어를 다시 선택해 주세요.'}
 if($Project){
    $db=AD-ProjectDb $Project
    $value=AD-Literal $Mode
    $write=if($First){"INSERT OR IGNORE INTO ac_cad_viewer_choice_public(slot,viewer) VALUES(1,$value);"}else{"INSERT INTO ac_cad_viewer_choice_public(slot,viewer) VALUES(1,$value) ON CONFLICT(slot) DO UPDATE SET viewer=excluded.viewer;"}
    AD-Exec $db ("BEGIN IMMEDIATE; CREATE TABLE IF NOT EXISTS ac_cad_viewer_choice_public(slot INTEGER PRIMARY KEY CHECK(slot=1), viewer TEXT NOT NULL CHECK(viewer IN ('Custom','CADCraft'))); "+$write+' COMMIT;')
    $Mode=CVX-ReadPreference $Project
 }elseif(!$First -or !$script:cvxSessionViewer){$script:cvxSessionViewer=$Mode}
 else{$Mode=$script:cvxSessionViewer}
 $script:cvxPreferenceKey=$key
 $script:cvxPreference=$Mode
 $script:cvxSpec=$null
 $script:cvxCraftPid=$null
 if(Get-Command DT-SyncChromeToggle -ErrorAction SilentlyContinue){DT-SyncChromeToggle}
 if($script:cadViewerSettings -and $script:cadViewerSettings.Mode){
    $script:cadViewerSettings.Mode.Text=CVX-QuickCaption (CVX-Current) $script:appDir
 }
 $Mode
}
# The default is the official CADCraft GUI; a custom app is never auto-discovered.
function CVX-CanChooseProjectViewer {
    [bool]($script:managedProject -and (CVX-ViewerChoice 'Custom' $script:appDir $script:appConfig))
}
function CVX-Current {
    $mode=CVX-Preference
    if($mode -ceq 'Custom'){
        $custom=CVX-ViewerChoice 'Custom' $script:appDir $script:appConfig
        if($custom){return $custom}
    }
    CVX-ViewerChoice 'CADCraft' $script:appDir $script:appConfig
}
function CVX-IsCustom { (CVX-Current).Kind -ceq 'Custom' }
function CVX-ChooseDialog($Owner,[bool]$BuiltInAvailable){
 if(!$Owner){$Owner=$f}
 $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftProjectCadViewerChoice';$w.Text='이 공사의 도면 뷰어 선택'
 $w.StartPosition='CenterParent';if($Owner){$w.Font=$Owner.Font};$w.FormBorderStyle='FixedDialog';$w.MinimizeBox=$false;$w.MaximizeBox=$false
 $w.ClientSize=[Drawing.Size]::new(570,245)
 $main=[Windows.Forms.TableLayoutPanel]::new();$main.Dock='Fill';$main.Padding=[Windows.Forms.Padding]::new(16);$main.ColumnCount=1;$main.RowCount=4
 foreach($h in 34,68,68,37){[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',$h))}
 $w.Controls.Add($main)
 $intro=[Windows.Forms.Label]::new();$intro.Dock='Fill';$intro.Text='이 공사에서 DWG·DXF를 열 때 사용할 뷰어를 고르세요.'
 $main.Controls.Add($intro,0,0)
 $i=0
 foreach($x in @(
    @('사용자 지정 CAD','설정에서 지정한 실행파일로 도면을 엽니다.','Custom'),
    @('공식 CADCraft','공식 설치본 또는 런타임에 추가한 포터블 GUI를 엽니다.','CADCraft')
 )){
    $i++
    $button=[Windows.Forms.Button]::new();$button.Name='ArtCraftProjectCadChoice'+$x[2];$button.Dock='Fill'
    $button.Text=$x[0]+[Environment]::NewLine+$x[1];$button.Tag=$x[2];$button.TextAlign='MiddleLeft'
    $button.Enabled=($x[2] -ceq 'Custom' -or $BuiltInAvailable)
    if(!$button.Enabled){$button.Text=$x[0]+[Environment]::NewLine+'공식 CADCraft GUI를 찾지 못했어요.'}
    $button.Add_Click({param($o,$e);$dlg=$o.FindForm();$dlg.Tag=$o.Tag;$dlg.DialogResult='OK'})
    $main.Controls.Add($button,0,$i)
 }
 $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.FlowDirection='RightToLeft'
 $cancel=[Windows.Forms.Button]::new();$cancel.Text='취소';$cancel.DialogResult='Cancel';$bar.Controls.Add($cancel);$main.Controls.Add($bar,0,3);$w.CancelButton=$cancel
 try{
    $answer=if($Owner){$w.ShowDialog($Owner)}else{$w.ShowDialog()}
    if($answer -eq 'OK'){[string]$w.Tag}
 }finally{$w.Dispose()}
}
function CVX-ChooseProjectViewer($Owner,[switch]$First){
 $project=$script:managedProject
 $cad=CVX-ViewerChoice 'Custom' $script:appDir $script:appConfig
 $built=CVX-ViewerChoice 'CADCraft' $script:appDir $script:appConfig
 if($cad){$mode=CVX-ChooseDialog $Owner ([bool]$built)}
 elseif($built){
    if($First){$null=CVX-WritePreference $project 'CADCraft' -First}
    return $built
 }
 else{throw '공식 CADCraft GUI를 설치하거나 실행 파일을 설정해 주세요.'}
 if(!$mode){return}
 $null=CVX-WritePreference $project $mode -First:$First
 CVX-Current
}
function CVX-RequireForOpen($Owner=$f){
    $choice=CVX-Current
    if(!$choice -and (CVX-CanChooseProjectViewer)){$choice=CVX-ChooseProjectViewer $Owner -First}
    if(!$choice){throw '공식 CADCraft GUI를 설치하거나 설정에서 사용할 CAD 실행 파일을 지정해 주세요.'}
    $choice
}
function CVX-IsBundledCraft { $false }
function CVX-EnsureCraft([int]$Port=0,[switch]$Reconnect){
 $choice=CVX-Current
 if(!$choice -or $choice.Kind -cne 'CADCraft'){throw '이 공사에 공식 CADCraft가 선택되어 있지 않아요.'}
 if($Port -and [int]$script:appConfig.CadCraftPort -ne $Port){throw 'CADCraft 제어 설정이 바뀌었어요. 앱을 다시 열어 주세요.'}
 if(!('ArtCraftCadLaunch' -as [type])){Add-Type -Path (Join-Path $script:appDir 'ArtCraftCadLaunch.cs') -ErrorAction Stop}
 $activePort=[int]$script:appConfig.CadCraftPort
 if($Reconnect -and (CVX-IsBundledCraft)){
  # A slow launch may still register the listener/token. Never start a second
  # live instance or terminate one with drawings open.
  $script:cvxCraftPid=0
  $wait=[Diagnostics.Stopwatch]::StartNew()
  do{
   $p=[ArtCraftCadLaunch]::ProbeControl($activePort,$choice.Path)
   if($p.Status -ceq 'port_occupied' -or ($p.Status -ceq 'free' -and ![ArtCraftCadLaunch]::HasExactProcess($choice.Path))){break}
   if($p.Status -ceq 'controlled'){
    $t=Get-CraftTokenPath -Port $activePort -AppDir $script:appDir
    if([IO.File]::Exists($t)){break}
   }
   Start-Sleep -Milliseconds 100
  }while($wait.ElapsedMilliseconds -lt 2600)
 }
 $probe=[ArtCraftCadLaunch]::ProbeControl($activePort,$choice.Path)
 if($script:cvxCraftPid -and $probe.Status -ceq 'controlled' -and $script:cvxCraftPid -eq $probe.ProcessId -and
     [IO.File]::Exists((Get-CraftTokenPath -Port $activePort -AppDir $script:appDir))){return}
 $start=Join-Path $script:appDir 'Start-CADCraft-Control.ps1'
 $state=& $start -Startup -PassThru -ViewerExecutablePath $choice.Path
 if($state.Status -cnotin 'started','already_running'){
  $message=switch -CaseSensitive ($state.Status){
   'port_occupied' {'다른 프로그램이 CADCraft 제어 포트를 사용 중이에요. 설정에서 포트를 확인해 주세요.';break}
   'existing_uncontrolled' {'다른 방식으로 열린 CADCraft 창에 연결할 수 없어요. 작업을 저장하고 그 창을 직접 닫은 뒤 다시 시도하세요.';break}
   'control_token_missing' {'열린 CADCraft 창의 제어 정보를 확인하지 못했어요. 작업을 저장하고 그 창을 직접 닫은 뒤 다시 시도하세요.';break}
   default {'공식 CADCraft가 아직 응답하지 않아요. 열린 도면을 자동으로 닫지 않았습니다.'}
  }
  if($state.Status -cin 'startup_in_progress','unavailable'){throw (New-CraftReconnectException 'startup' 'Ensure' $message)}
  throw $message
 }
 if(!$state.ProcessId){throw '공식 CADCraft 프로세스를 확인하지 못했어요.'}
 $script:cvxCraftPid=$state.ProcessId
}
function CVX-StartCustom([string]$Exe){
    if(!(Test-ArtCraftLocalCadExe $Exe)){throw '사용자 지정 CAD 실행 파일을 확인해 주세요.'}
    $null=Start-Process -FilePath $Exe -WorkingDirectory (Split-Path -Parent $Exe) -ErrorAction Stop
}
function CVX-QuickCaption($Choice,[string]$AppDir){
 if(!$Choice){return '미선택'}
 if($Choice.Kind -ceq 'Custom'){return '사용자 지정 CAD'}
 '공식 CADCraft'
}
function CVX-QuickChoices([string]$AppDir,$Config){
 foreach($kind in 'Custom','CADCraft'){
    $choice=CVX-ViewerChoice $kind $AppDir $Config
    if($choice){[pscustomobject]@{Mode=$kind;Choice=$choice;Caption=(CVX-QuickCaption $choice $AppDir)}}
 }
}
function CVX-ApplyQuickChoice($Picked,$Owner){
 if(!$Picked -or $Picked.Mode -cnotin 'Custom','CADCraft' -or !$Picked.Choice){return}
 if($script:job -or $script:agentRun -or $script:urRun -or $script:dtChromeBusy){throw '진행 중인 작업이 끝난 뒤 도면 뷰어를 바꿔 주세요.'}
 $actual=CVX-ViewerChoice $Picked.Mode $script:appDir $script:appConfig
 if(!$actual -or $actual.Path -ine $Picked.Choice.Path){throw '선택한 뷰어 경로가 바뀌었어요. 목록을 다시 열어 주세요.'}
 $null=CVX-WritePreference $script:managedProject $Picked.Mode
 '이 공사의 도면을 '+(CVX-QuickCaption $actual $script:appDir)+'로 열어요. 이미 열린 창은 그대로 둡니다.'
}
function CVX-AddSettings($Panel,$Config){
 Add-Label $Panel '현재 공사의 도면 뷰어'
 $mode=Add-Field $Panel 25 480;$mode.ReadOnly=$true;$mode.Name='ArtCraftCadViewerMode'
 $pick=Add-Button $Panel '공사 뷰어 선택…';$pick.Name='ArtCraftProjectCadViewerPick';$pick.Enabled=CVX-CanChooseProjectViewer
 $pick.Add_Click({
    param($o,$e)
    try{if(!$script:managedProject){throw '공사를 먼저 열어 주세요.'};$null=CVX-ChooseProjectViewer ($o.FindForm());DT-SyncChromeToggle;HES-Refresh; if($script:cadViewerSettings){$script:cadViewerSettings.Mode.Text=CVX-QuickCaption (CVX-Current) $script:appDir}}
    catch{Set-Status $_.Exception.Message}
 })
 Add-Label $Panel '사용자 지정 CAD 경로'
 $a=Add-Field $Panel 25 480;$a.Name='ArtCraftCustomCadExe';$a.Text=[string]$Config.CadViewerCustomExe;$a.ReadOnly=$false
 $browse=Add-Button $Panel 'CAD 실행파일 찾아보기…';$browse.Name='ArtCraftCadViewerBrowse';$browse.Tag=$a
 $browse.Add_Click({
    param($o,$e)
    $dlg=[Windows.Forms.OpenFileDialog]::new()
    try{
        $dlg.Title='CAD 실행 파일 선택';$dlg.Filter='실행 파일 (*.exe)|*.exe';$dlg.CheckFileExists=$true
        if($dlg.ShowDialog($o.FindForm()) -eq 'OK'){
            $p=CVX-Path $dlg.FileName $script:appDir
            if($p){$o.Tag.Text=$p}else{Set-Status '정상적인 로컬 실행 파일을 선택해 주세요.'}
        }
    }finally{$dlg.Dispose()}
 })
 @{Mode=$mode;Cad=$a;Pick=$pick;Browse=$browse}
}
function CVX-SaveSettings($Updated,$Controls,$Disk){
 $Updated.CadViewerMode='Auto'
 $Updated.CadViewerCraftExe=''
 $Updated.CadViewerCustomExe=if($Controls){$Controls.Cad.Text}else{$Disk.CadViewerCustomExe}
}
function CVX-VerifyWork($Work){
 if(!$Work -or !$Work.DrawingPath -or $Work.CurrentSha -cnotmatch '^[a-f0-9]{64}$' -or $Work.CurrentSha -cne $Work.SourceSha -or $Work.CurrentSha -cne $Work.RecordedSha){throw '검증할 도면 사본을 찾지 못했어요.'}
 $w=Get-CadWorkCopy -DrawingPath $Work.DrawingPath -WorkRoot $Work.WorkRoot
 if(!$w -or $w.CurrentSha -cne $Work.CurrentSha -or $w.ManifestSha -cne $Work.ManifestSha){throw '도면 사본이나 개정이 달라져 이동하지 않았어요.'}
}
function CVX-DisplayWork($Work,$Target=$null,[int]$Zoom=15,[switch]$NoRaise){
    $viewer=CVX-Current
    if(!$viewer -or $viewer.Kind -cne 'Custom' -or !(Test-ArtCraftLocalCadExe $viewer.Path)){throw '사용자 지정 CAD 실행 파일을 확인해 주세요.'}
    CVX-VerifyWork $Work
    $path=[IO.Path]::GetFullPath($Work.DrawingPath)
    $null=Start-Process -FilePath $viewer.Path -ArgumentList ('"'+$path+'"') -WorkingDirectory (Split-Path -Parent $viewer.Path) -ErrorAction Stop
    if(!$NoRaise){try{AZ-PlaceOnOpenCad}catch{}}
}
function CVX-DisplayRegistered($Project,$Row,$Target=$null,[int]$Zoom=15,[switch]$NoRaise){
    $w=Get-ArtCraftRegisteredDrawingWork $Project $Row
    CVX-DisplayWork $w $Target $Zoom -NoRaise:$NoRaise
}
function CVX-HitTarget($Hit){
 $r=$Hit.row
 if(!$r -or @($r.at).Count -lt 2){throw '검색한 객체의 좌표가 없어요.'}
 [pscustomobject]@{Layout='Model';Handle=[string]$r.handle;Layer=[string]$r.layer;X=$r.at[0];Y=$r.at[1];TextHeight=$r.height}
}

