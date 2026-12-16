#Requires -Version 5.1
# Aggregate numbers only; never record projects, keys, prompts, filenames or page contents.
function RCE-Model([string]$Route,[string]$Name) {
    if($Name -cnotmatch '^[a-z0-9][a-z0-9._-]{0,95}$' -or !(Get-ArtCraftApiRates $Name)){return $false}
    switch -CaseSensitive ($Route){
        'ApiKey' {$Name -clike 'gpt-*'}
        'Gemini' {$Name -clike 'gemini-*'}
        'Claude' {$Name -clike 'claude-*'}
        default {$false}
    }
}
function RCE-RateKey([string]$Model){
    $r=Get-ArtCraftApiRates $Model
    if(!$r){return}
    $num=[Globalization.CultureInfo]::InvariantCulture
    (@(foreach($k in 'Input','Read','Write30','Write12','Write5m','Write1h','Output'){([decimal]$r[$k]).ToString('G29',$num)}) -join ':')
}
function RCE-ReviewShape($Sources,[string]$Stage){
    $cad=0;$draw=0;$other=0;$size=0d
    foreach($s in @($Sources|Where-Object {$_})){
        $ext=[IO.Path]::GetExtension([string]$s.name).ToLowerInvariant()
        $n=0L;$b=0L
        [void][long]::TryParse([string]$s.pdfPages,[ref]$n)
        [void][long]::TryParse([string]$s.bytes,[ref]$b)
        if($ext -in '.dwg','.dxf' -or $s.kind -ceq 'drawing'){
            $cad++;$size+=[Math]::Min(40d,8d+[Math]::Ceiling([Math]::Max(0L,$b)/1048576d))
        }elseif($ext -ceq '.pdf'){
            $n=if($n -gt 0){$n}else{[long][Math]::Min(500d,[Math]::Max(8d,[Math]::Ceiling([Math]::Max(0L,$b)/131072d)))}
            if($s.role -in '도면','도면 PDF','PDF 도면','CAD 도면'){$draw++;$size+=$n*1.25d}else{$other++;$size+=$n}
        }else{$other++;$size+=[Math]::Min(100d,[Math]::Max(4d,[Math]::Ceiling([Math]::Max(0L,$b)/262144d)))}
    }
    if(!($cad+$draw+$other)){return}
    $phase=switch -Regex ($Stage){'전' {'pre';break};'중' {'during';break};'후' {'post';break};default {'general'}}
    $tier=[Math]::Min(12,[Math]::Floor([Math]::Log([Math]::Max(1d,$size),3d)))
    'v1-'+$phase+'-'+[int]($cad -gt 0)+[int]($draw -gt 0)+[int]($other -gt 0)+'-'+$tier.ToString([Globalization.CultureInfo]::InvariantCulture)
}
function RCE-Init([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_api_review_calibration_v1 (
  id TEXT NOT NULL, provider TEXT NOT NULL, task TEXT NOT NULL,
  model TEXT NOT NULL, observed_model TEXT NOT NULL, prices TEXT NOT NULL, shape TEXT NOT NULL,
  calls INTEGER NOT NULL CHECK(calls>0), pages INTEGER NOT NULL CHECK(pages>=0),
  in_tokens INTEGER NOT NULL, read_tokens INTEGER NOT NULL, write_tokens INTEGER NOT NULL, out_tokens INTEGER NOT NULL,
  usd REAL NOT NULL CHECK(usd>0), done_utc TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY(id,provider,task,model,observed_model,shape)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS ac_api_review_calibration_scope
 ON ac_api_review_calibration_v1(provider,task,model,shape,prices,done_utc DESC);
'@
}
function RCE-Observed([string]$Requested,[string]$Observed){
    if($Observed -cnotmatch '^[a-z0-9][a-z0-9._-]{0,95}$'){return $false}
    ($Observed -ceq $Requested -or ($Requested -cnotmatch '-\d{4}-\d{2}-\d{2}$' -and $Observed -cmatch ('^'+[regex]::Escape($Requested)+'-\d{4}-\d{2}-\d{2}$')))
}
function RCE-Meter($Reply,[string]$Payload,[string]$Task,[string]$Role){
    $row=Measure-ArtCraftApiReply $Reply $Payload
    if(!$row.Missing -and $Task -cin 'review','pdf'){
        $row.Requested=[string]((ConvertFrom-Json -InputObject $Payload).model)
        $row.Task=$Task;$row.Role=$Role;$row.Observed=[string]$Reply.model
        $row.Complete=([string]$Reply.status -ceq 'completed')
    }
    $row
}
function RCE-LearnRows([string]$Provider,$Run,$Rows,[bool]$ReviewComplete,$Visual){
    if($Provider -cnotin 'ApiKey','Gemini','Claude' -or !$Run -or !$Run.Packet -or !$Rows.Count -or @($Rows|Where-Object {$_.Missing}).Count){return}
    $reviews=@($Rows|Where-Object {$_.Task -ceq 'review'})
    $pdf=@($Rows|Where-Object {$_.Task -ceq 'pdf'})
    $shape=RCE-ReviewShape $Run.Packet.Sources ([string]$Run.ReviewStage)
    $groups=@()
    if($ReviewComplete -and !$Run.Resume -and $shape -and $reviews.Count -and !@($reviews|Where-Object {$_.Advanced}).Count){$groups+=@{Task='review';Shape=$shape;Rows=$reviews;Pages=0;Model=[string]$Run.Model}}
    if($Visual -and !$Visual.Problem -and !$Visual.TransportStopped -and !$Visual.Failed -and $Visual.Sent -eq $pdf.Count -and $pdf.Count){
        foreach($g in ($pdf|Group-Object -Property Role,Requested)){
            if($g.Group[0].Role -cnotin 'drawing','document'){continue}
            $groups+=@{Task='pdf';Shape=[string]$g.Group[0].Role;Rows=@($g.Group);Pages=$g.Count;Model=[string]$g.Group[0].Requested}
        }
    }
    foreach($g in $groups){
        $observed=[string]$g.Rows[0].Observed
        if(!(RCE-Model $Provider $g.Model) -or !(RCE-Observed $g.Model $observed)){continue}
        $bad=@($g.Rows|Where-Object {!$_.Complete -or $_.Observed -cne $observed -or $_.Requested -cne $g.Model -or $_.InputTokens -le 0 -or $_.Usd -le 0d})
        if($bad.Count){continue}
        $s=[ordered]@{Provider=$Provider;Task=$g.Task;Model=$g.Model;Observed=$observed;Prices=(RCE-RateKey $g.Model);Shape=$g.Shape;Calls=$g.Rows.Count;Pages=$g.Pages;In=0L;Read=0L;Write=0L;Out=0L;Usd=0d}
        foreach($row in $g.Rows){
            $s.In+=[long]$row.InputTokens;$s.Read+=[long]$row.CacheReadTokens;$s.Write+=[long]$row.CacheWriteTokens;$s.Out+=[long]$row.OutputTokens;$s.Usd+=[decimal]$row.Usd
        }
        [pscustomobject]$s
    }
}
function RCE-Record([string]$Id,[string]$Provider,$Run,$Rows,[bool]$ReviewComplete,$Visual){
    if($Id -cnotmatch '^[a-f0-9]{32}$'){return}
    $items=@(RCE-LearnRows $Provider $Run $Rows $ReviewComplete $Visual)
    if(!$items.Count){return}
    $db=AD-GlobalDb
    RCE-Init $db
    $sql=[Collections.Generic.List[string]]::new();$sql.Add('BEGIN IMMEDIATE;')
    foreach($x in $items){
        $s=@(foreach($a in $Id,$x.Provider,$x.Task,$x.Model,$x.Observed,$x.Prices,$x.Shape){AD-Literal $a}) -join ','
        $d=$x.Usd.ToString('G29',[Globalization.CultureInfo]::InvariantCulture)
        $sql.Add("INSERT OR IGNORE INTO ac_api_review_calibration_v1 VALUES($s,$($x.Calls),$($x.Pages),$($x.In),$($x.Read),$($x.Write),$($x.Out),$d,CURRENT_TIMESTAMP);")
    }
    $sql.Add("DELETE FROM ac_api_review_calibration_v1 WHERE done_utc < datetime('now','-180 days');")
    $sql.Add('COMMIT;')
    AD-Exec $db ($sql -join [Environment]::NewLine)
}
function RCE-NumericRange($Rows,[string]$Task){
    $values=@(foreach($x in $Rows){
        try{
            $usd=[decimal]$x.usd
            if($usd -gt 0d -and $Task -ceq 'pdf' -and $x.pages -gt 0){$usd/[decimal]$x.pages}
            elseif($usd -gt 0d -and $Task -ceq 'review'){$usd}
        }catch{}
    })
    if($values.Count -lt 6){return}
    $v=@($values|Sort-Object)
    $n=$v.Count
    $i=[int][Math]::Floor(($n-1)/2d)
    $mid=if($n%2){$v[$i]}else{($v[$i]+$v[$i+1])/2d}
    $upper=$v[([int][Math]::Ceiling($n*0.8d)-1)]
    [pscustomobject]@{Typical=[decimal]$mid;Upper=[decimal]$upper;Samples=$n}
}
function RCE-Range([string]$Provider,[string]$Model,[string]$Task,[string]$Shape){
    if(!(RCE-Model $Provider $Model) -or $Task -cnotin 'review','pdf' -or !$Shape){return}
    try{
        $db=AD-GlobalDb
        if(![IO.File]::Exists($db)){return}
        $filter="provider=$(AD-Literal $Provider) AND model=$(AD-Literal $Model) AND prices=$(AD-Literal (RCE-RateKey $Model)) AND task=$(AD-Literal $Task) AND shape=$(AD-Literal $Shape) AND done_utc>=datetime('now','-90 days')"
        $rows=@(AD-Query $db (".timeout 200"+[Environment]::NewLine+"SELECT usd,pages FROM ac_api_review_calibration_v1 WHERE $filter AND observed_model=(SELECT observed_model FROM ac_api_review_calibration_v1 WHERE $filter ORDER BY done_utc DESC,id DESC LIMIT 1) ORDER BY done_utc DESC,id DESC LIMIT 60;") -ReadOnly)
        RCE-NumericRange $rows $Task
    }catch{} # An absent or busy statistics table never blocks a quote.
}
function RCE-ReviewQuote([string]$Provider,[string]$Model,$Sources,[string]$Stage,[bool]$Resume=$false){
    $base=Get-ArtCraftInitialReviewEstimate $Model $Sources -SectionReview
    $range=if(!$Resume){RCE-Range $Provider $Model 'review' (RCE-ReviewShape $Sources $Stage)}
    if(!$range){return $base}
    [pscustomobject]@{Usd=(ACQ-Round $range.Typical);Raw=$range.Typical;Upper=(ACQ-Round $range.Upper);UpperRaw=$range.Upper;Samples=$range.Samples;Scope='measured-review'}
}
function RCE-PdfQuote([string]$Provider,$Pages,[decimal]$Fallback){
    if(!$Pages.Count){return}
    $low=0d;$high=0d;$samples=[int]::MaxValue
    foreach($g in ($Pages|Group-Object -Property Role,Model)){
        $row=$g.Group[0]
        $role=if($row.Role -ceq '도면 PDF'){'drawing'}else{'document'}
        $hit=RCE-Range $Provider ([string]$row.Model) 'pdf' $role
        if(!$hit){return (ACQ-ScaleForecast ([pscustomobject]@{Raw=$Fallback;Samples=0}))}
        $low+=$hit.Typical*$g.Count;$high+=$hit.Upper*$g.Count
        $samples=[Math]::Min($samples,$hit.Samples)
    }
    ACQ-ScaleForecast ([pscustomobject]@{Raw=$low;UpperRaw=$high;Samples=$samples;Scope='measured-pdf'})
}
