#Requires -Version 5.1
# PDFium is the one preprocessing/verification engine. The display app is separate.
function Get-ArtCraftPdfFileLimit { [long]128MB }
function EP-PdfBackend([string]$AppDir,$Config=$null){
    if(!(Get-Command Find-ArtCraftExtractionPython -CommandType Function -ErrorAction SilentlyContinue)){
        . (Join-Path $AppDir 'ArtCraftLocalExtraction.ps1')
    }
    $python=Find-ArtCraftExtractionPython $AppDir
    $helper=Join-Path $AppDir 'artcraft_pdfium_extract.py'
    $dll=Join-Path $AppDir 'runtime\PDFium\pdfium.dll'
    [pscustomobject]@{Mode='Pdfium';Ready=[bool]($python -and [IO.File]::Exists($helper) -and [IO.File]::Exists($dll));Python=$python;Helper=$helper;Dll=$dll}
}
function EP-RunTool([string]$Exe,[string[]]$Arguments,[int]$TimeoutMs=45000,[int]$MaxChars=8388608){
    $args=@(foreach($v in $Arguments){
        if(!$v -or $v -match '["\x00-\x1f]' -or $v.EndsWith('\')){throw '로컬 도구 인수 형식이 올바르지 않습니다.'}
        '"'+$v+'"'
    })
    $p=[Diagnostics.Process]::new()
    try{
        $p.StartInfo.FileName=$Exe;$p.StartInfo.Arguments=$args -join ' '
        $p.StartInfo.WorkingDirectory=[IO.Path]::GetDirectoryName($Exe)
        $p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
        $p.StartInfo.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true)
        $p.StartInfo.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
        if(!$p.Start()){throw '로컬 도구를 시작하지 못했습니다.'}
        # Drain stderr independently so a warning can't block the bounded stdout read.
        $stderr=$p.StandardError.ReadToEndAsync()
        $buffer=New-Object char[] 8192
        $out=[Text.StringBuilder]::new()
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while($true){
            $left=$TimeoutMs-[int]$clock.ElapsedMilliseconds
            if($left -le 0){throw '로컬 도구 처리 시간이 초과됐습니다.'}
            $read=$p.StandardOutput.ReadAsync($buffer,0,$buffer.Length)
            if(!$read.Wait($left)){throw '로컬 도구 처리 시간이 초과됐습니다.'}
            if($read.Result -eq 0){break}
            if(($out.Length+$read.Result) -gt $MaxChars){throw '로컬 도구 출력이 로컬 미리보기 한도를 넘었습니다.'}
            $null=$out.Append($buffer,0,$read.Result)
        }
        $left=$TimeoutMs-[int]$clock.ElapsedMilliseconds
        if($left -le 0 -or !$p.WaitForExit($left) -or !$stderr.Wait([Math]::Max(1,$TimeoutMs-[int]$clock.ElapsedMilliseconds))){throw '로컬 도구 처리 시간이 초과됐습니다.'}
        if($p.ExitCode -ne 0){throw ('로컬 도구가 문서를 읽지 못했습니다. (종료 코드 '+$p.ExitCode+')')}
        $out.ToString()
    }finally{
        try{if(!$p.HasExited){$p.Kill();$null=$p.WaitForExit(2000)}}catch{}
        $p.Dispose()
    }
}

function EP-Pdfium([string]$AppDir,[string[]]$Command,[int]$TimeoutMs=45000,[int]$MaxChars=8388608){
    $engine=EP-PdfBackend $AppDir
    if(!$engine.Ready){throw '내장 PDFium 도구를 찾지 못했어요. 앱 파일을 확인해 주세요.'}
    $args0=@(if($engine.Python.Leading){$engine.Python.Leading.Trim()})+@('-I','-X','utf8',$engine.Helper)+$Command
    $reply=EP-RunTool $engine.Python.Path $args0 $TimeoutMs $MaxChars
    $reply | ConvertFrom-Json -ErrorAction Stop
}
function EP-PdfiumPageCount([string]$AppDir,[string]$Source){
    $data=EP-Pdfium $AppDir @('--page-count',$Source) 15000 512
    if(!$data -or $data.pages -lt 1){throw 'PDF의 실제 쪽수를 확인할 수 없어요.'}
    [int]$data.pages
}
function EP-PdfiumIntake([string]$AppDir,[string]$Source){
    $data=EP-Pdfium $AppDir @('--preview',$Source,'--preview-pages','40') 45000
    if(!$data -or $data.pages_total -lt 1){throw 'PDF 미리보기를 확인하지 못했어요.'}
    $parts=@(foreach($page in @($data.pages | Select-Object -First 40)){
        if($page.page -lt 1 -or $page.page -gt $data.pages_total){continue}
        $line=0
        foreach($text in @($page.lines | Select-Object -First 400)){
            $line++
            if(([string]$text).Trim()){E-Part ('PDF '+$page.page+'쪽 · 추출 '+$line+'줄') (E-Memo ([string]$text) 1800)}
        }
    })
    $status=if($parts.Count){'등록용 미리보기 · PDFium · 최대 40쪽 (자료 분석은 전체 쪽)'}
            else{'본문 미확인 · 자료 분석에서 시각 판독 대상을 확인하세요.'}
    [pscustomobject]@{Status=$status;Parts=$parts;Image=$false}
}
function EP-PdfiumRender([string]$AppDir,[string]$Source,[int]$Page,[string]$Jpeg){
    if([IO.File]::Exists($Jpeg)){throw 'PDF_OUTPUT_EXISTS'}
    $png=[IO.Path]::ChangeExtension($Jpeg,'.png')
    if([IO.File]::Exists($png)){throw 'PDF_OUTPUT_EXISTS'}
    $im=$null
    try{
        $data=EP-Pdfium $AppDir @('--render-page',$Source,[string]$Page,$png,'--long-edge','2200') 45000 4096
        if(!$data -or $data.page -ne $Page -or $data.width -lt 1 -or $data.height -lt 1 -or
           $data.width -gt 2200 -or $data.height -gt 2200 -or ![IO.File]::Exists($png)){throw 'PDF_PAGE_UNAVAILABLE'}
        Add-Type -AssemblyName System.Drawing
        $im=[Drawing.Image]::FromFile($png)
        if($im.Width -ne $data.width -or $im.Height -ne $data.height){throw 'PDF_PAGE_UNAVAILABLE'}
        $im.Save($Jpeg,[Drawing.Imaging.ImageFormat]::Jpeg)
    }finally{
        if($im){$im.Dispose()}
        if([IO.File]::Exists($png)){[IO.File]::Delete($png)}
    }
}
function EP-SettingsUI($Parent,$Config){
    Add-Label $Parent 'PDF 전처리 엔진'
    $select=[Windows.Forms.ComboBox]::new()
    $select.Name='ArtCraftPdfExtractMode';$select.DropDownStyle='DropDownList';$select.Width=340
    [void]$select.Items.Add('PDFium (내장)')
    $select.SelectedIndex=0
    $Parent.Controls.Add($select)
    Add-Label $Parent '전처리 엔진 확인'
    [pscustomobject]@{Mode=$select;AppDir=$PSScriptRoot}
}
function EP-SaveSettings($Updated,$Controls,[string]$AppDir){
    if($Controls){$Updated['PdfExtractMode']='Pdfium'}
}
