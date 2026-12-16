#Requires -Version 5.1
# A physical frame is preferred. Estimated grid tiles require duplicate title labels
# and repeated physical frame block anchors; the estimated edges are never room boundaries.
function ADTV-Title([string]$Value){
    $s=(ADT-Normal $Value).Trim()
    if(!$s -or $s.Length -gt 96 -or $s -notmatch '(?i)(평면도|배치도|상세도|단면도|입면도|계통도|구성도|FLOOR\s+PLAN|LEVEL\s+PLAN)\s*(?:[-–]\s*\d+)?[.]?$'){return}
    $floor='';$type='plan'
    if($s -match '(?i)(상세도|단면도|입면도|계통도|구성도)\s*(?:[-–]\s*\d+)?[.]?$'){$type='other'}
    elseif($s -match '(?i)(?<![\p{L}\p{Nd}])([1-9]\d?)\s*(?:층|F)?\s*[~∼～\-–]\s*([1-9]\d?)\s*(?:층|F)(?![\p{Nd}A-Z])'){
        $a=[int]$Matches[1];$b=[int]$Matches[2]
        if($b -ge $a -and $b-$a -le 15){$floor=if($a -eq $b){[string]$a+'층'}else{[string]$a+'~'+[string]$b+'층 (공통)'}}
    }elseif($s -match '(?:^|[^가-힣])옥탑'){$floor='옥탑'}
    elseif($s -match '(?:^|[^가-힣])지붕'){$floor='지붕'}
    else{$vals=@(ADT-FloorLabels $s);if($vals.Count -eq 1){$floor=$vals[0]}}
    if(!$floor -and $s -match '옥외|외부\s*배치도'){$type='other'}
    [pscustomobject]@{Caption=$s;Floor=$floor;Kind=$type}
}
function ADTV-Median($Values){
    $a=@($Values|Sort-Object)
    if(!$a.Count){return}
    $m=[int][Math]::Floor($a.Count/2)
    if($a.Count%2){[double]$a[$m]}else{([double]$a[$m]+[double]$a[$m-1])/2}
}
function ADTV-Near([double]$A,[double]$B,[double]$Tol){[Math]::Abs($A-$B) -le $Tol}
function ADTV-Grid($Titles,$Rows){
    $control='(?i)^(?:TEXT[-_ .]?T|(?:SHEET[-_ .]?)?TITLE(?:[-_ .]?TEXT)?|도면[-_ .]?제목|표제(?:란)?)$'
    $base=@($Titles|Where-Object {$_.Row.Layer -match $control})
    if($base.Count -lt 4 -or $base.Count -gt 160){return}
    $others=@{}
    foreach($t in @($Titles|Where-Object {$_.Row.Layer -notmatch $control})){
        if(!$others.ContainsKey($t.Spec.Caption)){$others[$t.Spec.Caption]=[Collections.Generic.List[object]]::new()}
        $others[$t.Spec.Caption].Add($t)
    }
    $pairs=@(foreach($a in $base){
        $q=@(foreach($b in $others[$a.Spec.Caption]){
            if(!$b){continue}
            $dx=[double]$b.Row.X-[double]$a.Row.X;$dy=[double]$b.Row.Y-[double]$a.Row.Y
            if($dy -gt [Math]::Max(1,3*[double]$a.Row.TextHeight) -and $dx -gt 0){
                [pscustomobject]@{A=$a;B=$b;Dx=$dx;Dy=$dy;D=$dx*$dx+$dy*$dy}
            }
        })
        if($q.Count){$q|Sort-Object D|Select-Object -First 1}
    })
    if($pairs.Count -lt 4){return}
    $dx=ADTV-Median $pairs.Dx;$dy=ADTV-Median $pairs.Dy
    if($dx -le 0 -or $dy -le 0){return}
    $fit=@($pairs|Where-Object {(ADTV-Near $_.Dx $dx ($dx*.15)) -and (ADTV-Near $_.Dy $dy ($dy*.15))})
    if($fit.Count -lt 4){return}
    $fit=@($fit|Group-Object {$_.B.Row.StableKey}|Where-Object Count -eq 1|ForEach-Object {$_.Group[0]})
    $hopsX=[Collections.Generic.List[double]]::new();$hopsY=[Collections.Generic.List[double]]::new()
    foreach($a in $fit){
        $x0=$a.A.Row.X;$y0=$a.A.Row.Y
        $nx=0d;$ny=0d
        foreach($b in $fit){
            $gx=[double]$b.A.Row.X-$x0;$gy=[double]$b.A.Row.Y-$y0
            if($gx -gt $dx*1.2 -and [Math]::Abs($gy) -lt $dy*.15 -and (!$nx -or $gx -lt $nx)){$nx=$gx}
            if($gy -gt $dy*1.2 -and [Math]::Abs($gx) -lt $dx*.12 -and (!$ny -or $gy -lt $ny)){$ny=$gy}
        }
        if($nx){$hopsX.Add($nx)}
        if($ny){$hopsY.Add($ny)}
    }
    if($hopsX.Count -lt 3 -or $hopsY.Count -lt 2){return}
    $sx=ADTV-Median $hopsX;$sy=ADTV-Median $hopsY
    if($sx -lt 1.5*$dx -or $sx -gt 3.0*$dx -or $sy -lt 1.25*$dy -or $sy -gt 2.4*$dy){return}
    if(@($hopsX|Where-Object {ADTV-Near $_ $sx ($sx*.08)}).Count -lt 3 -or @($hopsY|Where-Object {ADTV-Near $_ $sy ($sy*.08)}).Count -lt 2){return}
    $marks=@($Rows|Where-Object {$_.Kind -ceq 'Block' -and $_.Block -match '(?i)도곽|도면틀|sheet[-_ ]?(?:frame|border)|drawing[-_ ]?border' -and $null -ne $_.X -and $null -ne $_.Y})
    if($marks.Count -lt 3 -or $marks.Count -gt 160){return}
    $center=@(foreach($a in $fit){
        $near=@(foreach($m in $marks){
            $xx=[double]$m.X-[double]$a.A.Row.X;$yy=[double]$m.Y-[double]$a.A.Row.Y
            if([Math]::Abs($xx) -lt $sx*.35 -and $yy -gt $sy*.15 -and $yy -lt $sy*.65){
                [pscustomobject]@{X=$xx;Y=$yy;Handle=$m.Handle;Mark=$m.StableKey;H=($xx/$sx)*($xx/$sx)+(($yy/$sy)-.40)*(($yy/$sy)-.40)}
            }
        })
        if($near.Count){$near|Sort-Object H|Select-Object -First 1}
    })
    $center=@($center|Group-Object Mark|Where-Object Count -eq 1|ForEach-Object {$_.Group[0]})
    if($center.Count -lt 3){return}
    $mx=ADTV-Median $center.X;$my=ADTV-Median $center.Y
    $center=@($center|Where-Object {(ADTV-Near $_.X $mx ($sx*.05)) -and (ADTV-Near $_.Y $my ($sy*.05))})
    if($center.Count -lt 3){return}
    $marker=@($center|ForEach-Object Handle|Sort-Object -Unique) -join ','
    foreach($q in $fit){
        $ax=$q.A.Row.X+$mx;$ay=$q.A.Row.Y+$my
        $bx=$sx*.483;$by=$sy*.483
        [pscustomobject]@{X1=$ax-$bx;X2=$ax+$bx;Y1=$ay-$by;Y2=$ay+$by;Floor=$q.A.Spec.Floor;Kind=$q.A.Spec.Kind;Title=$q.A.Spec.Caption;
            Id='G'+$q.A.Row.StableKey;Basis='반복 도곽과 제목으로 추정한 구획';Evidence=([string]$q.A.Row.Handle+','+$q.B.Row.Handle+' / 도곽 '+$marker)}
    }
}
function ADTV-Polygon($R){
    $g=$R.geometry
    if($R.layer -notmatch '(?i)(?:^|[-_. ])(?:ROOM|SPACE|AREA)[-_. ]?(?:BOUNDARY|OUTLINE|POLY|PERIMETER)(?:$|[-_. ])|실경계|실면적경계|공간경계|실구획선' -or
      $g.type -cne 'lwPolyline' -or $g.closed -ne $true -or $g.vertices.Count -lt 4 -or $g.vertices.Count -gt 48 -or $R.handle -cnotmatch '^[a-fA-F0-9]{1,16}$'){return}
    $pts=@(foreach($v in $g.vertices){
        if([double]$v.bulge -ne 0){return}
        $x=ADT-Number $v.p.x;$y=ADT-Number $v.p.y
        if($null -eq $x -or $null -eq $y){return}
        [pscustomobject]@{X=$x;Y=$y}
    })
    if($pts.Count -lt 4){return}
    if($pts[0].X -eq $pts[-1].X -and $pts[0].Y -eq $pts[-1].Y){$pts=@($pts[0..($pts.Count-2)])}
    if($pts.Count -lt 4){return}
    $xs=@($pts.X|Sort-Object);$ys=@($pts.Y|Sort-Object)
    $ox=$pts[0].X;$oy=$pts[0].Y;$area=0d
    $seen=[Collections.Generic.HashSet[string]]::new()
    for($i=0;$i -lt $pts.Count;$i++){
        if(!$seen.Add(([string]$pts[$i].X+'|'+[string]$pts[$i].Y))){return}
        $j=($i+1)%$pts.Count
        $area+=($pts[$i].X-$ox)*($pts[$j].Y-$oy)-($pts[$j].X-$ox)*($pts[$i].Y-$oy)
        for($k=$i+2;$k -lt $pts.Count;$k++){
            $l=($k+1)%$pts.Count
            if($l -eq $i){continue}
            $p=$pts[$i];$q=$pts[$j];$v=$pts[$k];$w=$pts[$l]
            if([Math]::Max($p.X,$q.X) -lt [Math]::Min($v.X,$w.X) -or [Math]::Max($v.X,$w.X) -lt [Math]::Min($p.X,$q.X) -or
               [Math]::Max($p.Y,$q.Y) -lt [Math]::Min($v.Y,$w.Y) -or [Math]::Max($v.Y,$w.Y) -lt [Math]::Min($p.Y,$q.Y)){continue}
            $aa=($q.X-$p.X)*($v.Y-$p.Y)-($q.Y-$p.Y)*($v.X-$p.X)
            $ab=($q.X-$p.X)*($w.Y-$p.Y)-($q.Y-$p.Y)*($w.X-$p.X)
            $ba=($w.X-$v.X)*($p.Y-$v.Y)-($w.Y-$v.Y)*($p.X-$v.X)
            $bb=($w.X-$v.X)*($q.Y-$v.Y)-($w.Y-$v.Y)*($q.X-$v.X)
            if($aa*$ab -le 0 -and $ba*$bb -le 0){return}
        }
    }
    if([Math]::Abs($area) -le 0){return}
    [pscustomobject]@{Handle=$R.handle;Pts=$pts;Area=[Math]::Abs($area)/2;X1=$xs[0];X2=$xs[-1];Y1=$ys[0];Y2=$ys[-1];Names=@();Name=''}
}
function ADTV-Contains($R,$P){
    if(!(ADT-InFrame $R $P)){return $false}
    $odd=$false
    $e=[Math]::Max($P.X2-$P.X1,$P.Y2-$P.Y1)*.000001
    $a=$P.Pts[-1]
    foreach($b in $P.Pts){
        if($R.X -ge ([Math]::Min($a.X,$b.X)-$e) -and $R.X -le ([Math]::Max($a.X,$b.X)+$e) -and
           $R.Y -ge ([Math]::Min($a.Y,$b.Y)-$e) -and $R.Y -le ([Math]::Max($a.Y,$b.Y)+$e)){
            $cross=($b.X-$a.X)*($R.Y-$a.Y)-($b.Y-$a.Y)*($R.X-$a.X)
            if([Math]::Abs($cross) -le $e*[Math]::Max([Math]::Abs($b.X-$a.X),[Math]::Abs($b.Y-$a.Y))){return $false}
        }
        if(($a.Y -gt $R.Y) -ne ($b.Y -gt $R.Y)){
            if($R.X -lt ($b.X-$a.X)*($R.Y-$a.Y)/($b.Y-$a.Y)+$a.X){$odd=!$odd}
        }
        $a=$b
    }
    $odd
}
function ADTV-RoomLabel($R){
    if($R.Kind -notin 'Text','Attribute' -or $R.IsLegend){return}
    $s=(ADT-Normal $R.SourceText).Trim()
    if($s.Length -lt 2 -or $s.Length -gt 34 -or $s -match '[,;!?]|참조|에서|으로|이설|공사|경계|철거'){return}
    if($R.Layer -match '(?i)실명|ROOM[-_ .]?(?:NAME|LABEL|TAG)|SPACE[-_ .]?(?:NAME|LABEL|TAG)'){return $s}
    if($R.Kind -ceq 'Attribute' -and $R.Tag -match '^(?:ROOM_NAME|SPACE_NAME|실명)$'){return $s}
}
function ADTV-Apply($Rows,$Frames,$RoomPolys){
    $titles=@(foreach($r in $Rows){
        if($r.Kind -cne 'Text' -or $r.IsLegend -or $null -eq $r.X -or $null -eq $r.Y){continue}
        $v=ADTV-Title $r.SourceText
        if($v){[pscustomobject]@{Row=$r;Spec=$v}}
    })
    $fixed=@(foreach($box in $Frames){
        $ts=@($titles|Where-Object {ADT-InFrame $_.Row $box})
        $k=@($ts|Group-Object {$_.Spec.Caption})
        if($k.Count -ne 1){continue}
        $a=$ts[0]
        if(!$a.Spec.Floor -and $a.Spec.Kind -ne 'other'){continue}
        [pscustomobject]@{X1=$box.X1;X2=$box.X2;Y1=$box.Y1;Y2=$box.Y2;Floor=$a.Spec.Floor;Kind=$a.Spec.Kind;Title=$a.Spec.Caption;
          Id='F'+$a.Row.StableKey;Basis='도곽과 제목이 확인된 구획';Evidence=([string]$box.Handle+','+$a.Row.Handle)}
    })
    $grid=@(ADTV-Grid $titles $Rows)
    $views=@($fixed)+@(foreach($g in $grid){
        if(!@($fixed|Where-Object {[Math]::Min($_.X2,$g.X2) -gt [Math]::Max($_.X1,$g.X1) -and [Math]::Min($_.Y2,$g.Y2) -gt [Math]::Max($_.Y1,$g.Y1)}).Count){$g}
    })
    if(!$views.Count){return}
    $pool=@{}
    foreach($r in $Rows){
        if($null -eq $r.X -or $null -eq $r.Y){continue}
        $at=@($views|Where-Object {ADT-InFrame $r $_})
        if($at.Count -ne 1){
            if($at.Count -gt 1 -and $r.FloorBasis -like '*도곽*'){$r.Floor='';$r.FloorBasis='겹치는 도면 구획';$r.SheetGroup='층 확인 필요'}
            continue
        }
        $view=$at[0]
        if($r.IsLegend){continue}
        $r.ViewId=$view.Id;$r.ViewTitle=$view.Title;$r.ViewBasis=$view.Basis;$r.ViewEvidence=$view.Evidence
        if($r.PSObject.Properties['ViewBounds'] -and $view.Id.StartsWith('F')){$r.ViewBounds=@($view.X1,$view.Y1,$view.X2,$view.Y2)}
        if($view.Kind -ceq 'other'){
            $r.Floor='';$r.FloorBasis='평면도 외 구획';$r.SheetGroup='상세·계통·기타 도면'
            continue
        }
        if(!$view.Floor){continue}
        if($r.Floor -and $r.Floor -cne $view.Floor -and $r.FloorBasis -in '층 속성','같은 객체의 층 속성','레이어에 명시된 층','배치 이름'){
            $r.Floor='';$r.SheetGroup='층 확인 필요';$r.FloorBasis='구획과 명시 층이 충돌'
            continue
        }
        $r.Floor=$view.Floor;$r.SheetGroup=$view.Floor;$r.FloorBasis=$view.Basis
        if(!$pool.ContainsKey($view.Id)){$pool[$view.Id]=[Collections.Generic.List[object]]::new()}
        $pool[$view.Id].Add($r)
    }
    foreach($v in $views){
        if(!$pool.ContainsKey($v.Id)){continue}
        $labels=@(foreach($r in $pool[$v.Id]){$name=ADTV-RoomLabel $r;if($name){[pscustomobject]@{Name=$name;Row=$r}}})
        if(!$labels.Count -or $labels.Count -gt 100){continue}
        $allArea=($v.X2-$v.X1)*($v.Y2-$v.Y1)
        $rooms=@(foreach($p in $RoomPolys){
            if($p.Area -gt $allArea*.32 -or $p.X1 -le $v.X1 -or $p.X2 -ge $v.X2 -or $p.Y1 -le $v.Y1 -or $p.Y2 -ge $v.Y2){continue}
            $names=@($labels|Where-Object {ADTV-Contains $_.Row $p})
            if(@($names.Name|Sort-Object -Unique).Count -ne 1){continue}
            $p.Names=$names;$p.Name=$names[0].Name;$p
        })
        $radius=[Math]::Min($v.X2-$v.X1,$v.Y2-$v.Y1)*.075
        foreach($r in $pool[$v.Id]){
            if(ADTV-Title $r.SourceText){continue}
            $inside=@($rooms|Where-Object {ADTV-Contains $r $_})
            if($inside.Count -eq 1){
                $r.Room=$inside[0].Name;$r.RoomBasis='실명과 설비가 같은 닫힌 실 경계 안';$r.RoomEvidence=($inside[0].Handle+','+$inside[0].Names[0].Row.Handle)
                if($r.PSObject.Properties['RoomBounds']){$q=$inside[0];$r.RoomBounds=@($q.X1,$q.Y1,$q.X2,$q.Y2)}
                continue
            }
            if($inside.Count -gt 1){continue}
            $c=@(foreach($l in $labels){
                $xx=$r.X-$l.Row.X;$yy=$r.Y-$l.Row.Y
                $d=$xx*$xx+$yy*$yy
                if($d -le $radius*$radius){[pscustomobject]@{Name=$l.Name;D=$d;H=$l.Row.Handle}}
            })
            $c=@($c|Sort-Object D|Select-Object -First 2)
            if($c.Count -and ($c.Count -eq 1 -or $c[0].Name -ceq $c[1].Name -or $c[0].D*2.25 -lt $c[1].D)){$r.NearRoom=$c[0].Name;$r.NearRoomHandle=$c[0].H}
        }
    }
}
