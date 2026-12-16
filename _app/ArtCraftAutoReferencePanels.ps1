#Requires -Version 5.1
# Render native, revision-bound reference cards locally. One image at a time bounds memory.

# Automatic cards require both nearby text evidence and visible native CAD marks.
# Nothing here changes manual card capture or the underlying drawing search index.
function RFA-Height($Entry){
    try{$n=RFP-Number $Entry.TextHeight;if($n -ge 0.001 -and $n -le 1e8){return $n}}catch{}
    0.0
}
function RFA-NearIndex($Entries){
    $groups=@{}
    foreach($e in $Entries){
        if(!$e -or $e.Kind -cne 'Text' -or !$e.CanFocus -or $null -eq $e.X -or $null -eq $e.Y){continue}
        $key=$e.DrawingId+'|'+$e.DrawingSha+'|'+$e.Layout
        if(!$groups.ContainsKey($key)){$groups[$key]=[Collections.Generic.List[object]]::new()}
        $groups[$key].Add($e)
    }
    foreach($key in @($groups.Keys)){
        $rows=@($groups[$key]|Sort-Object X)
        $groups[$key]=$rows
    }
    return ,$groups
}
function RFA-TextKey([string]$Text){
    # Strip drawing display controls, keeping actual Korean and Latin labels.
    ((ADT-Normal $Text) -replace '(?i)%%[uow]|\\[lLoO]|\\P','' -replace '[^\p{L}\p{Nd}]','').ToUpperInvariant()
}
function RFA-Body($Candidate,$Index){
    $e=$Candidate.Entry
    if(!$e -or $e.Kind -cne 'Text'){return}
    $key=$e.DrawingId+'|'+$e.DrawingSha+'|'+$e.Layout
    $rows=$Index[$key]
    if(!$rows -or $rows.Count -lt 4){return}
    $h=RFA-Height $e
    if(!$h){return}
    $left=$e.X-42*$h;$right=$e.X+42*$h
    $lo=0;$hi=$rows.Count
    while($lo -lt $hi){$m=[int][Math]::Floor(($lo+$hi)/2);if($rows[$m].X -lt $left){$lo=$m+1}else{$hi=$m}}
    $body=[Collections.Generic.List[object]]::new()
    $codes=[Collections.Generic.List[object]]::new()
    $codeDistinct=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $yRows=[Collections.Generic.HashSet[int]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $distinct=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $lengths=[Collections.Generic.List[int]]::new()
    $header=$false
    for($i=$lo;$i -lt $rows.Count -and $rows[$i].X -le $right;$i++){
        $x=$rows[$i]
        if($x.StableKey -ceq $e.StableKey){continue}
        $dx=($x.X-$e.X)/$h;$dy=($x.Y-$e.Y)/$h
        if($dy -gt 5 -or $dy -lt -48){continue}
        $t=[string]$x.SourceText
        $k=RFA-TextKey $t
        if($k -match '^(?:도면번호|도면명|DRAWINGNO|DRAWINGTITLE|SHEETNO|SHEETNAME)$' -and $dy -le 0.25){$header=$true}
        $r=[int][Math]::Round($dy*1.5)
        if($t -match '^\s*[A-Z]{1,5}[\s_-]+\d{2,5}(?:[-_][A-Z0-9]{1,5})?\s*$'){
            $null=$codeDistinct.Add($k)
            $codes.Add([pscustomobject]@{Dx=$dx;Dy=$dy;Entry=$x})
            continue
        }
        if($dy -gt -0.25 -or $k.Length -lt 3 -or $k -notmatch '\p{L}' -or (RFP-Type $t) -or $k -match '^(?:A\d+NONE|SCALE(?:NONE)?|NTS|축척(?:없음)?|고유번호)$'){continue}
        # Exclude doubled entities at the same insertion point, but keep genuinely repeated rows.
        if(!$seen.Add($k+'|'+([int][Math]::Round($dx*1.5))+'|'+$r)){continue}
        $null=$distinct.Add($k);$null=$yRows.Add($r);$lengths.Add($k.Length)
        $body.Add($x)
    }
    if($body.Count -lt 3 -or $yRows.Count -lt 2 -or $distinct.Count -lt 2 -or !@($lengths|Where-Object {$_ -ge 6}).Count){return}
    if($Candidate.Type -ceq '도면 목록' -and ($codeDistinct.Count -lt 3 -or !$header)){return}
    # A sheet-index entry can say "legend" or "drawing list" word-for-word.
    # A neighboring sheet number on the same baseline and repeated below
    # identifies the index row, not the heading of a useful capture.
    foreach($same in $codes){
        if([Math]::Abs($same.Dy) -gt 0.6 -or [Math]::Abs($same.Dx) -gt 16){continue}
        if(@($codes|Where-Object { [Math]::Abs($_.Dx-$same.Dx) -le 0.9 -and [Math]::Abs($_.Dy) -gt 0.65 }).Count -ge 2){return}
    }
    [pscustomobject]@{TextCount=$body.Count;Rows=$yRows.Count;Codes=$codeDistinct.Count;Header=$header}
}
function RFA-Measure([byte[]]$Bytes){
    # Normalize to a modest window size: a few bright native pixels or only a
    # frame would not make a readable card at the app's normal zoom.
    $src=RFP-ReadBitmap $Bytes
    $bmp=$null;$g=$null
    try{
        $scale=[Math]::Min(640.0/$src.Width,420.0/$src.Height)
        $w=[Math]::Max(1,[int][Math]::Round($scale*$src.Width))
        $h=[Math]::Max(1,[int][Math]::Round($scale*$src.Height))
        if($w -lt 32 -or $h -lt 32){return}
        $bmp=[Drawing.Bitmap]::new($w,$h,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g=[Drawing.Graphics]::FromImage($bmp)
        $g.Clear([Drawing.Color]::FromArgb(235,239,245))
        $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($src,0,0,$w,$h)
        $g.Dispose();$g=$null
        # Infer the canvas color by majority over many positions, not (0,0),
        # which sometimes lands exactly on the drawing frame.
        $palette=@{}
        for($y=1;$y -lt $h;$y+=17){for($x=1;$x -lt $w;$x+=17){
            $argb=$bmp.GetPixel($x,$y).ToArgb();$palette[$argb]=1+[int]$palette[$argb]
        }}
        $mode=$palette.GetEnumerator()|Sort-Object Value -Descending|Select-Object -First 1
        if(!$mode){return}
        $bg=[Drawing.Color]::FromArgb([int]$mode.Key)
        $tiles=[int[]]::new(80)
        $solid=0;$inner=0;$samples=0
        for($y=2;$y -lt $h-2;$y+=3){
            $yt=[Math]::Min(7,[int][Math]::Floor(8.0*$y/$h))
            for($x=(2+([int][Math]::Floor($y/3.0)%3));$x -lt $w-2;$x+=3){
                $samples++
                $cl=$bmp.GetPixel($x,$y)
                if([Math]::Abs($cl.R-$bg.R)+[Math]::Abs($cl.G-$bg.G)+[Math]::Abs($cl.B-$bg.B) -lt 58){continue}
                $solid++
                $xt=[Math]::Min(9,[int][Math]::Floor(10.0*$x/$w))
                if($xt -gt 0 -and $xt -lt 9 -and $yt -gt 0 -and $yt -lt 7){$inner++;$tiles[$yt*10+$xt]++}
            }
        }
        $used=0;$tileRows=0
        for($y=1;$y -lt 7;$y++){
            $any=$false
            for($x=1;$x -lt 9;$x++){if($tiles[$y*10+$x] -ge 3){$used++;$any=$true}}
            if($any){$tileRows++}
        }
        $fraction=$solid/[double][Math]::Max(1,$samples)
        [pscustomobject]@{Ink=$solid;InnerInk=$inner;TileCount=$used;TileRows=$tileRows;InkFraction=$fraction;Pass=[bool]($solid -ge 115 -and $inner -ge 50 -and $used -ge 6 -and $tileRows -ge 3 -and $fraction -ge 0.005)}
    }finally{if($g){$g.Dispose()};if($bmp){$bmp.Dispose()};$src.Dispose()}
}
function RFA-Visible([byte[]]$Bytes){
    [bool]((RFA-Measure $Bytes).Pass)
}
function RFA-Qualified($Card){
    # Re-render older auto cards once using both gates. Manual cards retain
    # their exact bytes and prior acceptance rules.
    [bool]($Card -and (!$Card.Automatic -or $Card.AutoValidation -ceq 'text-and-ink-v2'))
}

function RFA-Candidates($Project,[switch]$All){
    $snapshot=Get-ArtCraftDrawingTreeSnapshot $Project
    $reg=@{};foreach($r in @(Get-ArtCraftDrawingRegistry $Project)){$reg[$r.Id]=$r}
    $picks=@{};foreach($r in @(AICAD-ReadPanels $Project)){$picks[$r.stable_key]=$r}
    $near=RFA-NearIndex ($snapshot.Entries)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($e in $snapshot.Entries){
        if(!$e -or $e.Kind -ceq 'Block' -or !$reg[$e.DrawingId] -or $reg[$e.DrawingId].Sha -cne $e.DrawingSha -or !$e.CanFocus){continue}
        $ai=$picks[$e.StableKey]
        $yes=($ai -and $ai.drawing_id -ceq $e.DrawingId -and $ai.source_sha -ceq $e.DrawingSha -and $ai.kind -cin '범례·기호표','일반사항·주기사항','도면 목록')
        $kind=if($yes){[string]$ai.kind}else{RFP-Type ([string]$e.SourceText)}
        if(!$kind -or !($pick=RFP-Candidate $e $kind) -or !$seen.Add($pick.Key)){continue}
        if(($All -or $e.Layout -ceq 'Model') -and (RFA-Body $pick $near)){$pick}
    }
}
function RFA-LiveCard($Project,$Candidate){
    try{
        $dir=RFP-Dir $Project
        $card=AP-Read (Join-Path $dir ($Candidate.Key+'.json')) 16000
        if(!$card -or $card.Schema -cne 'artcraft-reference-panel-v1' -or $card.ProjectId -cne $Project.Id -or
           $card.Key -cne $Candidate.Key -or $card.DrawingId -cne $Candidate.DrawingId -or $card.DrawingSha -cne $Candidate.DrawingSha -or $card.Layout -cne 'Model'){return}
        if(!(RFA-Qualified $card)){return}
        $null=RFP-Bounds $card.Bounds
        $p=RFP-CardPath $Project $card
        AP-AssertPlain $p
        $size=(Get-Item -LiteralPath $p -ErrorAction Stop).Length
        if($size -lt 33 -or $size -gt 32MB -or (CW-HashFile $p) -cne $card.PngSha){return}
        $card
    }catch{}
}
function RFA-Render($Project,$Candidate,[string]$Cli){
    $e=$Candidate.Entry;$h=RFA-Height $e
    if(!$h){throw [IO.InvalidDataException]::new('자동 참고판의 본문 기준 크기를 확인할 수 없어요.')}
    $region=@(RFP-Bounds @(($e.X-44*$h),($e.Y-50*$h),($e.X+54*$h),($e.Y+8*$h)))
    $rendered=RFP-Render $Project $Candidate $region $Cli
    if(!(RFA-Visible $rendered.Bytes)){throw [IO.InvalidDataException]::new('자동 범위에 본문을 읽을 만큼 글자와 선이 보이지 않아요.')}
    $rendered|Add-Member NoteProperty AutoValidation 'text-and-ink-v2'
    $rendered
}
function RFA-Worker($Project,$Index,$Sync,[string]$Cli){
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while($Index.State -ceq 'pending' -and !$Sync.Stop -and $clock.Elapsed.TotalSeconds -lt 120){Start-Sleep -Milliseconds 150}
    if($Sync.Stop){return}
    if($Index.State -cne 'ready'){$Sync.Note='도면 색인 결과가 없어 자동 참고판을 만들지 못했어요.';$Sync.Aborted=$true;return}
    $all=@(RFA-Candidates $Project -All)
    $targets=@($all|Where-Object Layout -CEQ 'Model')
    $Sync.Paper=$all.Count-$targets.Count
    $Sync.Total=$targets.Count
    if(!$targets.Count){return}
    foreach($c in $targets){
        if($Sync.Stop){return}
        if(RFA-LiveCard $Project $c){$Sync.Reused++;$Sync.Done++;continue}
        try{
            $r=RFA-Render $Project $c $Cli
            if($Sync.Stop){return}
            $Sync.Pending=[pscustomobject]@{Candidate=$c;Rendered=$r}
            while($Sync.Pending -and !$Sync.Stop){Start-Sleep -Milliseconds 120}
        }catch [IO.InvalidDataException]{$Sync.Sparse++}
        catch{$Sync.Failed++;Write-ArtCraftDiagnosticFailure Extract reference_auto_render_failed '-' $_}
        $Sync.Done++
    }
}
function RFA-Status($S){
    if(!$S){return ''}
    if(!$S.Total -and !$S.Paper){return '자동 참고판 후보를 찾는 중'}
    '자동 참고판 '+$S.Done+'/'+$S.Total+' · 생성 '+$S.Saved+' · 재사용 '+$S.Reused+$(if($S.Sparse){' · 본문 희박 '+$S.Sparse+'개 제외'})+$(if($S.Failed){' · 실패 '+$S.Failed})+$(if($S.Paper){' · 종이 배치 '+$S.Paper+'개 제외'})
}
function RFA-Close {
    $j=$script:rfaRun;$script:rfaRun=$null
    if(!$j){return}
    $j.Sync.Stop=$true;$j.Timer.Stop();$j.Timer.Dispose()
    if($j.Call -and $j.Call.IsCompleted){$j.Pipe.Dispose()}else{try{[void]$j.Pipe.BeginStop($null,$null)}catch{}}
}
function RFA-Tick {
    $j=$script:rfaRun
    if(!$j){return}
    $s=$j.Sync
    if(!(UR-Same $j.Run)){$s.Stop=$true}
    if($item=$s.Pending){
        try {
            if(!$s.Stop -and (UR-Same $j.Run)){
                if(RFA-LiveCard $j.Project $item.Candidate){$s.Reused++}
                else{$null=RFP-Store $j.Project $item.Candidate $item.Rendered -Automatic;$s.Saved++}
            }
        }catch{$s.Failed++;Write-ArtCraftDiagnosticFailure Extract reference_auto_save_failed $j.Run.DiagId $_}
        finally{$s.Pending=$null}
    }
    if(!$s.Stop){
        $label=RFA-Status $s
        UP-Set $j.Run Panel running $label
        if($script:stUi -and $script:stUi.ReferencePanel -and (DT-SameProject $script:stUi.Project)){
            RFP-Trace $script:stUi.ReferencePanel $label
        }
    }
    if(!$j.Call.IsCompleted){return}
    try{
        $null=$j.Pipe.EndInvoke($j.Call)
        if($j.Pipe.Streams.Error.Count){throw $j.Pipe.Streams.Error[0]}
    }catch{$s.Aborted=$true;$s.Note='자동 참고판 작업이 중단됐어요.'}
    if(!$s.Stop -and (UR-Same $j.Run)){
        $label=if($s.Note){$s.Note}elseif(!$s.Total -and !$s.Paper){'구울 참고판 후보가 없어요.'}else{RFA-Status $s}
        $state=if($s.Aborted){'failed'}elseif(!$s.Total){'skipped'}elseif($s.Failed -or $s.Sparse -or $s.Paper){'partial'}else{'ok'}
        UP-Set $j.Run Panel $state $label
        if($script:stUi -and $script:stUi.ReferencePanel -and (DT-SameProject $script:stUi.Project)){
            RFP-Refresh $script:stUi
            RFP-Trace $script:stUi.ReferencePanel $label
        }
        Write-ArtCraftDiagnostic Extract reference_panels_finished $j.Run.DiagId -Number ([int]$s.Saved) -Total ([int]$s.Total)
    }
    RFA-Close
}
function RFA-Request($Run){
    if(!$Run -or !(UR-Same $Run)){return}
    if($Run.PSObject.Properties['CadPanelStarted']){return}
    $Run|Add-Member NoteProperty CadPanelStarted $true
    if(!$Run.PSObject.Properties['CadAiIndex'] -or !$Run.CadAiIndex){
        UP-Set $Run Panel skipped '등록 도면이 없어요.';return
    }
    if($script:rfaRun){RFA-Close}
    $cli=try{Get-ArtCraftProjectDrawingCli}catch{''}
    if(!$cli -or ![IO.File]::Exists($cli)){
        UP-Set $Run Panel failed 'CADCraft CLI가 없어 참고판을 구울 수 없어요.';return
    }
    $pipe=[PowerShell]::Create()
    $sync=[hashtable]::Synchronized(@{Stop=$false;Note='';Aborted=$false;Pending=$null;Done=0;Total=0;Saved=0;Failed=0;Reused=0;Paper=0;Sparse=0})
    try{
        $worker={param($Main,$Project,$Index,$Sync,$Cli);$ErrorActionPreference='Stop';. $Main -CoreOnly;RFA-Worker $Project $Index $Sync $Cli}
        [void]$pipe.AddScript($worker.ToString()).AddArgument($script:scriptFile).AddArgument($script:managedProject).AddArgument($Run.CadAiIndex).AddArgument($sync).AddArgument($cli)
        $tm=[Windows.Forms.Timer]::new();$tm.Interval=300;$tm.Add_Tick({RFA-Tick})
        $script:rfaRun=[pscustomobject]@{Run=$Run;Project=$script:managedProject;Sync=$sync;Pipe=$pipe;Call=$pipe.BeginInvoke();Timer=$tm}
        UP-Set $Run Panel running '자동 참고판 준비 중'
        $tm.Start()
    }catch{
        $pipe.Dispose()
        if($tm){$tm.Dispose()}
        $script:rfaRun=$null
        UP-Set $Run Panel failed '자동 참고판을 시작하지 못했어요.'
    }
}
