#Requires -Version 5.1
function Format-ArtCraftToolTip {
    param([AllowEmptyString()][string]$Text,[ValidateRange(16,160)][int]$Columns=64)
    # Use roughly 32 full-width letters (Korean/CJK) or 64 narrow letters per line.
    if(!$Text -or $Text.Length -le ($Columns / 2) -or ($Text.Length -le $Columns -and $Text -cmatch '^[ -~]+$')){return $Text}
    $output=[Collections.Generic.List[string]]::new()
    foreach($line in [regex]::Split($Text,'\r\n|\r|\n')){
        if($line.Length -le ($Columns / 2)){$output.Add($line);continue}
        $elements=[Globalization.StringInfo]::GetTextElementEnumerator($line)
        $chars=[Collections.Generic.List[string]]::new()
        $widths=[Collections.Generic.List[int]]::new()
        while($elements.MoveNext()){
            $element=$elements.GetTextElement()
            $cp=[char]::ConvertToUtf32($element,0)
            $width=if($element -eq [string][char]9){4}
                elseif(($cp -ge 0x1100 -and $cp -le 0x11FF) -or ($cp -ge 0x2E80 -and $cp -le 0xA4CF) -or
                    ($cp -ge 0xAC00 -and $cp -le 0xD7FF) -or ($cp -ge 0xF900 -and $cp -le 0xFAFF) -or
                    ($cp -ge 0xFE10 -and $cp -le 0xFE6F) -or ($cp -ge 0xFF01 -and $cp -le 0xFF60) -or
                    ($cp -ge 0xFFE0 -and $cp -le 0xFFE6) -or $cp -ge 0x1F000){2}else{1}
            $chars.Add($element);$widths.Add($width)
        }
        $start=0
        while($start -lt $chars.Count){
            $used=0;$end=$start;$break=-1
            while($end -lt $chars.Count -and $used+$widths[$end] -le $Columns){
                if($used -ge ($Columns / 2) -and [string]::IsNullOrWhiteSpace($chars[$end])){$break=$end}
                $used+=$widths[$end];$end++
            }
            if($end -eq $chars.Count){
                if($start -eq 0){$output.Add($line)}else{$output.Add([string]::Concat($chars.GetRange($start,$end-$start).ToArray()))}
                break
            }
            if($break -ge 0){$end=$break}
            elseif([string]::IsNullOrWhiteSpace($chars[$end])){$break=$end}
            $output.Add([string]::Concat($chars.GetRange($start,$end-$start).ToArray()).TrimEnd())
            $start=$end
            if($break -ge 0){
                while($start -lt $chars.Count -and [string]::IsNullOrWhiteSpace($chars[$start])){$start++}
            }
        }
    }
    return ($output -join [Environment]::NewLine)
}
