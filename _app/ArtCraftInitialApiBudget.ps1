#Requires -Version 5.1
# Offline budget planner only. This module does not send or authorize requests.
function New-ArtCraftInitialApiBudget([string]$Model,[string]$Tier='standard',[string]$Ttl='12h',[string]$SourceManifestSha,$Calls){
    if($Tier -cne 'standard' -or !(Test-ArtCraftCacheModel $Model) -or $SourceManifestSha -cnotmatch '^[a-f0-9]{64}$' -or $Ttl -cnotin 'none','30m','12h'){throw 'UNVERIFIED_BUDGET_CONFIGURATION'}
    $rate=Get-ArtCraftApiRates $Model
    if(!$rate){throw 'UNVERIFIED_BUDGET_RATE'}
    $items=@($Calls)
    if($items.Count -lt 1 -or $items.Count -gt 100 -or $null -eq $items[0]){throw 'UNVERIFIED_CALL_COUNT'}
    $rows=New-Object 'System.Collections.Generic.List[object]'
    $total=0d
    foreach($item in $items){
        $in=Read-ArtCraftTokenCount $item.MaxInputTokens
        $out=Read-ArtCraftTokenCount $item.MaxOutputTokens
        if(!$in -or !$out){throw 'UNVERIFIED_TOKEN_BOUND'}
        # Paid server-side tools are excluded until there is a verified cost and a hard call cap.
        if($item.ToolMode -cne 'local-only'){throw 'UNVERIFIED_TOOL_BOUND'}
        $inputPrice=switch -CaseSensitive ($Ttl){'12h'{$rate.Write12};'30m'{$rate.Write30};default{$rate.Input}}
        $inFactor=1d;$outFactor=1d
        if($in -gt 272000L){$inFactor=2d;$outFactor=1.5d}
        $bound=((([decimal]$in*$inputPrice*$inFactor)+([decimal]$out*$rate.Output*$outFactor))/1000000d)
        $total+=$bound
        $rows.Add([ordered]@{maxInputTokens=$in;maxOutputTokens=$out;toolMode='local-only';boundUsd=$bound})
    }
    $spec=[ordered]@{schema='artcraft.api-initial-budget.v1';model=$Model;tier=$Tier;ttl=$Ttl;sourceManifestSha=$SourceManifestSha;calls=$rows.ToArray();unroundedUsd=$total}
    $bytes=[Text.Encoding]::UTF8.GetBytes(($spec|ConvertTo-Json -Depth 8 -Compress))
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$fingerprint=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    [pscustomobject]@{Fingerprint=$fingerprint;Specification=$spec;DisplayUsd=([Math]::Ceiling($total*100d)/100d)}
}
function Test-ArtCraftInitialApiNextCall($Plan,[string]$ApprovedFingerprint,[decimal]$ApprovedUsd,[int]$CallIndex,[decimal]$SpentAndReservedUsd){
    if($null -eq $Plan -or $ApprovedFingerprint -cne [string]$Plan.Fingerprint){return $false}
    if($ApprovedUsd -lt $Plan.DisplayUsd -or $CallIndex -lt 0 -or $CallIndex -ge $Plan.Specification.calls.Count -or $SpentAndReservedUsd -lt 0d){return $false}
    [bool](($SpentAndReservedUsd+[decimal]$Plan.Specification.calls[$CallIndex].boundUsd) -le $ApprovedUsd)
}

