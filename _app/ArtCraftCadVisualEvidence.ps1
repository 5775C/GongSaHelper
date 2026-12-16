#Requires -Version 5.1
# Optional, original-derived visual evidence. Never creates drawing entities.
function CAV-Jpeg([byte[]]$Bytes,[int]$MaxEdge=900){
    Add-Type -AssemblyName System.Drawing
    $im=RFP-ReadBitmap $Bytes
    $out=$null;$g=$null;$stream=$null
    try{
        $s=[Math]::Min(1.0,$MaxEdge/[double][Math]::Max($im.Width,$im.Height))
        $out=[Drawing.Bitmap]::new([Math]::Max(1,[int]($im.Width*$s)),[Math]::Max(1,[int]($im.Height*$s)))
        $g=[Drawing.Graphics]::FromImage($out)
        $g.Clear([Drawing.Color]::White)
        $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($im,0,0,$out.Width,$out.Height)
        $stream=[IO.MemoryStream]::new()
        $out.Save($stream,[Drawing.Imaging.ImageFormat]::Jpeg)
        if($stream.Length -le 220KB){[Convert]::ToBase64String($stream.ToArray())}
    }finally{
        if($g){$g.Dispose()};if($out){$out.Dispose()};if($stream){$stream.Dispose()};$im.Dispose()
    }
}
function CAV-Content($Packet,$State,$Progress){
    if(!$Packet -or !$Packet.Groups -or !$State.CadAiProject){return}
    $Project=$State.CadAiProject
    $revs=@{}
    foreach($r in @($Packet.Revisions)){
        if($r.Id -cmatch '^G[a-f0-9]{32}$' -and $r.Sha -cmatch '^[a-f0-9]{64}$'){$revs[$r.Id]=$r}
    }
    if(!$revs.Count){return}
    # Choose one text/attribute whose scale and original position can be verified.
    # One existing validated legend can serve as independent context, not a cross-sheet match.
    $ids=@($Packet.Groups.Keys|Where-Object {$_ -cmatch '^C[0-9]{1,3}$'}|Select-Object -First 52)
    $keys=@(foreach($id in $ids){$v=$Packet.Groups[$id];if($v.example_key -cmatch '^AT[a-f0-9]{64}$'){AD-Literal $v.example_key}})
    if(!$keys.Count){return}
    $db=AD-ProjectDb $Project
    $found=@{}
    foreach($rec in @(AD-Query $db ('SELECT table_key,content FROM ac_tree_entry WHERE table_key IN ('+($keys -join ',')+');') -ReadOnly)){
        try{$e=$rec.content|ConvertFrom-Json -ErrorAction Stop;if($e.StableKey -ceq $rec.table_key){$found[$rec.table_key]=$e}}catch{}
    }
    $focus=$null;$focusId=''
    foreach($id in @($ids|Sort-Object @{Expression={if($Packet.Groups[$_].legend_context){0}else{1}}},@{Expression={[int]$Packet.Groups[$_].priority}})){
        $rec=$Packet.Groups[$id];$entry=$found[$rec.example_key]
        if(!$entry -or $entry.IsLegend -or $entry.Layout -cne 'Model' -or !$revs[$entry.DrawingId] -or
           $revs[$entry.DrawingId].Sha -cne $entry.DrawingSha -or $entry.DrawingId -cne $rec.sample_drawing){continue}
        try{$h=RFP-Number $entry.TextHeight;if($h -le 0.001 -or $h -gt 1e8){continue}}catch{continue}
        $c=RFP-Candidate $entry 'AI 후보 주변'
        if(!$c){continue}
        $focus=$c;$focusId=$id;break
    }
    $legend=$null
    $cards=@(RFP-ReadCards $Project | Where-Object {$_.Type -ceq '범례·기호표' -and $_.XrefKnown -and $_.XrefCount -eq 0 -and $revs[$_.DrawingId] -and $revs[$_.DrawingId].Sha -ceq $_.DrawingSha} |
        Sort-Object @{Expression={if($focus -and $_.DrawingId -ceq $focus.DrawingId){0}else{1}}},DrawingId,Key)
    foreach($card in $cards){
        try{
            $reg=RFP-GetReg $Project $card
            if(!$reg -or $reg.Sha -cne $card.DrawingSha){continue}
            $p=RFP-CardPath $Project $card
            AP-AssertPlain $p
            if((Get-Item -LiteralPath $p -ErrorAction Stop).Length -gt 32MB -or (CW-HashFile $p) -cne $card.PngSha){continue}
            $jpeg=CAV-Jpeg ([IO.File]::ReadAllBytes($p)) 1300
            if($jpeg){$legend=[pscustomobject]@{Name=(AICAD-Display $reg.Name 70);Data=$jpeg};break}
        }catch{}
    }
    $crop=$null
    if($focus -and $State.CadVisualCli -and [IO.File]::Exists($State.CadVisualCli)){
        try{
            APG-Update $Progress '도면 분류용 원본 위치 이미지를 확인하는 중' -Stage prepare_cad_candidates
            $e=$focus.Entry
            $h=RFP-Number $e.TextHeight
            $x=RFP-Number $e.X;$y=RFP-Number $e.Y
            # Bounded neighborhood above/below the true text anchor. Not an object boundary.
            $bounds=@(RFP-Bounds @(($x-18*$h),($y-15*$h),($x+32*$h),($y+15*$h)))
            $r=RFP-Render $Project $focus $bounds ([string]$State.CadVisualCli)
            if($r.XrefKnown -and $r.XrefCount -eq 0){
                $jpeg=CAV-Jpeg $r.Bytes
                if($jpeg){$crop=[pscustomobject]@{Name=(AICAD-Display $focus.DrawingName 70);Id=$focusId;Data=$jpeg}}
            }
        }catch{}
    }
    if($legend){
        @{type='input_text';text=('이 공사의 등록 도면 범례 조각: '+$legend.Name+'. 별도 근거이며, 다른 시트 기호와 자동 일치로 간주하지 마세요.')}
        @{type='input_image';image_url=('data:image/jpeg;base64,'+$legend.Data);detail='high'}
    }
    if($crop){
        @{type='input_text';text=('후보 '+$crop.Id+'의 실제 모형 공간 주변: '+$crop.Name+'. 주변만 보여 주며 객체 경계나 설치 여부는 확정하지 않습니다.')}
        @{type='input_image';image_url=('data:image/jpeg;base64,'+$crop.Data);detail='high'}
    }
}
