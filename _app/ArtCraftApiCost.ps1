#Requires -Version 5.1
# 2026-12-11 published USD rates, per million tokens, Standard.
function Get-ArtCraftApiRates([string]$Model){
    $base=$Model -replace '-\d{4}-\d{2}-\d{2}$',''
    switch -CaseSensitive ($base){
        'gemini-4-neon' { @{Input=3d;Read=0.15d;Write30=3d;Write12=3d;Output=15d} }
        'gemini-4-carbon' { @{Input=4d;Read=0.2d;Write30=4d;Write12=4d;Output=20d} }
        'claude-opus-5-5' { @{Input=4d;Read=0.2d;Write5m=5d;Write1h=8d;Output=20d} }
        'claude-sonnet-5-5' { @{Input=2d;Read=0.1d;Write5m=2.5d;Write1h=4d;Output=10d} }
        'gpt-6.3-astra' { @{Input=8d;Read=0.40d;Write30=10d;Write12=20d;Output=40d} }
        'gpt-6.2-astra' { @{Input=8d;Read=0.40d;Write30=10d;Write12=20d;Output=40d} }
        'gpt-6.2-sol'  { @{Input=2d;Read=0.10d;Write30=2.50d;Write12=5d;Output=10d} }
        'gpt-6.1-terra'{ @{Input=1d;Read=0.05d;Write30=1.25d;Write12=2.50d;Output=5d} }
        'gpt-6-luna'   { @{Input=0.10d;Read=0.01d;Write30=0.125d;Write12=0.25d;Output=0.50d} }
    }
}
function Read-ArtCraftTokenCount($Value,[switch]$Optional){
    if($null -eq $Value -and $Optional){return 0L}
    $n=0L
    if($null -eq $Value -or ![long]::TryParse([string]$Value,[ref]$n) -or $n -lt 0 -or $n -gt 20000000){throw 'USAGE_TOKEN_COUNT_INVALID'}
    $n
}
function Measure-ArtCraftApiReply($Reply,[string]$RequestBody){
    $score=[ordered]@{Usd=0d;Missing=1}
    try{
        $packet=$RequestBody|ConvertFrom-Json -ErrorAction Stop
        $rate=Get-ArtCraftApiRates ([string]$Reply.model)
        if(!$rate){return $score}
        $tier=[string]$Reply.service_tier
        $fast=($tier -cin 'fast','priority')
        $score.Advanced=[bool]($packet.reasoning.effort -or $packet.service_tier -cin 'fast','priority' -or $fast)
        if($tier -cnotin '','default','standard','fast','priority'){return $score}
        if(!$tier -and $packet.service_tier -cin 'fast','priority'){return $score}
        if($fast -and ([string]$Reply.model -cnotmatch '^(gpt-|claude-opus-5-5(?:-|$))')){return $score}
        $rateFactor=if($fast){2d}else{1d}
        if(!$Reply.usage){return $score}
        $u=$Reply.usage
        $in=Read-ArtCraftTokenCount $u.input_tokens
        $out=Read-ArtCraftTokenCount $u.output_tokens
        $score.InputTokens=$in;$score.OutputTokens=$out
        $det=$u.input_tokens_details
        if(!$det -or $null -eq $det.cached_tokens){return $score}
        $read=Read-ArtCraftTokenCount $det.cached_tokens
        if($null -eq $det.cache_write_tokens -and ($packet.prompt_cache_options -or $det.cache_write_tokens_details)){return $score}
        $write=Read-ArtCraftTokenCount $det.cache_write_tokens -Optional
        $score.CacheReadTokens=$read;$score.CacheWriteTokens=$write
        if($Reply.model -like 'claude-*'){
            $short=Read-ArtCraftTokenCount $det.write5m -Optional
            $long=Read-ArtCraftTokenCount $det.write1h -Optional
            if($short+$long -ne $write -or $read+$write -gt $in){return $score}
            $score.Usd=(($in-$read-$write)*$rate.Input+$read*$rate.Read+$short*$rate.Write5m+$long*$rate.Write1h+$out*$rate.Output)*$rateFactor/1000000d
            $score.Missing=0
            return $score
        }
        $split=$det.cache_write_tokens_details
        $w30=0L;$w12=0L
        if($split){
            $w30=Read-ArtCraftTokenCount $split.ttl_30m_tokens
            $w12=Read-ArtCraftTokenCount $split.ttl_12h_tokens
            if(($w30+$w12) -ne $write){return $score}
        }elseif($write){
            if($packet.prompt_cache_options.ttl -eq '12h'){return $score}
            $w30=$write
        }
        if($read+$write -gt $in){return $score}
        $inRate=1d;$outRate=1d
        if($in -gt 272000 -and $Reply.model -like 'gpt-*'){$inRate=2d;$outRate=1.5d}
        $score.Usd=((($in-$read-$write)*$rate.Input+$read*$rate.Read+$w30*$rate.Write30+$w12*$rate.Write12)*$inRate+$out*$rate.Output*$outRate)*$rateFactor/1000000d
        $score.Missing=0
    }catch{}
    $score
}
function Write-ArtCraftApiCost([string]$ChatRoot,[string]$Id,$Rows,[bool]$Sample=$false){
    if($Id -cnotmatch '^[a-f0-9]{32}$' -or !$ChatRoot){throw 'INVALID_COST_DESTINATION'}
    if(!$Rows -or !$Rows.Count){return}
    AP-EnsureDir $ChatRoot
    $dir=Join-Path $ChatRoot 'API사용액'
    AP-EnsureDir $dir
    $usd=0d;$missing=0
    foreach($row in $Rows){$usd+=[decimal]$row.Usd;$missing+=[int]$row.Missing}
    $p=Join-Path $dir ($Id+'.json')
    $record=[ordered]@{Schema='artcraft-api-cost-1';Usd=$usd.ToString([Globalization.CultureInfo]::InvariantCulture);Missing=$missing;Calls=$Rows.Count}
    if($Sample -and !$missing -and !@($Rows|Where-Object {$_.Advanced}).Count){
        $inSum=0L;$outSum=0L
        foreach($row in $Rows){$inSum+=[long]$row.InputTokens;$outSum+=[long]$row.OutputTokens}
        if($inSum -gt 0){$record.ChatInput=$inSum;$record.ChatOutput=$outSum}
    }
    $present=if(Get-Command AD-Exists -ErrorAction SilentlyContinue){AD-Exists $p}else{[IO.File]::Exists($p)}
    if($present){
        $old=AP-Read $p 4096
        if(!$old -or $old.Schema -cne $record.Schema -or $old.Usd -cne $record.Usd -or $old.Missing -ne $missing -or $old.Calls -ne $Rows.Count){throw 'API_COST_RECORD_COLLISION'}
        return
    }
    AP-Write $p $record -CreateOnly
}
function Read-ArtCraftApiCost([string]$ChatRoot){
    $sum=[ordered]@{Usd=0d;Missing=0;Calls=0;Chat=@{N=0;Calls=0L;Input=0d;Output=0d}}
    if(!$ChatRoot){return $sum}
    $scope=if(Get-Command AD-ChatScope -ErrorAction SilentlyContinue){AD-ChatScope $ChatRoot}
    $records=if($scope){@(AD-ListRecords $scope 'api_cost')}
    elseif([IO.Directory]::Exists($ChatRoot)){
        AP-AssertPlain $ChatRoot
        $dir=Join-Path $ChatRoot 'API사용액'
        if([IO.Directory]::Exists($dir)){
            AP-AssertPlain $dir
            @(Get-ChildItem -LiteralPath $dir -File -Filter '*.json'|Where-Object BaseName -cmatch '^[a-f0-9]{32}$')
        }
    }
    foreach($f in @($records|Where-Object {$_})){
        try{
            $r=if($scope){ConvertFrom-Json -InputObject ([string]$f.body)}else{AP-Read $f.FullName 4096}
            $val=0d
            if(!$r -or $r.Schema -cne 'artcraft-api-cost-1' -or ![decimal]::TryParse([string]$r.Usd,[Globalization.NumberStyles]::Number,[Globalization.CultureInfo]::InvariantCulture,[ref]$val) -or $val -lt 0){throw 'INVALID_STORED_COST'}
            $calls=Read-ArtCraftTokenCount $r.Calls
            $missing=Read-ArtCraftTokenCount $r.Missing
            if($calls -lt 1 -or $missing -gt $calls){throw 'INVALID_STORED_CALLS'}
            $sum.Usd+=$val;$sum.Calls+=$calls;$sum.Missing+=$missing
            if(!$missing -and $calls -le 100 -and $null -ne $r.ChatInput -and $null -ne $r.ChatOutput){
                try{
                    $ins=Read-ArtCraftTokenCount $r.ChatInput
                    $outs=Read-ArtCraftTokenCount $r.ChatOutput
                    if($ins){$sum.Chat.N++;$sum.Chat.Calls+=$calls;$sum.Chat.Input+=$ins;$sum.Chat.Output+=$outs}
                }catch{} # Optional calibration never invalidates the original monetary total.
            }
        }catch{$sum.Missing++}
    }
    $sum
}
