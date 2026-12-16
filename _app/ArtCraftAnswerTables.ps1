#Requires -Version 5.1
function Get-ArtCraftMarkdownCells([string]$Line){
    $t=$Line.Trim()
    if(!$t.Contains('|')){return}
    if($t.StartsWith('|')){$t=$t.Substring(1)}
    $cells=[Collections.Generic.List[string]]::new()
    $buf=[Text.StringBuilder]::new()
    $lastPipe=$false
    $rx='\[\[(?:DOC|REF|LOC):[^\[\]\r\n]+\]\]|'+'(?:\\|\u20A9)\||'+[char]96+'[^'+[char]96+'\r\n]*'+[char]96+'|\||.'
    foreach($m in [regex]::Matches($t,$rx)){
        $v=$m.Value
        $lastPipe=$v -ceq '|'
        if($lastPipe){$cells.Add($buf.ToString().Trim());[void]$buf.Clear()}
        elseif($v -ceq '\|' -or $v -ceq '₩|'){[void]$buf.Append('|')}
        else{[void]$buf.Append($v)}
    }
    if(!$lastPipe){$cells.Add($buf.ToString().Trim())}
    if($cells.Count -ge 2){$cells.ToArray()}
}
function Format-ArtCraftMarkdownTableRow($Headers,$Cells,$Context,$DocContext){
    for($col=0;$col -lt [Math]::Max($Headers.Count,$Cells.Count);$col++){
        if($col -ge $Cells.Count -or !$Cells[$col]){continue}
        $value=[string]$Cells[$col]
        $segments=(Read-InteractiveAnswer $Context $value $DocContext).Segments
        if($col -eq 0){
            [pscustomobject]@{Style='TableRowTitle';Segments=$segments}
        }else{
            $label=if($col -lt $Headers.Count -and $Headers[$col]){[string]$Headers[$col]}else{'열 '+($col+1)}
            $label=([string]$label -replace '\*|_','').Trim()
            $left=[pscustomobject]@{Text=($label+': ');ID='';FieldLabel=$true}
            [pscustomobject]@{Style='TableField';Segments=@($left)+@($segments)}
        }
    }
}
