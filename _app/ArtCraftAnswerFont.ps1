#Requires -Version 5.1
function AF-SelectedFamily($Appearance){
    if($Appearance.Family.SelectedIndex -gt 0){return [string]$Appearance.Family.SelectedItem}
    return ''
}
function AF-IsName([string]$Name){
    $Name -match '^[\p{L}\p{N} ._()\-]{1,64}$'
}
function AF-Settings($Stack,$Cfg){
    Add-Label $Stack '글꼴'
    $family=[Windows.Forms.ComboBox]::new()
    $family.Name='ArtCraftAnswerFontFamily';$family.AccessibleName='답변 글꼴';$family.DropDownStyle='DropDownList';$family.Width=270
    [void]$family.Items.Add('기본 글꼴')
    $fc=[Drawing.Text.InstalledFontCollection]::new()
    try{
        foreach($fontName in @($fc.Families|ForEach-Object {$_.Name}|Where-Object {AF-IsName $_}|Sort-Object -Unique)){
            [void]$family.Items.Add($fontName)
        }
    }finally{$fc.Dispose()}
    $selected=$family.FindStringExact([string]$Cfg.AnswerFontFamily)
    $family.SelectedIndex=[Math]::Max(0,$selected)
    $Stack.Controls.Add($family)
    Add-Label $Stack '글자 크기 (pt)'
    $size=[Windows.Forms.NumericUpDown]::new()
    $size.Name='ArtCraftAnswerFontSize';$size.AccessibleName='답변 글자 크기';$size.Width=110
    $size.Minimum=8;$size.Maximum=28;$size.Value=[int]$Cfg.AnswerFontSize
    $Stack.Controls.Add($size)
    $sample=[Windows.Forms.Label]::new()
    $sample.Name='ArtCraftAnswerFontPreview';$sample.AutoSize=$true
    $sample.Text='미리 보기: 근거 문서와 도면 위치를 확인하세요.'
    $sample.ForeColor=[Drawing.Color]::FromArgb(32,61,92)
    $Stack.Controls.Add($sample)
    $ui=[pscustomobject]@{Family=$family;Size=$size;Sample=$sample;PreviewFont=$null}
    $family.Tag=$ui;$size.Tag=$ui;$sample.Tag=$ui
    $preview={param($sender,$e); AF-PaintSample $sender.Tag}
    $family.Add_SelectedIndexChanged($preview);$size.Add_ValueChanged($preview)
    $sample.Add_Disposed({param($sender,$e);if($sender.Tag.PreviewFont){$sender.Tag.PreviewFont.Dispose()}})
    AF-PaintSample $ui
    return $ui
}
function AF-PaintSample($Ui){
    $family=AF-SelectedFamily $Ui
    if(!$family){$family=$f.Font.Name}
    $next=[Drawing.Font]::new($family,[single]$Ui.Size.Value)
    $old=$Ui.PreviewFont;$Ui.PreviewFont=$next;$Ui.Sample.Font=$next
    if($old){$old.Dispose()}
}
function AF-WebAppearance($View){
    if(!$View){return}
    $data=@{op='appearance';family=[string]$script:appConfig.AnswerFontFamily;size=[int]$script:appConfig.AnswerFontSize}
    $View.SetAppearance((ConvertTo-Json -InputObject $data -Compress))
}
function AF-Entry([Drawing.Font]$Font){
    $probe=[Windows.Forms.RichTextBox]::new()
    try{
        $probe.Font=$Font
        $probe.Text='Ab'
        $m=[regex]::Match($probe.Rtf,'\{\\fonttbl\s*\{\\f\d+(?<entry>[^{};]+);')
        if($m.Success){return $m.Groups['entry'].Value}
    }finally{$probe.Dispose()}
}
function AF-Native($Box,[Drawing.Font]$Font,[int]$Size){
    if(!$Box -or $Box.IsDisposed){return}
    if($Box.Font.Name -cne $Font.Name){
        $rtf=if($Box.TextLength){$Box.Rtf}else{''}
        $start=$Box.SelectionStart;$length=$Box.SelectionLength
        if($rtf){
            $beforeText=$Box.Text
            $oldEntry=AF-Entry $Box.Font;$newEntry=AF-Entry $Font
            # Keep RichEdit's existing charset: legacy escaped Korean bytes are decoded in that charset.
            $encodedFace=[regex]::Match([string]$newEntry,'^\\.*? (?<face>.+)$')
            $oldPrefix=[regex]::Match([string]$oldEntry,'^\\.*? ')
            if($encodedFace.Success -and $oldPrefix.Success){$newEntry=$oldPrefix.Value+$encodedFace.Groups['face'].Value}
        }
        $Box.Font=$Font
        if($rtf){
            $originalRtf=$rtf
            if($oldEntry -and $newEntry){
                # Only rebind the previous body face in RichEdit's own font table. Do not edit runs or link offsets.
                $table=[regex]::Match($rtf,'\{\\fonttbl(?:\s*\{[^{}]*\})+\s*\}')
                if($table.Success){
                    $re=[regex]::new('(\{\\f\d+)'+[regex]::Escape($oldEntry)+';')
                    $updated=$re.Replace($table.Value,[Text.RegularExpressions.MatchEvaluator]{param($m) $m.Groups[1].Value+$newEntry+';'})
                    $rtf=$rtf.Substring(0,$table.Index)+$updated+$rtf.Substring($table.Index+$table.Length)
                }
            }
            $Box.Rtf=$rtf
            if($Box.Text -cne $beforeText){$Box.Rtf=$originalRtf}
            $Box.Select([Math]::Min($start,$Box.TextLength),[Math]::Min($length,[Math]::Max(0,$Box.TextLength-$start)))
        }
    }else{$Box.Font=$Font}
    $Box.ZoomFactor=[single]($Size / 11.0)
}
function AF-Apply {
    $family=[string]$script:appConfig.AnswerFontFamily
    if(!$family){$family=$f.Font.Name}
    $size=[int]$script:appConfig.AnswerFontSize
    $base=[Drawing.Font]::new($family,11)
    $link=[Drawing.Font]::new($base,[Drawing.FontStyle]::Underline)
    $bold=[Drawing.Font]::new($base,[Drawing.FontStyle]::Bold)
    $head=[Drawing.Font]::new($base.FontFamily,15,[Drawing.FontStyle]::Bold)
    $retire=$script:acAnswerFonts
    AF-Native $answer $base $size
    foreach($win in @([Windows.Forms.Application]::OpenForms)){
        if(!$win.IsDisposed -and $win.Tag -and $win.Tag.Body -is [Windows.Forms.RichTextBox] -and
           $win.Tag.Body.AccessibleName -ceq '별도 창의 답변'){
            AF-Native $win.Tag.Body $base $size
        }
    }
    $script:acAnswerFonts=@($base,$link,$bold,$head)
    $script:linkFont=$link;$script:boldFont=$bold;$script:headFont=$head
    if($retire){foreach($fontItem in $retire){$fontItem.Dispose()}}
    if($script:cwView){AF-WebAppearance $script:cwView}
}
