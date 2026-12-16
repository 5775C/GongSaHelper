#Requires -Version 5.1
function Select-ArtCraftStartupScreen($Modes) {
    $valid=@($Modes | Where-Object {$_.Width -ge 1280 -and $_.Height -gt 0})
    if(!$valid.Count){return}
    $target=$valid | Sort-Object @{Expression={[int]$_.Screen.Primary}},
        @{Expression={[long]$_.Width * $_.Height}},@{Expression={$_.Screen.DeviceName}} | Select-Object -First 1
    [pscustomobject]@{Screen=$target.Screen;Maximize=($valid.Count -gt 1)}
}
function Get-ArtCraftStartupScreen {
    $screens=[Windows.Forms.Screen]::AllScreens
    if($screens.Count -lt 2){return}
    try{
        if(!('ArtCraftDisplayMode' -as [type])){
            Add-Type -ErrorAction Stop -TypeDefinition @'
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Explicit, Size=220)]
public struct ArtCraftDisplayMode {
    // DEVMODEW for the active, rotated display mode in physical pixels.
    [FieldOffset(68)] public ushort Size;
    [FieldOffset(172)] public uint Width;
    [FieldOffset(176)] public uint Height;
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    private static extern bool EnumDisplaySettings(string name, int mode, ref ArtCraftDisplayMode settings);
    public static ArtCraftDisplayMode Read(string name) {
        ArtCraftDisplayMode result = new ArtCraftDisplayMode();
        result.Size = (ushort)Marshal.SizeOf(typeof(ArtCraftDisplayMode));
        return EnumDisplaySettings(name, -1, ref result) ? result : new ArtCraftDisplayMode();
    }
}
'@
        }
        $modes=foreach($display in $screens){
            $mode=[ArtCraftDisplayMode]::Read($display.DeviceName)
            if($mode.Width){[pscustomobject]@{Screen=$display;Width=$mode.Width;Height=$mode.Height}}
        }
        Select-ArtCraftStartupScreen $modes
    }catch{return}
}
function Start-ArtCraftSplash([ValidateSet('startup','project','search')][string]$Mode='startup',$Owner=$null) {
    $first=switch($Mode){project{'project_meta'} search{'search_view'} default{'modules'}}
    $state = [hashtable]::Synchronized(@{ Mode=$Mode; CompleteAt=0L; Step = $first; Stop = $false; Hidden = $false; Painted = $false; Closed = $false; WindowVisible = $false; ReadySurface = ''; ReadyUtc = '' })
    $rs = $null
    $ps = $null
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $area=if($Owner){[Windows.Forms.Screen]::FromControl($Owner).WorkingArea}else{(Get-ArtCraftStartupScreen).Screen.WorkingArea}
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            param($state,$area)
            $ErrorActionPreference = 'Stop'
            $timer = $form = $headingFont = $bodyFont = $null
            try {
                Add-Type -AssemblyName System.Windows.Forms
                Add-Type -AssemblyName System.Drawing
                [Windows.Forms.Application]::EnableVisualStyles()
                if ($state.Stop) { return }

                $form = [Windows.Forms.Form]::new()
                $form.Name = 'ArtCraftStartupSplash'
                $form.Text = switch($state.Mode){project{'공사 불러오기'} search{'검색 화면 불러오기'} default{'공사자료 AI 검토 도우미 시작 중'}}
                $form.StartPosition = if($area){'Manual'}else{'CenterScreen'}
                $form.FormBorderStyle = 'FixedDialog'
                $form.ControlBox = $false
                $form.ShowInTaskbar = $false
                $form.TopMost = $true
                $form.BackColor = [Drawing.Color]::White
                $form.AutoScaleMode = 'Dpi'
                $form.ClientSize = [Drawing.Size]::new(456, 172)
                if($area){$form.Location = [Drawing.Point]::new(
                    ($area.Left + [int](($area.Width-$form.Width)/2)),
                    ($area.Top + [int](($area.Height-$form.Height)/2)))}

                $headingFont = [Drawing.Font]::new('맑은 고딕', 14, [Drawing.FontStyle]::Bold)
                $bodyFont = [Drawing.Font]::new('맑은 고딕', 10)
                $title = [Windows.Forms.Label]::new()
                $title.AutoSize = $true
                $title.Location = [Drawing.Point]::new(24, 20)
                $title.Font = $headingFont
                $title.ForeColor = [Drawing.Color]::FromArgb(28, 42, 68)
                $title.Text = switch($state.Mode){project{'공사를 불러오는 중'} search{'검색 화면을 불러오는 중'} default{'공사자료 AI 검토 도우미'}}
                $form.Controls.Add($title)
                $status = [Windows.Forms.Label]::new()
                $status.AutoSize = $true
                $status.Location = [Drawing.Point]::new(25, 62)
                $status.Font = $bodyFont
                $status.ForeColor = [Drawing.Color]::FromArgb(68, 80, 99)
                $status.AccessibleName = '시작 단계'
                $form.Controls.Add($status)
                $bar = [Windows.Forms.ProgressBar]::new()
                $bar.Location = [Drawing.Point]::new(26, 103)
                $bar.Size = [Drawing.Size]::new(404, 12)
                $bar.Style = 'Marquee'
                $bar.MarqueeAnimationSpeed = 28
                $bar.AccessibleName = '앱 시작 중'
                $form.Controls.Add($bar)

                $labels = @{
                    modules     = '1/7 · 검색·검토 구성요소를 불러오는 중…'
                    config      = '2/7 · 저장된 설정과 자료 위치를 확인하는 중…'
                    shell       = '3/7 · 창과 메뉴를 만드는 중…'
                    projects    = '4/7 · 공사 작업공간을 준비하는 중…'
                    home        = '5/7 · 홈과 자료·도면 화면을 만드는 중…'
                    connections = '6/7 · 연결 설정과 환경 점검을 준비하는 중…'
                    open        = '7/7 · 홈 화면을 여는 중…'
                    layout      = '7/7 · 창 배치 화면을 여는 중…'
                    project_meta = '공사 정보와 자료 목록을 확인하는 중…'
                    project_chat = '저장된 대화와 도면 연결을 읽는 중…'
                    project_set  = '자료 화면과 최근 공사 목록을 정리하는 중…'
                    search_view  = '도면 목록과 검색 화면을 준비하는 중…'
                    search_docs  = '문서 목록과 검색 범위를 확인하는 중…'
                    done        = '불러오기 완료'
                }
                $foot=[Windows.Forms.Label]::new()
                $foot.AutoSize=$true;$foot.Location=[Drawing.Point]::new(25,126)
                $foot.Font=$bodyFont;$foot.ForeColor=[Drawing.Color]::FromArgb(88,99,116)
                $foot.Text=if($state.Mode -ceq 'startup'){'서버 연결과 팩 준비는 홈이 열린 뒤에도 계속돼요.'}else{'현재 작업의 자료만 읽고 있어요.'}
                $form.Controls.Add($foot)
                $status.Text = $labels[[string]$state.Step]
                $form.Add_Paint({ $state.Painted = $true })
                $form.Add_VisibleChanged({ param($sender,$e); $state.WindowVisible = $sender.Visible })
                $timer = [Windows.Forms.Timer]::new()
                $timer.Interval = 80
                $context = [Windows.Forms.ApplicationContext]::new()
                try {
                    $form.Add_FormClosed({ $context.ExitThread() })
                    $timer.Add_Tick({
                        if ($state.Stop -or ($state.CompleteAt -gt 0 -and [DateTime]::UtcNow.Ticks -ge $state.CompleteAt)) { $context.ExitThread(); return }
                        if($state.Step -ceq 'done'){
                            $title.Text='불러오기 완료'
                            $title.ForeColor=[Drawing.Color]::SeaGreen
                            $bar.Style='Blocks';$bar.Value=100
                            $foot.Text=''
                        }
                        if ($state.Hidden) {
                            if ($form.Visible) { $form.Hide() }
                            return
                        }
                        $next = $labels[[string]$state.Step]
                        if ($next -and $status.Text -cne $next) { $status.Text = $next }
                        if (!$form.Visible) { $form.Show() }
                    })
                    if (!$state.Hidden -and !$state.Stop) { $form.Show() }
                    $timer.Start()
                    if (!$state.Stop) { [Windows.Forms.Application]::Run($context) }
                } finally { $context.Dispose() }
            } finally {
                if ($timer) { $timer.Dispose() }
                if ($form) { $form.Dispose() }
                if ($headingFont) { $headingFont.Dispose() }
                if ($bodyFont) { $bodyFont.Dispose() }
                $state.WindowVisible = $false
                $state.Closed = $true
            }
        }).AddArgument($state).AddArgument($area)
        $job = $ps.BeginInvoke()
        [pscustomobject]@{ State = $state; PowerShell = $ps; Runspace = $rs; Job = $job }
    } catch {
        if ($ps) { $ps.Dispose() }
        if ($rs) { $rs.Dispose() }
    }
}

