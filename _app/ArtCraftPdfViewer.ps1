#Requires -Version 5.1
# Viewing a local PDF does not use the Poppler/text extraction configuration.
$script:artPdfLaunched=@{}

function PV-ModeKeys{'Auto','Default','Custom','Sumatra'}
function Get-ArtCraftPdfViewerMode([string]$Mode){
    if([string]::IsNullOrWhiteSpace($Mode)){return 'Auto'}
    if($Mode -iin 'PdfCraft','PdfXChange'){return 'Auto'}
    if($Mode -ceq 'SumatraOnly'){return 'Sumatra'}
    if($Mode -cnotin 'Auto','Default','Custom','Sumatra'){throw 'PDF 연결프로그램 종류를 다시 선택하세요.'}
    $Mode
}
function Assert-ArtCraftPdfLocalPath([string]$Path){
    if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path -match '[\x00-\x1f"<>|]' -or $Path.Substring(2).Contains(':')){
        throw 'PDF와 연결프로그램은 이 PC의 로컬 경로를 사용해 주세요.'
    }
    if(([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))).DriveType -notin 'Fixed','Removable','Ram'){
        throw 'PDF와 연결프로그램은 이 PC의 로컬 경로를 사용해 주세요.'
    }
}
function PV-SameLocalPath([string]$A,[string]$B){
    if(!$A -or !$B){return $false}
    try{[string]::Equals([IO.Path]::GetFullPath($A),[IO.Path]::GetFullPath($B),[StringComparison]::OrdinalIgnoreCase)}
    catch{return $false}
}
function PV-SumatraPortableExe([string]$AppDir){
    [IO.Path]::GetFullPath((Join-Path $AppDir 'runtime\SumatraPDF\SumatraPDF.exe'))
}
function PV-InstalledSumatraPaths {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){return}
    foreach($hive in @([Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine)){
        foreach($key in @('SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\SumatraPDF.exe','SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\SumatraPDF.exe')){
            $sub=$null
            try{
                $sub=$hive.OpenSubKey($key)
                if($sub){
                    $path=[Environment]::ExpandEnvironmentVariables(([string]$sub.GetValue('')).Trim().Trim('"'))
                    if($path){$path}
                }
            }catch{}finally{if($sub){$sub.Dispose()}}
        }
    }
    foreach($base in @($env:LOCALAPPDATA,$env:ProgramFiles,${env:ProgramFiles(x86)}) | Where-Object {$_}){
        Join-Path $base 'SumatraPDF\SumatraPDF.exe'
    }
    if(Get-Command PDS-DefaultPdfExecutable -ErrorAction SilentlyContinue){try{PDS-DefaultPdfExecutable}catch{}}
}
function Resolve-ArtCraftSumatraExecutable([string]$AppDir){
    foreach($path in @((PV-SumatraPortableExe $AppDir))+@(PV-InstalledSumatraPaths)){
        if(!$path){continue}
        try{return (Get-ArtCraftPdfViewerExecutable $AppDir 'Sumatra' $path)}catch{}
    }
}
function PV-SumatraChoice([string]$AppDir){
    $exe=Resolve-ArtCraftSumatraExecutable $AppDir
    if(!$exe){return [pscustomobject]@{Kind='Missing';Exe=''}}
    [pscustomobject]@{Kind='Sumatra';Exe=$exe}
}
function Test-ArtCraftSumatraIdentity([string]$Path){
    try{
        $info=[Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        if($info.ProductName -match '(?i)Sumatra\s*PDF' -or $info.FileDescription -match '(?i)Sumatra\s*PDF'){return $true}
        return $false
    }catch{return $false}
}

function PV-IsExcludedViewer([string]$Path){
    if([IO.Path]::GetFileNameWithoutExtension($Path) -match '(?i)^(?:pdfcraft(?:$|[-_ .])|PXCEditor$|PDFXEdit$|PDFXViewer$)'){return $true}
    try{
        $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        return [bool](($v.ProductName+' '+$v.FileDescription+' '+$v.OriginalFilename) -match '(?i)\b(?:pdfcraft\b|pdf[- ]?xchange\b|pxceditor\.exe\b|pdfxedit\.exe\b|pdfxviewer\.exe\b)')
    }catch{ return $false }
}
function Resolve-ArtCraftPdfViewerChoice([string]$AppDir,[string]$Mode,[string]$Value){
    $mode=Get-ArtCraftPdfViewerMode $Mode
    if($mode -ceq 'Auto' -or ($mode -ceq 'Sumatra' -and [string]::IsNullOrWhiteSpace($Value))){return (PV-SumatraChoice $AppDir)}
    [pscustomobject]@{Kind=$mode;Exe=(Get-ArtCraftPdfViewerExecutable $AppDir $mode $Value)}
}
function Get-ArtCraftPdfViewerExecutable([string]$AppDir,[string]$Mode,[string]$Value){
    if($Mode -ceq 'Default'){return ''}
    if(![string]::IsNullOrWhiteSpace($Value)){
        $candidate=Resolve-CadAskPath -AppDir $AppDir -Value $Value
    }else{$candidate=''}
    if(!$candidate){throw '설정에서 PDF 연결프로그램 실행 파일을 선택한 뒤 저장하세요.'}
    Assert-ArtCraftPdfLocalPath $candidate
    $item=Get-Item -LiteralPath $candidate -ErrorAction SilentlyContinue
    if(!$item -or $item.PSIsContainer -or $item.Extension -ine '.exe' -or $item.Length -lt 64 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw '저장된 PDF 연결프로그램 실행 파일을 찾지 못했어요. 설정에서 다시 선택하세요.'
    }
    if(PV-IsExcludedViewer $item.FullName){throw '이 PDF 연결프로그램은 더 이상 지원하지 않아요. 다른 PDF 뷰어를 선택해 주세요.'}
    if($Mode -ceq 'Sumatra' -and ($item.Name -inotmatch '^SumatraPDF(?:-[0-9]+(?:[.][0-9]+){1,3}(?:-(?:32|64|x64|x86|arm64))?)?[.]exe$' -or !(Test-ArtCraftSumatraIdentity $item.FullName))){
        throw '공식 SumatraPDF 실행 파일을 선택하세요.'
    }
    if($item.Name -match '^(cmd|powershell|pwsh|cscript|wscript|mshta|rundll32|regsvr32)\.exe$'){
        throw '명령 실행 프로그램 대신 PDF 뷰어를 선택하세요.'
    }
    $item.FullName
}
# Store viewer data apart from the official installed or portable application's
# own preferences. Drawing and evidence windows use different profiles.
function PV-SumatraProfile([switch]$Drawing){
    $base=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if(!$base){throw 'SumatraPDF 사용 설정을 저장할 로컬 폴더를 찾지 못했어요.'}
    $folder=Join-Path $base ('GongsaReview\SumatraPublic\'+$(if($Drawing){'drawing'}else{'evidence'}))
    CW-EnsureDirectory $folder
    $folder
}

function PV-NamedViewerPath([string]$Root,$Doc,[string]$Source,[string]$Sha){
    $name=if($Doc.Ext -ceq '.pdf'){[string]$Doc.Name}else{[IO.Path]::GetFileNameWithoutExtension([string]$Doc.Name)+'.pdf'}
    if($Doc.Id -cnotmatch '^[a-f0-9]{24}$' -or $Sha -cnotmatch '^[a-f0-9]{64}$' -or
       !(Test-ArtCraftIntakeLeaf $name) -or [IO.Path]::GetExtension($name) -ine '.pdf' -or
       $name -match '(?i)^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]|CONIN\$|CONOUT\$)(?:\.|$)'){
        throw '원본 이름으로 PDF를 열 수 없어요. 자료의 파일 이름을 확인해 주세요.'
    }
    if([IO.Path]::GetFileName($Source) -ceq $name){return $Source}
    $scratch=Join-Path $Root 'scratch'
    $dir=Join-Path (Join-Path $scratch 'pdf-view') $Doc.Id
    if($Doc.Ext -cne '.pdf'){$dir=Join-Path $dir $Sha}
    $path=[IO.Path]::GetFullPath((Join-Path $dir $name))
    Assert-ArtCraftPdfLocalPath $path
    # Keep canonical originals and stored links unchanged. Isolate names by
    # document ID, which already includes case, original name and byte hash.
    HPA-AtomicCopy $Source $path $Sha
    $path
}

function New-ArtCraftPdfViewerLaunch([string]$AppDir,[string]$Root,$Doc,[int]$Page=0,$Config=$null,[switch]$PreferSumatra,[switch]$LayoutDrawing){
    if($Page -lt 0){throw 'PDF 쪽 번호를 다시 확인하세요.'}
    if(!$Doc){throw '등록한 PDF를 선택하세요.'}
    $expected=[string]$Doc.Sha
    if([string]$Doc.Ext -ceq '.pdf'){$path=[IO.Path]::GetFullPath((E-OriginalPath $Root $Doc))}
    elseif(HPAR-IsHancom $Doc){
        $artifact=HPAR-Find $Root $Doc
        if(!$artifact){throw '이 개정의 한글 PDF 사본을 찾지 못했어요. 자료 분석을 다시 실행하세요.'}
        $path=$artifact.Path;$expected=$artifact.Sha
    }else{throw '등록한 PDF를 선택하세요.'}
    Assert-ArtCraftPdfLocalPath $path
    $file=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{
        $head=New-Object byte[] 5
        if($file.Read($head,0,5) -ne 5 -or [Text.Encoding]::ASCII.GetString($head) -cne '%PDF-'){
            throw '등록한 원본이 PDF 형식이 아닙니다.'
        }
        $file.Position=0
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$seen=([BitConverter]::ToString($sha.ComputeHash($file))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
        if($seen -cne $expected){throw '등록한 PDF 사본이 변경되었어요.'}
    }finally{$file.Dispose()}
    if(!$Config){$Config=Read-CadAskConfig -AppDir $AppDir}
    $mode=Get-ArtCraftPdfViewerMode ([string]$Config.PdfViewerMode)
    $choice=if($PreferSumatra){PV-SumatraChoice $AppDir}else{Resolve-ArtCraftPdfViewerChoice $AppDir $mode ([string]$Config.PdfViewerExecutable)}
    if($choice.Kind -ceq 'Missing'){throw '공식 SumatraPDF를 설치하거나 포터블 실행 파일을 _app/runtime/SumatraPDF/SumatraPDF.exe에 넣어 주세요.'}
    $mode=$choice.Kind;$exe=$choice.Exe
    $path=PV-NamedViewerPath $Root $Doc $path $expected
    $p=[Diagnostics.ProcessStartInfo]::new()
    $p.WorkingDirectory=[IO.Path]::GetDirectoryName($path)
    $profile=''
    if($mode -ceq 'Default'){
        # Shell associations can point at an excluded app. Do not launch an
        # unidentified association or bypass the normal viewer selection.
        if(!(Get-Command PDS-DefaultPdfExecutable -ErrorAction SilentlyContinue)){throw 'Windows 기본 PDF 앱을 확인하지 못했어요.'}
        $assoc=PDS-DefaultPdfExecutable
        if(!$assoc){throw 'Windows 기본 PDF 앱을 확인하지 못했어요. 설정에서 지원되는 PDF 뷰어를 선택해 주세요.'}
        if(PV-IsExcludedViewer $assoc){throw 'Windows 기본 PDF 앱은 이 프로그램에서 제외됐어요. 다른 PDF 뷰어를 선택해 주세요.'}
        $p.UseShellExecute=$true;$p.Verb='open';$p.FileName=$path
    }else{
        $p.UseShellExecute=$false;$p.FileName=$exe
        $fileArg='"'+$path+'"'
        if($mode -ceq 'Sumatra'){
            $p.WorkingDirectory=[IO.Path]::GetDirectoryName($exe)
            $profile=PV-SumatraProfile -Drawing:$LayoutDrawing
            $prefix='-appdata "'+$profile+'" '
            $p.Arguments=$prefix+$(if($Page -gt 0){'-page '+$Page.ToString([Globalization.CultureInfo]::InvariantCulture)+' '})+$fileArg
        }else{
            $p.Arguments=$fileArg
        }
    }
    $note=if($mode -ceq 'Sumatra'){if($Page){"SumatraPDF에 $Page 쪽 열기를 요청했어요."}else{'SumatraPDF로 PDF를 열었어요.'}}
        elseif($Page){"연결프로그램으로 PDF를 열었어요. $Page 쪽으로 이동해 주세요."}
        else{'연결프로그램으로 PDF를 열었어요.'}
    [pscustomobject]@{StartInfo=$p;Kind=$mode;Profile=$profile;LocalPath=$path;Page=$Page;PageRequested=[bool]($mode -ceq 'Sumatra' -and $Page -gt 0);Message=$note}
}
function Get-ArtCraftPdfZoneRole($Doc,$TagMap=$null){
    if(!$Doc -or $Doc.Ext -cne '.pdf' -or $Doc.VerifiedLaw){return 'Evidence'}
    if(Test-ArtCraftPdfDrawing $Doc $TagMap){return 'Cad'}
    'Evidence'
}
# A forwarding launch can outlive the review app. Recover only a unique
# native process with the selected executable and the exact managed profile.
function PV-RecoverSumatraProcess($Plan,[string]$Role){
    if(!$Plan.Profile){return}
    try{
        $recovered=@(foreach($row in @(Get-CimInstance Win32_Process -Filter "Name='SumatraPDF.exe'" -OperationTimeoutSec 3 -ErrorAction Stop)){
            if(!(PV-SameLocalPath $row.ExecutablePath $Plan.StartInfo.FileName)){continue}
            $hint=[regex]::Match([string]$row.CommandLine,'(?i)(?:^|\s)-appdata\s+"([^"]+)"(?:\s|$)')
            if(!$hint.Success -or !(PV-SameLocalPath $hint.Groups[1].Value $Plan.Profile)){continue}
            $p=[Diagnostics.Process]::GetProcessById([int]$row.ProcessId)
            try{
                $rec=[pscustomobject]@{Id=$p.Id;Start=$p.StartTime.ToUniversalTime().Ticks;Exe=$Plan.StartInfo.FileName;Label='SumatraPDF';Role=$Role;Profile=$Plan.Profile;PairedPreview=$false}
                $v=Get-ArtCraftPdfProcessWindow $rec
                if($v -and $v.Handle -ne [IntPtr]::Zero){$rec}
            }finally{$p.Dispose()}
        })
        if($recovered.Count -eq 1){$recovered[0]}
    }catch{}
}
function Open-ArtCraftExternalPdf([string]$Root,$Doc,[int]$Page=0,[string[]]$HighlightText=$null,[switch]$PreferSumatra,[switch]$WithPreview){
    # Open a current registered revision. Chat may supply an older copy of its role metadata.
    $latest=$null
    if($Doc.Id){
        $latest=@($script:catalog | Where-Object {$_.Id -ceq $Doc.Id -and $_.Sha -ceq $Doc.Sha -and $_.Case -ceq $Doc.Case} | Select-Object -First 1)[0]
    }
    $effectiveDoc=if($latest){$latest}else{$Doc}
    $tagMap=if($script:managedProject -and $script:managedProject.Case -ceq $Doc.Case){Get-ArtCraftIntakeTagMap $script:managedProject}
    $role=Get-ArtCraftPdfZoneRole $effectiveDoc $tagMap
    $layoutDrawing=($role -ceq 'Cad' -and [bool](AZ-GetOpenZone 'Cad'))
    $plan=New-ArtCraftPdfViewerLaunch $script:appDir $Root $Doc $Page -PreferSumatra:$PreferSumatra -LayoutDrawing:$layoutDrawing
    $existing=$null
    if($plan.Kind -ceq 'Sumatra' -and $plan.Profile){
        foreach($open in @($script:artPdfLaunched.Values)){
            if((PV-SameLocalPath $open.Exe $plan.StartInfo.FileName) -and [string]$open.Profile -ieq [string]$plan.Profile -and (Get-ArtCraftPdfProcessWindow $open)){
                $existing=$open;break
            }
        }
        if(!$existing -and (AZ-GetOpenZone $role)){$existing=PV-RecoverSumatraProcess $plan $role}
    }
    try{$process=[Diagnostics.Process]::Start($plan.StartInfo)}
    catch{throw 'PDF 연결프로그램을 열지 못했어요. 설정과 Windows 연결프로그램을 확인하세요.'}
    $record=$null;$highlighted=$false
    if($process){
        try {
            if($existing){
                # The forwarding process exits; retain the verified owner of the actual window.
                $record=$existing;$record.Role=$role
                $record|Add-Member NoteProperty PairedPreview ([bool]$WithPreview) -Force
                $script:artPdfLaunched[[int]$record.Id]=$record
            }elseif($plan.Kind -cne 'Default'){
                $record=[pscustomobject]@{
                    Id=$process.Id;Start=$process.StartTime.ToUniversalTime().Ticks;Exe=$plan.StartInfo.FileName
                    Label=[IO.Path]::GetFileNameWithoutExtension($plan.StartInfo.FileName);Role=$role;Profile=$plan.Profile;PairedPreview=[bool]$WithPreview
                }
                $script:artPdfLaunched[[int]$record.Id]=$record
                if($script:artPdfLaunched.Count -gt 24){
                    $old=@($script:artPdfLaunched.Values|Sort-Object Start|Select-Object -First 1)[0]
                    $script:artPdfLaunched.Remove([int]$old.Id)
                }
            }
        }catch{ }finally{$process.Dispose()}
    }
    if($Page -gt 0 -and $HighlightText){$plan.Message+=' 외부 뷰어에서는 자동 강조하지 않았어요.'}
    if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){
        $code=switch($plan.Kind){
            'Default' {'WINDOWS_DEFAULT'}
            'Sumatra' {'SUMATRA_OPEN'}
            default {'CUSTOM'}
        }
        Write-ArtCraftDiagnostic Pdf viewer_launched -Code $code
    }
    if($record -and (Get-Command MR-SchedulePdfPosition -ErrorAction SilentlyContinue)){MR-SchedulePdfPosition $record}
    [pscustomobject]@{Kind=$plan.Kind;Page=$plan.Page;PageRequested=$plan.PageRequested;Message=$plan.Message;TrackedProcess=$record;Role=$role;HighlightApplied=$highlighted}
}
function Get-ArtCraftPdfProcessWindow($Record){
    $p=$null
    try{
        $p=[Diagnostics.Process]::GetProcessById([int]$Record.Id)
        if($p.StartTime.ToUniversalTime().Ticks -ne $Record.Start -or !$p.MainModule -or
           !(PV-SameLocalPath $p.MainModule.FileName $Record.Exe)){return}
        [pscustomobject]@{Id=$Record.Id;Start=$Record.Start;Exe=$Record.Exe;Label=$Record.Label;Role=$Record.Role;PairedPreview=[bool]$Record.PairedPreview;Handle=$p.MainWindowHandle}
    }catch{ }finally{if($p){$p.Dispose()}}
}
function Get-ArtCraftLivePdfWindows{
    foreach($id in @($script:artPdfLaunched.Keys)){
        $current=Get-ArtCraftPdfProcessWindow $script:artPdfLaunched[$id]
        if(!$current){$script:artPdfLaunched.Remove($id);continue}
        if($current.Handle -ne [IntPtr]::Zero){$current}
    }
}
function Get-ArtCraftVerifiedPdfWindow($Entry){
    if(!$Entry -or !$script:artPdfLaunched.ContainsKey([int]$Entry.Id)){return}
    $record=$script:artPdfLaunched[[int]$Entry.Id]
    if($record.Start -ne $Entry.Start -or $record.Exe -ine $Entry.Exe){return}
    $current=Get-ArtCraftPdfProcessWindow $record
    if(!$current -or $current.Handle -eq [IntPtr]::Zero -or $current.Handle -ne $Entry.Handle){return}
    $current
}
function Initialize-ArtCraftPdfLiveWindow(){
    if(-not ('ArtCraftPdfLiveWindow' -as [type])){
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ArtCraftPdfLiveWindow {
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int command);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll", SetLastError=true)] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int width, int height, uint flags);
    public static bool Move(IntPtr h, uint expected, int x, int y, int width, int height) {
        uint owner;
        if (GetWindowThreadProcessId(h, out owner)==0 || owner!=expected) return false;
        // Restore the user-directed document window first, then let the timer retry the placement.
        if (IsIconic(h) || IsZoomed(h)) { ShowWindowAsync(h,9); return false; }
        Rect r;
        if (GetWindowRect(h,out r) && Math.Abs(r.Left-x)<=2 && Math.Abs(r.Top-y)<=2 &&
            Math.Abs(r.Right-x-width)<=2 && Math.Abs(r.Bottom-y-height)<=2) return true;
        // An asynchronous request is not proof of placement. Verify on the next tick.
        SetWindowPos(h,IntPtr.Zero,x,y,width,height,0x4014);
        return false;
    }
    public static bool Activate(IntPtr h, uint expected) {
        uint owner;
        if (GetWindowThreadProcessId(h, out owner)==0 || owner!=expected) return false;
        if (IsIconic(h)) ShowWindowAsync(h,9);
        return SetForegroundWindow(h);
    }
}
'@ -ErrorAction Stop
    }
}
function Invoke-ArtCraftPdfWindow($Entry){
    $current=Get-ArtCraftVerifiedPdfWindow $Entry
    if(!$current){return $false}
    Initialize-ArtCraftPdfLiveWindow
    [ArtCraftPdfLiveWindow]::Activate($current.Handle,[uint32]$current.Id)
}
function Move-ArtCraftLivePdfWindow($Entry,[Drawing.Rectangle]$Bounds){
    $current=Get-ArtCraftVerifiedPdfWindow $Entry
    if(!$current -or $Bounds.Width -lt 200 -or $Bounds.Height -lt 200){return $false}
    if(!@([Windows.Forms.Screen]::AllScreens|Where-Object {$_.WorkingArea.Contains($Bounds)}).Count){return $false}
    Initialize-ArtCraftPdfLiveWindow
    [ArtCraftPdfLiveWindow]::Move($current.Handle,[uint32]$current.Id,$Bounds.X,$Bounds.Y,$Bounds.Width,$Bounds.Height)
}
function New-ArtCraftPdfViewerSettings($Parent,$Config){
    Add-Label $Parent 'PDF 연결 방식'
    $mode=[Windows.Forms.ComboBox]::new()
    $mode.Name='ArtCraftPdfViewerMode';$mode.DropDownStyle='DropDownList';$mode.Width=340
    $mode.Items.AddRange([object[]]@('공식 SumatraPDF 자동 찾기 (기본)','Windows 기본 연결프로그램','다른 PDF 뷰어','SumatraPDF 실행 파일 직접 선택'))
    $mode.SelectedIndex=[Array]::IndexOf(@(PV-ModeKeys),(Get-ArtCraftPdfViewerMode ([string]$Config.PdfViewerMode)))
    $Parent.Controls.Add($mode)
    Add-Label $Parent 'PDF 뷰어 실행 파일 (다른 프로그램을 사용할 때)'
    $path=Add-Field $Parent 26 480
    $path.Name='ArtCraftPdfViewerExecutable';$path.Text=[string]$Config.PdfViewerExecutable
    $browse=Add-Button $Parent 'PDF 뷰어 찾아보기…'
    $browse.Name='ArtCraftPdfViewerBrowse'
    $state=[pscustomobject]@{Mode=$mode;Path=$path;Browse=$browse}
    foreach($c in @($mode,$browse)){$c.Tag=$state}
    $path.Enabled=($mode.SelectedIndex -notin 0,1)
    $browse.Enabled=$path.Enabled
    $mode.Add_SelectedIndexChanged({param($sender,$eventArgs)
        $x=$sender.Tag;$enabled=($sender.SelectedIndex -notin 0,1)
        $x.Path.Enabled=$enabled;$x.Browse.Enabled=$enabled
    })
    $browse.Add_Click({param($sender,$eventArgs)
        $dlg=[Windows.Forms.OpenFileDialog]::new()
        try{
            $dlg.Title='PDF 연결프로그램';$dlg.Filter='실행 파일 (*.exe)|*.exe';$dlg.CheckFileExists=$true
            if($dlg.ShowDialog($f) -eq [Windows.Forms.DialogResult]::OK){$sender.Tag.Path.Text=$dlg.FileName}
        }finally{$dlg.Dispose()}
    })
    Add-Label $Parent '공식 설치판 또는 앱 runtime 폴더에 넣은 공식 포터블을 사용합니다.'
    $state
}
function Add-ArtCraftPdfViewerConfig($Updated,$Controls){
    if(!$Controls){return}
    $idx=[int]$Controls.Mode.SelectedIndex
    if($idx -lt 0 -or $idx -ge @(PV-ModeKeys).Count){throw 'PDF 연결 방식을 다시 선택하세요.'}
    $mode=@(PV-ModeKeys)[$idx]
    $path=if($mode -cin 'Auto','Default'){''}else{[string]$Controls.Path.Text}
    if($mode -ceq 'Custom' -and [string]::IsNullOrWhiteSpace($path)){
        throw '다른 PDF 뷰어의 실행 파일을 먼저 찾아서 선택하세요.'
    }
    if(![string]::IsNullOrWhiteSpace($path)){
        $normalized=Resolve-CadAskPath -AppDir $script:appDir -Value $path
        Assert-ArtCraftPdfLocalPath $normalized
        if([IO.Path]::GetExtension($normalized) -ine '.exe'){throw 'PDF 뷰어 경로에는 .exe 실행 파일을 선택하세요.'}
        if($mode -ceq 'Sumatra'){[void](Get-ArtCraftPdfViewerExecutable $script:appDir $mode $normalized)}
        if(PV-IsExcludedViewer $normalized){throw '더 이상 지원하지 않는 PDF 뷰어입니다. 다른 실행 파일을 선택하세요.'}
    }
    $Updated['PdfViewerMode']=$mode
    $Updated['PdfViewerExecutable']=$path.Trim()
}
