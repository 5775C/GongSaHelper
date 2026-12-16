
#Requires -Version 5.1

function SL-LawLabel($Title,[int]$Article,[int]$Branch,[int]$Paragraph){
    $label=[string]$Title
    if($Article){$label+=' 제'+$Article+'조';if($Branch){$label+='의'+$Branch}}
    if($Paragraph){$label+=' 제'+$Paragraph+'항'}
    $label
}
function SL-SafeText([string]$Value,[int]$Limit=300){
    $s=($Value -replace '[\x00-\x1f\x7f]',' ' -replace '\s+',' ').Trim()
    if($s.Length -gt $Limit){return $s.Substring(0,$Limit)}
    $s
}
function SL-IsOfficialLink([string]$Value){
    $Value -cmatch '^https://www\.law\.go\.kr/LSW/lsEfInfoP\.do\?lsiSeq=[1-9][0-9]{0,10}$'
}
function SL-Number([string]$Text,[ValidateRange(1,9999)][int]$Max){
    if(!$Text -or $Text -cnotmatch '^\d{1,4}$'){return 0}
    $n=[int]$Text
    if($n -ge 1 -and $n -le $Max){$n}else{0}
}
function SL-ParagraphNumber([string]$Text){
    $Text=$Text.Trim()
    if($Text.Length -eq 1){
        $code=[int][char]$Text[0]
        if($code -ge 0x2460 -and $code -le 0x2473){return ($code-0x245F)}
        if($code -ge 0x3251 -and $code -le 0x325F){return ($code-0x3251+21)}
        if($code -ge 0x32B1 -and $code -le 0x32BF){return ($code-0x32B1+36)}
    }
    if($Text -match '^(?:제\s*)?(\d{1,3})(?:\s*항)?$'){return (SL-Number $Matches[1] 999)}
    0
}
function SL-OfficialEdition([string]$Title,[string]$AsOf,[string]$Credential,[switch]$ConnectionProbe){
    $query=[ordered]@{query=$Title;search='1';display='50';nw='3'}
    $list=if($ConnectionProbe){Invoke-ArtCraftLawService list $query $Credential -ConnectionProbe}else{Invoke-ArtCraftLawService list $query $Credential}
    $denial=Get-ArtCraftLawXmlDenial $list
    if($denial){throw $denial}
    $norm=$Title -replace '\s',''
    $hits=@(foreach($n in $list.SelectNodes('/*[local-name()="LawSearch"]/*[local-name()="law"]')){
        $name=Get-ArtCraftLawField $n '법령명한글'
        $mst=Get-ArtCraftLawField $n '법령일련번호'
        $eff=Get-ArtCraftLawField $n '시행일자'
        $kind=Get-ArtCraftLawField $n '현행연혁코드'
        if(($name -replace '\s','') -ceq $norm -and $mst -cmatch '^[1-9][0-9]{0,10}$' -and
           $eff -cmatch '^\d{8}$' -and $eff -le $AsOf -and $kind -notmatch '예정|연혁|폐지'){
            [pscustomobject]@{Title=$name;Mst=$mst;Effective=$eff}
        }
    })
    $editions=@($hits|Sort-Object Mst,Effective -Unique)
    if($editions.Count -eq 1){$editions[0]}
}
function SL-OfficialArticle($Edition,[int]$Article,[int]$Branch,[string]$Credential,[switch]$ConnectionProbe){
    $found=Find-ArtCraftLawArticle $Edition $Article $Branch $Credential -ConnectionProbe:$ConnectionProbe
    if($found.Status -ceq 'verified'){,$found.Unit}
}
function Resolve-ArtCraftSpecLawCandidates($Candidates,[string]$Credential){
    $asOf=Get-ArtCraftKoreaDay
    $editionMemo=@{};$articleMemo=@{};$seen=@{}
    foreach($c in @($Candidates|Select-Object -First 3)){
        if(!$c){continue}
        $titleRaw=if($c.Title){[string]$c.Title}else{[string]$c.Name}
        $title=SL-SafeText $titleRaw 85
        if(!$title -or $titleRaw -match '[\r\n\x00]' -or $titleRaw.Trim().Length -gt 85 -or
           $title -notmatch '^[가-힣A-Za-z0-9][가-힣A-Za-z0-9 ()·.,-]{1,84}$' -or
           $title -notmatch '(?:법|법률|시행령|시행규칙|조례|규칙|규정|고시|훈령|예규|령)$'){continue}
        $articleRaw=([string]$c.Article).Trim()
        $branchRaw=([string]$c.Branch).Trim()
        if($articleRaw -match '^제\s*([1-9]\d{0,3})\s*조(?:\s*의\s*([1-9]\d?))?$'){
            $articleRaw=$Matches[1];$embedded=[string]$Matches[2]
            if($embedded){
                if($branchRaw -notin '','0',$embedded){continue}
                $branchRaw=$embedded
            }
        }
        $n=SL-Number $articleRaw 9999
        $b=SL-Number $branchRaw 99
        $p=SL-ParagraphNumber ([string]$c.Paragraph)
        if((($articleRaw -notin '','0') -and !$n) -or (($branchRaw -notin '','0') -and !$b) -or
           (([string]$c.Paragraph -notin '','0') -and !$p) -or (!$n -and ($b -or $p))){continue}
        $key=($title -replace '\s','')+'|'+$n+'|'+$b+'|'+$p
        if($seen.ContainsKey($key)){continue};$seen[$key]=$true
        $row=[ordered]@{Status='unverified';Title=$title;Article=$n;Branch=$b;Paragraph=$p;Label=(SL-LawLabel $title $n $b $p);
           Url='';Effective='';AsOf=$asOf;Reason=(SL-SafeText ([string]$c.Reason) 250);Notice='';Text=''}
        if(!$Credential){$row.Status='not_connected';$row.Notice='법제처 API 연결 후 원문 확인'}
        else{
            try{
                $ek=$title -replace '\s',''
                if(!$editionMemo.ContainsKey($ek)){$editionMemo[$ek]=SL-OfficialEdition $title $asOf $Credential}
                $e=$editionMemo[$ek]
                if(!$e){$row.Status='edition_unresolved';$row.Notice='하나의 현행 판본을 확인하지 못했어요.'}
                elseif(!$n){
                    $row.Status='verified_index';$row.Title=$e.Title;$row.Label=SL-LawLabel $e.Title $n $b $p
                    $row.Effective=$e.Effective;$row.Url='https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$e.Mst
                    $row.Notice='법령 판본만 확인. 관련 조문은 미확인.'
                }else{
                    $ak=$ek+'|'+$n+'|'+$b
                    if(!$articleMemo.ContainsKey($ak)){$articleMemo[$ak]=SL-OfficialArticle $e $n $b $Credential}
                    $u=$articleMemo[$ak]
                    if(!$u){$row.Status='article_unresolved';$row.Notice='법제처에서 해당 조를 확인하지 못했어요.'}
                    else{
                        $proof=@(Get-ArtCraftLawArticleLines $u) -join [Environment]::NewLine
                        $ok=$true
                        if($p){
                            $hits=@(foreach($h in $u.SelectNodes('./*[local-name()="항"]')){
                                if((SL-ParagraphNumber (Get-ArtCraftLawField $h '항번호')) -eq $p -and
                                   (Get-ArtCraftLawField $h '항내용')){$h}
                            })
                            if($hits.Count -ne 1){$ok=$false;$row.Status='paragraph_unresolved';$row.Notice='법제처에서 해당 항을 하나로 확인하지 못했어요.'}
                            else{$proof=Get-ArtCraftLawField $hits[0] '항내용'}
                        }
                        if($ok){
                            $row.Status='verified';$row.Title=$e.Title;$row.Label=SL-LawLabel $e.Title $n $b $p
                            $row.Effective=$e.Effective;$row.Url='https://www.law.go.kr/LSW/lsEfInfoP.do?lsiSeq='+$e.Mst
                            $row.Notice='원문 존재 확인 · 이 공사에 적용되는지는 별도 검토'
                            $row.Text=SL-SafeText $proof 1800
                        }
                    }
                }
            }catch{$row.Status='lookup_failed';$row.Notice='법제처 원문 조회에 실패했어요.'}
        }
        [pscustomobject]$row
    }
}
function SL-MdText([string]$Value,[int]$Limit=300){
    # Literal Markdown, never HTML or links from model/quoted input.
    $safe=SL-SafeText $Value $Limit
    [regex]::Replace($safe,'[\\\x60*_{}\[\]()<>#+.!|~]',{param($m) ('\'+$m.Value)})
}
function SL-CacheScope($Project,$Requirement,[switch]$Create){
    $id=[string]$Requirement.Id
    $sha=if($Requirement.Sha){[string]$Requirement.Sha}else{[string]$Requirement.DocSha}
    if($id -cnotmatch '^[A-Za-z0-9._-]{1,96}$' -or [string]$Requirement.DocId -cnotmatch '^[a-f0-9]{24}$' -or
       $sha -cnotmatch '^[a-f0-9]{64}$' -or [string]$Project.Id -cnotmatch '^[a-f0-9]{32}$'){throw 'SPEC_LAW_SCOPE_INVALID'}
    $root=AP-Canonical ([string]$Project.Path)
    AP-AssertPlain $root
    $expected=ConvertFrom-Json -InputObject (AD-ReadLegacy (Join-Path $root '프로젝트.json') 262144) -ErrorAction Stop
    if($expected.Schema -cne 'artcraft-project-1' -or $expected.Id -cne $Project.Id){throw 'SPEC_LAW_PROJECT_CHANGED'}
    $folder=Join-Path $root '연관법령'
    if(Test-Path -LiteralPath $folder){AP-AssertPlain $folder}
    elseif($Create){[void][IO.Directory]::CreateDirectory($folder);AP-AssertPlain $folder}
    $finger=E-Hash ([Text.Encoding]::UTF8.GetBytes($Project.Id+'|'+$Requirement.DocId+'|'+$sha+'|'+$id))
    [pscustomobject]@{Folder=$folder;Key=$finger;Id=$id;ProjectId=[string]$Project.Id;DocId=[string]$Requirement.DocId;Sha=$sha}
}
function SL-CacheRows($Rows,[switch]$Reopen){
    foreach($x in @($Rows|Where-Object {$_}|Select-Object -First 3)){
        $s=[string]$x.Status
        if($s -cnotin 'verified','verified_index','unverified','not_connected','edition_unresolved','article_unresolved','paragraph_unresolved','lookup_failed'){continue}
        # Never emit persisted URL that fails schema/host restrictions.
        $u=if($s -in 'verified','verified_index' -and (SL-IsOfficialLink ([string]$x.Url)) -and
               [string]$x.Effective -cmatch '^\d{8}$' -and [string]$x.AsOf -cmatch '^\d{8}$' -and $x.Effective -le $x.AsOf){[string]$x.Url}else{''}
        if(!$u -and $s -in 'verified','verified_index'){$s='unverified'}
        $n=SL-Number ([string]$x.Article) 9999;$b=SL-Number ([string]$x.Branch) 99;$p=SL-ParagraphNumber ([string]$x.Paragraph)
        $name=SL-SafeText ([string]$x.Title) 85
        if(!$name -or ($s -ceq 'verified' -and !$n) -or ($s -ceq 'verified_index' -and ($n -or $b -or $p))){continue}
        [pscustomobject][ordered]@{Title=$name;Article=$n;Branch=$b;Paragraph=$p;Label=(SL-LawLabel $name $n $b $p);Status=$s;Url=$u;
            Effective=(SL-SafeText ([string]$x.Effective) 8);AsOf=(SL-SafeText ([string]$x.AsOf) 8);
            Reason=(SL-SafeText ([string]$x.Reason) 250);Notice=$(if($Reopen -and $u){'저장본 원문 링크 · 최신 여부는 다시 확인하세요.'}else{SL-SafeText ([string]$x.Notice) 250});
            Text=$(if($u){SL-SafeText ([string]$x.Text) 1800}else{''});Cached=[bool]$Reopen}
    }
}
function Save-ArtCraftSpecLawCache($Project,$Requirement,$Resolved){
    $rows=@(SL-CacheRows $Resolved)
    if(!$rows.Count){return}
    $c=SL-CacheScope $Project $Requirement -Create
    $name=if($Requirement.FileName){[string]$Requirement.FileName}else{[string]$Requirement.DocName}
    $loc=if($Requirement.Locator){[string]$Requirement.Locator}else{[string]$Requirement.Location}
    $excerpt=if($Requirement.Text){[string]$Requirement.Text}else{[string]$Requirement.Quote}
    $meta=[ordered]@{schema='artcraft.spec-law.v1';project_id=$c.ProjectId;requirement_id=$c.Id;source_id=$c.DocId;source_sha256=$c.Sha;
        source_file=(SL-SafeText ([IO.Path]::GetFileName(($name -replace '\\','/'))) 200);
        source_locator=(SL-SafeText $loc 240);requirement=(SL-SafeText ([string]$Requirement.Title) 240);
        requirement_summary=(SL-SafeText ([string]$Requirement.Summary) 700);source_excerpt=(SL-SafeText $excerpt 700);
        items=$rows}
    $utf=[Text.UTF8Encoding]::new($false,$true)
    $payload=$utf.GetBytes(($meta|ConvertTo-Json -Depth 7 -Compress))
    $finger=E-Hash $payload
    $path=Join-Path $c.Folder ($c.Key.Substring(0,32)+'-'+$finger.Substring(0,24)+'.md')
    if([IO.File]::Exists($path)){AP-AssertPlain $path;return $path}
    $nl=[Environment]::NewLine
    $lines=[Collections.Generic.List[string]]::new()
    $lines.Add($(if($c.Id -cmatch '^SG[a-f0-9]{28}$'){'# 시방서 대항목 관련 법령 후보'}else{'# 시방서 요구사항 관련 법령 후보'}))
    $lines.Add('')
    $lines.Add('- 요구사항 ID: '+(SL-MdText $c.Id))
    $lines.Add('- 원문 자료 ID / SHA-256: '+$c.DocId+' / '+$c.Sha)
    $lines.Add('- 원문 파일: '+(SL-MdText $meta.source_file))
    $lines.Add('- 원문 위치: '+(SL-MdText $meta.source_locator))
    $lines.Add('- 요구사항: '+(SL-MdText $meta.requirement))
    if($meta.requirement_summary){$lines.Add('- 요지: '+(SL-MdText $meta.requirement_summary 700))}
    if($meta.source_excerpt){$lines.Add('- 원문 발췌: '+(SL-MdText $meta.source_excerpt 700))}
    $lines.Add('- 구분: 연관 후보이며 적용 여부나 적합 판정이 아닙니다.')
    foreach($r in $rows){
        $lines.Add('')
        $lines.Add('## '+(SL-MdText $r.Label))
        if($r.Url){
            $lines.Add('- 공식 링크: [국가법령정보센터 원문]('+($r.Url)+')')
            $lines.Add('- 확인 기준일 / 판본 시행일: '+$r.AsOf+' / '+$r.Effective)
        }else{$lines.Add('- 공식 원문 미확인 (링크 없음)')}
        if($r.Reason){$lines.Add('- 관련 후보인 이유: '+(SL-MdText $r.Reason))}
        if($r.Notice){$lines.Add('- 상태: '+(SL-MdText $r.Notice))}
        if($r.Text){$lines.Add('- 확인한 법령 원문 발췌: '+(SL-MdText $r.Text 1800))}
    }
    $lines.Add('')
    $lines.Add('<!-- artcraft.spec-law.v1 '+[Convert]::ToBase64String($payload)+' -->')
    $tmp=Join-Path $c.Folder ([Guid]::NewGuid().ToString('N')+'.tmp')
    try{
        $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{$data=$utf.GetBytes(($lines.ToArray() -join $nl)+$nl);$f.Write($data,0,$data.Length)}finally{$f.Dispose()}
        try{[IO.File]::Move($tmp,$path)}catch{if(![IO.File]::Exists($path)){throw}}
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    AP-AssertPlain $path
    $path
}
function Read-ArtCraftSpecLawCache($Project,$Requirement){
    $c=SL-CacheScope $Project $Requirement
    if(![IO.Directory]::Exists($c.Folder)){return}
    $utf=[Text.UTF8Encoding]::new($false,$true)
    $prefix=$c.Key.Substring(0,32)+'-'
    foreach($f in @(Get-ChildItem -LiteralPath $c.Folder -Filter ($prefix+'*.md') -File|Sort-Object LastWriteTimeUtc,Name -Descending|Select-Object -First 8)){
        try{
            AP-AssertPlain $f.FullName
            if($f.Length -gt 130000 -or $f.Name -cnotmatch ('^'+$prefix+'([a-f0-9]{24})\.md$')){continue}
            $wanted=$Matches[1]
            $source=$utf.GetString([IO.File]::ReadAllBytes($f.FullName))
            if($source -cnotmatch '(?m)^<!-- artcraft\.spec-law\.v1 ([A-Za-z0-9+/=]+) -->\s*\z'){continue}
            $bin=[Convert]::FromBase64String($Matches[1])
            if(!(E-Hash $bin).StartsWith($wanted,[StringComparison]::Ordinal)){continue}
            $m=ConvertFrom-Json -InputObject ($utf.GetString($bin)) -ErrorAction Stop
            if($m.schema -cne 'artcraft.spec-law.v1' -or $m.project_id -cne $c.ProjectId -or $m.requirement_id -cne $c.Id -or
               $m.source_id -cne $c.DocId -or $m.source_sha256 -cne $c.Sha){continue}
            SL-CacheRows $m.items -Reopen
            return
        }catch{continue}
    }
}
