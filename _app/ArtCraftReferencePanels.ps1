#Requires -Version 5.1
# Model-space reference cards. Candidate titles never constitute verified boundaries.
function RFP-Type([string]$Text){
    $t=(ADT-Normal $Text) -replace '(?i)%%[uow]|\\[lLoO]|[\s:：·.\-]',''
    if(!$t -or $t.Length -gt 36){return ''}
    if($t -match '(?i)^(?:(?:통신|전기|건축|기계|소방|정보통신|설비|공사|시공|도면){0,2})?(?:범례|범례표|기호표|LEGEND|SYMBOLS)(?:및(?:일반사항|주기사항))?$'){return '범례·기호표'}
    if($t -match '(?i)^(?:(?:통신|전기|건축|기계|소방|정보통신|설비|공사|시공|도면){0,2})?(?:일반사항|일반주기|주기|주기사항|참고사항|특기사항|GENERALNOTES|NOTES)$'){return '일반사항·주기사항'}
    if($t -match '(?i)^(?:(?:통신|전기|건축|기계|소방|정보통신|설비|공사){0,2})?(?:도면목록표?|도면일람표?|DRAWINGLIST|DRAWINGINDEX|SHEETLIST|SHEETINDEX)$'){return '도면 목록'}
    ''
}
function RFP-Number($Value){
    if($null -eq $Value){throw '좌표를 모두 입력하세요.'}
    $n=0.0
    if(![double]::TryParse([string]$Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$n) -or [double]::IsNaN($n) -or [double]::IsInfinity($n) -or [math]::Abs($n) -gt 1e12){
        throw '좌표는 소수점에 마침표를 쓰는 숫자로 입력하세요.'
    }
    $n
}
function RFP-Bounds($Values){
    if(@($Values).Count -ne 4){throw '왼쪽·아래·오른쪽·위 좌표가 필요해요.'}
    $d=@(foreach($v in $Values){RFP-Number $v})
    $w=$d[2]-$d[0];$h=$d[3]-$d[1]
    if($w -lt 0.000001 -or $h -lt 0.000001 -or $w/$h -gt 200 -or $h/$w -gt 200){throw '0보다 넓고 높이가 있는 사각형을 지정하세요. 지나치게 얇은 영역은 저장하지 않아요.'}
    $d
}
function RFP-WindowArg($Bounds){
    '--window='+(@(RFP-Bounds $Bounds|ForEach-Object {$_.ToString('0.###############',[Globalization.CultureInfo]::InvariantCulture)}) -join ',')
}
function RFP-Guess($Entry){
    $x=RFP-Number $Entry.X;$y=RFP-Number $Entry.Y
    $h=1.0
    if($Entry.TextHeight){try{$h=RFP-Number $Entry.TextHeight}catch{}}
    if($h -lt 0.001 -or $h -gt 1e8){$h=1.0}
    # Seed around the title and below it. This is not a detected edge.
    RFP-Bounds @(($x-28*$h),($y-56*$h),($x+52*$h),($y+10*$h))
}
function RFP-Dir($Project,[switch]$Create){
    if(!$Project -or $Project.Id -cnotmatch '^[a-f0-9]{32}$'){throw '공사를 먼저 여세요.'}
    AP-AssertPlain $Project.Path
    $dir=Join-Path $Project.Path '도면 참고판'
    if($Create){AP-EnsureDir $dir}
    elseif([IO.Directory]::Exists($dir)){AP-AssertPlain $dir}
    $dir
}
function RFP-Candidate($Entry,[string]$Type){
    if(!$Entry -or !$Entry.CanFocus -or $Entry.StableKey -cnotmatch '^AT[a-f0-9]{64}$' -or $Entry.DrawingId -cnotmatch '^G[a-f0-9]{32}$' -or $Entry.DrawingSha -cnotmatch '^[a-f0-9]{64}$' -or $null -eq $Entry.X -or $null -eq $Entry.Y){return}
    try{$null=RFP-Number $Entry.X;$null=RFP-Number $Entry.Y}catch{return}
    [pscustomobject]@{Key=$Entry.StableKey;Type=$Type;DrawingId=$Entry.DrawingId;DrawingSha=$Entry.DrawingSha;DrawingName=$Entry.DrawingName;Layout=$Entry.Layout;Entry=$Entry;Saved=$null;Caption=''}
}
function RFP-CardPath($Project,$Card){
    if($Card.Key -cnotmatch '^AT[a-f0-9]{64}$' -or $Card.PngSha -cnotmatch '^[a-f0-9]{64}$'){throw '참고판 파일 식별자가 올바르지 않아요.'}
    Join-Path (RFP-Dir $Project) ($Card.Key+'-'+$Card.PngSha.Substring(0,20)+'.png')
}
function RFP-ReadCards($Project){
    $dir=RFP-Dir $Project
    if(![IO.Directory]::Exists($dir)){return}
    foreach($file in @(Get-ChildItem -LiteralPath $dir -File -Filter 'AT*.json' | Where-Object BaseName -CMatch '^AT[a-f0-9]{64}$')){
        try{
            $c=AP-Read $file.FullName 16000
            if(!$c -or $c.Schema -cne 'artcraft-reference-panel-v1' -or $c.ProjectId -cne $Project.Id -or $c.Key -cne $file.BaseName -or $c.Layout -cne 'Model' -or $c.DrawingId -cnotmatch '^G[a-f0-9]{32}$' -or $c.DrawingSha -cnotmatch '^[a-f0-9]{64}$' -or $c.Type -cnotin '범례·기호표','일반사항·주기사항','도면 목록','사용자 지정'){continue}
            if(!(RFA-Qualified $c)){continue}
            $null=RFP-Bounds $c.Bounds
            $p=RFP-CardPath $Project $c
            if([IO.File]::Exists($p)){$c}
        }catch{}
    }
}
function RFP-GetReg($Project,$Target){
    Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$Target.DrawingId;Sha=$Target.DrawingSha})
}
function RFP-ReadBitmap([byte[]]$Bytes){
    if(!$Bytes -or $Bytes.Length -lt 33 -or $Bytes.Length -gt 32MB -or [BitConverter]::ToString($Bytes,0,8) -cne '89-50-4E-47-0D-0A-1A-0A' -or [Text.Encoding]::ASCII.GetString($Bytes,12,4) -cne 'IHDR'){throw '올바른 PNG 미리보기 파일이 아니에요.'}
    # Bound allocation before GDI+ decodes the file.
    $dims=@(foreach($o in 16,20){
        $n=[long]$Bytes[$o]*16777216+[long]$Bytes[$o+1]*65536+[long]$Bytes[$o+2]*256+[long]$Bytes[$o+3]
        if($n -lt 1 -or $n -gt 4800){throw '참고판 이미지 크기가 올바르지 않아요.'}
        $n
    })
    if($dims[0]*$dims[1] -gt 15360000){throw '참고판 이미지 크기가 올바르지 않아요.'}
    $stream=[IO.MemoryStream]::new($Bytes,$false);$img=$null
    try{
        $img=[Drawing.Image]::FromStream($stream,$false,$true)
        [Drawing.Bitmap]::new($img)
    }finally{if($img){$img.Dispose()};$stream.Dispose()}
}
function RFP-PixelMap($Bounds,[ValidateSet(1,2)][int]$RasterScale=1){
    $b=@(RFP-Bounds $Bounds)
    $px=1200.0*$RasterScale;$py=800.0*$RasterScale
    $s=[Math]::Min(2*$px/($b[2]-$b[0]),2*$py/($b[3]-$b[1]))
    $w=($b[2]-$b[0])*$s;$h=($b[3]-$b[1])*$s
    # v0.21.0 raster::View::fit uses centred, no-margin drawing units. It still
    # paints adjacent objects in the aspect-fit margins, so keep only inside pixels.
    $x0=[int][Math]::Ceiling($px-$w/2-1e-8);$y0=[int][Math]::Ceiling($py-$h/2-1e-8)
    $x1=[int][Math]::Floor($px+$w/2+1e-8);$y1=[int][Math]::Floor($py+$h/2+1e-8)
    [pscustomobject]@{X=$x0;Y=$y0;W=($x1-$x0);H=($y1-$y0);Scale=$s;PX=$px;PY=$py;CX=($b[0]+($b[2]-$b[0])/2);CY=($b[1]+($b[3]-$b[1])/2)}
}
function RFP-TrimNative($Bitmap,$Bounds,[ValidateSet(1,2)][int]$RasterScale=1){
    $m=RFP-PixelMap $Bounds $RasterScale
    if($Bitmap.Width -ne (2400*$RasterScale) -or $Bitmap.Height -ne (1600*$RasterScale) -or $m.W -lt 8 -or $m.H -lt 8){throw '지정한 사각형의 원본 픽셀을 확인하지 못했어요.'}
    $rect=[Drawing.Rectangle]::new($m.X,$m.Y,$m.W,$m.H)
    $trim=$Bitmap.Clone($rect,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $stream=[IO.MemoryStream]::new()
    try{
        $trim.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
        if($stream.Length -gt 32MB){throw '참고판 이미지가 32 MB를 넘어요.'}
        ,$stream.ToArray()
    }
    finally{$stream.Dispose();$trim.Dispose()}
}
function RFP-DragBounds($Bounds,[Drawing.Point]$A,[Drawing.Point]$B,[Drawing.Size]$Screen,[ValidateSet(1,2)][int]$RasterScale=1){
    $m=RFP-PixelMap $Bounds $RasterScale
    if($Screen.Width -lt 8 -or $Screen.Height -lt 8){throw '미리보기 이미지를 더 크게 띄워 주세요.'}
    $x0=[Math]::Max(0,[Math]::Min($A.X,$B.X));$x1=[Math]::Min($Screen.Width,[Math]::Max($A.X,$B.X))
    $y0=[Math]::Max(0,[Math]::Min($A.Y,$B.Y));$y1=[Math]::Min($Screen.Height,[Math]::Max($A.Y,$B.Y))
    if(($x1-$x0) -lt 4 -or ($y1-$y0) -lt 4){throw '네 모서리를 포함하도록 사각형으로 드래그하세요.'}
    RFP-Bounds @(
        ($m.CX+($m.X+$m.W*$x0/$Screen.Width-$m.PX)/$m.Scale),
        ($m.CY+($m.PY-$m.Y-$m.H*$y1/$Screen.Height)/$m.Scale),
        ($m.CX+($m.X+$m.W*$x1/$Screen.Width-$m.PX)/$m.Scale),
        ($m.CY+($m.PY-$m.Y-$m.H*$y0/$Screen.Height)/$m.Scale)
    )
}
function RFP-InputBounds($State,$Bounds){
    $b=@(RFP-Bounds $Bounds)
    for($i=0;$i -lt 4;$i++){$State.Fields[$i].Text=([double]$b[$i]).ToString('0.###############',[Globalization.CultureInfo]::InvariantCulture)}
}
function RFP-WriteRpc($Process,$Message){
    $Process.StandardInput.WriteLine(($Message|ConvertTo-Json -Compress -Depth 10))
    $Process.StandardInput.Flush()
}
function RFP-ReadRpc($Process,[int]$Id,[Diagnostics.Stopwatch]$Clock){
    $read=$Process.StandardOutput.ReadLineAsync()
    if(!$read.Wait([Math]::Max(1,45000-[int]$Clock.ElapsedMilliseconds)) -or !$read.Result -or $read.Result.Length -gt 1048576){throw 'CADCraft의 고해상도 응답을 확인하지 못했어요.'}
    $reply=$read.Result|ConvertFrom-Json -ErrorAction Stop
    if($reply.id -ne $Id -or $reply.error -or $reply.result.isError -or !$reply.result){throw 'CADCraft에서 고해상도 그리기를 준비하지 못했어요.'}
}
function RFP-RenderHiRes([string]$Cli,[string]$Tmp,[string]$Config,[string]$Drawing,[string]$Output,$Bounds){
    # Fixed, private stdio commands only. Both file roots are the verified temporary
    # copy's directory, not the live drawing folder, and there is no GUI session.
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$Cli
    $args=@('mcp','--config-dir',$Config,'--automation-read-root',$Tmp,'--automation-write-root',$Tmp)
    $psi.Arguments=(@($args|ForEach-Object {Format-ArtCraftCliArg $_}) -join ' ')
    $psi.WorkingDirectory=$Tmp;$psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.RedirectStandardInput=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    # Windows PowerShell's ProcessStartInfo does not expose StandardInputEncoding.
    # Wrap the stream with UTF-8 without BOM (works also in a Korean code page).
    $psi.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true)
    $p=[Diagnostics.Process]::new()
    $in=$null
    try{
        $p.StartInfo=$psi
        if(!$p.Start()){throw 'CADCraft 고해상도 렌더러를 시작하지 못했어요.'}
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $err=$p.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
        $in=[IO.StreamWriter]::new($p.StandardInput.BaseStream,[Text.UTF8Encoding]::new($false),4096,$false)
        $rpc=[pscustomobject]@{StandardInput=$in}
        RFP-WriteRpc $rpc @{jsonrpc='2.0';id=1;method='initialize';params=@{protocolVersion='2024-11-05';capabilities=@{};clientInfo=@{name='ArtCraft';version='1'}}}
        RFP-ReadRpc $p 1 $clock
        RFP-WriteRpc $rpc @{jsonrpc='2.0';method='notifications/initialized'}
        RFP-WriteRpc $rpc @{jsonrpc='2.0';id=2;method='tools/call';params=@{name='open';arguments=@{path=$Drawing}}}
        RFP-ReadRpc $p 2 $clock
        RFP-WriteRpc $rpc @{jsonrpc='2.0';id=3;method='tools/call';params=@{name='execute';arguments=@{command='layout.set';params=@{name='Model'}}}}
        RFP-ReadRpc $p 3 $clock
        $b=@(RFP-Bounds $Bounds)
        RFP-WriteRpc $rpc @{jsonrpc='2.0';id=4;method='tools/call';params=@{name='render';arguments=@{width=4800;height=3200;window=@(@($b[0],$b[1]),@($b[2],$b[3]));path=$Output}}}
        # The PNG is also returned inline. Drain that duplicate without accumulating
        # potentially tens of MB as a base64 string in the PowerShell process.
        $drain=$p.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
        $in.Dispose();$in=$null
        if(!$p.WaitForExit([Math]::Max(1,45000-[int]$clock.ElapsedMilliseconds)) -or !$drain.Wait(1500) -or !$err.Wait(1500) -or $p.ExitCode -ne 0 -or ![IO.File]::Exists($Output)){
            throw 'CADCraft에서 고해상도 이미지를 만들지 못했어요.'
        }
    }finally{
        if($in){try{$in.Dispose()}catch{}}
        try{if(!$p.HasExited){$p.Kill();$null=$p.WaitForExit(1500)}}catch{}
        $p.Dispose()
    }
}
function RFP-Render($Project,$Candidate,$Bounds,[string]$Cli){
    if($Candidate.Layout -cne 'Model'){throw '현재 저장은 모형(Model) 공간만 지원해요. 종이 배치는 원본 이동만 가능해요.'}
    if(!(Test-ArtCraftPublicPe $Cli)){throw '범례 렌더링용 cadcraft-cli.exe를 찾지 못했어요.'}
    $reg=RFP-GetReg $Project $Candidate
    $work=Get-ArtCraftRegisteredDrawingWork $Project $reg
    $bounds=@(RFP-Bounds $Bounds)
    $tmp=Join-Path ([IO.Path]::GetTempPath()) ('artcraft-ref-'+[Guid]::NewGuid().ToString('N'))
    AP-EnsureDir $tmp
    try{
        $ver=(Invoke-ArtCraftDrawingCli $Cli @('--version') $tmp 5000).Trim()
        if($ver -cne 'cadcraft-cli 0.21.0 (8c0f7658a3cadea9c9b303bd1cc80b5108328bc6)'){throw '도면 영역 내보내기를 확인한 CADCraft CLI 0.21.0이 필요해요.'}
        $drawing=Join-Path $tmp ('source'+$reg.Ext)
        [IO.File]::Copy($work.DrawingPath,$drawing,$false)
        if((CW-HashFile $drawing) -cne $reg.Sha){throw '렌더링 전 도면이 바뀌었어요.'}
        $config=Join-Path $tmp 'config';AP-EnsureDir $config
        $xrefKnown=$false;$xrefCount=0
        try{
            $xraw=Invoke-ArtCraftDrawingCli $Cli @('run','--config-dir',$config,'--cmd','xref {}',$drawing) $tmp 12000
            foreach($l in ($xraw -split '[\r\n]+')){
                if(!$l.StartsWith('{')){continue}
                $meta=$l|ConvertFrom-Json -ErrorAction Stop
                if($meta.PSObject.Properties['xrefs']){
                    $xrefKnown=$true;$xrefCount=@($meta.xrefs|Where-Object {$_}).Count;break
                }
            }
        }catch{}
        Add-Type -AssemblyName System.Drawing
        $rasterScale=2;$render=Join-Path $tmp 'window-hires.png'
        try {
            RFP-RenderHiRes $Cli $tmp $config $drawing $render $bounds
            if((Get-Item -LiteralPath $render).Length -gt 32MB){throw '고해상도 이미지 크기가 32 MB를 넘어요.'}
            $img=RFP-ReadBitmap ([IO.File]::ReadAllBytes($render))
            try{$bytes=RFP-TrimNative $img $bounds $rasterScale}finally{$img.Dispose()}
        }catch{
            # Keep the previous verified coordinate renderer if high-resolution
            # export cannot finish or does not meet the image budget.
            $rasterScale=1;$render=Join-Path $tmp 'window.png'
            $null=Invoke-ArtCraftDrawingCli $Cli @('convert','--config-dir',$config,(RFP-WindowArg $bounds),$drawing,$render) $tmp 45000
            if(![IO.File]::Exists($render) -or (Get-Item -LiteralPath $render).Length -gt 32MB){throw '정상적인 도면 영역 이미지를 만들지 못했어요.'}
            $img=RFP-ReadBitmap ([IO.File]::ReadAllBytes($render))
            try{$bytes=RFP-TrimNative $img $bounds $rasterScale}finally{$img.Dispose()}
        }
        $again=Get-ArtCraftRegisteredDrawingWork $Project (RFP-GetReg $Project $Candidate)
        if($again.CurrentSha -cne $work.CurrentSha){throw '렌더링 중 도면이 바뀌었어요.'}
        [pscustomobject]@{Bytes=$bytes;Bounds=$bounds;RasterScale=$rasterScale;XrefKnown=$xrefKnown;XrefCount=$xrefCount}
    }finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
}
function RFP-Store($Project,$Candidate,$Rendered,[switch]$Automatic){
    if(!(DT-SameProject $Project)){throw '공사가 바뀌었어요. 이 참고판은 저장하지 않았어요.'}
    $reg=RFP-GetReg $Project $Candidate;$null=Get-ArtCraftRegisteredDrawingWork $Project $reg
    if($Automatic -and $Rendered.AutoValidation -cne 'text-and-ink-v2'){throw '주변 본문과 이미지 대비를 확인하지 않은 자동 참고판이에요.'}
    $dir=RFP-Dir $Project -Create
    $h=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($h.ComputeHash([byte[]]$Rendered.Bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
    $card=[ordered]@{Schema='artcraft-reference-panel-v1';ProjectId=$Project.Id;Key=$Candidate.Key;DrawingId=$reg.Id;DrawingSha=$reg.Sha;DrawingName=$reg.Name;Layout='Model';Type=$Candidate.Type;Bounds=@(RFP-Bounds $Rendered.Bounds);PngSha=$digest;RasterScale=$(if($Rendered.RasterScale -eq 2){2}else{1});SourceTitle=$(if($Candidate.Entry){ADT-Trim $Candidate.Entry.SourceText 82}elseif($Candidate.Saved){ADT-Trim $Candidate.Saved.SourceTitle 82}else{''});SavedUtc=[DateTimeOffset]::UtcNow.ToString('o');Automatic=[bool]$Automatic;AutoValidation=$(if($Automatic){$Rendered.AutoValidation}else{''});XrefKnown=[bool]$Rendered.XrefKnown;XrefCount=[int]$Rendered.XrefCount}
    $target=RFP-CardPath $Project $card
    $meta=Join-Path $dir ($Candidate.Key+'.json')
    $found=AP-Read $meta 16000
    if($found -and ($found.ProjectId -cne $Project.Id -or $found.Key -cne $Candidate.Key)){throw '다른 참고판의 저장 기록이에요.'}
    if($Automatic -and $found -and !$found.Automatic){throw '직접 저장한 참고판은 자동으로 덮어쓰지 않아요.'}
    if(![IO.File]::Exists($target)){
        $temp=Join-Path $dir ('.pending-'+[Guid]::NewGuid().ToString('N')+'.png')
        try{[IO.File]::WriteAllBytes($temp,$Rendered.Bytes);[IO.File]::Move($temp,$target)}
        finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    }
    AP-AssertPlain $target
    if((CW-HashFile $target) -cne $digest){throw '저장한 참고판 이미지의 해시가 다릅니다.'}
    AP-Write $meta $card
    if($found -and $found.PngSha -cne $digest){
        try{$old=RFP-CardPath $Project $found;if([IO.File]::Exists($old)){AP-AssertPlain $old;[IO.File]::Delete($old)}}catch{}
    }
    [pscustomobject]$card
}
function RFP-VerifyCard($Project,$Candidate){
    if(!(DT-SameProject $Project)){throw '참고판이 속한 공사를 먼저 여세요.'}
    $reg=RFP-GetReg $Project $Candidate;$null=Get-ArtCraftRegisteredDrawingWork $Project $reg
    $card=$Candidate.Saved
    if($card.Automatic -and !(RFA-Qualified $card)){throw '이전 자동 참고판이에요. 자료 분석을 다시 실행하거나 직접 지정하세요.'}
    if(!$card -or $card.ProjectId -cne $Project.Id -or $card.Key -cne $Candidate.Key -or $card.DrawingId -cne $reg.Id -or $card.DrawingSha -cne $reg.Sha){throw '현재 개정본으로 다시 미리보기·저장하세요.'}
    $p=RFP-CardPath $Project $card
    AP-AssertPlain $p
    if((Get-Item -LiteralPath $p).Length -gt 32MB -or (CW-HashFile $p) -cne $card.PngSha){throw '저장한 참고판 이미지가 바뀌었어요. 다시 저장하세요.'}
    $card
}
function RFP-Jump($Project,$Candidate){
    if(!$Candidate){return}
    $null=RFP-GetReg $Project $Candidate
    $entry=if($Candidate.Entry){$Candidate.Entry}else{[pscustomobject]@{StableKey=$Candidate.Key;DrawingId=$Candidate.DrawingId;DrawingSha=$Candidate.DrawingSha;CanFocus=$true}}
    DT-Focus $Project $entry -SkipSourceIcon
}
function RFP-Trace($View,[string]$Message){
    if($View -and !$View.Info.IsDisposed){$View.Info.Text=$Message;if($View.Tip){$View.Tip.SetToolTip($View.Info,(Format-ArtCraftToolTip ($Message)))}}
}
function RFP-Refresh($Ui,[string]$SelectKey=''){
    if(!$Ui -or !$Ui.ReferencePanel){return}
    $v=$Ui.ReferencePanel
    $p=$script:managedProject
    $chosen=if($SelectKey){$SelectKey}elseif($v.List.SelectedItem){$v.List.SelectedItem.Key}else{''}
    $v.Project=$p;$v.Suppress=$true
    if($f -and !$f.IsDisposed){
        foreach($owned in @($f.OwnedForms)){
            if(!$owned.IsDisposed -and $owned.Name -ceq 'ArtCraftReferencePopup' -and (!$p -or $owned.Tag.Project.Id -cne $p.Id)){$owned.Close()}
        }
    }
    $v.List.BeginUpdate()
    try{
        $v.List.Items.Clear();$v.Edit.Enabled=$false;$v.Source.Enabled=$false
        if(!$p){RFP-Trace $v '공사를 열고 도면을 분석하세요.';return}
        $cad=@{}
        foreach($r in @(Get-ArtCraftDrawingRegistry $p)){$cad[$r.Id]=$r}
        $cards=@{};$stale=0
        foreach($item in @(RFP-ReadCards $p)){
            if($cad[$item.DrawingId] -and $cad[$item.DrawingId].Sha -ceq $item.DrawingSha){$cards[$item.Key]=$item}else{$stale++}
        }
        $recommend=@{}
        foreach($ai in @(AICAD-ReadPanels $p)){
            if($ai.kind -cin '범례·기호표','일반사항·주기사항','도면 목록'){$recommend[$ai.stable_key]=$ai}
        }
        $near=RFA-NearIndex ($Ui.CadSnapshot.Entries)
        $shown=@{};$rows=[Collections.Generic.List[object]]::new()
        foreach($e in @($Ui.CadSnapshot.Entries)){
            if($null -eq $e -or $e.Kind -ceq 'Block' -or !$cad[$e.DrawingId] -or $cad[$e.DrawingId].Sha -cne $e.DrawingSha -or $shown.ContainsKey($e.StableKey)){continue}
            $saved=$cards[$e.StableKey]
            $ai=$recommend[$e.StableKey]
            $recommended=[bool]($ai -and $ai.drawing_id -ceq $e.DrawingId -and $ai.source_sha -ceq $e.DrawingSha -and $e.Layout -ceq 'Model')
            $type=if($saved){[string]$saved.Type}elseif($recommended){[string]$ai.kind}else{RFP-Type ([string]$e.SourceText)}
            if(!$type){continue}
            $c=RFP-Candidate $e $type
            if(!$c -or (!$saved -and !(RFA-Body $c $near))){continue}
            $c.Saved=$saved;$c|Add-Member -NotePropertyName Recommended -NotePropertyValue $recommended -Force
            $rows.Add($c);$shown[$c.Key]=$true
        }
        foreach($key in $cards.Keys){
            if($shown.ContainsKey($key)){continue}
            $s=$cards[$key];$reg=$cad[$s.DrawingId]
            $rows.Add([pscustomobject]@{Key=$key;Type=$s.Type;DrawingId=$s.DrawingId;DrawingSha=$s.DrawingSha;DrawingName=$reg.Name;Layout=$s.Layout;Entry=$null;Saved=$s;Recommended=$false;Caption=''})
        }
        foreach($c in @($rows|Sort-Object @{Expression={[int]!$_.Saved}},@{Expression={[int]!$_.Recommended}},DrawingName,Layout,Type)){
            $title=if($c.Entry){(ADT-Trim $c.Entry.SourceText 82) -replace '\s+',' '}elseif($c.Saved){(ADT-Trim $c.Saved.SourceTitle 82) -replace '\s+',' '}else{''}
            $status=if(RFP-IsReviewed $c){'저장됨'}else{'검토 필요'}
            $c.Caption=$status+' · '+$c.Type+' · '+$c.DrawingName+$(if($title){' · '+$title})+$(if($c.Layout -cne 'Model'){' · '+$c.Layout})
            $i=$v.List.Items.Add($c)
            if($c.Key -ceq $chosen){$v.List.SelectedIndex=$i}
        }
        $v.Edit.Enabled=[bool]$v.List.SelectedItem;$v.Source.Enabled=[bool]$v.List.SelectedItem
        $v.Manual.Enabled=[bool]$p
        if($v.List.Items.Count){RFP-Trace $v ('더블클릭: 검토 필요 → 범위 설정 · 저장됨 → 미리보기'+$(if($stale){' · 이전 개정 '+$stale+'개 제외'}))}
        else{RFP-Trace $v '후보 없음 · 도면 항목을 고른 뒤 직접 지정'}
    }catch{RFP-Trace $v '참고판 후보를 불러오지 못했어요.'}
    finally{$v.Suppress=$false;$v.List.EndUpdate()}
}
function RFP-SetZoom($State){
    if(!$State.Picture.Image){return}
    $width=$State.Picture.Image.Width;$height=$State.Picture.Image.Height
    if(!$State.Zoom.SelectedIndex){
        $sz=$State.Canvas.ClientSize
        $scale=[Math]::Min(1.0,[Math]::Min(($sz.Width-4)/[double]$width,($sz.Height-4)/[double]$height))
    }else{$scale=@(1,0.5,1,1.5,2)[$State.Zoom.SelectedIndex]}
    if($State.Zoom.SelectedIndex -eq 0){$State.Canvas.AutoScrollPosition=[Drawing.Point]::Empty}
    $State.Picture.Size=[Drawing.Size]::new([Math]::Max(1,[int][Math]::Floor($width*$scale)),[Math]::Max(1,[int][Math]::Floor($height*$scale)))
    $State.Canvas.AutoScroll=$true
    $State.Canvas.AutoScrollMinSize=$State.Picture.Size
}
function RFP-Canvas($Parent,$Row){
    $p=[Windows.Forms.Panel]::new();$p.Dock='Fill';$p.BackColor=[Drawing.Color]::FromArgb(235,239,245);$p.AutoScroll=$true
    $img=[Windows.Forms.PictureBox]::new();$img.Name='ArtCraftReferenceImage';$img.SizeMode='Zoom';$img.Location=[Drawing.Point]::new(0,0);$p.Controls.Add($img);$Parent.Controls.Add($p,0,$Row)
    [pscustomobject]@{Canvas=$p;Picture=$img}
}
function RFP-OpenSaved($Project,$Candidate){
    $card=RFP-VerifyCard $Project $Candidate
    $owner=$f
    foreach($old in @($owner.OwnedForms)){
        if(!$old.IsDisposed -and $old.Name -ceq 'ArtCraftReferencePopup' -and $old.Tag.Key -ceq $Candidate.Key -and $old.Tag.Project.Id -ceq $Project.Id){
            if($old.Tag.Sha -cne $card.PngSha){$old.Close();continue}
            if($old.WindowState -eq 'Minimized'){$old.WindowState='Normal'}
            $old.Activate();return
        }
    }
    $bytes=[IO.File]::ReadAllBytes((RFP-CardPath $Project $card))
    $sha=[Security.Cryptography.SHA256]::Create()
    try{if([BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant() -cne $card.PngSha){throw '참고판을 여는 도중 이미지가 바뀌었어요.'}}finally{$sha.Dispose()}
    if(!('ArtCraftReferenceViewport' -as [type])){
        Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftReferenceViewport.cs') -ReferencedAssemblies 'System.dll','System.Drawing.dll','System.Windows.Forms.dll' -ErrorAction Stop
    }
    $image=RFP-ReadBitmap $bytes
    $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftReferencePopup';$w.Text=$Candidate.Type+' · '+$Candidate.DrawingName
    $w.Font=$owner.Font;$w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(840,670);$w.MinimumSize=[Drawing.Size]::new(430,300)
    $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.ColumnCount=1;$g.RowCount=3
    foreach($spec in @(@('Absolute',40),@('Percent',100),@('Absolute',24))){[void]$g.RowStyles.Add([Windows.Forms.RowStyle]::new($spec[0],$spec[1]))}
    $w.Controls.Add($g)
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false;$g.Controls.Add($bar,0,0)
    $pin=[Windows.Forms.CheckBox]::new();$pin.Name='ArtCraftReferenceTopMost';$pin.Text='항상 위';$pin.AutoSize=$true;$pin.Margin=[Windows.Forms.Padding]::new(6,9,3,0);$bar.Controls.Add($pin)
    $original=Add-Button $bar '원본 위치';$original.Name='ArtCraftReferenceOriginal'
    $zoom=[Windows.Forms.ComboBox]::new();$zoom.Width=106;$zoom.DropDownStyle='DropDownList';$zoom.AccessibleName='참고판 배율';$zoom.Items.AddRange([object[]]@('창에 맞춤','50%','100%','150%','200%'));$bar.Controls.Add($zoom)
    $scaleLabel=Make-Label ''; $scaleLabel.Name='ArtCraftReferenceScale';$scaleLabel.AutoSize=$true;$scaleLabel.Margin=[Windows.Forms.Padding]::new(6,9,2,0);$bar.Controls.Add($scaleLabel)
    $v=[ArtCraftReferenceViewport]::new($image);$v.Name='ArtCraftSavedViewport';$v.Dock='Fill';$g.Controls.Add($v,0,1)
    $info=Make-Label ('휠: 확대·축소   ·   휠 누른 채 끌기: 이동'+$(if(!$card.XrefKnown -or $card.XrefCount){'   ·   외부참조 미확인'}));$info.Dock='Fill';$g.Controls.Add($info,0,2)
    $state=[pscustomobject]@{Project=$Project;Key=$Candidate.Key;Sha=$card.PngSha;Candidate=$Candidate;Info=$info;Canvas=$v;Zoom=$zoom;ScaleLabel=$scaleLabel;UpdatingZoom=$false}
    $w.Tag=$state;$zoom.Tag=$state;$v.Tag=$state
    $pin.Add_CheckedChanged({param($s,$e);$s.FindForm().TopMost=$s.Checked})
    Add-ArtCraftWindowAction $original ({param($s,$e);$st=$s.FindForm().Tag;try{RFP-Jump $st.Project $st.Candidate}catch{$st.Info.Text=$_.Exception.Message}})
    $zoom.Add_SelectedIndexChanged({
        param($s,$e);$st=$s.Tag
        if($st.UpdatingZoom -or $s.SelectedIndex -lt 0){return}
        if($s.SelectedIndex -eq 0){$st.Canvas.FitImage()}
        else{$st.Canvas.SetScaleAtCenter(@(1,0.5,1,1.5,2)[$s.SelectedIndex])}
    })
    $v.Add_ViewChanged({
        param($sender,$e);$st=$sender.Tag
        if(!$st){return}
        $st.ScaleLabel.Text=('{0:0.#}%' -f (100*$sender.ScaleFactor))
        $which=$st.Zoom.SelectedIndex
        if(($which -eq 0 -and !$sender.IsFit) -or ($which -gt 0 -and [Math]::Abs($sender.ScaleFactor-@(1,0.5,1,1.5,2)[$which]) -gt 0.0001)){
            $st.UpdatingZoom=$true
            try{$st.Zoom.SelectedIndex=-1}finally{$st.UpdatingZoom=$false}
        }
    })
    $w.Add_Shown({param($sender,$e);$null=$sender.Tag.Canvas.Focus()})
    $w.Add_MouseWheel({
        param($sender,$e);$st=$sender.Tag
        if($st.Canvas.ContainsFocus -or $st.Zoom.DroppedDown){return}
        $at=$st.Canvas.PointToClient($sender.PointToScreen($e.Location))
        if($st.Canvas.ClientRectangle.Contains($at)){$st.Canvas.ApplyWheel($at,$e.Delta)}
    })
    try{$zoom.SelectedIndex=0;$w.Show($owner);$v.FitImage()}catch{$w.Dispose();throw}
}
function RFP-EditorBounds($State){
    RFP-Bounds @($State.Fields|ForEach-Object {$_.Text.Trim()})
}
function RFP-EditorRender($State){
    $bounds=@(RFP-EditorBounds $State)
    if(!(DT-SameProject $State.Project)){throw '현재 공사가 바뀌었어요.'}
    $cli=Get-ArtCraftProjectDrawingCli
    if(!$cli -or ![IO.File]::Exists($cli)){throw '도면 영역 렌더에는 CADCraft CLI가 필요해요.'}
    $ps=[PowerShell]::Create()
    try{
        $job={param($Script,$Project,$Candidate,$Bounds,$Cli);$ErrorActionPreference='Stop';. $Script -CoreOnly;RFP-Render $Project $Candidate $Bounds $Cli}
        [void]$ps.AddScript($job.ToString()).AddArgument($script:scriptFile).AddArgument($State.Project).AddArgument($State.Candidate).AddArgument($bounds).AddArgument($cli)
        $handle=$ps.BeginInvoke()
        $State.Job=[pscustomobject]@{Pipe=$ps;Handle=$handle}
        $State.Save.Enabled=$false;$State.Render.Enabled=$false;$State.Rendered=$null;$State.Wider.Enabled=$false;$State.Narrow.Enabled=$false
        foreach($field in $State.Fields){$field.Enabled=$false}
        $State.Info.Text='모형 좌표에서 고해상도로 다시 그리는 중…'
        $State.Timer.Start()
    }catch{$ps.Dispose();throw}
}
function RFP-EditorTick($State){
    if(!$State.Job -or !$State.Job.Handle.IsCompleted){return}
    $j=$State.Job;$State.Timer.Stop()
    try{
        $out=@($j.Pipe.EndInvoke($j.Handle))
        if($j.Pipe.Streams.Error.Count){throw $j.Pipe.Streams.Error[0]}
        if($out.Count -ne 1 -or !$out[0].Bytes){throw '도면 영역 이미지가 나오지 않았어요.'}
        if(!(DT-SameProject $State.Project)){throw '공사가 바뀌었어요. 다시 열어 주세요.'}
        $bitmap=RFP-ReadBitmap $out[0].Bytes
        if($State.Picture.Image){$State.Picture.Image.Dispose()}
        $State.Picture.Image=$bitmap;$State.Rendered=$out[0]
        $State.Confirm.Checked=$false;$State.Confirm.Enabled=$true
        RFP-SetZoom $State
        $state.Info.Text=$(if($out[0].RasterScale -eq 2){'고해상도 미리보기 · '}else{'고해상도 출력 불가 · 기존 해상도 · '})+'내용과 사각형을 확인하세요. '+$(if(!$out[0].XrefKnown -or $out[0].XrefCount){'외부참조가 있거나 확인되지 않았어요. '})+'글꼴과 선을 원본과 비교하세요.'
    }catch{$State.Info.Text=$_.Exception.Message;$State.Confirm.Enabled=$false}
    finally{
        $State.Job=$null;$j.Pipe.Dispose();$State.Render.Enabled=$true;$State.Wider.Enabled=$true;$State.Narrow.Enabled=$true
        foreach($field in $State.Fields){$field.Enabled=$true}
    }
}
function RFP-OpenEditor($View,$Candidate){
    $p=$View.Project
    if(!$Candidate -or !(DT-SameProject $p)){throw '도면 항목을 선택하세요.'}
    if($Candidate.Layout -cne 'Model'){throw '종이 배치는 원본 이동만 지원해요. 참고판 저장은 모형 공간에서 선택하세요.'}
    $null=RFP-GetReg $p $Candidate
    $bounds=if($Candidate.Saved){@(RFP-Bounds $Candidate.Saved.Bounds)}elseif($Candidate.Entry){@(RFP-Guess $Candidate.Entry)}else{throw '도면 항목을 다시 선택하세요.'}
    $w=[Windows.Forms.Form]::new();$w.Name='ArtCraftReferenceEditor';$w.Text='참고판 범위 설정 · '+$Candidate.DrawingName
    $w.Font=$f.Font;$w.StartPosition='CenterParent';$w.Size=[Drawing.Size]::new(815,680);$w.MinimumSize=[Drawing.Size]::new(595,450)
    $g=[Windows.Forms.TableLayoutPanel]::new();$g.Dock='Fill';$g.Padding=[Windows.Forms.Padding]::new(8);$g.RowCount=5;$g.ColumnCount=1
    foreach($h in 49,59,-1,82,40){[void]$g.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $w.Controls.Add($g)
    $lead=Make-Label '이미지로 저장할 영역을 드래그하세요. 미리보기에서 확인한 뒤 「범위 확인」을 체크하고 「이미지 저장」을 누르세요.';$lead.Dock='Fill';$g.Controls.Add($lead,0,0)
    $coords=[Windows.Forms.TableLayoutPanel]::new();$coords.Dock='Fill';$coords.RowCount=2;$coords.ColumnCount=4
    $g.Controls.Add($coords,0,1)
    $fields=@(for($i=0;$i -lt 4;$i++){
        [void]$coords.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',25))
        $n=@('왼쪽 X','아래 Y','오른쪽 X','위 Y')[$i]
        $label=Make-Label $n;$label.Dock='Fill';$coords.Controls.Add($label,$i,0)
        $field=[Windows.Forms.TextBox]::new();$field.Name=('ArtCraftReferenceBound'+$i);$field.AccessibleName=$n;$field.Dock='Fill';$field.MaxLength=40
        $field.Text=([double]$bounds[$i]).ToString('0.###############',[Globalization.CultureInfo]::InvariantCulture)
        $coords.Controls.Add($field,$i,1);$field
    })
    $pic=RFP-Canvas $g 2
    $buttons=[Windows.Forms.TableLayoutPanel]::new();$buttons.Dock='Fill';$buttons.ColumnCount=1;$buttons.RowCount=2
    $buttons.Margin=[Windows.Forms.Padding]::Empty
    $null=$buttons.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    $null=$buttons.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',50))
    $null=$buttons.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',50))
    $g.Controls.Add($buttons,0,3)
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.WrapContents=$false;$buttons.Controls.Add($bar,0,0)
    $sizeBar=[Windows.Forms.FlowLayoutPanel]::new();$sizeBar.Anchor='Right';$sizeBar.AutoSize=$true;$sizeBar.AutoSizeMode='GrowAndShrink';$sizeBar.WrapContents=$false
    $buttons.Controls.Add($sizeBar,0,1)
    $render=Add-Button $bar '미리보기';$render.Name='ArtCraftReferencePreview'
    $confirm=[Windows.Forms.CheckBox]::new();$confirm.Text='범위 확인';$confirm.Name='ArtCraftReferenceConfirmed';$confirm.AutoSize=$true;$confirm.Enabled=$false;$confirm.Margin=[Windows.Forms.Padding]::new(5,9,4,0);$bar.Controls.Add($confirm)
    $save=Add-Button $bar '이미지 저장';$save.Name='ArtCraftReferenceSave';$save.Enabled=$false;Paint-Primary $save
    $zoom=[Windows.Forms.ComboBox]::new();$zoom.Width=92;$zoom.DropDownStyle='DropDownList';$zoom.AccessibleName='미리보기 배율';$zoom.Items.AddRange([object[]]@('창에 맞춤','50%','100%','150%','200%'));$bar.Controls.Add($zoom)
    $wider=Add-Button $sizeBar '화면 축소 (더 넓은 범위 표시)';$wider.Name='ArtCraftReferenceExpandBounds';$wider.AccessibleName=$wider.Text
    $narrow=Add-Button $sizeBar '화면 확대 (더 좁은 범위 표시)';$narrow.Name='ArtCraftReferenceShrinkBounds';$narrow.AccessibleName=$narrow.Text
    RFP-SetRangeIcon $wider $false;RFP-SetRangeIcon $narrow $true
    $original=Add-Button $bar '원본 위치'
    $info=Make-Label '파일을 변경하지 않고 모델의 이 영역만 다시 그립니다.';$info.Dock='Fill';$g.Controls.Add($info,0,4)
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=275
    $state=[pscustomobject]@{View=$View;Window=$w;Project=$p;Candidate=$Candidate;Fields=$fields;Wider=$wider;Narrow=$narrow;Canvas=$pic.Canvas;Picture=$pic.Picture;Zoom=$zoom;Render=$render;Save=$save;Confirm=$confirm;Info=$info;Timer=$timer;Job=$null;Rendered=$null;DragStart=$null;DragEnd=$null}
    $w.Tag=$state;$zoom.Tag=$state;$pic.Canvas.Tag=$state;$pic.Picture.Tag=$state;$timer.Tag=$state
    $pic.Picture.Add_MouseDown({
        param($img,$ev);$st=$img.Tag
        if($ev.Button -ne 'Left' -or !$st.Rendered -or $st.Job){return}
        $st.DragStart=$ev.Location;$st.DragEnd=$ev.Location;$img.Capture=$true;$img.Invalidate()
    })
    $pic.Picture.Add_MouseMove({param($img,$ev);$st=$img.Tag;if($null -ne $st.DragStart){$st.DragEnd=$ev.Location;$img.Invalidate()}})
    $pic.Picture.Add_Paint({
        param($img,$ev);$st=$img.Tag
        if($null -eq $st.DragStart -or $null -eq $st.DragEnd){return}
        $a=$st.DragStart;$b=$st.DragEnd;$pen=[Drawing.Pen]::new([Drawing.Color]::DeepSkyBlue,2)
        try{$pen.DashStyle='Dash';$ev.Graphics.DrawRectangle($pen,[Math]::Min($a.X,$b.X),[Math]::Min($a.Y,$b.Y),[Math]::Abs($a.X-$b.X),[Math]::Abs($a.Y-$b.Y))}finally{$pen.Dispose()}
    })
    $pic.Picture.Add_MouseUp({
        param($img,$ev);$st=$img.Tag
        if($null -eq $st.DragStart){return}
        $a=$st.DragStart;$st.DragStart=$null;$st.DragEnd=$null;$img.Capture=$false;$img.Invalidate()
        if(!$st.Rendered){return}
        try{
            $next=@(RFP-DragBounds $st.Rendered.Bounds $a $ev.Location $img.ClientSize $st.Rendered.RasterScale)
            RFP-InputBounds $st $next
            RFP-EditorRender $st
        }catch{$st.Info.Text=$_.Exception.Message}
    })
    $timer.Add_Tick({param($s,$e);RFP-EditorTick $s.Tag})
    $zoom.Add_SelectedIndexChanged({param($s,$e);RFP-SetZoom $s.Tag})
    $pic.Canvas.Add_SizeChanged({param($s,$e);if($s.Tag.Zoom.SelectedIndex -eq 0){RFP-SetZoom $s.Tag}})
    foreach($field in $fields){
        $field.Tag=$state
        $field.Add_TextChanged({param($s,$e);$st=$s.Tag;$st.Rendered=$null;$st.Confirm.Checked=$false;$st.Confirm.Enabled=$false;$st.Save.Enabled=$false
            if($st.Picture.Image){$st.Picture.Image.Dispose();$st.Picture.Image=$null};$st.Info.Text='범위를 바꿨어요. 다시 미리보기를 눌러 주세요.'})
    }
    $confirm.Add_CheckedChanged({param($s,$e);$st=$s.FindForm().Tag;$st.Save.Enabled=$s.Checked -and [bool]$st.Rendered})
    $render.Add_Click({param($s,$e);$st=$s.FindForm().Tag;if($st.Job){return};try{RFP-EditorRender $st}catch{$st.Info.Text=$_.Exception.Message}})
    $wider.Add_Click({param($s,$e);RFP-EditorScale $s.FindForm().Tag 1.5})
    $narrow.Add_Click({param($s,$e);RFP-EditorScale $s.FindForm().Tag (1/1.5)})
    Add-ArtCraftWindowAction $original ({param($s,$e);$st=$s.FindForm().Tag;try{RFP-Jump $st.Project $st.Candidate}catch{$st.Info.Text=$_.Exception.Message}})
    $save.Add_Click({
        param($s,$e)
        $st=$s.FindForm().Tag
        if(!$st.Confirm.Checked -or !$st.Rendered){return}
        try{
            if((RFP-WindowArg @(RFP-EditorBounds $st)) -cne (RFP-WindowArg $st.Rendered.Bounds)){throw '범위 확인 후 다시 미리보기를 눌러 주세요.'}
            $st.Candidate.Saved=RFP-Store $st.Project $st.Candidate $st.Rendered
            RFP-Refresh $script:stUi $st.Candidate.Key
            $st.Window.Close()
            RFP-Trace $st.View '저장했어요. 참고판 목록에서 더블클릭하면 별도 창이 열려요.'
        }catch{$st.Info.Text=$_.Exception.Message}
    })
    $w.Add_FormClosing({param($s,$e);if($e.CloseReason -eq 'UserClosing' -and $s.Tag.Job){$e.Cancel=$true;$s.Tag.Info.Text='미리보기를 만드는 중이에요. 끝나면 닫을 수 있어요.'}})
    $w.Add_FormClosed({param($s,$e);$st=$s.Tag;$st.Timer.Stop();$st.Timer.Tag=$null;$st.Timer.Dispose();if($st.Picture.Image){$st.Picture.Image.Dispose()}
        if($st.Job){try{[void]$st.Job.Pipe.BeginStop($null,$null)}catch{}}})
    $zoom.SelectedIndex=0
    $w.Show($f)
    $loaded=$false
    if($Candidate.Saved){
        try{
            $card=RFP-VerifyCard $p $Candidate
            $bytes=[IO.File]::ReadAllBytes((RFP-CardPath $p $card))
            if((E-Hash $bytes) -cne $card.PngSha){throw '이미지가 변경됐어요.'}
            $pic.Picture.Image=RFP-ReadBitmap $bytes
            $state.Rendered=[pscustomobject]@{Bytes=$bytes;Bounds=$bounds;RasterScale=$(if($card.RasterScale -eq 2){2}else{1});XrefKnown=$card.XrefKnown;XrefCount=$card.XrefCount}
            $confirm.Enabled=$true
            RFP-SetZoom $state
            $state.Info.Text=$(if($state.Rendered.RasterScale -eq 1){'고해상도로 바꾸려면 「미리보기」를 눌러 다시 그리세요. '}else{'범위 확인 후 「이미지 저장」을 누르세요. '})+$(if(!$card.XrefKnown -or $card.XrefCount){'외부참조나 글꼴은 도면 원본과 대조하세요.'})
            $loaded=$true
        }catch{}
    }
    if(!$loaded){try{RFP-EditorRender $state}catch{$state.Info.Text=$_.Exception.Message}}
}

function RFP-IsReviewed($Candidate){[bool]($Candidate -and $Candidate.Saved -and !$Candidate.Saved.Automatic)}
function RFP-ActivateCandidate($View,$Candidate){
    if(!$Candidate -or !(DT-SameProject $View.Project)){return}
    try{
        if(RFP-IsReviewed $Candidate){RFP-OpenSaved $View.Project $Candidate}else{RFP-OpenEditor $View $Candidate}
    }catch{RFP-Trace $View $_.Exception.Message}
}
function RFP-ScaleBounds($Bounds,[double]$Factor){
    $b=@(RFP-Bounds $Bounds)
    $cx=($b[0]+$b[2])/2;$cy=($b[1]+$b[3])/2
    $dx=($b[2]-$b[0])*$Factor/2;$dy=($b[3]-$b[1])*$Factor/2
    RFP-Bounds @(($cx-$dx),($cy-$dy),($cx+$dx),($cy+$dy))
}
function RFP-EditorScale($State,[double]$Factor){
    if($State.Job){return}
    try{
        $next=@(RFP-ScaleBounds @(RFP-EditorBounds $State) $Factor)
        RFP-InputBounds $State $next
        RFP-EditorRender $State
    }catch{$State.Info.Text=$_.Exception.Message}
}
function RFP-SetRangeIcon($Button,[bool]$Plus){
    $bmp=[Drawing.Bitmap]::new(18,18)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(50,80,116),1.65)
    try{
        $g.SmoothingMode='AntiAlias';$pen.StartCap='Round';$pen.EndCap='Round'
        $g.DrawEllipse($pen,2,2,10,10);$g.DrawLine($pen,11,11,16,16)
        $g.DrawLine($pen,4,7,10,7)
        if($Plus){$g.DrawLine($pen,7,4,7,10)}
    }finally{$pen.Dispose();$g.Dispose()}
    $Button.Image=$bmp;$Button.TextImageRelation='ImageBeforeText'
    $Button.Add_Disposed({param($s,$e);if($s.Image){$s.Image.Dispose()}})
}
function RFP-DrawCandidate($List,$Event){
    if($Event.Index -lt 0 -or $Event.Index -ge $List.Items.Count){return}
    $Event.DrawBackground()
    $row=$List.Items[$Event.Index];$b=$Event.Bounds
    $x=$b.X+5;$y=$b.Y+[int](($b.Height-16)/2)
    $ok=RFP-IsReviewed $row
    $g=$Event.Graphics
    $brush=[Drawing.SolidBrush]::new($(if($ok){[Drawing.Color]::FromArgb(28,130,69)}else{[Drawing.Color]::FromArgb(255,203,49)}))
    $pen=[Drawing.Pen]::new($(if($ok){[Drawing.Color]::White}else{[Drawing.Color]::FromArgb(75,52,0)}),1.7)
    $aa=$g.SmoothingMode
    try{
        $g.SmoothingMode='AntiAlias'
        if($ok){$g.FillEllipse($brush,$x,$y,16,16);$g.DrawLines($pen,[Drawing.Point[]]@([Drawing.Point]::new($x+4,$y+8),[Drawing.Point]::new($x+7,$y+11),[Drawing.Point]::new($x+12,$y+5)))}
        else{$g.FillPolygon($brush,[Drawing.Point[]]@([Drawing.Point]::new($x+8,$y),[Drawing.Point]::new($x+16,$y+15),[Drawing.Point]::new($x,$y+15)));$g.DrawLine($pen,$x+8,$y+5,$x+8,$y+9);$g.DrawLine($pen,$x+8,$y+12,$x+8,$y+13)}
    }finally{$g.SmoothingMode=$aa;$pen.Dispose();$brush.Dispose()}
    $rect=[Drawing.Rectangle]::new($b.X+26,$b.Y,[Math]::Max(1,$b.Width-28),$b.Height)
    $flags=[Windows.Forms.TextFormatFlags]::EndEllipsis -bor [Windows.Forms.TextFormatFlags]::VerticalCenter -bor [Windows.Forms.TextFormatFlags]::NoPrefix
    [Windows.Forms.TextRenderer]::DrawText($g,[string]$row.Caption,$List.Font,$rect,$Event.ForeColor,$flags)
    $Event.DrawFocusRectangle()
}

function RFP-NewPanel($Tree){
    $box=[Windows.Forms.TableLayoutPanel]::new();$box.Dock='Fill';$box.Margin=[Windows.Forms.Padding]::new(10,4,10,0);$box.Padding=[Windows.Forms.Padding]::new(4,0,4,4)
    $box.BackColor=[Drawing.Color]::FromArgb(238,244,251);$box.Name='ArtCraftReferencePanel';$box.RowCount=2;$box.ColumnCount=1
    $head=[Windows.Forms.TableLayoutPanel]::new();$head.Name='ArtCraftReferenceHeader';$head.Dock='Fill';$head.RowCount=1;$head.ColumnCount=5;$head.Margin=[Windows.Forms.Padding]::Empty
    foreach($i in 1..4){[void]$head.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('AutoSize'))}
    [void]$head.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
    $box.Controls.Add($head,0,0)
    $title=Make-Label '도면 참고판';$title.AutoSize=$true;$title.Anchor='Left';$title.Margin=[Windows.Forms.Padding]::new(2,0,8,0);$head.Controls.Add($title,0,0)
    $edit=Add-Button $head '범위 조정';$edit.Name='ArtCraftReferenceEdit';$edit.Enabled=$false;$head.SetColumn($edit,1)
    $manual=Add-Button $head '직접 지정';$manual.Name='ArtCraftReferenceManual';$manual.Enabled=$false;$head.SetColumn($manual,2)
    $source=Add-Button $head '원본 위치';$source.Name='ArtCraftReferenceGo';$source.Enabled=$false;$head.SetColumn($source,3)
    foreach($button in $edit,$manual,$source){$button.Margin=[Windows.Forms.Padding]::new(2,1,2,1);$button.Anchor='Left'}
    $info=Make-Label '도면 분석 후 표시';$info.Name='ArtCraftReferenceStatus';$info.AutoSize=$false;$info.AutoEllipsis=$true;$info.TextAlign='MiddleLeft';$info.Dock='Fill';$head.Controls.Add($info,4,0)
    $list=[Windows.Forms.ListBox]::new();$list.Name='ArtCraftReferenceCandidates';$list.Font=$Tree.Font;$list.Dock='Fill';$list.DisplayMember='Caption';$list.IntegralHeight=$false;$list.HorizontalScrollbar=$false;$list.Margin=[Windows.Forms.Padding]::Empty
    $list.AccessibleDescription='한 번 클릭은 선택. 더블클릭: 검토 필요는 범위 설정, 저장됨은 이미지 미리보기.'
    $list.DrawMode='OwnerDrawFixed';$list.ItemHeight=[Math]::Max(22,$list.Font.Height+6)
    $list.Add_DrawItem({param($o,$e);RFP-DrawCandidate $o $e})
    $box.Controls.Add($list,0,1)
    $headerHeight=[Math]::Max(26,$edit.GetPreferredSize([Drawing.Size]::Empty).Height+2)
    [void]$box.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',$headerHeight))
    [void]$box.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    $tip=[Windows.Forms.ToolTip]::new();$tip.SetToolTip($list,(Format-ArtCraftToolTip ('더블클릭: 검토 필요는 범위 설정, 저장됨은 미리보기')))
    $s=[pscustomobject]@{Box=$box;List=$list;Edit=$edit;Manual=$manual;Source=$source;Info=$info;Tip=$tip;Project=$null;Suppress=$false}
    foreach($c in $list,$edit,$manual,$source){$c.Tag=$s}
    $list.Add_SelectedIndexChanged({param($o,$e);if(!$o.Tag.Suppress){$o.Tag.Edit.Enabled=[bool]$o.SelectedItem;$o.Tag.Source.Enabled=[bool]$o.SelectedItem}})
    $list.Add_MouseDoubleClick({param($o,$e)
        $i=$o.IndexFromPoint($e.Location)
        if($e.Button -eq 'Left' -and $i -ge 0){RFP-ActivateCandidate $o.Tag $o.Items[$i]}
    })
    $list.Add_KeyDown({param($o,$e)
        if($e.KeyCode -eq 'Enter' -and $o.SelectedItem){$e.SuppressKeyPress=$true;RFP-ActivateCandidate $o.Tag $o.SelectedItem}
    })
    Add-ArtCraftWindowAction $source ({param($o,$e);$v=$o.Tag
        if(!(DT-SameProject $v.Project) -or !$v.List.SelectedItem){return}
        try{RFP-Jump $v.Project $v.List.SelectedItem}catch{RFP-Trace $v $_.Exception.Message}})
    Add-ArtCraftWindowAction $edit ({param($o,$e);$v=$o.Tag
        try{RFP-OpenEditor $v $v.List.SelectedItem}catch{RFP-Trace $v $_.Exception.Message}})
    Add-ArtCraftWindowAction $manual ({param($o,$e);$v=$o.Tag
        try{
            $c=$null
            if($script:dtUi -and (DT-SameProject $script:dtUi.Project)){
                $entry=$script:dtUi.Tree.SelectedNode.Tag
                if($entry){$c=RFP-Candidate $entry '사용자 지정'}
            }
            if(!$c){
                $u=$script:stUi
                $hint='이동할 수 있는 도면 항목을 고른 후 범례·참고 탭에서 직접 지정을 더블클릭하세요.'
                if($u -and $u.DrawingHost){
                    Show-ArtCraftSpecTree
                    if($script:dtUi){$script:dtUi.Info.Text=$hint;$script:dtUi.Tree.Focus()|Out-Null}
                }
                throw $hint
            }
            foreach($old in $v.List.Items){if($old.Key -ceq $c.Key -and $old.Saved){$c=$old;break}}
            RFP-OpenEditor $v $c
        }catch{RFP-Trace $v $_.Exception.Message}})
    $box.Add_Disposed({param($o,$e);if($o.Tag){$o.Tag.Tip.Dispose()}})
    $box.Tag=$s
    $s
}