function Stop-ArtCraftSplash($Splash) {
    if (!$Splash) { return }
    $Splash.State.Stop = $true
    try {
        if ($Splash.Job.AsyncWaitHandle.WaitOne(400)) { [void]$Splash.PowerShell.EndInvoke($Splash.Job) }
    } catch {} finally {
        $Splash.PowerShell.Dispose()
        $Splash.Runspace.Dispose()
    }
}

function Confirm-ArtCraftStartupSurface($State,$Surface,[ValidateSet('main','layout')][string]$Kind){
    if(!$State -or $State.Stop -or !$Surface -or $Surface.IsDisposed -or
        !$Surface.IsHandleCreated -or !$Surface.Visible -or $Surface.WindowState -eq 'Minimized' -or
        $Surface.ClientSize.Width -le 0 -or $Surface.ClientSize.Height -le 0){return}
    # Refresh after Shown, not on the main form's first background Paint.
    # The owner's layout dialog, when used, must be ready before we hand off.
    $Surface.Refresh()
    if($Surface.IsDisposed -or !$Surface.Visible){return}
    $State.ReadySurface=$Kind
    $State.ReadyUtc=[DateTime]::UtcNow.ToString('o')
    $State.Stop=$true
    if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){
        Write-ArtCraftDiagnostic App startup_ui_ready -Code $(if($Kind -ceq 'layout'){'LAYOUT'}else{'MAIN'})
    }
}

