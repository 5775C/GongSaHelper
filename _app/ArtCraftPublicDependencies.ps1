#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftPublicInstaller.ps1')
function Test-ArtCraftPublicPe([string]$Path){
    try{
        $item=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($item.PSIsContainer -or $item.Length -lt 128 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){return $false}
        $file=[IO.File]::OpenRead($item.FullName)
        try{
            $reader=[IO.BinaryReader]::new($file)
            if($reader.ReadUInt16() -ne 0x5A4D){return $false}
            $file.Position=60;$offset=$reader.ReadUInt32()
            if($offset -lt 64 -or $offset -gt $file.Length-4){return $false}
            $file.Position=$offset
            return ($reader.ReadUInt32() -eq 0x4550)
        }finally{$file.Dispose()}
    }catch{return $false}
}
function Get-ArtCraftPublicSemanticPython([string]$AppDir){
    $dir=Join-Path $AppDir 'runtime/python-win-x64'
    $exe=Join-Path $dir 'python.exe'
    if(!(Test-ArtCraftPublicPe $exe)){return}
    foreach($name in 'python314.dll','python314.zip','python314._pth'){
        try{
            $part=Get-Item -LiteralPath (Join-Path $dir $name) -ErrorAction Stop
            if($part.PSIsContainer -or $part.Length -eq 0 -or ($part.Attributes -band [IO.FileAttributes]::ReparsePoint)){return}
        }catch{return}
    }
    $exe
}
function Get-ArtCraftPublicBaseDependencies([string]$AppDir){
    $root=Split-Path -Parent $AppDir
    $sqlite=Join-Path $root 'database/sqlite3.exe'
    $python=Find-ArtCraftExtractionPython $AppDir
    if(!(Test-ArtCraftPublicPe $sqlite)){
        [pscustomobject]@{Name='SQLite CLI (필수)';Path=$sqlite;Hint='SQLite 공식 다운로드 페이지에서 Precompiled Binaries for Windows를 찾으세요. sqlite-tools-win-x64-XXXXX.zip을 받은 뒤 압축 안의 sqlite3.exe만 꺼내 앱의 database 폴더에 넣고 다시 확인하세요.';Url='https://www.sqlite.org/download.html';Required=$true}
    }
    if(!$python){
        [pscustomobject]@{Name='Python 3 (로컬 전처리)';Path=(Join-Path $AppDir 'runtime/python-win-x64');Hint='공식 Python 3 x64를 설치해 PATH에 등록하거나, Windows x64 embeddable ZIP 전체를 이 폴더에 풀어 주세요.';Url='https://www.python.org/downloads/windows/';Required=$false}
    }
}
function Get-ArtCraftPublicInstallPlan($Items){
    $selected=@($Items | Where-Object {$_.Checked -and $_.Enabled} | ForEach-Object {[string]$_.Tag})
    $ids=@('Python','CadCraft','Sumatra' | Where-Object {$selected -ccontains $_})
    [pscustomobject]@{Id=@($ids);Semantic=($selected -ccontains 'Semantic')}
}
function Show-ArtCraftPublicDependencyGuide([string]$AppDir,[object[]]$Items,$Owner=$null,[switch]$AllowRecheck){
    if(!$Items.Count){return 'Continue'}
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $firstRequired=@($Items | Where-Object Required | Select-Object -First 1)
    $folder=if($firstRequired.Count){Split-Path -Parent ([string]$firstRequired[0].Path)}else{Join-Path $AppDir 'runtime'}
    if($firstRequired.Count -and (Test-Path -LiteralPath $folder -PathType Container)){
        try{Start-Process explorer.exe -ArgumentList ('"'+$folder+'"') -ErrorAction Stop}catch{}
    }
    $guide=[Windows.Forms.Form]::new()
    $guide.Text='공사자료 AI 검토 도우미 · 구성요소 및 라이선스'
    $guide.StartPosition=if($Owner){'CenterParent'}else{'CenterScreen'}
    $work=if($Owner){[Windows.Forms.Screen]::FromControl($Owner).WorkingArea}else{[Windows.Forms.Screen]::PrimaryScreen.WorkingArea}
    $guide.Size=[Drawing.Size]::new([Math]::Min(860,$work.Width-32),[Math]::Min(770,$work.Height-32))
    $guide.MinimumSize=[Drawing.Size]::new([Math]::Min(620,$guide.Width),[Math]::Min(420,$guide.Height))
    $guide.Font=[Drawing.Font]::new('Malgun Gothic',10)
    $guide.BackColor=[Drawing.Color]::FromArgb(245,248,252)
    $layout=[Windows.Forms.TableLayoutPanel]::new();$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=3
    [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    $guide.Controls.Add($layout)
    $header=[Windows.Forms.FlowLayoutPanel]::new();$header.Dock='Fill';$header.AutoSize=$true;$header.WrapContents=$false
    $header.FlowDirection='TopDown';$header.Padding=[Windows.Forms.Padding]::new(14,9,14,5)
    $layout.Controls.Add($header,0,0)
    $heading=[Windows.Forms.Label]::new();$heading.AutoSize=$true
    $heading.Font=[Drawing.Font]::new($guide.Font.FontFamily,13,[Drawing.FontStyle]::Bold)
    $heading.ForeColor=[Drawing.Color]::FromArgb(35,65,92);$heading.Text='구성요소 설치'
    $header.Controls.Add($heading)
    $intro=[Windows.Forms.Label]::new();$intro.AutoSize=$true
    $intro.Text='라이선스를 확인한 뒤 받을 항목만 체크하세요. 공사자료는 전송하지 않습니다.'
    $header.Controls.Add($intro)
    $all=[Windows.Forms.CheckBox]::new();$all.AutoSize=$true;$all.Text='다운로드 가능한 항목 모두 선택'
    $header.Controls.Add($all)
    $flow=[Windows.Forms.FlowLayoutPanel]::new();$flow.Dock='Fill';$flow.AutoScroll=$true
    $flow.WrapContents=$false;$flow.FlowDirection='TopDown';$flow.Padding=[Windows.Forms.Padding]::new(12,4,12,6)
    $layout.Controls.Add($flow,0,1)
    $footer=[Windows.Forms.TableLayoutPanel]::new();$footer.Dock='Fill';$footer.AutoSize=$true
    $footer.ColumnCount=1;$footer.RowCount=3;$footer.Padding=[Windows.Forms.Padding]::new(14,4,14,8)
    $footer.BackColor=[Drawing.Color]::White
    [void]$footer.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    1..3 | ForEach-Object {[void]$footer.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))}
    $layout.Controls.Add($footer,0,2)
    $checks=[Collections.Generic.List[object]]::new()
    $cards=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($item in $Items){
        $id=[string]$item.Install
        if($id -and !$seen.Add($id)){continue}
        $license=if($id -and $id -cne 'Semantic'){(PAD-Spec $id).Notice}
            elseif($id -ceq 'Semantic'){'https://huggingface.co/intfloat/multilingual-e5-small'}
            elseif($item.Required){'https://www.sqlite.org/copyright.html'}else{''}
        $box=[Windows.Forms.GroupBox]::new();$box.Text=$item.Name
        $box.Font=[Drawing.Font]::new($guide.Font,[Drawing.FontStyle]::Bold)
        $box.ForeColor=[Drawing.Color]::FromArgb(35,65,92);$box.BackColor=[Drawing.Color]::White
        $box.Margin=[Windows.Forms.Padding]::new(0,3,0,7)
        $hint=[Windows.Forms.Label]::new();$hint.AutoSize=$true;$hint.Font=$guide.Font
        $hint.ForeColor=[Drawing.Color]::FromArgb(61,75,91);$hint.Text=$item.Hint
        $box.Controls.Add($hint)
        $dest=$null
        if($item.Path){
            $dest=[Windows.Forms.TextBox]::new();$dest.ReadOnly=$true;$dest.Font=$guide.Font;$dest.Text=$item.Path
            $box.Controls.Add($dest)
        }
        $row=[Windows.Forms.FlowLayoutPanel]::new();$row.FlowDirection='LeftToRight';$row.WrapContents=$true
        $row.Font=$guide.Font;$row.Margin=[Windows.Forms.Padding]::Empty
        if($id -and !$AllowRecheck){
            $c=[Windows.Forms.CheckBox]::new();$c.AutoSize=$true;$c.Tag=$id;$c.Text='받기 동의'
            $c.AccessibleName=$item.Name+' 다운로드 동의'
            $checks.Add($c);$row.Controls.Add($c)
        }
        $links=@(@('라이선스 자세히 보기',$license),@('공식 배포 페이지',[string]$item.Url))
        if($id -eq 'Sumatra'){$links+=,@('공식 포터블 ZIP 직접 받기',(PAD-Spec 'Sumatra').Url)}
        foreach($pair in $links){
            if(!$pair[1]){continue}
            $link=[Windows.Forms.LinkLabel]::new();$link.AutoSize=$true;$link.Text=$pair[0];$link.Tag=[string]$pair[1]
            $link.Margin=[Windows.Forms.Padding]::new(8,5,10,3)
            $link.Add_LinkClicked({param($sender,$eventArgs);try{Start-Process ([string]$sender.Tag) -ErrorAction Stop}catch{}})
            $row.Controls.Add($link)
        }
        $box.Controls.Add($row)
        $cards.Add([pscustomobject]@{Box=$box;Hint=$hint;Path=$dest;Row=$row})
        $flow.Controls.Add($box)
    }
    $status=[Windows.Forms.Label]::new();$status.AutoSize=$true;$status.Margin=[Windows.Forms.Padding]::new(2,4,2,3)
    $footer.Controls.Add($status,0,0)
    $progress=[Windows.Forms.ProgressBar]::new();$progress.Minimum=0;$progress.Maximum=100
    $progress.Dock='Fill';$progress.Height=13;$progress.Visible=$false;$progress.Margin=[Windows.Forms.Padding]::new(2,2,2,5)
    $footer.Controls.Add($progress,0,1)
    $actions=[Windows.Forms.FlowLayoutPanel]::new();$actions.Dock='Fill';$actions.AutoSize=$true;$actions.WrapContents=$false
    $footer.Controls.Add($actions,0,2)
    $batch=[Windows.Forms.Button]::new();$batch.AutoSize=$true;$batch.Text='선택 항목 일괄 받기';$batch.Enabled=$false
    $actions.Controls.Add($batch)
    $close=[Windows.Forms.Button]::new();$close.AutoSize=$true
    if($AllowRecheck){$close.Text='설치 후 다시 확인';$close.DialogResult='Retry'}else{$close.Text='닫기';$close.DialogResult='OK'}
    $actions.Controls.Add($close)
    $guide.AcceptButton=$close
    $reflow={
        $width=[Math]::Max(240,$flow.ClientSize.Width-$flow.Padding.Horizontal-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth-5)
        $limits=[Drawing.Size]::new([Math]::Max(240,$guide.ClientSize.Width-54),0)
        if($intro.MaximumSize -ne $limits){$intro.MaximumSize=$limits}
        if($status.MaximumSize -ne $limits){$status.MaximumSize=$limits}
        $flow.SuspendLayout()
        try{
            foreach($card in $cards){
                $inner=$width-30
                $card.Hint.MaximumSize=[Drawing.Size]::new($inner,0)
                $y=$card.Box.Font.Height+11
                $card.Hint.Location=[Drawing.Point]::new(13,$y);$y+=$card.Hint.PreferredHeight+6
                if($card.Path){$card.Path.SetBounds(13,$y,$inner,$card.Path.PreferredHeight);$y+=$card.Path.Height+6}
                $h=[Math]::Max(24,$card.Row.GetPreferredSize([Drawing.Size]::new($inner,0)).Height)
                $card.Row.SetBounds(11,$y,$inner,$h)
                $card.Box.Size=[Drawing.Size]::new($width,$y+$h+9)
            }
        }finally{$flow.ResumeLayout($true)}
    }.GetNewClosure()
    $guide.Add_Shown($reflow)
    $guide.Add_Resize($reflow)
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=300
    $state=[hashtable]::Synchronized(@{Current=$null})
    $tag=[pscustomobject]@{Pipe=$null;Handle=$null;Consent=$false;Semantic=$false}
    $guide.Tag=$tag
    $timer.Add_Tick({
        if(!$tag.Pipe){return}
        $receipt=$state.Current
        if($receipt){
            $what=switch($receipt.Stage){
                connect {'공식 배포처에 연결 중'}
                download {('{0:0.0} / {1:0.0} MiB 받는 중' -f ($receipt.Bytes/1MB),($receipt.Total/1MB))}
                verify {'해시 확인 및 압축 검사 중'}
                install {'런타임 폴더에 배치 중'}
                default {'준비 중'}
            }
            $status.Text=('{0}/{1} · {2} · {3}' -f $receipt.Index,$receipt.Count,$receipt.Name,$what)
            $progress.Style=if($receipt.Stage -eq 'connect'){'Marquee'}else{'Continuous'}
            if($receipt.Total -gt 0){$progress.Value=[Math]::Min(100,[int](100.0*$receipt.Bytes/$receipt.Total))}
        }
        if(!$tag.Handle.IsCompleted){return}
        $timer.Stop();$progress.Visible=$false;$fail=@()
        try{$fail=@($tag.Pipe.EndInvoke($tag.Handle))}
        catch{$fail=@('설치 작업')}
        finally{$tag.Pipe.Dispose();$tag.Pipe=$null;$tag.Handle=$null}
        $close.Enabled=$true
        $tag.Consent=$true
        if($fail.Count){
            $status.Text='완료하지 못한 항목: '+($fail -join ', ')+'. 기존 파일은 유지합니다. 공식 페이지에서 직접 받을 수 있어요.'
            $close.Text='계속'
        }else{
            $status.Text='선택한 구성요소를 확인하고 설치했어요.'
            $guide.DialogResult='OK';$guide.Close()
        }
    }.GetNewClosure())
    $guide.Add_FormClosing({param($sender,$args);if($sender.Tag.Pipe){$args.Cancel=$true}})
    $all.Visible=$checks.Count -gt 0;$batch.Visible=$checks.Count -gt 0
    $all.Add_CheckedChanged({
        foreach($box in $checks){if($box.Enabled){$box.Checked=$all.Checked}}
    }.GetNewClosure())
    foreach($check in $checks){
        $check.Add_CheckedChanged({$batch.Enabled=[bool]@($checks | Where-Object {$_.Enabled -and $_.Checked}).Count}.GetNewClosure())
    }
    $installer=Join-Path $AppDir 'ArtCraftPublicInstaller.ps1'
    $planSelection=${function:Get-ArtCraftPublicInstallPlan}
    $batch.Add_Click({
        if($tag.Pipe -or $tag.Consent){return}
        $plan=& $planSelection $checks
        $ids=@($plan.Id)
        $tag.Semantic=$plan.Semantic
        if(!$ids.Count){
            if($tag.Semantic){$tag.Consent=$true;$guide.DialogResult='OK';$guide.Close()}
            return
        }
        $p=[PowerShell]::Create()
        try{
            [void]$p.AddScript({
                param($File,$Root,$Ids,$State)
                $ErrorActionPreference='Stop'
                . $File
                $index=0
                foreach($id in $Ids){
                    $index++
                    $spec=PAD-Spec $id
                    $report={
                        param($stage,[long]$bytes,[long]$total)
                        $State.Current=[pscustomobject]@{Index=$index;Count=$Ids.Count;Name=$spec.Name;Stage=$stage;Bytes=$bytes;Total=$total}
                    }
                    try{Install-ArtCraftPublicDependency $id $Root $report}
                    catch{
                        $err=$_.Exception
                        while($err.InnerException -and $err -isnot [Net.WebException]){$err=$err.InnerException}
                        $why=switch -Wildcard ($err.Message){
                            '*OFFICIAL_EXISTING_FILES*'{'기존 실행 파일 또는 설정이 있어 보존함';break}
                            '*OFFICIAL_DOWNLOAD_HASH*'{'파일 해시 불일치';break}
                            '*OFFICIAL_DOWNLOAD_SIZE*'{'다운로드 크기 불일치 또는 중단';break}
                            '*OFFICIAL_DOWNLOAD_REDIRECT*'{'공식 주소가 아닌 곳으로 이동함';break}
                            '*OFFICIAL_ARCHIVE_*'{'압축에 필요한 파일이 없거나 구조가 다름';break}
                            default{
                                if($err -is [Net.WebException]){
                                    if($err.Response -is [Net.HttpWebResponse]){'서버 응답 HTTP '+[int]$err.Response.StatusCode}
                                    else{'공식 서버 연결 실패 · '+$err.Status}
                                }elseif($err -is [UnauthorizedAccessException]){'설치 폴더에 쓰기 권한 없음'}
                                elseif($err -is [IO.IOException]){'파일 사용 중 또는 설치 폴더 쓰기 실패'}
                                else{'설치 실패 · '+$err.GetType().Name}
                            }
                        }
                        $spec.Name+' ('+$why+')'
                    }
                }
            }.ToString()).AddArgument($installer).AddArgument($AppDir).AddArgument([string[]]$ids).AddArgument($state)
            $tag.Handle=$p.BeginInvoke();$tag.Pipe=$p
            $all.Enabled=$false;foreach($check in $checks){$check.Enabled=$false}
            $batch.Enabled=$false;$close.Enabled=$false
            $status.Text='공식 배포처에 연결 중입니다.'
            $progress.Visible=$true;$progress.Value=0;$progress.Style='Marquee'
            $timer.Start()
        }catch{$p.Dispose();$status.Text='다운로드 작업을 시작하지 못했어요.'}
    }.GetNewClosure())
    try{
        $result=if($Owner){$guide.ShowDialog($Owner)}else{$guide.ShowDialog()}
        if($tag.Consent -and $tag.Semantic){return 'InstallSemantic'}
        [string]$result
    }finally{$timer.Stop();$timer.Dispose();$guide.Dispose()}
}