function Get-ArtCraftInitialReviewEstimate([string]$Model,$Sources,[switch]$SectionReview){
    $r=Get-ArtCraftApiRates $Model
    if(!$r){throw '예상 요금을 확인할 수 없는 모델입니다.'}
    # Scenario estimate only: no scan add-on, no assumed cache savings, no dispatch limits.
    # PDF bytes are a fallback when page metadata is unavailable, not billable tokens.
    $units=0d
    $material=0d
    foreach($s in @($Sources|Where-Object {$_})){
        $ext=[IO.Path]::GetExtension([string]$s.name).ToLowerInvariant()
        $bytes=0L;$pages=0L
        if(![long]::TryParse([string]$s.bytes,[ref]$bytes) -or $bytes -lt 0){$bytes=0L}
        if(![long]::TryParse([string]$s.pdfPages,[ref]$pages) -or $pages -lt 0){$pages=0L}
        if($ext -ceq '.pdf'){
            if(!$pages){$pages=[long][Math]::Min(500d,[Math]::Max(8d,[Math]::Ceiling($bytes/131072d)))}
            $isDrawing=($s.kind -ceq 'drawing' -or [string]$s.role -in @('도면','도면 PDF','PDF 도면','CAD 도면'))
            $units+=$pages
            $material+=$pages*$(if($isDrawing){800d}else{500d})
        }elseif($s.kind -ceq 'drawing' -or $ext -in '.dwg','.dxf'){
            $weight=[Math]::Min(40d,8d+[Math]::Ceiling($bytes/1048576d))
            $units+=$weight
            $material+=$weight*800d
        }elseif($ext -in '.txt','.md','.csv','.json'){
            $weight=[Math]::Max(1d,[Math]::Ceiling($bytes/8192d))
            $units+=$weight
            $material+=[Math]::Min(18000d,[Math]::Max(500d,[Math]::Ceiling($bytes/3d)))
        }else{
            $weight=[Math]::Min(100d,[Math]::Max(4d,[Math]::Ceiling($bytes/262144d)))
            $units+=$weight
            $material+=$weight*800d
        }
    }
    # Illustrative workload only; these round/token quantities do not constrain dispatch.
    $n=[int](3d+[Math]::Ceiling([Math]::Log([Math]::Max(1d,$units),2d)))
    $first=10000d+$(if($SectionReview){4000d}else{0d})+[Math]::Min(135000d,$material)
    $growth=[Math]::Min(22000d,3500d+250d*$units)
    $outScenario=if($SectionReview){10000d}else{6000d}
    # Allow additional billed reasoning output for Gemini and Claude in this scenario.
    if($Model -match '^(gemini|claude)-'){$outScenario+=8000d}
    $cachePrice=if(Test-ArtCraftCacheModel $Model){[decimal][Math]::Max($r.Input,$r.Write12)}else{[decimal]$r.Input}
    $total=0d
    for($i=0;$i -lt $n;$i++){
        $inTok=[decimal]($first+$growth*$i)
        $inFactor=if($inTok -gt 272000 -and $Model -like 'gpt-*'){2d}else{1d}
        $outFactor=if($inTok -gt 272000 -and $Model -like 'gpt-*'){1.5d}else{1d}
        # Price the first request at the more expensive cache-write rate;
        # count subsequent request input at ordinary uncached rates.
        $price=if($i -eq 0){$cachePrice}else{$r.Input}
        $total+=(($inTok*$price*$inFactor)+$outScenario*$r.Output*$outFactor)/1000000d
    }
    [pscustomobject]@{Usd=[Math]::Ceiling($total*100d)/100d;Raw=$total;Rounds=$n;OutputPerRound=$outScenario;Scope='estimate-workload-no-cache-savings'}
}