function Set-ArtCraftSplashPrompt($Splash,[bool]$Open){
    if(!$Splash){return}
    $Splash.State.Hidden=$Open
    if(!$Open){return}
    # The TopMost loader must yield to the modal picker, not hide it underneath.
    $sw=[Diagnostics.Stopwatch]::StartNew()
    while($Splash.State.WindowVisible -and !$Splash.Job.IsCompleted -and $sw.ElapsedMilliseconds -lt 260){Start-Sleep -Milliseconds 20}
}

function ATL-Begin([ValidateSet('project','search')][string]$Mode){
    ATL-Dispose
    $s=Start-ArtCraftSplash $Mode $f
    if($s){$script:atlSplash=$s}
    $s
}
function ATL-Dispose {
    $s=$script:atlSplash;$script:atlSplash=$null
    if($script:atlCleanup){$script:atlCleanup.Stop();$script:atlCleanup.Dispose();$script:atlCleanup=$null}
    if($s){Stop-ArtCraftSplash $s}
}
function ATL-End($Splash,[bool]$Success){
    if(!$Splash){return}
    if(!$Success){ATL-Dispose;return}
    $Splash.State.Step='done'
    $Splash.State.CompleteAt=[DateTime]::UtcNow.AddMilliseconds(750).Ticks
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=900
    $timer.Add_Tick({ATL-Dispose})
    $script:atlCleanup=$timer
    $timer.Start()
}
