#Requires -Version 5.1
# Public currency reference only. Never use credentials, project data or the query amount.
function AFX-Path {
    $localData=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if($localData){Join-Path $localData 'GongsaReview\fx-usd-krw.json'}
}
function AFX-Day([datetime]$Utc=[DateTime]::UtcNow){
    $Utc.ToUniversalTime().AddHours(9).ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
}
function AFX-TestDate([string]$Text){
    $d=[DateTime]::MinValue
    $Text -cmatch '^\d{4}-\d{2}-\d{2}$' -and [DateTime]::TryParseExact($Text,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$d)
}
function AFX-RateRow($Row,[string]$Today){
    if(!$Row -or $Row.base -cne 'USD' -or $Row.quote -cne 'KRW' -or !(AFX-TestDate $Row.date) -or [string]$Row.date -cgt $Today){return}
    if($Row.rate -isnot [ValueType] -or $Row.rate -is [bool]){return}
    try{$rate=[decimal]$Row.rate}catch{return}
    if($rate -lt 1d -or $rate -gt 100000d){return}
    [pscustomobject]@{base='USD';quote='KRW';date=[string]$Row.date;rate=$rate}
}
function AFX-Read([string]$Path=(AFX-Path)){
    if(!$Path){return}
    try{
        $file=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($file.PSIsContainer -or $file.Length -gt 4096 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){return}
        $s=[IO.FileStream]::new($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try{
            if($s.Length -gt 4096){return}
            $rd=[IO.StreamReader]::new($s,[Text.UTF8Encoding]::new($false,$true))
            try{$record=ConvertFrom-Json -InputObject ($rd.ReadToEnd()) -ErrorAction Stop}finally{$rd.Dispose()}
        }finally{$s.Dispose()}
        if($record.schema -cne 'artcraft.fx.v1' -or !(AFX-TestDate $record.attempt)){return}
        [pscustomobject]@{attempt=[string]$record.attempt;latest=(AFX-RateRow $record.latest (AFX-Day))}
    }catch{}
}
function AFX-Save([string]$Path,[string]$Attempt,$Latest){
    $tmp=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    $bak=$tmp+'.bak'
    try{
        $json=[ordered]@{schema='artcraft.fx.v1';attempt=$Attempt;latest=$Latest}|ConvertTo-Json -Depth 4 -Compress
        [IO.File]::WriteAllText($tmp,$json,[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,$bak)}
        else{[IO.File]::Move($tmp,$Path)}
    }finally{
        foreach($f in $tmp,$bak){if([IO.File]::Exists($f)){[IO.File]::Delete($f)}}
    }
}
function AFX-Request {
    $q=[Net.HttpWebRequest][Net.WebRequest]::Create('https://api.frankfurter.dev/v2/rate/usd/krw')
    $q.Method='GET';$q.Accept='application/json';$q.AllowAutoRedirect=$false
    $q.UseDefaultCredentials=$false;$q.Timeout=6000;$q.ReadWriteTimeout=4500
    $q.MaximumResponseHeadersLength=16
    $watch=[Diagnostics.Stopwatch]::StartNew()
    try{
        $resp=$q.GetResponse()
        try{
            if([int]$resp.StatusCode -ne 200 -or $resp.ContentLength -gt 4096){return}
            $s=$resp.GetResponseStream()
            try{
                $b=[byte[]]::new(4097);$n=0
                while($n -lt $b.Length){
                    if($watch.ElapsedMilliseconds -gt 9500){return}
                    $got=$s.Read($b,$n,$b.Length-$n)
                    if(!$got){break}
                    $n+=$got
                }
                if($n -gt 4096){return}
                ConvertFrom-Json -InputObject ([Text.UTF8Encoding]::new($false,$true).GetString($b,0,$n)) -ErrorAction Stop
            }finally{$s.Dispose()}
        }finally{$resp.Dispose()}
    }finally{$q.Abort()}
}
function AFX-Refresh([string]$Path=(AFX-Path),[datetime]$Utc=[DateTime]::UtcNow,[scriptblock]$Fetch={AFX-Request}){
    if(!$Path){return 'no_cache'}
    $day=AFX-Day $Utc
    $held=$null
    try{
        $dir=Split-Path -Parent $Path
        [void][IO.Directory]::CreateDirectory($dir)
        if((Get-Item -LiteralPath $dir -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint){return 'no_cache'}
        # Claim the day before networking; concurrent runs and failures cannot duplicate it.
        $held=[IO.FileStream]::new($Path+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $old=AFX-Read $Path
        if($old -and $old.attempt -cge $day){return 'already'}
        AFX-Save $Path $day $old.latest
        $row=AFX-RateRow (& $Fetch) $day
        if(!$row -or ($old.latest -and $row.date -clt $old.latest.date)){return 'kept'}
        AFX-Save $Path $day $row
        'updated'
    }catch{'kept'}finally{if($held){$held.Dispose()}}
}
function AFX-Suffix([decimal]$Usd,$Rate=(AFX-Read).latest){
    if(!$Rate -or $Usd -lt 0d){return ''}
    $won=[Math]::Round($Usd*[decimal]$Rate.rate,0,[MidpointRounding]::AwayFromZero)
    ' (약 '+$won.ToString('#,0',[Globalization.CultureInfo]::GetCultureInfo('ko-KR'))+'원)'
}
function AFX-Note($Rate=(AFX-Read).latest){
    if($Rate){'Frankfurter 기준환율 '+$Rate.date+' · 카드 청구 환율과 다를 수 있음'}
    else{'원화 환율 미확인 · USD로 표시'}
}
function AFX-Stop {
    if($script:afxTimer){$script:afxTimer.Stop();$script:afxTimer.Dispose();$script:afxTimer=$null}
    $job=$script:afxJob;$script:afxJob=$null
    if($job){
        if($job.Handle.IsCompleted){$job.Pipe.Dispose()}
        else{try{[void]$job.Pipe.BeginStop($null,$null)}catch{}}
    }
}
function AFX-Tick {
    $timer=$script:afxTimer
    if(!$timer){return}
    $job=$script:afxJob
    if($job){
        if(!$job.Handle.IsCompleted){return}
        $script:afxJob=$null;$timer.Interval=1800000
        try{$null=$job.Pipe.EndInvoke($job.Handle)}catch{}
        finally{$job.Pipe.Dispose()}
        try{if($script:ic){IC-Quote}}catch{}
        try{
            if($script:afxCostStack -and !$script:afxCostStack.IsDisposed){
                MAC-RefreshFxCostOverview $script:afxCostStack.Tag.CostOverview
                MAC-Reflow $script:afxCostStack
            }
        }catch{}
        return
    }
    $path=AFX-Path
    if(!$path -or (AFX-Read $path).attempt -cge (AFX-Day)){return}
    $pipe=[PowerShell]::Create()
    try{
        [void]$pipe.AddScript({
            param($module,$path)
            $ErrorActionPreference='Stop'
            . $module
            AFX-Refresh $path
        }.ToString()).AddArgument((Join-Path $script:appDir 'ArtCraftFx.ps1')).AddArgument($path)
        $script:afxJob=[pscustomobject]@{Pipe=$pipe;Handle=$pipe.BeginInvoke()}
        $timer.Interval=250
    }catch{$pipe.Dispose()}
}
function AFX-Start {
    if($script:afxTimer){return}
    $script:afxTimer=[Windows.Forms.Timer]::new()
    $script:afxTimer.Interval=1800000
    $script:afxTimer.Add_Tick({AFX-Tick})
    AFX-Tick
    $script:afxTimer.Start()
}
