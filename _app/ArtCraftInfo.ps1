#Requires -Version 5.1
function IA-ReadText([ValidateSet('Help','About','License','Semantic')][string]$Kind){
    $leaf=switch -Exact ($Kind){'Help' {'사용 설명서.md'}; 'Semantic' {'의미 벡터 검색 도움말.md'}; 'About' {'프로그램 정보.md'}; 'License' {'라이선스.md'}}
    $path=Join-Path (Split-Path -Parent $script:appDir) (Join-Path '설정' $leaf)
    $file=Get-Item -LiteralPath $path -ErrorAction Stop
    if($file.PSIsContainer -or $file.Length -gt 64KB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '안내 파일을 읽을 수 없어요.'}
    [IO.File]::ReadAllText($path,[Text.UTF8Encoding]::new($false,$true))
}
function IA-HelpPayload([string]$Markdown){
    $normalized=$Markdown -replace '\r\n',"`n"
    $chunks=[regex]::Split($normalized,'(?m)^##[ \t]+')
    $intro=$chunks[0].Replace('<!-- 도움말 목차 -->','').Trim()
    $sections=@(foreach($chunk in ($chunks | Select-Object -Skip 1)){
        $parts=$chunk -split "`n",2
        if($parts[0].Trim()){
            [pscustomobject]@{title=$parts[0].Trim();body=([string]$parts[1]).Trim()}
        }
    })
    if(!$sections.Count){return [pscustomobject]@{op='help';intro=$intro;sections=@();images=@{}}}
    $images=@{};$total=0L
    $folder=Join-Path (Join-Path $script:appDir 'chat-web') 'help-images'
    if([IO.Directory]::Exists($folder) -and -not ((Get-Item -LiteralPath $folder).Attributes -band [IO.FileAttributes]::ReparsePoint)){
        foreach($match in [regex]::Matches($Markdown,'!\[[^\]\r\n]*\]\(\.\./_app/chat-web/help-images/([a-z0-9-]{1,48}\.png)\)')){
            $name=$match.Groups[1].Value
            if($images.ContainsKey($name) -or $images.Count -ge 8){continue}
            try{
                $asset=Get-Item -LiteralPath (Join-Path $folder $name) -ErrorAction Stop
                if($asset.PSIsContainer -or $asset.Length -lt 24 -or $asset.Length -gt 512KB -or ($asset.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($total+$asset.Length) -gt 3MB){continue}
                $bytes=[IO.File]::ReadAllBytes($asset.FullName)
                if($bytes.Length -lt 24 -or $bytes.Length -gt 512KB -or ($total+$bytes.Length) -gt 3MB -or [BitConverter]::ToString($bytes,0,8) -cne '89-50-4E-47-0D-0A-1A-0A'){continue}
                $total+=$bytes.Length;$images[$name]=[Convert]::ToBase64String($bytes)
            }catch{}
        }
    }
    [pscustomobject]@{op='help';intro=$intro;sections=$sections;images=$images}
}
function IA-TextHelp([string]$Markdown){
    $titles=@([regex]::Matches($Markdown,'(?m)^##[ \t]+([^\r\n]+)')|ForEach-Object {'- '+$_.Groups[1].Value})
    $toc=@('### 목차','')+@($titles)+@('')
    $s=$Markdown.Replace('<!-- 도움말 목차 -->',($toc -join [Environment]::NewLine))
    $s = $s -replace '(?m)^!\[[^\]\r\n]*\]\(\.\./_app/chat-web/help-images/overtime-stop\.png\)[ \t]*(?:\r?\n|$)',''
    $s -replace '!\[([^\]\r\n]+)\]\(\.\./_app/chat-web/help-images/[a-z0-9-]+\.png\)','[그림: $1]'
}
function IA-RtfText([string]$Text){
    $b=[Text.StringBuilder]::new()
    foreach($c in $Text.ToCharArray()){
        $n=[int]$c
        if($c -in [char]92,[char]123,[char]125){$null=$b.Append([char]92).Append($c)}
        elseif($n -ge 32 -and $n -le 126){$null=$b.Append($c)}
        elseif($n -eq 9){$null=$b.Append('\tab ')}
        elseif($n -ge 128){
            if($n -gt 32767){$n-=65536}
            $null=$b.Append('\u').Append($n).Append('?')
        }
    }
    $b.ToString()
}
$script:iaLicenseUrls=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach($uri in @(
    'https://opensource.org/license/0bsd',
    'https://www.sqlite.org/copyright.html',
    'https://pdfium.googlesource.com/pdfium/+/refs/heads/main/LICENSE',
    'https://opensource.org/license/bsd-3-clause',
    'https://github.com/markdown-it/markdown-it/blob/14.2.0/LICENSE',
    'https://github.com/sindresorhus/github-markdown-css/blob/v5.9.0/license',
    'https://docs.python.org/3/license.html',
    'https://github.com/storytold/cadcraft/blob/v0.21.0/LICENSE-MIT',
    'https://github.com/storytold/cadcraft/blob/v0.21.0/LICENSE-APACHE',
    'https://www.mozilla.org/en-US/MPL/2.0/',
    'https://github.com/sumatrapdfreader/sumatrapdf/blob/3.6.1rel/COPYING',
    'https://github.com/sumatrapdfreader/sumatrapdf/blob/3.6.1rel/mupdf/COPYING',
    'https://huggingface.co/intfloat/multilingual-e5-small',
    'https://github.com/microsoft/onnxruntime/blob/main/LICENSE',
    'https://github.com/numpy/numpy/blob/main/LICENSE.txt',
    'https://github.com/huggingface/tokenizers/blob/main/LICENSE',
    'https://github.com/pypa/pip/blob/main/LICENSE.txt'
)){[void]$script:iaLicenseUrls.Add($uri)}
function IA-LicenseEntries([string]$Markdown){
    foreach($line in ($Markdown -split '\r?\n')){
        if($line -cmatch '^- ([^\r\n]{1,100}?) {2}\[([^\[\]\r\n]{1,100})\]\((https://[^()\s]{1,300})\)$'){
            $name=$Matches[1];$label=$Matches[2];$url=$Matches[3]
            if($script:iaLicenseUrls.Contains($url)){[pscustomobject]@{Program=$name;License=$label;Url=$url}}
        }
    }
}
function IA-CreateLicenseView([string]$Markdown){
    $view=[Windows.Forms.FlowLayoutPanel]::new()
    $view.Name='ArtCraftInfoLicenseLinks';$view.Dock='Fill';$view.AutoScroll=$true
    $view.WrapContents=$false;$view.FlowDirection='TopDown'
    $view.Padding=[Windows.Forms.Padding]::new(14,10,14,10)
    $title=[Windows.Forms.Label]::new()
    $title.Text='라이선스';$title.AutoSize=$true
    $title.Font=[Drawing.Font]::new($f.Font.FontFamily,17,[Drawing.FontStyle]::Bold)
    $title.Margin=[Windows.Forms.Padding]::new(3,3,3,11)
    $view.Controls.Add($title)
    $rows=@(IA-LicenseEntries $Markdown)
    if(!$rows.Count){
        $notice=[Windows.Forms.Label]::new()
        $notice.Text='라이선스 목록을 읽을 수 없어요. 설정 폴더를 확인해 주세요.'
        $notice.AutoSize=$true;$view.Controls.Add($notice)
    }
    foreach($entry in $rows){
        $link=[Windows.Forms.LinkLabel]::new()
        $link.Font=$f.Font;$link.AutoSize=$true;$link.TabStop=$true
        $link.Margin=[Windows.Forms.Padding]::new(3,4,3,4)
        $prefix=$entry.Program+'  '
        $link.Text=$prefix+$entry.License
        $link.AccessibleName=$entry.Program+' '+$entry.License
        $link.Links.Clear()
        $null=$link.Links.Add($prefix.Length,$entry.License.Length,$entry.Url)
        $link.Add_LinkClicked({param($sender,$eventArgs)
            IA-OpenLicenseUrl ([string]$eventArgs.Link.LinkData)
        })
        $view.Controls.Add($link)
    }
    $view
}
function IA-OpenLicenseUrl([string]$Url){
    if(!$Url -or !$script:iaLicenseUrls.Contains($Url)){return}
    try{
        $open=[Diagnostics.ProcessStartInfo]::new($Url)
        $open.UseShellExecute=$true
        $null=[Diagnostics.Process]::Start($open)
    }catch{Set-Status '라이선스 원문을 브라우저에서 열지 못했어요.'}
}

function IA-Fallback($Box,[string]$Markdown){
    $rtf=[Text.StringBuilder]::new()
    $null=$rtf.Append('{\rtf1\ansi\uc1\deff0{\fonttbl{\f0 Segoe UI;}{\f1 Malgun Gothic;}}{\colortbl;\red30\green51\blue77;\red24\green78\blue137;\red0\green86\blue176;}')
    foreach($line in ($Markdown -split '\r?\n')){
        $text=$line;$size=22;$indent=230;$color=1;$heading=$false
        if($line -cmatch '^# (.+)$'){$size=38;$text=$Matches[1];$heading=$true}
        elseif($line -cmatch '^## (.+)$'){$size=28;$text=$Matches[1];$heading=$true}
        elseif($line -cmatch '^### (.+)$'){$size=24;$text=$Matches[1];$heading=$true}
        elseif($line.StartsWith('- ')){$text='• '+$line.Substring(2);$indent=380}
        elseif($line.StartsWith('> ')){$text=$line.Substring(2);$indent=380;$color=2}
        $null=$rtf.Append('\pard\li').Append($indent).Append('\ri250\f1\cf').Append($color).Append('\fs').Append($size).Append(' ')
        $bold=$false
        foreach($part in ($text -split '\*\*')){
            $null=$rtf.Append($(if($heading -or $bold){'\b '}else{'\b0 '}))
            $part=$part.Replace([string][char]96,'')
            $null=$rtf.Append((IA-RtfText $part))
            $bold=!$bold
        }
        $null=$rtf.Append('\par ').AppendLine()
    }
    $null=$rtf.Append('}')
    $Box.Rtf=$rtf.ToString()
    $Box.Select(0,0);$Box.ScrollToCaret()
}
function IA-Initialize {
    if($script:iaPages){return}
    $script:iaPages=@{}
    foreach($kind in 'Help','About','License'){
        $title=switch -Exact ($kind){'Help' {'도움말'}; 'About' {'프로그램 정보'}; 'License' {'라이선스'}}
        $page=[Windows.Forms.TabPage]::new($title)
        $page.Name='ArtCraftInfo'+$kind
        $page.BackColor=[Drawing.Color]::White;$page.Padding=[Windows.Forms.Padding]::new(12,10,12,10)
        $tabs.TabPages.Add($page)
        $script:iaPages[$kind]=[pscustomobject]@{Page=$page;Title=$title;Loaded=$false;View=$null;Fallback=$null;Text=''}
    }
}
function IA-CreateHelpView($Surface,$Fallback,[string]$Markdown,[string]$Title,[string]$Name,[switch]$Shortcuts){
    $view=$null
    try{
        $view=CW-NewLocalTranscript $Fallback 'HelpWebView'
        $view.Name=$Name;$view.AccessibleName=$Title
        if($Shortcuts){$view.Add_ShortcutPressed({param($sender,$e);[void](AR-RunShortcut $e.Key)})}
        $json=ConvertTo-Json -InputObject (IA-HelpPayload $Markdown) -Depth 6 -Compress
        $view.AppendTranscript($json)
        $Surface.Controls.Add($view);$view.BringToFront()
        $view
    }catch{
        if($view -and $Fallback.Parent -eq $view){$view.Controls.Remove($Fallback)}
        if($view){$view.Dispose()}
        if($Fallback.Parent -ne $Surface){$Surface.Controls.Add($Fallback)}
        $Fallback.Visible=$true;$Fallback.BringToFront()
    }
}

function IA-FindHeading([string]$Text,[string]$Heading){
    if(!$Heading){return -1}
    $match=[regex]::Match($Text,'(?m)^(?:[0-9]+\.[ \t]+)?'+[regex]::Escape($Heading)+'[ \t]*\r?$')
    if($match.Success){return $match.Index}
    -1
}
function IA-Show([ValidateSet('Help','About','License')][string]$Kind,[string]$Heading=''){
    IA-Initialize
    $st=$script:iaPages[$Kind]
    $fresh=!$st.Loaded
    if($Kind -ceq 'License'){
        if($fresh){
            try{$st.Text=IA-ReadText $Kind}catch{$st.Text=''}
            $st.View=IA-CreateLicenseView $st.Text
            $st.Page.Controls.Add($st.View)
            $st.Loaded=$true
        }
        $tabs.SelectedTab=$st.Page
        MR-SyncRibbon
        return
    }
    if($fresh){
        $box=[Windows.Forms.RichTextBox]::new()
        $box.Name='ArtCraftInfoFallback'+$Kind;$box.AccessibleName=$st.Title;$box.Dock='Fill'
        $box.Font=$f.Font;$box.BackColor=[Drawing.Color]::White;$box.ReadOnly=$true;$box.BorderStyle='None';$box.DetectUrls=$false
        $st.Fallback=$box
        $st.Page.Controls.Add($box)
        try{$st.Text=IA-ReadText $Kind}catch{$st.Text='# '+$st.Title+[Environment]::NewLine+'안내 파일을 읽지 못했어요. 배포 ZIP의 설정 폴더를 확인해 주세요.'}
        if($Kind -ceq 'Help'){
            $st.View=IA-CreateHelpView $st.Page $box $st.Text '공사자료 AI 검토 도우미 사용 설명서' 'ArtCraftHelpTranscript' -Shortcuts
        }
        $st.Loaded=$true
    }
    $tabs.SelectedTab=$st.Page
    if($fresh){
        $fallbackText=if($Kind -ceq 'Help'){IA-TextHelp $st.Text}else{$st.Text}
        IA-Fallback $st.Fallback $fallbackText
    }
    if($Kind -ceq 'About' -and $Heading){
        $at=IA-FindHeading $st.Fallback.Text $Heading
        if($at -ge 0){$null=$st.Fallback.Focus();$st.Fallback.Select($at,0);$st.Fallback.ScrollToCaret()}
    }
    MR-SyncRibbon
}