function Test-ArtCraftPublicAiConnected {
    try{if((Get-ArtCraftSiwcStatus).Connected){return $true}}catch{}
    try{if(AIC-ApiConfigured){return $true}}catch{}
    foreach($vendor in 'Gemini','Claude'){try{if(MPU-Active $vendor){return $true}}catch{}}
    return $false
}
function Show-ArtCraftPublicDependencyPage($Owner,[switch]$Overview){
    $needs=@(Get-ArtCraftPublicFeatureDependencies $script:appDir $script:appConfig)
    if(!@($needs | Where-Object Install).Count -and !$Overview){return}
    $choice=Show-ArtCraftPublicDependencyGuide $script:appDir $needs $Owner
    if($choice -eq 'InstallSemantic'){
        if(Get-ArtCraftPublicSemanticPython $script:appDir){SPK-Start -Manual}
        else{
            [void][Windows.Forms.MessageBox]::Show($Owner,'의미 검색 팩에 필요한 임베디드 Python을 설치하지 못했어요. 설정 → 파일·도구에서 Python도 함께 선택해 주세요.','의미 검색 준비','OK','Information')
        }
    }
}
function Get-ArtCraftPublicFeatureDependencies([string]$AppDir,$Config){
    # SQLite is bundled; a missing copy is handled by the required startup guide.
    [pscustomobject]@{Name='SQLite · PDFium (동봉)';Path='';Hint='SQLite는 공개 도메인, PDFium은 BSD 계열 및 하위 구성품 라이선스입니다. 별도 다운로드가 필요하지 않습니다.';Url='https://pdfium.googlesource.com/pdfium/+/refs/heads/main/LICENSE';Required=$false}
    $custom=$false
    try{$custom=[bool](CVX-Path ([string]$Config.CadViewerCustomExe) $AppDir)}catch{}
    $gui=Resolve-ArtCraftCadCraftExecutable -AppDir $AppDir
    $cli=Resolve-ArtCraftCadCraftCli $AppDir
    if((!$custom -and !$gui) -or !$cli){
        [pscustomobject]@{Name='CADCraft 0.21.0 x64 포터블 (도면 GUI·CLI)';Install='CadCraft';Path=(Join-Path $AppDir 'runtime/CADCraft');Hint='MIT 또는 Apache-2.0. DWG 라이브러리 acadrust는 MPL-2.0입니다. 공식 ZIP 전체를 검증하고, 라이선스와 글꼴 고지를 보존합니다.';Url='https://github.com/storytold/cadcraft/releases/expanded_assets/v0.21.0';Required=$false}
    }else{
        [pscustomobject]@{Name='도면 뷰어·CLI · 준비됨';Path='';Hint='설치되어 있거나 런타임에 넣은 도구를 사용합니다.';Url='https://github.com/storytold/cadcraft/releases/expanded_assets/v0.21.0';Required=$false}
    }
    if(!(Resolve-ArtCraftSumatraExecutable $AppDir) -and [string]$Config.PdfViewerMode -notin 'Default','Custom'){
        [pscustomobject]@{Name='SumatraPDF 3.6.1 x64 포터블 (원본 PDF 열기)';Install='Sumatra';Path=(Join-Path $AppDir 'runtime/SumatraPDF');Hint='GPL/AGPL 3 및 일부 BSD. 공식 설치본이 있으면 따로 받을 필요가 없습니다. 직접 받은 ZIP은 압축을 풀어 실행 파일을 SumatraPDF.exe라는 이름으로 아래 폴더에 넣으세요.';Url='https://www.sumatrapdfreader.org/download-free-pdf-viewer';Required=$false}
    }else{
        [pscustomobject]@{Name='PDF 뷰어 · 추가 다운로드 불필요';Path='';Hint='설치된 뷰어 또는 설정한 연결 프로그램을 사용합니다.';Url='https://www.sumatrapdfreader.org/download-free-pdf-viewer';Required=$false}
    }
    $semantic=$false;try{$semantic=[bool](SE-Pack)}catch{}
    if(!(Get-ArtCraftPublicSemanticPython $AppDir) -and (!$semantic -or !(Find-ArtCraftExtractionPython $AppDir))){
        [pscustomobject]@{Name='Python 3.14.11 x64 임베디드 (전처리·의미팩 준비)';Install='Python';Path=(Join-Path $AppDir 'runtime/python-win-x64');Hint='PSF 라이선스 및 동봉 구성품의 개별 조건입니다. 일반 설치형 Python은 기본 전처리에 쓸 수 있고, 의미팩을 새로 만들 때는 임베디드 ZIP 전체가 필요합니다.';Url='https://www.python.org/downloads/release/python-31411/';Required=$false}
    }
    if(!$semantic){
        [pscustomobject]@{Name='의미 검색 팩 (선택)';Install='Semantic';Path=(Join-Path $AppDir 'runtime/semantic-pack');Hint='모델은 MIT, 실행 라이브러리는 각 패키지 고지를 따릅니다. 약 550MB를 받습니다. 임베디드 Python이 없다면 위 Python도 함께 체크하세요.';Url='https://pypi.org/project/onnxruntime/';Required=$false}
    }
}
