#Requires -Version 5.1
function Get-ArtCraftKoreaDay {
    [DateTime]::UtcNow.AddHours(9).ToString('yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture)
}
function Get-ArtCraftReviewIntent([string]$Question){
    $title=''
    $catalog=@('정보통신공사업법 시행규칙','정보통신공사업법 시행령','정보통신공사업법','방송통신설비의 기술기준에 관한 규정','건축법 시행규칙','건축법 시행령','건축법','지방자치단체를 당사자로 하는 계약에 관한 법률 시행령','지방자치단체를 당사자로 하는 계약에 관한 법률','개인정보 보호법 시행령','개인정보 보호법')
    $compact=$Question -replace '\s',''
    foreach($n in $catalog){if($compact.Contains(($n -replace '\s',''))){$title=$n;break}}
    if(!$title -and $compact -match '지방계약법(시행령)?'){$title='지방자치단체를 당사자로 하는 계약에 관한 법률'+$(if($Matches[1]){' 시행령'})}
    if($Question -match '\u300c([^\u300d\r\n]{2,90})\u300d'){
        $named=$Matches[1].Trim()
        if($named -match '(?:법|시행령|시행규칙|조례|규정|훈령|예규|고시)$'){$title=$named}
    }
    $article=0;$branch=0
    if($Question -match '제\s*([0-9]{1,4})\s*조(?:\s*의\s*([0-9]{1,3}))?'){
        $article=[int]$Matches[1]
        if($Matches[2]){$branch=[int]$Matches[2]}
    }
    $docArticle=[bool]($Question -match '시방서|과업지시서|내역서|도면\s*주기|설계도서')
    $explicitLaw=[bool]($Question -match '법제처|법적|법정|법령|법률|법규|시행령|시행규칙|법에\s*따|부칙|사용\s*전\s*검사|착공\s*전\s*설계도\s*확인|감리결과보고서.{0,12}제출|적법|\blegal\b|\bstatute\b')
    $isLaw=[bool]($title -or $explicitLaw -or ($article -and !$docArticle))
    $review=[bool]($isLaw -or $Question -match '시방|설계도서|과업지시|계약\s*범위|지급\s*자재')
    $historical=[bool]($Question -match '(?:19|20)[0-9]{2}\s*(?:년|[-./][0-9])|과거|연혁|종전|당시|지난\s*해|작년|공고일\s*기준|착공일\s*기준|기준일|부칙|별표')
    [pscustomobject]@{Review=$review;Law=$isLaw;Title=$title;Article=$article;Branch=$branch;Historical=$historical;AsOf=Get-ArtCraftKoreaDay}
}
function Read-ArtCraftLawXml([string]$Xml){
    if([string]::IsNullOrWhiteSpace($Xml) -or $Xml.Length -gt 4194304){throw 'LAW_PAYLOAD_INVALID'}
    $sett=New-Object Xml.XmlReaderSettings
    $sett.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$sett.XmlResolver=$null;$sett.MaxCharactersInDocument=4194304
    $sr=New-Object IO.StringReader($Xml)
    $xr=[Xml.XmlReader]::Create($sr,$sett)
    try{$dom=New-Object Xml.XmlDocument;$dom.XmlResolver=$null;$dom.Load($xr);return ,$dom}
    finally{$xr.Dispose();$sr.Dispose()}
}
function Get-ArtCraftLawField($Node,[string]$Name){
    $n=$Node.SelectSingleNode('./*[local-name()="'+$Name+'"]')
    if($n){[string]$n.InnerText.Trim()}else{''}
}
function Invoke-ArtCraftLawService([string]$Kind,[System.Collections.IDictionary]$Query,[string]$Credential,[switch]$ConnectionProbe){
    if($Credential -cnotmatch '^[A-Za-z0-9._-]{1,80}$'){throw 'LAW_ACCESS_MISSING'}
    $route=switch($Kind){'list'{'lawSearch.do'} 'body'{'lawService.do'} default {throw 'LAW_ROUTE_INVALID'}}
    $parts=@(('OC='+[uri]::EscapeDataString($Credential)),'target=eflaw','type=XML')
    foreach($k in $Query.Keys){if($k -cnotin 'query','search','display','nw','MST','efYd','JO'){throw 'LAW_PARAM_INVALID'};$parts+=($k+'='+[uri]::EscapeDataString([string]$Query[$k]))}
    $url='https://www.law.go.kr/DRF/'+$route+'?'+($parts -join '&')
    $req=[Net.HttpWebRequest][Net.WebRequest]::Create($url)
    $req.AllowAutoRedirect=$false;$req.UseDefaultCredentials=$false;$req.Timeout=7500;$req.ReadWriteTimeout=7500
    $req.Referer='https://open.law.go.kr/';$req.UserAgent='ArtCraft-law-review';$req.Accept='application/xml,text/xml'
    try{
        $response=$req.GetResponse()
        try{
            $st=$response.GetResponseStream();$mem=New-Object IO.MemoryStream
            try{
                $buf=New-Object byte[] 8192
                while(($n=$st.Read($buf,0,$buf.Length)) -gt 0){if($mem.Length+$n -gt 6MB){throw 'LAW_PAYLOAD_INVALID'};$mem.Write($buf,0,$n)}
                $bytes=$mem.ToArray()
                $xml=New-Object Xml.XmlDocument
                $set=New-Object Xml.XmlReaderSettings;$set.DtdProcessing='Prohibit';$set.XmlResolver=$null;$set.MaxCharactersInDocument=4194304
                $m=New-Object IO.MemoryStream(,$bytes);$reader=[Xml.XmlReader]::Create($m,$set)
                try{$xml.XmlResolver=$null;$xml.Load($reader);return ,$xml}
                finally{$reader.Dispose();$m.Dispose()}
            }finally{$mem.Dispose();$st.Dispose()}
        }finally{$response.Dispose()}
    }catch{
        if($ConnectionProbe){
            $cause=$_.Exception
            while($cause -and $cause -isnot [Net.WebException]){$cause=$cause.InnerException}
            if($cause -and $cause.Response -is [Net.HttpWebResponse]){
                $http=[int]$cause.Response.StatusCode
                $cause.Response.Dispose()
                if($http -in 401,403){throw 'LAW_PROBE_REJECTED'}
                if($http -eq 429 -or $http -ge 500){throw 'LAW_PROBE_UNAVAILABLE'}
                throw 'LAW_PROBE_RESPONSE'
            }
            if($cause){throw 'LAW_PROBE_UNAVAILABLE'}
            throw 'LAW_PROBE_RESPONSE'
        }
        throw 'LAW_OFFICIAL_LOOKUP_FAILED'
    }finally{$req.Abort()}
}
function Get-ArtCraftLawXmlDenial($Xml){
    $root=$Xml.DocumentElement
    if(!$root -or $root.LocalName -cne 'Response'){return}
    $result=Get-ArtCraftLawField $root 'result'
    $msg=Get-ArtCraftLawField $root 'msg'
    if($result -match '사용자\s*정보\s*검증에\s*실패' -and $msg -match 'IP\s*주소|도메인\s*주소'){return 'LAW_PROBE_IP_REGISTRATION'}
    if($result -match '사용자\s*정보\s*검증에\s*실패|인증[^.]{0,30}(?:실패|오류)|권한[^.]{0,30}(?:없|거부)|미승인' -or
       $msg -match '인증[^.]{0,30}(?:실패|오류)|권한[^.]{0,30}(?:없|거부)|미승인'){return 'LAW_PROBE_REJECTED'}
}
function Get-ArtCraftLawArticleLines($Unit){
    foreach($el in $Unit.SelectNodes('.//*[local-name()="조문내용" or local-name()="항내용" or local-name()="호내용" or local-name()="목내용"]')){
        $line=$el.InnerText.Trim()
        if($line){$line}
    }
}
function Read-ArtCraftLawArticleResponse($Body,$Edition,[int]$Article,[int]$Branch){
    $denial=Get-ArtCraftLawXmlDenial $Body
    if($denial){throw $denial}
    $root=$Body.DocumentElement
    if(!$root -or $root.LocalName -cne '법령'){
        if($root -and $root.InnerText.Trim() -match '^(?:(?:조회된|일치하는)\s*(?:자료|데이터|법령|조문)(?:가|이)?\s*없|법령\s*정보가\s*없)' ){return @{Status='article_unresolved'}}
        return @{Status='body_response'}
    }
    $basic=$root.SelectSingleNode('./*[local-name()="기본정보"]')
    if(!$basic){return @{Status='body_response'}}
    $title=Get-ArtCraftLawField $basic '법령명_한글'
    $effective=Get-ArtCraftLawField $basic '시행일자'
    if(!$title -or !$effective){return @{Status='body_response'}}
    if(($title -replace '\s','') -cne ($Edition.Title -replace '\s','') -or $effective -cne $Edition.Effective){return @{Status='edition_mismatch'}}
    $units=@(foreach($node in $root.SelectNodes('./*[local-name()="조문"]/*[local-name()="조문단위"]')){
        $n=Get-ArtCraftLawField $node '조문번호'
        $b=Get-ArtCraftLawField $node '조문가지번호'
        $kind=Get-ArtCraftLawField $node '조문여부'
        if($kind -and $kind -cne '조문'){continue}
        if($n -cmatch '^[0-9]{1,4}$' -and [int]$n -eq $Article -and (!$b -or $b -cmatch '^[0-9]{1,2}$') -and [int]$b -eq $Branch){$node}
    })
    if(!$units.Count){return @{Status='article_unresolved'}}
    if($units.Count -ne 1){return @{Status='article_ambiguous'}}
    $lines=@(Get-ArtCraftLawArticleLines $units[0])
    if(!$lines.Count){return @{Status='article_empty'}}
    $text=$lines -join [Environment]::NewLine
    if($text.Length -gt 32000){return @{Status='article_too_large'}}
    @{Status='verified';Unit=$units[0];Text=$text}
}
function Find-ArtCraftLawArticle($Edition,[int]$Article,[int]$Branch,[string]$Credential,[switch]$ConnectionProbe){
    $jo=('{0:0000}{1:00}' -f $Article,$Branch)
    $query=[ordered]@{MST=$Edition.Mst;efYd=$Edition.Effective;JO=$jo}
    $body=Invoke-ArtCraftLawService body $query $Credential -ConnectionProbe:$ConnectionProbe
    $found=Read-ArtCraftLawArticleResponse $body $Edition $Article $Branch
    if($found.Status -cin 'article_unresolved','article_empty'){
        # A filtered response can omit the unit. Use the same Mst/date without JO, then apply the same strict checks.
        $query.Remove('JO')
        $body=Invoke-ArtCraftLawService body $query $Credential -ConnectionProbe:$ConnectionProbe
        $found=Read-ArtCraftLawArticleResponse $body $Edition $Article $Branch
    }
    $found
}
function Get-ArtCraftLawOcProof([string]$Value){
    $hash=[Security.Cryptography.SHA256]::Create()
    try{[Convert]::ToBase64String($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))}finally{$hash.Dispose()}
}
function Test-ArtCraftLawOcConnection([string]$Value){
    if($Value -cnotmatch '^[A-Za-z0-9._-]{1,80}$'){return [pscustomobject]@{Status='invalid';Phase='input'}}
    # Fixed public test, using the same current-law list and article endpoints as normal work.
    $phase='list'
    try{
        $edition=SL-OfficialEdition '정보통신공사업법' (Get-ArtCraftKoreaDay) $Value -ConnectionProbe
        if(!$edition){return [pscustomobject]@{Status='unverified';Phase=$phase}}
        $phase='article'
        $body=Find-ArtCraftLawArticle $edition 1 0 $Value -ConnectionProbe
        if($body.Status -cne 'verified'){return [pscustomobject]@{Status=$body.Status;Phase=$phase}}
        [pscustomobject]@{Status='ok';Phase=$phase}
    }catch{
        $status=switch -Exact ($_.Exception.Message){
            'LAW_PROBE_REJECTED' {'rejected'}
            'LAW_PROBE_IP_REGISTRATION' {'ip_registration'}
            'LAW_PROBE_UNAVAILABLE' {'unavailable'}
            default {'response'}
        }
        [pscustomobject]@{Status=$status;Phase=$phase}
    }
}
function Get-ArtCraftLawOcProbeMessage($Result){
    $phase=if($Result.Phase -ceq 'article'){'조문 원문'}else{'법령 목록'}
    switch -Exact ([string]$Result.Status){
        'ok' {'법제처 연결 정상 · 정보통신공사업법 제1조 원문까지 확인했어요.'}
        'invalid' {'법제처 OC는 영문·숫자·점·밑줄·하이픈만 사용할 수 있어요.'}
        'rejected' {('법제처가 '+$phase+' 조회를 거부했어요. OC와 API 활용 승인 상태를 확인하세요.')}
        'ip_registration' {('법제처가 '+$phase+' 조회에 대해 IP·도메인 등록을 확인하라고 응답했어요. 공동활용 사이트에서 실행 PC의 외부 접속 IP 또는 승인된 이용 환경을 확인하세요.')}
        'edition_mismatch' {'법제처에서 받은 조문 원문의 법령명 또는 시행일이 목록과 달라 일치 여부를 확인하지 못했어요. OC 입력 오류를 뜻하지는 않아요.'}
        'body_response' {'법령 목록은 확인했지만 조문 원문 응답 형식이 예상과 달라 확인을 마치지 못했어요.'}
        {$_ -cin 'article_unresolved','article_empty','article_ambiguous','article_too_large'} {'법령 목록은 확인했지만 같은 판본에서 테스트 조문 원문을 하나로 확인하지 못했어요.'}
        'unavailable' {('법제처 '+$phase+'에 접속하지 못했어요. 네트워크나 서비스 상태를 확인하고 다시 시도하세요.')}
        'unverified' {('법제처의 '+$phase+' 응답에서 테스트 원문을 확인하지 못했어요. OC와 API 활용 승인 상태를 확인하세요.')}
        default {'법제처의 정상 응답을 확인하지 못했어요. OC와 접속 상태를 확인해 주세요.'}
    }
}
function Get-ArtCraftLawOcProbeCode($Result){
    $phase=if($Result.Phase -ceq 'article'){'ARTICLE'}elseif($Result.Phase -ceq 'input'){'INPUT'}else{'LIST'}
    $status=[string]$Result.Status
    if($status -cnotin 'ok','invalid','rejected','ip_registration','unavailable','unverified','response','edition_mismatch','body_response','article_unresolved','article_empty','article_ambiguous','article_too_large'){$status='response'}
    $phase+'_'+$status.ToUpperInvariant()
}
function Get-ArtCraftLawOcSaveFailure($Record){
    $ex=$Record.Exception
    $code=switch -CaseSensitive ($ex.Message){
        'LAW_OC_CHANGED' {'CONCURRENT_CHANGE'}
        'VAULT_BUSY' {'CONCURRENT_CHANGE'}
        'LAW_OC_VERIFICATION_REQUIRED' {'VERIFICATION_REQUIRED'}
        'VAULT_LOCAL_FOLDER_REQUIRED' {'LOCAL_FOLDER_REQUIRED'}
        'LAW_OC_PROTECTION_FAILED' {'WINDOWS_PROTECTION_FAILED'}
        default {
            if($ex -is [System.UnauthorizedAccessException] -or $ex.GetBaseException() -is [System.UnauthorizedAccessException]){'WRITE_ACCESS_DENIED'}
            else{'CONFIG_WRITE_FAILED'}
        }
    }
    $text=switch ($code){
        CONCURRENT_CHANGE {'다른 창에서 설정이 바뀌었어요. 앱을 다시 열고 확인해 주세요.'}
        VERIFICATION_REQUIRED {'확인한 OC와 현재 입력이 달라요. 다시 확인해 주세요.'}
        LOCAL_FOLDER_REQUIRED {'법제처 OC는 이 PC의 일반 로컬 앱 폴더에서만 저장할 수 있어요.'}
        WINDOWS_PROTECTION_FAILED {'현재 Windows 사용자 보호 기능으로 OC를 저장하지 못했어요.'}
        WRITE_ACCESS_DENIED {'설정 파일에 쓸 수 없어요. 앱 폴더의 쓰기 권한을 확인하세요.'}
        default {'설정 파일에 OC를 저장하지 못했어요. 설정 폴더와 쓰기 권한을 확인하세요.'}
    }
    [pscustomobject]@{Code=$code;Text=$text}
}
function Save-ArtCraftVerifiedLawOc([string]$AppDir,[string]$Draft,[string]$Expected,[string]$Proof){
    Invoke-ArtCraftApiVaultLock $AppDir {
        $config=Read-CadAskConfig -AppDir $AppDir
        $next=Get-ArtCraftLawOcVaultForSave $Draft ([string]$config.LawOcVault) $Expected $Proof
        if(!$next -or (Unprotect-ArtCraftLawOc $next) -cne $Draft){throw 'LAW_OC_PROTECTION_FAILED'}
        if($next -cne [string]$config.LawOcVault){
            # Persist only the verified OC. Leave all other providers' drafts and files alone.
            $config.LawOcVault=$next
            Save-CadAskConfig -AppDir $AppDir -Config $config
        }
        [string]$next
    }
}
function Get-ArtCraftActiveLawOc {
    [string]$script:activeLawOc
}
function Get-ArtCraftLawOcVaultForSave([string]$Draft,[string]$Saved,[string]$Expected,[string]$Proof){
    $prior=Unprotect-ArtCraftLawOc $Expected
    if($Draft -ceq $prior){return $Saved}
    if($Saved -cne $Expected){throw 'LAW_OC_CHANGED'}
    if(!$Draft){return ''}
    if(!$Proof -or $Proof -cne (Get-ArtCraftLawOcProof $Draft)){throw 'LAW_OC_VERIFICATION_REQUIRED'}
    Protect-ArtCraftLawOc $Draft
}
function Get-ArtCraftOfficialClause($Intent,[string]$Credential){
    if($Intent.Historical){return @{Status='edition_required';Notice='과거 기준일·부칙·별표는 이 미리보기에서 자동 확인하지 않습니다.'}}
    if(!$Intent.Title){return @{Status='target_required';Notice='법령명과 조문을 함께 적어 주세요. 예: 정보통신공사업법 제36조 원문 보여줘.'}}
    if(!$Credential){return @{Status='not_connected';Notice='설정에서 법제처 API OC를 넣으면 조문을 바로 조회할 수 있어요.'}}
    try{
        $list=Invoke-ArtCraftLawService list ([ordered]@{query=$Intent.Title;search='1';display='50';nw='3'}) $Credential
        $titleNorm=$Intent.Title -replace '\s',''
        $hits=@(foreach($n in $list.SelectNodes('/*[local-name()="LawSearch"]/*[local-name()="law"]')){
            $title=Get-ArtCraftLawField $n '법령명한글'
            $mst=Get-ArtCraftLawField $n '법령일련번호'
            $eff=Get-ArtCraftLawField $n '시행일자'
            $kind=Get-ArtCraftLawField $n '현행연혁코드'
            if(($title -replace '\s','') -ceq $titleNorm -and $mst -cmatch '^[1-9][0-9]{0,10}$' -and $eff -cmatch '^[0-9]{8}$' -and $eff -le $Intent.AsOf -and $kind -notmatch '연혁|예정|폐지'){
                [pscustomobject]@{Title=$title;Mst=$mst;Effective=$eff}
            }
        })
        $editions=@($hits|Sort-Object Mst,Effective -Unique)
        if($editions.Count -ne 1){return @{Status='edition_unresolved';Notice='하나의 현행 판본을 확인하지 못했습니다. 공식 원문에서 판본을 확인해 주세요.'}}
        $edition=$editions[0]
        if($Intent.Article -lt 1){return @{Status='verified_index';Title=$edition.Title;Article=0;Branch=0;Effective=$edition.Effective;AsOf=$Intent.AsOf;Url=('https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$edition.Mst)}}
        if($Intent.Branch -gt 99){return @{Status='article_unresolved';Notice='조문의 가지 번호를 확인해 주세요.'}}
        $found=Find-ArtCraftLawArticle $edition $Intent.Article $Intent.Branch $Credential
        if($found.Status -ceq 'edition_mismatch'){return @{Status='edition_mismatch';Notice='본문의 법령명 또는 시행일이 조회한 판본과 일치하지 않습니다.'}}
        if($found.Status -cne 'verified'){return @{Status='article_unresolved';Notice='해당 판본에서 조문 원문을 하나로 확인하지 못했습니다.'}}
        return @{Status='verified';Title=$edition.Title;Article=$Intent.Article;Branch=$Intent.Branch;Effective=$edition.Effective;AsOf=$Intent.AsOf;Text=$found.Text;Url=('https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$edition.Mst)}
    }catch{return @{Status='lookup_failed';Notice='법제처 원문을 확인하지 못했습니다. OC·접속 상태를 확인해 주세요.'}}
}

function STB-LawSearchResults([string]$Term,[string]$Credential){
    # Public search returns candidate editions, not applicability or a verified clause.
    $intent=Get-ArtCraftReviewIntent $Term
    $mode=if($intent.Title -and (($intent.Title -replace '\s','') -ceq ($Term -replace '\s',''))){'1'}else{'2'}
    $reply=Invoke-ArtCraftLawService list ([ordered]@{query=$Term;search=$mode;display='12';nw='1'}) $Credential
    if(!$reply.DocumentElement -or $reply.DocumentElement.LocalName -cne 'LawSearch'){throw 'LAW_SEARCH_RESPONSE'}
    $today=Get-ArtCraftKoreaDay
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($node in $reply.SelectNodes('/*[local-name()="LawSearch"]/*[local-name()="law"]')){
        $title=SL-SafeText (Get-ArtCraftLawField $node '법령명한글') 90
        $mst=Get-ArtCraftLawField $node '법령일련번호'
        $eff=Get-ArtCraftLawField $node '시행일자'
        $kind=Get-ArtCraftLawField $node '현행연혁코드'
        if(!$title -or $mst -cnotmatch '^[1-9][0-9]{0,10}$' -or $eff -cnotmatch '^[0-9]{8}$' -or
           $eff -gt $today -or $kind -match '예정|연혁|폐지' -or !$seen.Add($mst)){continue}
        $date=[datetime]::MinValue
        if(![datetime]::TryParseExact($eff,'yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$date)){continue}
        $url='https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$mst
        if(SL-IsOfficialLink $url){[pscustomobject]@{Title=$title;Effective=$date.ToString('yyyy-MM-dd');Url=$url}}
        if($seen.Count -ge 12){break}
    }
}

function Get-ArtCraftLawTargets($Intent,[string]$Question){
    if($Intent.Historical){return}
    $q=$Question -replace '\s',''
    $title=[string]$Intent.Title
    $rows=New-Object 'System.Collections.Generic.List[object]'
    if($Intent.Article){
        if($title){return [pscustomobject]@{Title=$title;Article=$Intent.Article;Branch=$Intent.Branch;AsOf=$Intent.AsOf;Historical=$false}}
        return
    }
    $act='정보통신공사업법';$decree='정보통신공사업법 시행령'
    if($q -match '사용전검사|착공전설계도|감리결과보고서'){
        if(!$title -or $title -eq $act){$rows.Add([pscustomobject]@{Title=$act;Article=36;Branch=0;AsOf=$Intent.AsOf;Historical=$false})}
        if(!$title -or $title -eq $decree){$rows.Add([pscustomobject]@{Title=$decree;Article=35;Branch=0;AsOf=$Intent.AsOf;Historical=$false})}
        if($q -match '착공전설계도' -and (!$title -or $title -eq $decree)){$rows.Add([pscustomobject]@{Title=$decree;Article=35;Branch=2;AsOf=$Intent.AsOf;Historical=$false})}
    }
    if(!$rows.Count -and $title){$rows.Add([pscustomobject]@{Title=$title;Article=0;Branch=0;AsOf=$Intent.AsOf;Historical=$false})}
    $rows.ToArray()
}
function Get-ArtCraftQuestionLaw($Envelope,[string]$Credential){
    if($Envelope.PSObject.Properties['Targets']){
        if(!$Credential){return @{Status='not_connected';Notice='설정에서 법제처 API OC를 입력하면 자동으로 원문을 조회합니다.'}}
        $rows=@(foreach($t in @($Envelope.Targets)|Select-Object -First 3){Get-ArtCraftOfficialClause $t $Credential})
        return @{Status='collection';Items=$rows}
    }
    Get-ArtCraftOfficialClause $Envelope $Credential
}
function Protect-ArtCraftLawOc([string]$Value){
    if($Value -cnotmatch '^[A-Za-z0-9._-]{1,80}$'){throw 'LAW_OC_INVALID'}
    Add-Type -AssemblyName System.Security -ErrorAction Stop
    $bytes=[Text.Encoding]::ASCII.GetBytes($Value)
    $entropy=[Text.Encoding]::ASCII.GetBytes('ArtCraft/LawOC/v1')
    try{
        'v1.'+[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect($bytes,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser))
    }catch{throw 'LAW_OC_PROTECTION_FAILED'}
    finally{[Array]::Clear($bytes,0,$bytes.Length)}
}
function Unprotect-ArtCraftLawOc([string]$Saved){
    if(!$Saved){return ''}
    if($Saved.Length -gt 1000 -or $Saved -cnotmatch '^v1\.([A-Za-z0-9+/]+={0,2})$'){return ''}
    try{
        $blob=$Matches[1]
        Add-Type -AssemblyName System.Security -ErrorAction Stop
        $entropy=[Text.Encoding]::ASCII.GetBytes('ArtCraft/LawOC/v1')
        $bytes=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($blob),$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        try{
            $s=[Text.Encoding]::ASCII.GetString($bytes)
            if($s -cmatch '^[A-Za-z0-9._-]{1,80}$'){return $s}
        }finally{[Array]::Clear($bytes,0,$bytes.Length)}
    }catch{}
    ''
}