function ACQ-Round([decimal]$Usd){[Math]::Ceiling($Usd*100d)/100d}
# Product-level forecast adjustment only. Never use for token rates, actual usage, or approval bounds.
function ACQ-ForecastValue([decimal]$Usd){$Usd/3d}
function ACQ-ScaleForecast($Estimate,[decimal]$TierFactor=1d){
    if(!$Estimate){return}
    $raw=ACQ-ForecastValue ($TierFactor*[decimal]$Estimate.Raw)
    $upper=if($null -ne $Estimate.UpperRaw){ACQ-ForecastValue ($TierFactor*[decimal]$Estimate.UpperRaw)}
        elseif($null -ne $Estimate.Upper){ACQ-ForecastValue ($TierFactor*[decimal]$Estimate.Upper)}
    [pscustomobject]@{Usd=(ACQ-Round $raw);Raw=$raw;Upper=$(if($null -ne $upper){ACQ-Round $upper});UpperRaw=$upper
        Samples=$Estimate.Samples;Rounds=$Estimate.Rounds;Scope=$Estimate.Scope;OutputPerRound=$Estimate.OutputPerRound}
}
function ACQ-ChatWork($Question,$Evidence,$Docs,$History,$Drawing,[int]$FileCount){
    # No file reads or network calls. Reserve one token per UTF-8 byte for visible excerpts.
    $size=0L
    foreach($part in @($Question,$Evidence)+@($History|Select-Object -Last 6|ForEach-Object {$_.Question;$_.Answer})){
        $size+=[Text.Encoding]::UTF8.GetByteCount([string]$part)
    }
    if($Docs.Records){$size+=[Text.Encoding]::UTF8.GetByteCount((ConvertTo-Json -InputObject $Docs.Records -Depth 12 -Compress))}
    $images=@($Docs.Images|Where-Object {$_}).Count+[int][bool]$Drawing
    $n=if($FileCount -or $images -or $Evidence){4+[int][Math]::Ceiling([Math]::Log(1+$FileCount,2))}else{1}
    @{First=12000d+$size+$images*48000d;Rounds=$n}
}
function ACQ-ChatEstimate($Model,$Work,[bool]$LongCache,[string]$ClaudeTtl=''){
    $r=Get-ArtCraftApiRates $Model
    if(!$r){return}
    $price=$r.Input
    if(Test-ArtCraftCacheModel $Model){$price=if($LongCache){$r.Write12}else{$r.Write30}}
    $native=($Model -like 'claude-*' -and $ClaudeTtl -cin '5m','1h')
    if($native){$price=if($ClaudeTtl -ceq '5m'){$r.Write5m}else{$r.Write1h}}
    $out=if($Model -match '^(gemini|claude)-'){16000d}else{8000d}
    # Index-first chat sends tool results incrementally, not a full project dump.
    if($Work.PastIn){
        $out=[Math]::Ceiling(($out+$Work.PastOut)/2d)
    }
    $total=0d
    for($i=0;$i -lt $Work.Rounds;$i++){
        $inTok=$Work.First+12000d*$i
        if($Work.PastIn){
            $inTok=[Math]::Max([decimal]$Work.First,[decimal](($inTok+$Work.PastIn)/2d))
        }
        $high=($Model -like 'gpt-*' -and $inTok -gt 272000)
        $inRate=if($native -or $i -eq 0){$price}else{$r.Input}
        $total+=($inTok*$inRate*$(if($high){2d}else{1d})+$out*$r.Output*$(if($high){1.5d}else{1d}))/1000000d
    }
    [pscustomobject]@{Usd=(ACQ-Round $total);Raw=$total;Rounds=$Work.Rounds}
}
function ACQ-Bind($Label){
    $Label.Name='ArtCraftEstimatedUsd'
    $fxSuffix=${function:AFX-Suffix}
    $normal=$Label.Font;$color=$Label.ForeColor
    $big=[Drawing.Font]::new($normal.FontFamily,[single]($normal.Size+4),[Drawing.FontStyle]::Bold)
    $Label.Add_Disposed({$big.Dispose()}.GetNewClosure())
    {
        param($Quote,$Prefix)
        $high=($Quote -and [decimal]$Quote.Usd -gt 10d)
        $Label.Font=if($high){$big}else{$normal}
        $Label.ForeColor=if($high){[Drawing.Color]::Red}else{$color}
        $Label.Text=if($Quote){$Prefix+' $'+$Quote.Usd.ToString('F2',[Globalization.CultureInfo]::InvariantCulture)+$(if($fxSuffix){& $fxSuffix $Quote.Usd})}else{'단가 미등록 · 요금 추정 불가'}
        if($Quote -and $null -ne $Quote.Upper){
            $upper=[decimal]$Quote.Upper
            $Label.Text+='  ·  상단 추정 $'+$upper.ToString('F2',[Globalization.CultureInfo]::InvariantCulture)+$(if($fxSuffix){& $fxSuffix $upper})
            if($upper -gt 10d){$Label.Font=$big;$Label.ForeColor=[Drawing.Color]::Red}
        }
        $Label.Tag=[bool]$Quote
    }.GetNewClosure()
}
function ACQ-Consent($Owner,$Title,$Text,$Total,$Extra=$null,$CombinedQuote=$null,$ExtraQuote=$null){
    $dialog=[Windows.Forms.Form]::new()
    try{
        $dialog.Text=$Title;$dialog.StartPosition='CenterParent';$dialog.FormBorderStyle='FixedDialog'
        $dialog.Font=$Owner.Font;$dialog.MinimizeBox=$false;$dialog.MaximizeBox=$false
        $dialog.AutoSize=$true;$dialog.AutoSizeMode='GrowAndShrink';$dialog.ShowInTaskbar=$false
        $panel=[Windows.Forms.FlowLayoutPanel]::new();$panel.AutoSize=$true;$panel.AutoSizeMode='GrowAndShrink';$panel.WrapContents=$false
        $panel.FlowDirection='TopDown';$panel.Padding=[Windows.Forms.Padding]::new(18);$dialog.Controls.Add($panel)
        $cost=UAP-Label '';$panel.Controls.Add($cost)
        $paint=ACQ-Bind $cost
        & $paint $(if($CombinedQuote){$CombinedQuote}else{[pscustomobject]@{Usd=(ACQ-Round $Total)}}) '예상 합계'
        if($null -ne $Extra){
            $sub=UAP-Label '';$panel.Controls.Add($sub)
            $show=ACQ-Bind $sub
            & $show $(if($ExtraQuote){$ExtraQuote}else{[pscustomobject]@{Usd=(ACQ-Round $Extra)}}) 'PDF 추가분'
        }
        $note=UAP-Label ($Text+$(if(Get-Command AFX-Note -ErrorAction SilentlyContinue){[Environment]::NewLine+(AFX-Note)}));$note.MaximumSize=[Drawing.Size]::new(490,0);$panel.Controls.Add($note)
        $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.AutoSize=$true
        $yes=UAP-Button '승인' 'ArtCraftApproveCharge';$yes.DialogResult='Yes'
        $no=UAP-Button '승인 안 함' 'ArtCraftDeclineCharge';$no.DialogResult='No'
        $buttons.Controls.AddRange(@($yes,$no));$panel.Controls.Add($buttons)
        $dialog.CancelButton=$no;$dialog.AcceptButton=$no
        return ($dialog.ShowDialog($Owner) -eq 'Yes')
    }finally{$dialog.Dispose()}
}
