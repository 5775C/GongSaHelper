#Requires -Version 5.1
# GUI viewers only open on the explicit test button. Local engines can be checked in the background.
function PDS-DefaultPdfExecutable {
    if(!('ArtCraftPdfAssociation' -as [type])){
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ArtCraftPdfAssociation {
    [DllImport("shlwapi.dll", CharSet=CharSet.Unicode)]
    static extern int AssocQueryString(uint flags,uint str,string assoc,string extra,StringBuilder value,ref uint length);
    public static string GetExecutable(){
        uint size=0;
        AssocQueryString(0x40,2,".pdf",null,null,ref size);
        if(size==0 || size>32768) return null;
        var value=new StringBuilder((int)size);
        return AssocQueryString(0x40,2,".pdf",null,value,ref size)==0?value.ToString():null;
    }
}
'@ -ErrorAction Stop
    }
    $exe=[ArtCraftPdfAssociation]::GetExecutable()
    if($exe){Assert-ArtCraftPdfLocalPath $exe;if([IO.File]::Exists($exe)){$exe}}
}
function PDS-Result([string]$Code,[string]$Text,[string]$Exe='',[string]$Kind='',[string]$Key=''){
    [pscustomobject]@{Code=$Code;Text=$Text;Exe=$Exe;Kind=$Kind;Key=$Key}
}
function PDS-Key([string]$Kind,[string]$Mode,[string]$Exe){
    $fi=Get-Item -LiteralPath $Exe -ErrorAction Stop
    ($Kind+'|'+$Mode+'|'+$Exe.ToUpperInvariant()+'|'+$fi.Length+'|'+$fi.LastWriteTimeUtc.Ticks)
}
# Windows-user-only viewer evidence; no window handles, credentials or document paths.
$script:PDSViewerCheckKey='Software\GongsaReview\ViewerChecks'
function PDS-ViewerCache([string]$Role,[string]$Exe,[string]$Action='Read'){
    if($Role -cnotin 'View','CadView' -or !$Exe){return}
    $key=$null
    try{
        $full=[IO.Path]::GetFullPath($Exe)
        $key=if($Action -ceq 'Save'){[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:PDSViewerCheckKey)}
             else{[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:PDSViewerCheckKey,($Action -ceq 'Clear'))}
        if(!$key){return}
        switch -CaseSensitive ($Action){
            'Save' {if([IO.File]::Exists($full)){$key.SetValue($Role,$full,[Microsoft.Win32.RegistryValueKind]::String)}}
            'Clear' {if([string]$key.GetValue($Role) -ieq $full){$key.DeleteValue($Role,$false)}}
            'Read' {if([IO.File]::Exists($full) -and [string]$key.GetValue($Role) -ieq $full){$true}}
        }
    }catch{}finally{if($key){$key.Dispose()}}
}
function PDS-CachedViewer([string]$Role,[string]$Exe){
    if(PDS-ViewerCache $Role $Exe){PDS-Result success '이전 점검 성공 · 같은 경로의 실행 파일 확인' $Exe}
}
function PDS-ResolveCadCli([string]$AppDir){
    try{
        $exe=Resolve-ArtCraftCadCraftCli -AppDir $AppDir
        if(!$exe){return (PDS-Result failed 'CADCraft CLI가 없어요. 앱 파일을 확인하세요.')}
        PDS-Result pending 'CADCraft CLI · 점검 전' $exe 'CadCli' (PDS-Key 'CadCli' 'CadCli' $exe)
    }catch{PDS-Result failed 'CADCraft CLI 경로를 확인하세요'}
}
function PDS-ConfiguredViewPath([string]$AppDir,$Draft){
    $mode=Get-ArtCraftPdfViewerMode ([string]$Draft.PdfViewerMode)
    $val=[string]$Draft.PdfViewerExecutable
    if($mode -ceq 'Default'){return (PDS-DefaultPdfExecutable)}
    if($mode -ceq 'Auto' -or ($mode -ceq 'Sumatra' -and [string]::IsNullOrWhiteSpace($val))){return (Resolve-ArtCraftSumatraExecutable $AppDir)}
    if($val){Resolve-CadAskPath -AppDir $AppDir -Value $val}
}
function PDS-Plan([string]$AppDir,[string]$Role,$Draft,[switch]$ForRun){
    switch -CaseSensitive ($Role){
        'View'{
            if(!$ForRun){
                try{
                    $exe=PDS-ConfiguredViewPath $AppDir $Draft
                    $previous=PDS-CachedViewer View $exe
                    if($previous){return (PDS-Result success $previous.Text $exe 'Cached' ('View|cached|'+$exe))}
                }catch{}
            }
            PDS-ResolveView $AppDir $Draft
        }
        'Extract'{PDS-ResolveExtract $AppDir $Draft}
        'CadCli'{PDS-ResolveCadCli $AppDir}
    }
}
function PDS-ResolveView([string]$AppDir,$Draft){
    try{
        $mode=Get-ArtCraftPdfViewerMode ([string]$Draft.PdfViewerMode)
        $choice=Resolve-ArtCraftPdfViewerChoice $AppDir $mode ([string]$Draft.PdfViewerExecutable)
        if($choice.Kind -ceq 'Missing'){return (PDS-Result failed 'SumatraPDF 없음 · 공식 설치 또는 포터블 배치 필요' '' 'Missing')}
        if($choice.Kind -ceq 'Default'){
            $e='';try{$e=PDS-DefaultPdfExecutable}catch{}
            if($e -and (PV-IsExcludedViewer $e)){return (PDS-Result failed 'Windows 기본 PDF 앱은 사용하지 않아요. 다른 뷰어를 선택하세요.' $e)}
            $caption='Windows 기본 연결'
            if(!$e){return (PDS-Result pending ($caption+' · 실행 파일 미확인') '' 'Default')}
            return (PDS-Result pending ($caption+' · 실행 전') $e 'Default' (PDS-Key 'Default' $mode $e))
        }
        $caption=if($choice.Kind -ceq 'Sumatra'){'SumatraPDF'}else{'선택한 PDF 뷰어'}
        PDS-Result pending ($caption+' · 실행 전') $choice.Exe $choice.Kind (PDS-Key $choice.Kind $mode $choice.Exe)
    }catch{
        PDS-Result failed '뷰어 실행 파일과 설치 상태를 확인하세요'
    }
}
function PDS-ResolveExtract([string]$AppDir,$Draft){
    try{
        $plan=EP-PdfBackend $AppDir $Draft
        if(!$plan.Ready){return (PDS-Result failed '내장 PDFium을 찾지 못했어요. 앱 파일을 확인하세요.' $plan.Dll)}
        PDS-Result pending 'PDFium · 실행 전' $plan.Dll 'Pdfium' (PDS-Key 'Pdfium' 'Pdfium' $plan.Dll)
    }catch{PDS-Result failed 'PDFium 실행 경로를 확인해 주세요'}
}
function PDS-SampleMarker {'PDF SAMPLE CHECK'}
function PDS-WriteSample([string]$Dir){
    # A minimal local PDF with a known searchable marker: never a user's PDF.
    $nl=[string][char]10;$enc=[Text.Encoding]::ASCII
    $stem='공사자료 AI 검토 도우미 - PDF 샘플 확인 - '+[guid]::NewGuid().ToString('N').Substring(0,8)
    # A UTF-16BE PDF title keeps the visible application name without requiring a font.
    $title='FEFF'+([BitConverter]::ToString([Text.Encoding]::BigEndianUnicode.GetBytes($stem))).Replace('-','')
    $stream='BT /F1 18 Tf 40 100 Td ('+(PDS-SampleMarker)+') Tj ET'+$nl
    $objs=@('<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
        ('<< /Length '+$enc.GetByteCount($stream)+' >>'+$nl+'stream'+$nl+$stream+'endstream'),
        ('<< /Title <'+$title+'> >>'))
    $b=[Text.StringBuilder]::new()
    [void]$b.Append('%PDF-1.4'+$nl)
    $offset=@(0)
    for($i=0;$i -lt $objs.Count;$i++){
        $offset+=$b.Length
        [void]$b.Append(($i+1).ToString()+' 0 obj'+$nl+$objs[$i]+$nl+'endobj'+$nl)
    }
    $xref=$b.Length
    [void]$b.Append('xref'+$nl+'0 7'+$nl+'0000000000 65535 f '+$nl)
    foreach($o in ($offset|Select-Object -Skip 1)){[void]$b.Append($o.ToString('0000000000')+' 00000 n '+$nl)}
    [void]$b.Append('trailer'+$nl+'<< /Size 7 /Root 1 0 R /Info 6 0 R >>'+$nl+'startxref'+$nl+$xref+$nl+'%%EOF'+$nl)
    $name=$stem+'.pdf'
    $f=Join-Path $Dir $name
    [IO.File]::WriteAllText($f,$b.ToString(),$enc)
    $f
}
function PDS-TestView([string]$AppDir,$Plan,[string]$Scratch,[string]$Sample){
    if(!$Plan.Exe){return (PDS-Result pending '뷰어 실행 파일을 확인하지 못했어요')}
    $process=$null;$data=$null
    try{
        $p=[Diagnostics.ProcessStartInfo]::new()
        $p.FileName=$Plan.Exe;$p.UseShellExecute=$false;$p.WorkingDirectory=[IO.Path]::GetDirectoryName($Plan.Exe)
        $arg='"'+$Sample+'"'
        $data=($Plan.Kind -ceq 'Sumatra')
        if($data){
            # Check in its own instance. Never close a currently opened work PDF.
            $arg='-appdata "'+$Scratch+'" '+$arg
        }
        $p.Arguments=$arg
        if($Plan.Kind -ceq 'Default'){$p.FileName=$Sample;$p.Arguments='';$p.UseShellExecute=$true}
        $process=[Diagnostics.Process]::Start($p)
        if(!$process){
            if($Plan.Kind -ceq 'Default'){return (PDS-Result success 'Windows에 샘플 PDF 열기 요청 전달')}
            throw 'PDF_VIEWER_START'
        }
        # A viewer may hand off to a running instance, or use a different window title.
        if($process.WaitForExit(900) -and $process.ExitCode -ne 0){return (PDS-Result failed '뷰어 실행에 실패했어요')}
        PDS-Result success '샘플 PDF 열기 요청 전달 · 창 제목 확인 생략' '' $Plan.Kind
    }catch{PDS-Result failed '뷰어 실행 파일을 확인해 주세요'}
    finally{
        if($process){
            try{
                $process.Refresh()
                if($data -and !$process.HasExited -and $process.MainWindowHandle -ne [IntPtr]::Zero){
                    [void]$process.CloseMainWindow();[void]$process.WaitForExit(1000)
                }
            }catch{}
            $process.Dispose()
        }
    }
}
function PDS-TestExtract([string]$AppDir,$Plan,[string]$Sample){
    try{
        if($Plan.Kind -cne 'Pdfium'){throw 'PDF_TEST_ENGINE'}
        $r=EP-Pdfium $AppDir @('--preview',$Sample,'--preview-pages','1') 9500 131072
        if($r.pages_total -ne 1 -or !(@($r.pages|ForEach-Object {$_.lines}) -join ' ').Contains((PDS-SampleMarker))){throw 'SAMPLE_MARKER'}
        PDS-Result success 'PDFium · 샘플 본문 확인'
    }catch{
        if($_.Exception.Message -like '*시간이 초과*'){return (PDS-Result pending '샘플 판독 시간 초과 · 파일·도구에서 다시 확인')}
        PDS-Result failed '샘플 PDF 본문을 읽지 못했어요'
    }
}
function PDS-Run([string]$AppDir,[string]$Role,$Plan){
    if($Role -ceq 'CadCli'){
        try{
            $v=(EP-RunTool $Plan.Exe @('--version') 4500 4096).Trim()
            if($v -cnotmatch '^cadcraft-cli [0-9][^\r\n]{0,180}$'){throw 'CAD_CLI_VERSION'}
            return (PDS-Result success ('실행 확인 · '+$v))
        }catch{return (PDS-Result failed 'CADCraft CLI 실행 또는 버전 확인에 실패했어요')}
    }
    $scratch=$null
    try{
        $base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        Assert-ArtCraftPdfLocalPath $base
        $prefix=if($Role -ceq 'View'){'artcraft-pdf-view-check-'}else{'artcraft-pdf-check-'}
        if($Role -ceq 'View'){
            # Keep the synthetic file available to an existing instance that opens it asynchronously.
            foreach($prior in @(Get-ChildItem -LiteralPath $base -Directory -Filter 'artcraft-pdf-view-check-*' -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -cmatch '^artcraft-pdf-view-check-[a-f0-9]{32}$' -and
                !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddDays(-1)
            } | Select-Object -First 20)){
                try{
                    foreach($child in @(Get-ChildItem -LiteralPath $prior.FullName -File -ErrorAction Stop)){
                        if(!($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $child.Name -match '^(공사자료 AI 검토 도우미 - PDF 샘플 확인 - [a-f0-9]{8}\.pdf|SumatraPDF-settings\.txt)$'){
                            [IO.File]::Delete($child.FullName)
                        }
                    }
                    [IO.Directory]::Delete($prior.FullName,$false)
                }catch{}
            }
        }
        $scratch=Join-Path $base ($prefix+[guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($scratch)
        $sample=PDS-WriteSample $scratch
        if($Role -ceq 'View'){PDS-TestView $AppDir $Plan $scratch $sample}
        elseif($Role -ceq 'Extract'){PDS-TestExtract $AppDir $Plan $sample}
    }catch{PDS-Result failed '로컬 샘플 PDF를 만들거나 확인할 수 없어요'}
    finally{if($scratch -and $Role -cne 'View'){try{[IO.Directory]::Delete($scratch,$true)}catch{}}}
}
function PDS-Draft($Ui){
    @{
        PdfViewerMode=@(PV-ModeKeys)[[Math]::Max(0,$Ui.View.Mode.SelectedIndex)]
        PdfViewerExecutable=$Ui.View.Path.Text.Trim()
        PdfExtractMode='Pdfium'
    }
}
function PDS-Status($Control,[string]$Code,[string]$Message){
    $color=switch($Code){
        success {[Drawing.Color]::FromArgb(31,107,61)}
        failed {[Drawing.Color]::FromArgb(176,37,48)}
        default {[Drawing.Color]::FromArgb(118,81,16)}
    }
    $prefix=switch($Code){
        success {([string][char]0x2713)+' 성공'}
        failed {([string][char]0x00D7)+' 실패'}
        running {'확인 중'}
        default {'확인 필요'}
    }
    $Control.ForeColor=$color
    $Control.Text=$prefix+' · '+$Message
    $Control.Select(0,0)
}
function PDS-Refresh($Ui){
    if(!$Ui -or $Ui.Box.IsDisposed){return}
    $draft=PDS-Draft $Ui
    foreach($role in 'View','Extract','CadCli'){
        if(!$Ui.Panels[$role]){continue}
        $r=PDS-Plan $Ui.AppDir $role $draft
        $c=$Ui.Panels[$role]
        $path=if($r.Exe){$r.Exe}elseif($r.Kind -ceq 'Default'){'Windows에서 결정 (실행 파일 미확인)'}else{''}
        if($c.Path.Text -cne $path){$c.Path.Text=$path;$c.Path.Select(0,0)}
        $check=$c.Proof
        if($Ui.Job -and $Ui.Job.Role -ceq $role -and $r.Key -ceq $Ui.Job.Key){
            PDS-Status $c.Status running $(if($role -ceq 'CadCli'){'CADCraft CLI 버전 확인'}else{'앱에서 만든 로컬 샘플 PDF 사용'})
        }elseif($check -and $r.Key -and $check.Key -ceq $r.Key){
            $suffix=if($role -ceq 'Extract' -and $r.Kind -ceq 'Pdfium'){' (전체 분석 별도)'}else{''}
            PDS-Status $c.Status $check.Result.Code ($check.Result.Text+$suffix)
        }else{
            $c.Proof=$null
            $cached=if($role -ceq 'View' -and $r.Code -cne 'failed'){PDS-CachedViewer 'View' $r.Exe}
            if($cached){PDS-Status $c.Status $cached.Code $cached.Text}else{PDS-Status $c.Status $r.Code $r.Text}
        }
        $c.Test.Enabled=(!$Ui.Job -and [bool]$r.Key)
    }
}
function PDS-End($Ui,[bool]$DisposeOnly=$false){
    $j=$Ui.Job
    if(!$j){return}
    $Ui.Job=$null
    if($j.Timer){$j.Timer.Dispose()}
    # During application exit the background job is already bounded; do not block the main thread.
    if($DisposeOnly -and !$j.Handle.IsCompleted){try{[void]$j.PowerShell.BeginStop($null,$null)}catch{};return}
    try{
        $r=@($j.PowerShell.EndInvoke($j.Handle))|Select-Object -Last 1
        if(!$r){throw 'PDF_TEST_RESULT'}
    }catch{$r=PDS-Result failed '동작 확인을 완료하지 못했어요'}
    finally{$j.PowerShell.Dispose()}
    if(!$DisposeOnly){
        $Ui.Panels[$j.Role].Proof=[pscustomobject]@{Key=$j.Key;Result=$r}
        if($j.Role -ceq 'View'){
            if($r.Code -ceq 'success'){PDS-ViewerCache View $j.Exe Save}
            elseif($r.Code -ceq 'failed'){PDS-ViewerCache View $j.Exe Clear}
        }
        PDS-Refresh $Ui
        PDS-ContinueStartup $Ui
        if(Get-Command HES-Refresh -ErrorAction SilentlyContinue){HES-Refresh}
    }
}
function PDS-Tick($Timer){
    $u=$Timer.Tag
    if($u.Job -and $u.Job.Handle.IsCompleted){PDS-End $u}
}
function PDS-ContinueStartup($Ui){
    if(!$Ui -or $Ui.Job -or !$Ui.PSObject.Properties['StartupQueue'] -or !$Ui.StartupQueue.Count){return}
    $next=$Ui.StartupQueue.Dequeue()
    PDS-Start $Ui $next
    if(!$Ui.Job){PDS-ContinueStartup $Ui}
}
function PDS-StartLocalChecks($Ui){
    if(!$Ui -or !$Ui.PSObject.Properties['StartupQueue'] -or $Ui.StartupQueue.Count){return}
    foreach($role in 'CadCli','Extract'){$Ui.StartupQueue.Enqueue($role)}
    PDS-ContinueStartup $Ui
}
function PDS-Start($Ui,[string]$Role){
    if(!$Ui -or $Ui.Job){return}
    $draft=PDS-Draft $Ui
    $plan=PDS-Plan $Ui.AppDir $Role $draft -ForRun
    if(!$plan.Key){
        if($Role -ceq 'View'){try{PDS-ViewerCache View (PDS-ConfiguredViewPath $Ui.AppDir $draft) Clear}catch{}}
        PDS-Refresh $Ui;return
    }
    $ps=[powershell]::Create()
    $t=[Windows.Forms.Timer]::new();$t.Interval=100;$t.Tag=$Ui
    try{
        [void]$ps.AddScript({
            param($app,$role,$plan)
            $ErrorActionPreference='Stop'
            . (Join-Path $app 'Config.ps1')
            . (Join-Path $app 'Evidence.ps1')
            . (Join-Path $app 'ArtCraftPdfViewer.ps1')
            . (Join-Path $app 'ArtCraftPdfSettingsStatus.ps1')
            PDS-Run $app $role $plan
        }.ToString()).AddArgument($Ui.AppDir).AddArgument($Role).AddArgument($plan)
        $Ui.Job=[pscustomobject]@{Role=$Role;Key=$plan.Key;Exe=$plan.Exe;PowerShell=$ps;Handle=$ps.BeginInvoke();Timer=$t}
        $Ui.Panels[$Role].Proof=$null
        $t.Add_Tick({param($sender,$e);PDS-Tick $sender})
        $t.Start()
    }catch{
        $t.Dispose();$ps.Dispose()
        $Ui.Panels[$Role].Proof=[pscustomobject]@{Key=$plan.Key;Result=(PDS-Result failed '동작 확인을 시작하지 못했어요')}
    }
    PDS-Refresh $Ui
}
function PDS-Controls($State,[string]$Role){
    $path=[Windows.Forms.TextBox]::new();$path.ReadOnly=$true;$path.Name='ArtCraftPdfResolved'+$Role+'Path'
    $status=[Windows.Forms.TextBox]::new();$status.ReadOnly=$true;$status.Name='ArtCraftPdfResolved'+$Role+'Status'
    $test=[Windows.Forms.Button]::new();$test.Name='ArtCraftPdfTest'+$Role;$test.Text='동작 확인'
    $test.AccessibleDescription=if($Role -ceq 'CadCli'){'CADCraft CLI 버전만 확인합니다. 공사 도면은 열지 않습니다.'}else{'앱이 만든 로컬 샘플 PDF만 사용합니다. 공사 자료나 AI 요청은 보내지 않습니다.'}
    $test.Tag=[pscustomobject]@{Ui=$State;Role=$Role}
    $test.Add_Click({param($sender,$e);PDS-Start $sender.Tag.Ui $sender.Tag.Role})
    $c=[pscustomobject]@{Path=$path;Status=$status;Test=$test;Proof=$null}
    $State.Panels[$Role]=$c
    $c
}
function PDS-Attach($Ui,$Box){
    $Ui.Box=$Box
    $Box.Add_VisibleChanged({param($sender,$e);if($sender.Visible){PDS-Refresh $sender.Tag.PdfStatus}})
    $Box.Add_Disposed({param($sender,$e);PDS-End $sender.Tag.PdfStatus $true})
    foreach($c in @( $Ui.View.Mode,$Ui.View.Path,$Ui.Extract.Mode)){
        $c.Add_Leave({param($sender,$e)
            if($sender.Parent -and $sender.Parent.Tag){PDS-Refresh $sender.Parent.Tag.PdfStatus}
        })
    }
    $Ui.View.Mode.Add_SelectedIndexChanged({param($sender,$e);if($sender.Parent -and $sender.Parent.Tag){PDS-Refresh $sender.Parent.Tag.PdfStatus}})
    PDS-Refresh $Ui
}
