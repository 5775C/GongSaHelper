#Requires -Version 5.1
function CRX-Clean([string]$Text,[string[]]$Secrets){
    $s=AP-SafeText $Text $Secrets
    foreach($secret in $Secrets){
        if($secret -and $secret.Length -lt 8){
            $s=[regex]::Replace($s,'(?<![\p{L}\p{N}_])'+[regex]::Escape($secret)+'(?![\p{L}\p{N}_])','[비밀값 제외]')
        }
    }
    $s=$s -replace '(?i)\[\[(?:DOC|REF|LOC):[^\[\]\r\n|]+\|([^\[\]\r\n]+)\]\]','$1'
    $s=$s -replace '(?i)\[\[(?:(?:DOC|REF|LOC|CADVIEW|ASK|SRC|LAW):[^\]\r\n]*|WORK|NORESULT)\]\]',''
    $s=$s -replace '(?i)\bACREF[0-9a-f]{32}END\b','[근거]'
    $s=$s -replace '(?i)\bhttps?://(?:localhost|127(?:\.\d{1,3}){3}|\[::1\]|[^/\s]+\.artcraft\.invalid)(?=[:/\s)]|$)[^\s<>\[\]")]*','[내부 링크 제외]'
    $s=$s -replace '(?i)\bfile://[^\s<>\[\]")]+','[로컬 링크 제외]'
    $s=$s -replace '(?i)([?&](?:OC|token|access_token|api_key|apikey|key|sig|client_secret|refresh_token|code)=)[^&\s<>\[\]")]+','$1[비밀값 제외]'
    $s -replace '[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]',''
}
function CRX-Time([string]$Text){
    $t=AP-NormalTurnTime $Text
    if(!$t){return '기록 없음'}
    [DateTimeOffset]::Parse($t,[Globalization.CultureInfo]::InvariantCulture).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz',[Globalization.CultureInfo]::InvariantCulture)
}
function CRX-Flow([string]$Text){
    [regex]::Replace($Text,'(?m)^[ \t]*\[\[FLOW:([^\[\]\r\n]{3,230})\]\][ \t]*(?=\r?$)',{
        param($m)
        $steps=@($m.Groups[1].Value -split '>'|ForEach-Object {$_.Trim()})
        if($steps.Count -lt 2 -or $steps.Count -gt 5 -or @($steps|Where-Object {!$_ -or $_.Length -gt 44}).Count){return $m.Value}
        '**검토 흐름**  '+($steps -join ' → ')
    })
}
function CRX-Collect($Thread,$Stored,$Pending,[string[]]$Secrets){
    if(!$Thread -or [string]$Thread.Id -cnotmatch '^[a-f0-9]{32}$'){return}
    $rows=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($x in (@($Stored)+@($Pending))){
        if(!$x -or $x.Thread -cne $Thread.Id -or [string]$x.Key -cnotmatch '^turn-[0-9]{17}-[a-f0-9]{32}$' -or $x.Kind -cnotin 'AI','Local','Review','Work' -or !$seen.Add([string]$x.Key)){continue}
        $rows.Add([pscustomobject]@{
            Q=(CRX-Clean ([string]$x.Question) $Secrets);A=(CRX-Flow (CRX-Clean ([string]$x.Display) $Secrets))
            Asked=(CRX-Time ([string]$x.QuestionAt));Answered=(CRX-Time ([string]$x.At))
            System=($x.Kind -ceq 'Review' -and $x.Question -ceq '자료 준비 결과')
        })
    }
    [pscustomobject]@{Title=((CRX-Clean ([string]$Thread.Title) $Secrets) -replace '[\r\n]+',' ');Rows=$rows.ToArray()}
}
function CRX-Snapshot {
    $thread=$script:currentThread
    if(!$script:projectUiEnabled -or !$thread -or !$script:chatRootPath -or $script:chatRootPath -ine (Get-ArtCraftChatRoot)){return}
    $saved=if(AP-ThreadMeta $script:chatRootPath $thread.Id){AP-ReadThread $script:chatRootPath $thread.Id}
    $turns=if($saved){$saved.Turns}else{$thread.Turns}
    $pending=if($script:chatPending){$script:chatPending.ToArray()}
    $secrets=@(AP-ChatSecrets $key.Text $lawOc.Text (Get-ArtCraftActiveLawOc))
    $data=CRX-Collect $thread $turns $pending $secrets
    if($data){
        $data|Add-Member NoteProperty Visual (CRX-PrintEvents $data @($script:cwTurns) $secrets)
        $data|Add-Member NoteProperty Appearance (ConvertTo-Json -InputObject @{op='appearance';family=[string]$script:appConfig.AnswerFontFamily;size=[int]$script:appConfig.AnswerFontSize} -Compress)
    }
    $data
}
function CRX-NoImages([string]$Text){
    $s=$Text -replace '!\[([^\]\r\n]*)\]\([^\r\n)]*\)','[이미지: $1]'
    $s=$s -replace '!\[([^\]\r\n]*)\](?:\[[^\]\r\n]*\])?','[이미지: $1]'
    $s
}
function CRX-MdText([string]$Text){
    (CRX-NoImages $Text).Replace('<','&lt;').Replace('>','&gt;')
}
function CRX-Sections($Data){
    if($Data.Title){[pscustomobject]@{Heading='대화 제목';Body=$Data.Title;Time=''}}
    foreach($r in $Data.Rows){
        if(!$r.System){[pscustomobject]@{Heading='질문';Body=$r.Q;Time=$r.Asked}}
        [pscustomobject]@{Heading=$(if($r.System){'자료 준비 결과'}else{'답변'});Body=$r.A;Time=$r.Answered}
    }
}
function CRX-Markdown($Data){
    $sections=@('# 대화 기록','')+@(foreach($s in CRX-Sections $Data){
        '## '+$s.Heading+$(if($s.Time){' · '+$s.Time})
        ''
        CRX-MdText $s.Body
        ''
    })
    $sections -join [Environment]::NewLine
}
function CRX-PrintEvents($Data,$Live,[string[]]$Secrets){
    $events=[Collections.Generic.List[string]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $embedded=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $parsed=@(foreach($raw in @($Live)){
        if(!$raw -or ([string]$raw).Length -gt 1100000){continue}
        try{ConvertFrom-Json -InputObject ([string]$raw) -ErrorAction Stop}catch{}
    })
    $turns=@($parsed|Where-Object op -CEQ 'append')
    # A projection for a different or partially refreshed conversation is never exported.
    $same=($turns.Count -eq @($Data.Rows).Count)
    if($same){
        for($i=0;$i -lt $turns.Count;$i++){
            $turn=$turns[$i];$row=$Data.Rows[$i]
            if((CRX-Clean ([string]$turn.question) $Secrets) -cne $row.Q -or ([bool]$turn.system) -ne ([bool]$row.System)){$same=$false;break}
        }
    }
    if(!$same){
        foreach($row in @($Data.Rows)){
            $events.Add((ConvertTo-Json -InputObject @{op='append';question=$row.Q;body=$row.A;system=[bool]$row.System;questionTime=$row.Asked;answerTime=$row.Answered;refs=@{}} -Compress -Depth 5))
        }
        return [pscustomobject]@{Events=$events.ToArray();Excerpts=0}
    }
    $bytes=0L
    foreach($turn in $parsed){
        if($turn.op -ceq 'append'){
            $refs=@{}
            if($turn.refs){
                foreach($r in $turn.refs.PSObject.Properties){
                    $id=[string]$r.Name
                    if($id -cnotmatch '^[0-9a-f]{32}$' -or $r.Value.active -ne $true -or !$seen.Add($id)){continue}
                    $refs[$id]=@{label=(CRX-Clean ([string]$r.Value.label) $Secrets);active=$true}
                }
            }
            $parts=@(foreach($part in ([regex]::Split([string]$turn.body,'(ACREF[0-9a-f]{32}END)'))){
                if($part -cmatch '^ACREF([0-9a-f]{32})END$' -and $refs.ContainsKey($Matches[1])){$part}
                else{CRX-Clean $part $Secrets}
            })
            $events.Add((ConvertTo-Json -InputObject @{op='append';question=(CRX-Clean ([string]$turn.question) $Secrets);body=(CRX-Flow ($parts -join ''));system=[bool]$turn.system;questionTime=(CRX-Clean ([string]$turn.questionTime) $Secrets);answerTime=(CRX-Clean ([string]$turn.answerTime) $Secrets);refs=$refs} -Compress -Depth 6))
        }elseif($turn.op -ceq 'pdfEvidence'){
            $id=[string]$turn.token;$png=[string]$turn.png
            if($id -cnotmatch '^[0-9a-f]{32}$' -or !$seen.Contains($id) -or
               !$png -or $png.Length -gt 934000 -or $png -cnotmatch '^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$' -or
               [int]$turn.width -lt 1 -or [int]$turn.width -gt 3000 -or [int]$turn.height -lt 1 -or [int]$turn.height -gt 3000 -or !$embedded.Add($id)){continue}
            $label=CRX-Clean ([string]$turn.label) $Secrets
            if(!$label -or $label.Length -gt 170){continue}
            $bytes+=$png.Length
            if($bytes -gt 10MB){throw '발췌 이미지가 너무 많아 PDF로 저장하지 못했어요.'}
            $events.Add((ConvertTo-Json -InputObject @{op='pdfEvidence';token=$id;png=$png;width=[int]$turn.width;height=[int]$turn.height;label=$label} -Compress))
        }
    }
    [pscustomobject]@{Events=$events.ToArray();Excerpts=$embedded.Count}
}
function CRX-PrintHtml($Data){
    $title=[Net.WebUtility]::HtmlEncode([string]$Data.Title)
    @"
<!doctype html><html lang="ko"><head><meta charset="utf-8">
<title>대화 기록</title>
<link rel="stylesheet" href="/github-markdown-light.css">
<link rel="stylesheet" href="/chat.css">
<style>
@page{size:A4;margin:14mm 13mm}
:root{background:#fff} *{-webkit-print-color-adjust:exact;print-color-adjust:exact}
#thread{max-width:none;min-height:0;padding:0;margin:0}
#empty,#latest{display:none}
.export-title{font-size:15pt;margin:0 0 12pt;color:#243447}
.turn{display:block;margin:0 0 15pt;padding:0}
.question{width:fit-content;margin:0 0 10pt auto;break-inside:avoid-page}
.speaker,.reply h1,.reply h2,.reply h3{break-after:avoid-page}
.markdown-body table{display:table;max-width:100%;width:100%;border-collapse:collapse;table-layout:auto;overflow:visible}
.markdown-body thead{display:table-header-group}
.markdown-body tr,.markdown-body .pdf-excerpt{break-inside:avoid-page}
.markdown-body td,.markdown-body th{overflow-wrap:anywhere}
.markdown-body code,.markdown-body pre{white-space:pre-wrap;overflow-wrap:anywhere}
.markdown-body .pdf-excerpt img{max-height:120mm;max-width:100%}
.ref{cursor:default}
</style></head><body>
<h1 class="export-title">$title</h1>
<main id="thread"><section id="empty" hidden></section></main><button id="latest" hidden type="button"></button>
<script src="/markdown-it.min.js"></script><script src="/chat.js"></script>
</body></html>
"@
}
function CRX-ExportAsset([string]$Name) {
    [IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot 'chat-web') $Name)).Replace("`r`n","`n").Replace("`r","`n")
}
function CRX-ScriptHash([string]$Source) {
    $hash=[Security.Cryptography.SHA256]::Create()
    try{[Convert]::ToBase64String($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Source)))}
    finally{$hash.Dispose()}
}
function CRX-Html($Data,[string[]]$Events){
    $md=CRX-ExportAsset 'markdown-it.min.js'
    $chat=CRX-ExportAsset 'chat.js'
    $style=(CRX-ExportAsset 'github-markdown-light.css')+"`n"+(CRX-ExportAsset 'chat.css')
    if($md -match '</script' -or $chat -match '</script' -or $style -match '</style'){throw '내보내기 서식을 읽지 못했어요.'}
    $policy="default-src 'none'; script-src 'sha256-$(CRX-ScriptHash $md)' 'sha256-$(CRX-ScriptHash $chat)'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; connect-src 'none'"
    $payload=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(('['+($Events -join ',')+']')))
    $page=CRX-PrintHtml $Data
    $page=$page.Replace('<title>대화 기록</title>',('<meta http-equiv="Content-Security-Policy" content="'+$policy+'"><meta name="referrer" content="no-referrer"><title>대화 기록</title>'))
    $page=$page.Replace('<link rel="stylesheet" href="/github-markdown-light.css">','<style>'+$style+'</style>')
    $page=$page.Replace('<link rel="stylesheet" href="/chat.css">','')
    $page=$page.Replace('<script src="/markdown-it.min.js"></script><script src="/chat.js"></script>',('<div id="export-data" hidden>'+$payload+'</div><script>'+$md+'</script><script>'+$chat+'</script>'))
    $page.Replace('<h1 class="export-title">','<noscript>대화 내용을 보려면 이 로컬 HTML 파일의 스크립트 실행이 허용된 브라우저에서 여세요.</noscript><h1 class="export-title">')
}
function CRX-Path([string]$Path,[switch]$Folder){
    if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path -match '[\x00-\x1f"]'){throw '이 PC의 로컬 폴더를 선택하세요.'}
    $p=[IO.Path]::GetFullPath($Path)
    if($p.Substring(2).Contains(':') -or ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($p))).DriveType -ne 'Fixed'){throw '이 PC의 로컬 폴더를 선택하세요.'}
    $p1=if($Folder){$p}else{[IO.Path]::GetDirectoryName($p)}
    while($p1){
        $i=Get-Item -LiteralPath $p1 -Force -ErrorAction Stop
        if(!$i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '연결된 폴더 대신 로컬 폴더를 선택하세요.'}
        if($p1 -eq [IO.Path]::GetPathRoot($p1)){break}
        $p1=[IO.Path]::GetDirectoryName($p1)
    }
    $p
}
function CRX-Pdf([string]$Html,[string]$Path,$Owner,[string[]]$Events){
    if((($Events|Measure-Object -Property Length -Sum).Sum) -gt 16000000){return 'too_long'}
    if($Html.Length -gt 8000000){return 'too_long'}
    $id=[Guid]::NewGuid().ToString('N').Substring(0,12)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    Write-ArtCraftDiagnostic App chat_pdf_export_start $id
    $phase='sdk_failed'
    try{
        $sdk=Get-ArtCraftWebViewSdk
        if(!('ArtCraftLocalChatPdf' -as [type])){
            Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftChatExport.cs') -ReferencedAssemblies @($sdk.Core,$sdk.WinForms,'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll') -ErrorAction Stop
        }
        $phase='profile_failed'
        $profileBase=CRX-Path ([Environment]::GetFolderPath('LocalApplicationData')) -Folder
        $profile=Join-Path $profileBase ('ArtCraft-PdfExport-'+[Guid]::NewGuid().ToString('N'))
        $phase='render_failed'
        $result=[ArtCraftLocalChatPdf]::Render($Html,$Path,$profile,$Owner,(Join-Path $PSScriptRoot 'chat-web'),$Events)
    }catch{
        if($phase -ceq 'sdk_failed' -and $_.Exception.GetBaseException().GetType().Name -ceq 'WebView2RuntimeNotFoundException'){$phase='runtime_missing'}
        Write-ArtCraftDiagnosticFailure App chat_pdf_export_exception $id $_
        $result=$phase
    }
    $code=if($result -cmatch '^[a-z][a-z_]{1,31}$'){$result.ToUpperInvariant()}else{'UNCLASSIFIED'}
    Write-ArtCraftDiagnostic App chat_pdf_export_result $id ([int]$clock.ElapsedMilliseconds) -Code $code
    $result
}
function CRX-NativePdf($Data,[string]$Path){
    try{
        if(!('ArtCraftNativeChatPdf' -as [type])){
            Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftChatExportNative.cs') -ReferencedAssemblies @('System.dll','System.Core.dll','System.Drawing.dll') -ErrorAction Stop
        }
        $parts=@(CRX-Sections $Data)
        $head=[string[]]@($parts|ForEach-Object {$_.Heading+$(if($_.Time){' · '+$_.Time})})
        $content=[string[]]@($parts|ForEach-Object {CRX-NoImages $_.Body})
        return [ArtCraftNativeChatPdf]::Write($head,$content,$Path)
    }catch{'unavailable'}
}
function CRX-IsPdf([string]$Path){
    if(!(Test-Path -LiteralPath $Path -PathType Leaf)){return $false}
    $s=[IO.File]::OpenRead($Path)
    try{
        $b=[byte[]]::new(8)
        if($s.Length -lt 64 -or $s.Read($b,0,8) -ne 8 -or [Text.Encoding]::ASCII.GetString($b) -notmatch '^%PDF-[0-9]\.[0-9]'){return $false}
        $b=[byte[]]::new([int][Math]::Min(4096,$s.Length));$null=$s.Seek(-$b.Length,[IO.SeekOrigin]::End)
        [Text.Encoding]::ASCII.GetString($b,0,$s.Read($b,0,$b.Length)) -match '%%EOF[\x00\s]*$'
    }finally{$s.Dispose()}
}
function CRX-Write($Data,[string]$Destination,[string]$Format,$Owner){
    $dest=CRX-Path $Destination
    if($Format -cnotin 'pdf','html','md' -or [IO.Path]::GetExtension($dest) -ine ('.'+$Format)){throw '선택한 형식과 파일 확장자를 확인하세요.'}
    if(Test-Path -LiteralPath $dest){throw '기존 파일은 그대로 두었어요. 다른 이름으로 저장하세요.'}
    $folder=Join-Path ([IO.Path]::GetDirectoryName($dest)) ('.artcraft-export-'+[Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($folder)
    $tmp=Join-Path $folder ('대화.'+$Format)
    try{
        if($Format -ceq 'md'){[IO.File]::WriteAllText($tmp,(CRX-Markdown $Data),[Text.UTF8Encoding]::new($true))}
        else{
            $visual=if($Data.Visual){$Data.Visual}else{CRX-PrintEvents $Data @() @()}
            $events=[string[]]@(@($Data.Appearance|Where-Object {$_})+@($visual.Events))
            if($Format -ceq 'html'){[IO.File]::WriteAllText($tmp,(CRX-Html $Data $events),[Text.UTF8Encoding]::new($false))}
            else{
                $r=CRX-Pdf (CRX-PrintHtml $Data) $tmp $Owner $events
                if($r -cne 'ok'){return $r}
                if(!(CRX-IsPdf $tmp)){return 'render_failed'}
            }
        }
        $null=CRX-Path $dest
        [IO.File]::Move($tmp,$dest)
        'ok'
    }finally{
        try{$null=CRX-Path $folder -Folder;[IO.Directory]::Delete($folder,$true)}catch{}
    }
}
function CRX-ShowFormat($Owner,[string]$Status='',[string]$Default='pdf'){
    $form=[Windows.Forms.Form]::new()
    try{
        $form.Text='대화 내보내기';$form.StartPosition='CenterParent'
        $form.AutoScaleMode='Font';$form.AutoSize=$true;$form.AutoSizeMode='GrowAndShrink'
        $form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false;$form.MinimizeBox=$false;$form.ShowInTaskbar=$false
        if($Owner){$form.Font=$Owner.Font}
        $stack=[Windows.Forms.FlowLayoutPanel]::new()
        $stack.Padding=[Windows.Forms.Padding]::new(16);$stack.AutoSize=$true;$stack.AutoSizeMode='GrowAndShrink'
        $stack.WrapContents=$false;$stack.FlowDirection='TopDown'
        $form.Controls.Add($stack)
        $hint=[Windows.Forms.Label]::new();$hint.AutoSize=$true;$hint.MaximumSize=[Drawing.Size]::new(420,0)
        $hint.Text=if($Status){$Status}else{'저장할 형식을 선택하세요.'}
        $stack.Controls.Add($hint)
        foreach($choice in @(@('pdf','PDF (WebView2 필요)'),@('html','HTML (발췌 포함, 브라우저에서 열기)'),@('md','MD (텍스트)'))){
            $radio=[Windows.Forms.RadioButton]::new();$radio.AutoSize=$true;$radio.Text=$choice[1];$radio.Tag=$choice[0]
            $radio.Add_CheckedChanged({param($sender,$eventArgs) if($sender.Checked){$sender.FindForm().Tag=$sender.Tag}})
            $stack.Controls.Add($radio)
            if($choice[0] -ceq $Default){$radio.Checked=$true}
        }
        $form.Tag=$Default
        $link=[Windows.Forms.LinkLabel]::new();$link.AutoSize=$true;$link.Text='Microsoft 공식 WebView2 런타임 다운로드'
        $link.Tag='https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section'
        $link.AccessibleDescription=[string]$link.Tag
        $link.Add_LinkClicked({param($sender,$eventArgs)
            try{Start-Process -FilePath ([string]$sender.Tag) -ErrorAction Stop}
            catch{[void][Windows.Forms.MessageBox]::Show($sender.FindForm(),('브라우저를 열지 못했어요.'+[Environment]::NewLine+$sender.Tag),'WebView2 다운로드')}
        })
        $stack.Controls.Add($link)
        $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.AutoSize=$true;$buttons.WrapContents=$false
        $ok=[Windows.Forms.Button]::new();$ok.Text='저장 위치 선택';$ok.AutoSize=$true;$ok.DialogResult='OK'
        $cancel=[Windows.Forms.Button]::new();$cancel.Text='취소';$cancel.AutoSize=$true;$cancel.DialogResult='Cancel'
        $buttons.Controls.Add($ok);$buttons.Controls.Add($cancel);$stack.Controls.Add($buttons)
        $form.AcceptButton=$ok;$form.CancelButton=$cancel
        if($form.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK){[string]$form.Tag}
    }finally{$form.Dispose()}
}
function Open-ArtCraftChatExport {
    $owner=CD-Owner
    if($script:cwPdfWorkers -gt 0){[void][Windows.Forms.MessageBox]::Show($owner,'PDF 발췌가 아직 만들어지는 중이에요. 채팅에 발췌가 표시된 뒤 다시 내보내 주세요.','대화 내보내기');return}
    try{$data=CRX-Snapshot}catch{[void][Windows.Forms.MessageBox]::Show($owner,'현재 대화 기록을 읽지 못했어요.','대화 내보내기');return}
    if(!$data -or !$data.Rows.Count){[void][Windows.Forms.MessageBox]::Show($owner,'내보낼 질문과 답변이 아직 없어요.','대화 내보내기');return}
    $status='';$suggested='pdf';$filters=@{pdf='PDF 문서 (*.pdf)|*.pdf';html='HTML 문서 (*.html)|*.html';md='Markdown 문서 (*.md)|*.md'}
    while($true){
        $format=CRX-ShowFormat $owner $status $suggested
        if(!$format){return}
        $d=[Windows.Forms.SaveFileDialog]::new()
        try{
            $d.Title='현재 대화 저장';$d.Filter=$filters[$format]
            $d.AddExtension=$false;$d.OverwritePrompt=$false;$d.CheckPathExists=$true;$d.RestoreDirectory=$true
            $d.FileName=('대화_'+[DateTime]::Now.ToString('yyyyMMdd_HHmmss'))
            if($d.ShowDialog($owner) -ne [Windows.Forms.DialogResult]::OK){return}
            $path=$d.FileName
            if(![IO.Path]::GetExtension($path)){$path+='.'+$format}
            $r=CRX-Write $data $path $format $owner
            if($r -ceq 'cancelled'){return}
            if($r -ceq 'ok'){
                [void][Windows.Forms.MessageBox]::Show($owner,'현재 대화 '+$data.Rows.Count+'건을 저장했어요.'+[Environment]::NewLine+$path,'대화 내보내기');return
            }
            if($format -ceq 'pdf'){
                $status=switch -CaseSensitive ($r){
                    'too_long' {'대화가 길어 PDF로 저장하지 못했어요. HTML로 저장할 수 있습니다.';break}
                    'runtime_missing' {'Microsoft WebView2 런타임이 설치되어 있지 않아요. 아래 공식 설치 페이지를 이용하거나 HTML로 저장하세요.';break}
                    'sdk_failed' {'앱의 WebView2 구성 파일을 불러오지 못했어요. 앱을 다시 열거나 배포 파일을 확인하세요. HTML로 저장할 수 있습니다.';break}
                    'profile_failed' {'PDF 변환에 사용할 로컬 작업 폴더를 열지 못했어요. Windows 사용자 폴더를 확인하거나 HTML로 저장하세요.';break}
                    {$_ -cin 'environment_failed','controller_failed'} {'WebView2를 준비하는 중 오류가 발생했어요. 앱을 다시 열거나 HTML로 저장할 수 있습니다.';break}
                    'print_failed' {'대화 화면은 만들었지만 PDF 파일을 쓰지 못했어요. HTML로 저장할 수 있습니다.';break}
                    'timeout' {'PDF 변환이 정해진 시간에 끝나지 않았어요. HTML로 저장할 수 있습니다.';break}
                    default {'PDF 파일을 만들지 못했어요. HTML로 저장할 수 있습니다.'}
                }
                $suggested='html';continue
            }
            [void][Windows.Forms.MessageBox]::Show($owner,'파일을 만들지 못했어요.','대화 내보내기');return
        }catch{
            $msg=if($_.Exception.Message -match '^(이 PC의|연결된 폴더|기존 파일은|선택한 형식|내보내기 서식)'){$_.Exception.Message}else{'대화를 저장하지 못했어요. 저장 경로와 쓰기 권한을 확인하세요.'}
            [void][Windows.Forms.MessageBox]::Show($owner,$msg,'대화 내보내기');return
        }finally{$d.Dispose()}
    }
}
