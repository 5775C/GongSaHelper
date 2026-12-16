#Requires -Version 5.1
# Local drawing tree cache. SHA-checked extraction rows are evidence labels, not as-built facts.
$script:ADTRev=1
$script:ADTDisplayPageSize=1200

function ADT-Trim([string]$Value,[int]$Limit){
    $v=($Value -replace '[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]+',' ').Trim()
    if($v.Length -gt $Limit){return $v.Substring(0,$Limit)}
    $v
}
function ADT-Normal([string]$Text){
    (ADT-Trim $Text 4000).Normalize([Text.NormalizationForm]::FormKC) -replace '[‐‑‒–—−]','-'
}
function ADT-Codes([string]$Text){
    foreach($m in [regex]::Matches((ADT-Normal $Text).ToUpperInvariant(),'(?<![A-Z0-9_-])[A-Z]{1,10}[-_][0-9]{1,6}[A-Z]?(?![A-Z0-9_-])')){
        $m.Value
    }
}
function ADT-ShortSpecFields([string]$Text){
    $v=ADT-Normal $Text
    $out=@{}
    $cd=@([regex]::Matches($v,'(?i)(?<![A-Z0-9])CD\s*(?:관\s*)?([0-9]{1,3})\s*C(?![A-Z0-9])') | ForEach-Object {[int]$_.Groups[1].Value} | Sort-Object -Unique)
    if($cd.Count -eq 1){$out['CD관']=[string]$cd[0]+'C'}
    $cat=@([regex]::Matches($v,'(?i)(?<![A-Z0-9])UTP\s*CAT[.\s]*([0-9]{1,2}[AE]?)(?![A-Z0-9])') | ForEach-Object {$_.Groups[1].Value.ToUpperInvariant()} | Sort-Object -Unique)
    if($cat.Count -eq 1){$out['UTP 등급']='Cat.'+$cat[0]}
    $pairs=@([regex]::Matches($v,'(?i)(?<![A-Z0-9])UTP\s*CAT[.\s]*[0-9]{1,2}[AE]?\s+([0-9]{1,4})\s*본') | ForEach-Object {[int]$_.Groups[1].Value} | Sort-Object -Unique)
    if($pairs.Count -eq 1){$out['UTP 수량']=[string]$pairs[0]+'본'}
    $out
}
function ADT-ReadJsonLines([string]$Path,$Meta,[switch]$Entities){
    if($Meta.sha256 -cnotmatch '^[a-f0-9]{64}$' -or [string]$Meta.observed -cnotmatch '^\d{1,10}$' -or
       [string]$Meta.expected -cnotmatch '^\d{1,10}$' -or [long]$Meta.observed -gt [long]$Meta.expected){throw '추출 행을 검증할 수 없습니다.'}
    $file=AS-GetPlain $Path ([long]::MaxValue)
    $stream=[IO.FileStream]::new($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $sha=[Security.Cryptography.SHA256]::Create()
    $reader=$null
    $n=0L;$bad=$false
    try{
        $actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','').ToLowerInvariant()
        if($actual -cne $Meta.sha256){throw '추출 행의 파일이 변경되었습니다.'}
        $stream.Position=0
        $reader=[IO.StreamReader]::new($stream,[Text.UTF8Encoding]::new($false,$true),$true)
        while($null -ne ($line=$reader.ReadLine())){
            if(!$line){continue}
            $n++
            if($line.Length -gt 750000){$bad=$true;continue}
            if($Entities -and $line -notmatch '"type"\s*:\s*"(?:insert|lwPolyline)"'){continue}
            try{$obj=$line|ConvertFrom-Json -ErrorAction Stop}catch{$bad=$true;continue}
            if($obj){$obj}
        }
        if($bad -or $n -ne [long]$Meta.observed){throw '추출 행 일부를 읽지 못했습니다.'}
    }finally{
        if($reader){$reader.Dispose()}else{$stream.Dispose()}
        $sha.Dispose()
    }
}
function ADT-Number($Value){
    if($null -eq $Value){return $null}
    try{$d=[double]$Value;if(![double]::IsNaN($d) -and ![double]::IsInfinity($d)){return $d}}catch{}
    $null
}
function ADT-FloorLabels([string]$Caption){
    $s=ADT-Normal $Caption
    $found=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($m in [regex]::Matches($s,'(?i)(?<![\p{L}\p{Nd}])(?:(지하|지상)\s*([1-9][0-9]?)\s*층|([1-9][0-9]?)\s*층|B\s*([1-9][0-9]?)\s*F|([1-9][0-9]?)\s*F|RF|옥상|지붕층)(?![\p{Nd}A-Z])')){
        $v=switch($true){
            ($m.Groups[1].Value -eq '지하'){ '지하 '+$m.Groups[2].Value+'층';break }
            ($m.Groups[1].Value -eq '지상'){ $m.Groups[2].Value+'층';break }
            ($m.Groups[3].Success){ $m.Groups[3].Value+'층';break }
            ($m.Groups[4].Success){ '지하 '+$m.Groups[4].Value+'층';break }
            ($m.Groups[5].Success){ $m.Groups[5].Value+'층';break }
            default {'옥상'}
        }
        if($found.Add([string]$v)){$v}
    }
}
function ADT-ExplicitFloorValue([string]$Value,[switch]$Attribute){
    $s=ADT-Normal $Value
    if(!$s -or $s.Length -gt 28){return}
    if($s -match '^(?:B|지하)\s*0*([1-9]\d?)\s*(?:F|층)?$'){return ('지하 '+[int]$Matches[1]+'층')}
    if($s -match '^(?:지상\s*)?0*([1-9]\d?)\s*(?:F|층)$'){return ([string][int]$Matches[1]+'층')}
    if($s -match '^(?:RF|ROOF|옥상(?:층)?|지붕층)$'){return '옥상'}
    if($s -match '^(?:FLOOR|LEVEL)\s*[:=_-]?\s*0*([1-9]\d?)\s*F?$'){return ([string][int]$Matches[1]+'층')}
    if($Attribute -and $s -match '^0*([1-9]\d?)$'){return ([string][int]$Matches[1]+'층')}
}
function ADT-LayerFloor([string]$Layer){
    $word=ADT-Normal $Layer
    $out=@(foreach($m in [regex]::Matches($word,'(?i)(?:^|[-_. ])(FLOOR|LEVEL|층)\s*[:=_-]\s*((?:B|지하)\s*\d{1,3}\s*(?:F|층)?|(?:지상\s*)?\d{1,3}\s*(?:F|층)?|RF|ROOF|옥상(?:층)?)(?=$|[-_. ])')){
        ADT-ExplicitFloorValue $m.Groups[2].Value -Attribute:($m.Groups[1].Value -ine 'LEVEL')
    })
    $unique=@($out|Sort-Object -Unique)
    if($unique.Count -eq 1){$unique[0]}
}
function ADT-IsFloorPlanTitle([string]$Text){
    $s=ADT-Normal $Text
    if(!$s -or $s.Length -gt 104){return $false}
    [bool](ADTV-Title $s)
}
# A section or elevation can mention a level but does not establish one floor for
# every object in its rectangular drawing frame. Keep those titles in the tree.
function ADT-IsFloorFrameTitle([string]$Text){
    if(!(ADT-IsFloorPlanTitle $Text)){return $false}
    [bool]((ADT-Normal $Text) -match '(?i)(평면도|배치도|FLOOR\s+PLAN|LEVEL\s+PLAN)\s*[.]?$')
}
function ADT-IsLegendTitle([string]$Text){
    $s=ADT-Normal $Text
    if(!$s -or $s.Length -gt 92){return $false}
    [bool]($s -match '(?i)(?:^|[^\p{L}])(?:범\s*례|기호\s*표|LEGEND)(?:\s*(?:및|&)\s*(?:주기사항|일반사항|NOTES))?\s*$')
}
function ADT-Frame($Row){
    if($Row.layer -notmatch '(?i)(^|[_. -])(sheet[-_ .]?border|sheet[-_ .]?frame|border|title[-_ .]?block|frame)([_. -]|$)|도면틀|도곽'){return}
    $g=$Row.geometry
    if($g.type -cne 'lwPolyline' -or $g.closed -ne $true -or @($g.vertices).Count -notin 4,5){return}
    $verts=@($g.vertices)
    if($verts.Count -eq 5){
        $a=$verts[0].p;$b=$verts[4].p
        if(!$a -or !$b -or $a.x -ne $b.x -or $a.y -ne $b.y -or [double]$verts[4].bulge -ne 0){return}
        $verts=@($verts[0..3])
    }
    $pts=@(foreach($v in $verts){
        if([double]$v.bulge -ne 0){return}
        $x=ADT-Number $v.p.x;$y=ADT-Number $v.p.y
        if($null -eq $x -or $null -eq $y){return}
        [pscustomobject]@{X=$x;Y=$y}
    })
    if($pts.Count -ne 4){return}
    $xs=@($pts.X|Sort-Object);$ys=@($pts.Y|Sort-Object)
    $width=$xs[3]-$xs[0];$height=$ys[3]-$ys[0]
    if($width -le 0 -or $height -le 0 -or $width/$height -gt 3 -or $height/$width -gt 3){return}
    $t=[Math]::Max($width,$height)*0.000001
    $seen=[Collections.Generic.HashSet[string]]::new()
    for($i=0;$i -lt 4;$i++){
        $p=$pts[$i];$q=$pts[($i+1)%4]
        if(([Math]::Abs($p.X-$q.X) -le $t) -eq ([Math]::Abs($p.Y-$q.Y) -le $t)){return}
        $cornerX=if([Math]::Abs($p.X-$xs[0]) -le $t){0}elseif([Math]::Abs($p.X-$xs[3]) -le $t){1}else{return}
        $cornerY=if([Math]::Abs($p.Y-$ys[0]) -le $t){0}elseif([Math]::Abs($p.Y-$ys[3]) -le $t){1}else{return}
        if(!$seen.Add(([string]$cornerX+[string]$cornerY))){return}
    }
    [pscustomobject]@{X1=$xs[0];X2=$xs[3];Y1=$ys[0];Y2=$ys[3];Floor='';Handle=[string]$Row.handle}
}
function ADT-InFrame($Entry,$Frame){
    ($null -ne $Entry.X -and $null -ne $Entry.Y -and $Entry.X -gt $Frame.X1 -and $Entry.X -lt $Frame.X2 -and
       $Entry.Y -gt $Frame.Y1 -and $Entry.Y -lt $Frame.Y2)
}
function ADT-ApplyFloors($Rows,$Frames,$Space,[string]$DrawingName){
    $layoutFloor=@(ADT-FloorLabels ([string]$Space.name))
    if(!$layoutFloor.Count -and $Space.space -ceq 'paper'){$layoutFloor=@(ADT-ExplicitFloorValue ([string]$Space.name))}
    $nameFloor=@(ADT-FloorLabels (($DrawingName -replace '[_-]',' ') -replace '\.[^.]+$',''))
    $titles=@($Rows|Where-Object {$_.Kind -cne 'Block' -and $_.Floor -and (ADT-IsFloorFrameTitle $_.SourceText)})
    if($Frames.Count -le 80){
        foreach($frame in $Frames){
            $floorList=@($titles|Where-Object {ADT-InFrame $_ $frame}|ForEach-Object Floor|Sort-Object -Unique)
            if($floorList.Count -eq 1){$frame.Floor=$floorList[0]}
        }
    }
    $ownFloor=@{}
    foreach($a in @($Rows|Where-Object {$_.Kind -ceq 'Attribute' -and $_.FloorBasis -ceq '층 속성' -and $_.Floor -and $_.Handle})){
        if(!$ownFloor.ContainsKey($a.Handle)){$ownFloor[$a.Handle]=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)}
        [void]$ownFloor[$a.Handle].Add([string]$a.Floor)
    }
    $layerFloor=@{}
    foreach($r in $Rows){
        if($r.Floor -or ($r.Kind -ceq 'Attribute' -and $r.Tag -match '^(?:층수|STORY_COUNT|FLOOR_COUNT|NUMBER_OF_FLOORS)$')){continue}
        $local=@(if($Frames.Count -le 80){$Frames|Where-Object {$_.Floor -and (ADT-InFrame $r $_)}|ForEach-Object Floor|Sort-Object -Unique})
        $candidates=[ordered]@{}
        if($r.Handle -and $ownFloor.ContainsKey([string]$r.Handle)){
            $found=@($ownFloor[[string]$r.Handle]|ForEach-Object {$_})
            if($found.Count -ne 1){continue} # conflicting floor values on the same object
            $candidates['같은 객체의 층 속성']=$found[0]
        }
        $layer=[string]$r.Layer
        if($layer){
            if(!$layerFloor.ContainsKey($layer)){$layerFloor[$layer]=ADT-LayerFloor $layer}
            if($layerFloor[$layer]){$candidates['레이어에 명시된 층']=$layerFloor[$layer]}
        }
        if($local.Count -gt 1){continue}
        if($local.Count -eq 1){$candidates['도곽 안 층 도면 제목']=$local[0]}
        if($layoutFloor.Count -eq 1 -and $Space.space -ceq 'paper'){$candidates['배치 이름']=$layoutFloor[0]}
        $unique=@($candidates.Values|Sort-Object -Unique)
        if($unique.Count -eq 1){
            $r.Floor=$unique[0];$r.SheetGroup=$r.Floor
            $r.FloorBasis=[string]@($candidates.Keys)[0]
        }elseif(!$unique.Count -and $Space.space -ceq 'paper' -and $nameFloor.Count -eq 1 -and
            @($titles|Where-Object Floor -CNE $nameFloor[0]).Count -eq 0){$r.FileFloorHint=$nameFloor[0]}
    }
}
function ADT-MakeEntry($Drawing,$Space,$Row,[bool]$AsBlock){
    $capture=[string]$Row.handle
    if($capture -cnotmatch '^[0-9A-Fa-f]{1,16}$'){return}
    $handle=$capture.ToUpperInvariant()
    $layer=ADT-Trim $Row.layer 140
    $kind=[string]$Row.type
    $x=$null;$y=$null;$tag='';$block='';$source='';$query='';$parentKind=''
    if($AsBlock){
        if($Row.geometry.type -cne 'insert' -or !$Row.geometry.block){return}
        $block=ADT-Trim $Row.geometry.block 190
        $source=$block
        $x=ADT-Number $Row.geometry.insert.x
        $y=ADT-Number $Row.geometry.insert.y
        $parentKind=$kind
        $kind='Block'
    }else{
        $source=ADT-Trim $Row.text 1400
        if(!$source){return}
        $tag=ADT-Trim $Row.tag 140
        if(@($Row.at).Count -ge 2){
            $x=ADT-Number $Row.at[0];$y=ADT-Number $Row.at[1]
        }
        $query=ADT-Trim $source 90
        $parentKind=$kind
        $kind=if($tag -or $kind -ceq 'Attribute'){'Attribute'}else{'Text'}
    }
    $ids=@(ADT-Codes $source)
    $code=if($ids.Count){[string]$ids[0]}else{''}
    $legendLayer=$layer -match '(?i)(?:^|[-_ .])LEGEND(?:$|[-_ .])|범례|기호표'
    $legendPrefix=$source -match '^\s*(?:범례|legend|기호표)(?:\s*[:：|·=\-]\s*|$)'
    $legendHeading=(!$AsBlock -and !$tag -and (ADT-IsLegendTitle $source))
    $legend=$legendLayer -or $legendPrefix -or $legendHeading
    $legendLabel=''
    if($legend){
        $rest=$source -replace '^\s*(?:범례|legend|기호표)\s*[:：|·=\-]\s*',''
        if(!$code -and $rest -cmatch '^([A-Z][A-Z0-9_]{1,11})\s*[:：|·=]\s*\S'){$code=$Matches[1]}
        if(!$code -and $AsBlock -and $block -cmatch '^[A-Z][A-Z0-9_]{1,11}$'){$code=$block}
        if($code -and !$legendHeading){$legendLabel=$source}
    }
    $layerLabel=if(!$layer -or $layer -ceq '0'){'기본 레이어'}else{$layer}
    $category=if($legend){'범례'}elseif($tag){'속성 · '+$tag}elseif($AsBlock){'블록 · '+$block}else{'레이어 · '+$layerLabel}
    $storyCount=($kind -ceq 'Attribute' -and $tag -match '^(?:층수|STORY_COUNT|FLOOR_COUNT|NUMBER_OF_FLOORS)$')
    $title=if(!$storyCount -and $kind -ceq 'Text'){ADTV-Title $source}
    $floorMark=if(!$storyCount -and $kind -ceq 'Text'){ADT-ExplicitFloorValue $source}
    $attrFloor=if($kind -ceq 'Attribute' -and $tag -match '^(?:FLOOR|FLOOR_NAME|FLOOR_NO|LEVEL|LEVEL_NAME|층|층번호|층명)$'){
        ADT-ExplicitFloorValue $source -Attribute:($tag -notmatch '^LEVEL(?:_NAME)?$')
    }
    $floor=if($attrFloor){$attrFloor}elseif($title.Kind -ceq 'plan' -and $title.Floor){[string]$title.Floor}elseif($floorMark){[string]$floorMark}else{''}
    $referenceId='G'+$Drawing.Id.Substring(1)
    $identity=@($referenceId,$Drawing.Sha,[string]$Space.name,$handle,$kind,$tag) -join [char]31
    # Attributes can share their parent block handle. Tag plus exact position/text disambiguate repeated tags.
    if($kind -ceq 'Attribute'){$identity+=[char]31+([string]$x+'|'+[string]$y+'|'+$source)}
    $stable='AT'+(E-Hash ([Text.Encoding]::UTF8.GetBytes($identity)))
    $label=if($tag){$tag+' · '+$source}else{$source}
    [pscustomobject]@{
        StableKey=$stable;DrawingId=$referenceId;DrawingSha=$Drawing.Sha;DrawingName=$Drawing.Name
        Label=(ADT-Trim $label 200);SourceText=$source;Handle=$handle;Layer=$layer
        Layout=[string]$Space.name;Category=$category;Kind=$kind;CadType=$parentKind
        Query=$query;Code=$code;X=$x;Y=$y;Tag=$tag;Block=$block;CanFocus=$true
        IsLegend=[bool]$legend;IsLegendHeading=[bool]$legendHeading
        TextHeight=$(if(!$AsBlock){ADT-Number $Row.height});ViewId='';ViewTitle='';ViewBasis='';ViewEvidence='';ViewBounds=@();Room='';RoomBasis='';RoomEvidence='';RoomBounds=@();NearRoom='';NearRoomHandle=''
        Floor=$floor;FloorBasis=$(if($attrFloor){'층 속성'}elseif($floor){'항목의 층 표기'}else{''});FileFloorHint=''
        SheetGroup=$(if($floor){$floor}elseif($Space.space -ceq 'paper'){'배치 · '+$Space.name}else{'층 미지정'})
        LegendKey='';LegendLabel=$legendLabel
    }
}
function ADT-PacketPdfRows($Project,$Docs,[int]$OnlyPage=0,[switch]$ForEvidence,$VerifiedHancom=$null){
    $base=Join-Path $Project.Path '검토 준비'
    if(![IO.Directory]::Exists($base) -or !$Docs.Count){return}
    AP-AssertPlain $base
    $chosen=@{}
    foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction Stop | Where-Object {$_.Name -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-ArtCraftUnconfirmedPacket $_.FullName)} | Sort-Object Name -Descending)){
        try{
            AP-AssertPlain $dir.FullName
            if(Test-ArtCraftUnconfirmedPacket $dir.FullName){continue}
            $m=AS-ReadJson (Join-Path $dir.FullName '검토자료.json') 4MB
            if($m.Data.schema -cne 'artcraft.review-prep.v1' -or $m.Data.project -cne $Project.Case -or $m.Data.sources.Count -gt 300){continue}
            $out=Join-Path $dir.FullName '추출 자료'
            AP-AssertPlain $out
            $receipt=(AS-ReadJson (Join-Path $out 'coverage.json') 4MB).Data
            if($receipt.schema -cne 'artcraft.review-extract.v1' -or $receipt.status -cnotin 'partial','artifacts_ready' -or
               $receipt.manifest_sha256 -cne $m.Hash -or $receipt.sources.Count -ne $m.Data.sources.Count){continue}
            for($i=0;$i -lt $m.Data.sources.Count;$i++){
                $src=$m.Data.sources[$i];$r=$receipt.sources[$i]
                if($src.kind -cne 'document' -or $r.kind -cne 'document' -or $r.status -cnotin 'partial','artifacts_ready' -or
                   $r.id -cne ('S'+($i+1)) -or $r.folder -cne ('source-{0:D3}' -f ($i+1)) -or $r.source_reverified -ne $true -or
                   $r.sha256 -cne $src.sha256 -or $r.name -cne $src.name -or $r.page_index -cne 'pages.json'){continue}
                $matches=@($Docs|Where-Object {
                    ($_.Name -ceq $src.name -and $_.Sha -ceq $src.sha256) -or (HPA-SourceMatches $_ $src $r $dir.Name)
                })
                if($matches.Count -ne 1){continue}
                $d=$matches[0]
                try{
                    $null=E-OriginalPath $Project.Path $d
                    if(!(HPA-SourceMatches $d $src $r $dir.Name)){
                        $suffix=if($d.PdfStorage -ceq 'hancom-named-v1'){'/originals/'+$d.Id+'/'+$d.Name}else{'/originals/'+$d.Id+[string]$d.Ext}
                        if(!([string]$src.path).Replace([char]92,'/').EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)){continue}
                    }
                    $derived=''
                    if(HPAR-IsHancom $d){
                        $artifact=if($ForEvidence){$VerifiedHancom}else{HPAR-Find $Project.Path $d}
                        if(!$artifact -or $artifact.Sha -cne $r.hancom_pdf_sha -or $artifact.Folder -ine $dir.FullName){continue}
                        $derived=$artifact.Sha
                    }
                    $leaf=Join-Path $out $r.folder
                    AP-AssertPlain $leaf
                    # Bound the size of untrusted JSON but do not cut off physical pages.
                    $pages=(AS-ReadJson (Join-Path $leaf 'pages.json') 64MB).Data.pages
                    foreach($p in $pages){
                        $page=[int]$p.page
                        if($page -lt 1 -or ($OnlyPage -and $OnlyPage -ne $page) -or $p.words -cne ('page-{0:D4}.words.json' -f $page) -or
                           $p.words_sha256 -cnotmatch '^[a-f0-9]{64}$'){continue}
                        $key=$d.Id+'|'+$page
                        if($chosen.ContainsKey($key)){continue}
                        try{
                            $words=AS-ReadJson (Join-Path $leaf $p.words) 64MB
                            if($words.Hash -cne $p.words_sha256 -or $words.Data.page -ne $page){continue}
                            $rows=@($words.Data.words|Where-Object { @($_.reading_path).Count -eq 4 -and $_.text }|
                                Group-Object -Property {(($_.reading_path|Select-Object -First 3|ForEach-Object {'{0:D6}' -f [int]$_}) -join '.')} | Sort-Object Name |
                                ForEach-Object {
                                    $line=($_.Group|ForEach-Object {[string]$_.text}) -join ' '
                                    if($line.Trim()){
                                        for($at=0;$at -lt $line.Length;$at+=$take){
                                            $take=[Math]::Min(8000,$line.Length-$at)
                                            if($at+$take -lt $line.Length -and [char]::IsHighSurrogate($line[$at+$take-1])){$take--}
                                            $line.Substring($at,$take)
                                        }
                                    }
                                })
                            if(!$rows.Count){continue}
                            $chosen[$key]=$true
                            [pscustomobject]@{DocId=$d.Id;Sha=$d.Sha;Page=$page;Lines=$rows;Origin=$(if($derived){'hancom:'+ $derived}else{'쪽별 추출 본문'});Partial=($r.status -ceq 'partial' -or @($p.issues|Where-Object {$_}).Count -gt 0)}
                            if($ForEvidence -and $OnlyPage){return}
                        }catch{}
                    }
                }catch{}
            }
        }catch{}
    }
}
function ADT-IsSpecPdf($Doc,$Project,$TagMap=$null){
    $Doc -and ($Doc.Ext -ceq '.pdf' -or (HPAR-IsHancom $Doc)) -and (SR-IsSpec $Project $Doc $TagMap)
}
function ADT-CollectPdfRows($Project,$Catalog,[switch]$AllDocuments){
    $tags=Get-ArtCraftIntakeTagMap $Project
    $docs=@(if($AllDocuments){
        $Catalog|Where-Object {$_.Ext -ceq '.pdf' -or (HPAR-IsHancom $_)}|Sort-Object @{Expression={[int]!(ADT-IsSpecPdf $_ $Project $tags)}}
    }else{$Catalog|Where-Object {ADT-IsSpecPdf $_ $Project $tags}})
    $done=@{}
    ADT-PacketPdfRows $Project $docs | ForEach-Object {
        $entry=$_
        $done[$entry.DocId+'|'+$entry.Page]=$true
        $entry
    }
    foreach($d in $docs){
        try{
            $null=E-OriginalPath $Project.Path $d
            if($d.CacheSha -cnotmatch '^[a-f0-9]{64}$'){continue}
            $pages=[ordered]@{}
            foreach($part in @(E-Parts $Project.Path $d)){
                if([string]$part.Location -cnotmatch '^PDF ([1-9][0-9]{0,8})쪽'){continue}
                $page=[int]$Matches[1]
                if($done.ContainsKey($d.Id+'|'+$page)){continue}
                $pageKey=[string]$page
                if(!$pages.Contains($pageKey)){$pages.Add($pageKey,[Collections.Generic.List[string]]::new())}
                foreach($l in ([string]$part.Text -split '\r?\n' | Select-Object -First 80)){
                    $ln=ADT-Trim $l 1700
                    if($ln -and $pages[$pageKey].Count -lt 400){$pages[$pageKey].Add($ln)}
                }
            }
            foreach($page in $pages.Keys){
                if(!$pages[$page].Count){continue}
                $done[$d.Id+'|'+$page]=$true
                [pscustomobject]@{DocId=$d.Id;Sha=$d.Sha;Page=[int]$page;Lines=$pages[$page].ToArray();Origin='쪽별 발췌 기록';Partial=$true}
            }
        }catch{}
    }
}
# Browser outline uses a shared SQL key for floor/layout summaries and scoped reads.
function ADT-FloorSql {
@'
CASE
 WHEN coalesce(json_extract(content,'$.SheetGroup'),'') COLLATE NOCASE NOT IN ('','층 미지정','층 미확인','모형','Model')
 THEN json_extract(content,'$.SheetGroup')
 WHEN coalesce(json_extract(content,'$.Layout'),'') COLLATE NOCASE NOT IN ('','Model','모형')
 THEN '배치 · '||json_extract(content,'$.Layout')
 ELSE '층 표기 미확인'
END
'@
}
function ADT-ReviewTreeDb($Project){
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return}
    if(@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name IN ('ac_tree_snapshot','ac_tree_entry');" -ReadOnly).Count -ne 2){return}
    $meta=@(AD-Query $db "SELECT version,partial,drawings AS ids FROM ac_tree_snapshot WHERE id=1;" -ReadOnly)
    if($meta.Count -eq 1 -and $meta[0].version -eq $script:ADTRev){[pscustomobject]@{Db=$db;Meta=$meta[0]}}
}
function Get-ArtCraftDrawingTreeOutline($Project){
    $drawings=@(Get-ArtCraftDrawingRegistry $Project)
    $ready=if($drawings.Count){ADT-ReviewTreeDb $Project}
    $floors=@()
    if($ready){
        $id="json_extract(content,'$.DrawingId')"
        $sha="json_extract(content,'$.DrawingSha')"
        $floor=ADT-FloorSql
        $valid=@(foreach($d in $drawings){'('+(AD-Literal $d.Id)+','+(AD-Literal $d.Sha)+')'})
        $floors=@(AD-Query $ready.Db ("WITH active(id,sha) AS (VALUES "+($valid -join ',')+") SELECT $id AS DrawingId,$sha AS DrawingSha, $floor AS Floor, count(*) AS Rows FROM ac_tree_entry JOIN active ON active.id=$id AND active.sha=$sha GROUP BY 1,2,3;") -ReadOnly)
    }
    $done=if($ready){@($ready.Meta.ids -split '\|')}else{@()}
    [pscustomobject]@{RootOnly=$true;Prepared=$false;Drawings=$drawings;Floors=$floors;Entries=@();Partial=[bool]($ready -and $ready.Meta.partial);MissingDrawings=@($drawings|Where-Object {$_.Id -cnotin $done}|ForEach-Object Name)}
}
function Get-ArtCraftDrawingTreeFloorEntries($Project,[string]$DrawingId,[string]$DrawingSha,[string]$Floor){
    $current=@(Get-ArtCraftDrawingRegistry $Project|Where-Object {$_.Id -ceq $DrawingId -and $_.Sha -ceq $DrawingSha})
    if($current.Count -ne 1){throw '도면 개정이 바뀌었습니다.'}
    $ready=ADT-ReviewTreeDb $Project
    if(!$ready){return}
    $floorSql=ADT-FloorSql
    $same="json_extract(content,'$.DrawingId')=$(AD-Literal $DrawingId) AND json_extract(content,'$.DrawingSha')=$(AD-Literal $DrawingSha) AND ($floorSql)=$(AD-Literal $Floor)"
    $last=0L
    do{
        $chunk=@(AD-Query $ready.Db ("SELECT ordinal,content FROM ac_tree_entry WHERE ordinal>$last AND $same ORDER BY ordinal LIMIT 1200;") -ReadOnly)
        foreach($r in $chunk){
            $last=[long]$r.ordinal
            $e=ConvertFrom-Json -InputObject $r.content -ErrorAction Stop
            if($e.StableKey -cmatch '^AT[a-f0-9]{64}$' -and $e.DrawingId -ceq $DrawingId -and $e.DrawingSha -ceq $DrawingSha){$e}
        }
    }while($chunk.Count -eq 1200)
}

function Get-ArtCraftDrawingTreeSnapshot($Project){
    $rows=@(Get-ArtCraftDrawingRegistry $Project)
    $empty=[pscustomobject]@{Entries=@();DrawingCount=$rows.Count;MissingDrawings=@($rows|ForEach-Object Name);Partial=$false;Prepared=$false}
    if(!$Project){return $empty}
    $db=AD-ProjectDb $Project
    if(![IO.File]::Exists($db)){return $empty}
    if(!@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_tree_snapshot';" -ReadOnly).Count){return $empty}
    $meta=@(AD-Query $db "SELECT version, partial, drawings AS ids FROM ac_tree_snapshot WHERE id=1;" -ReadOnly)
    if($meta.Count -ne 1 -or $meta[0].version -ne $script:ADTRev){return $empty}
    $valid=@{}
    foreach($r in $rows){$valid[$r.Id]=$r.Sha}
    $entries=@(
        $last=0L
        do{
            $chunk=@(AD-Query $db ("SELECT ordinal,content FROM ac_tree_entry WHERE ordinal>$last ORDER BY ordinal LIMIT 1200;") -ReadOnly)
            foreach($r in $chunk){
                $last=[long]$r.ordinal
                $e=$r.content|ConvertFrom-Json -ErrorAction Stop
                if($e.StableKey -cmatch '^AT[a-f0-9]{64}$' -and $valid[$e.DrawingId] -ceq $e.DrawingSha){$e}
            }
        }while($chunk.Count -eq 1200)
    )
    $preparedIds=@($meta[0].ids -split '\|')
    [pscustomobject]@{Entries=$entries;DrawingCount=$rows.Count;MissingDrawings=@($rows|Where-Object {$_.Id -cnotin $preparedIds}|ForEach-Object Name);
        Partial=[bool]$meta[0].partial;Prepared=$true}
}
function Update-ArtCraftDrawingTree($Project,$Catalog){
    $db=AD-ProjectDb $Project
    $drawings=@(Get-ArtCraftDrawingRegistry $Project)
    $parts=@(AS-CadArtifacts $Project $drawings)
    $rows=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $scanned=[Collections.Generic.List[string]]::new()
    $partial=$false
    $map=@{};foreach($d in $drawings){$map[$d.Id]=$d}
    foreach($src in $parts){
        $d=$map[$src.Id]
        if(!$d){continue}
        try{
            $leaf=Split-Path -Parent (Split-Path -Parent $src.BytesPath)
            AP-AssertPlain $leaf
            $layouts=(AS-ReadJson (Join-Path $leaf 'layouts.json') 4MB).Data
            $scanned.Add($d.Id)
            if($src.Partial){$partial=$true}
            foreach($space in @($layouts.processed)){
                if($space.issues -contains 'layout_unverified' -or $space.folder -cnotmatch '^space-\d{3,9}$' -or
                   !$space.name -or $space.name.Length -gt 170 -or $space.name -match '[\u0000-\u001f]' -or
                   $space.space -cnotin 'model','paper' -or (($space.name -ceq 'Model') -ne ($space.space -ceq 'model'))){
                    $partial=$true;continue
                }
                $dir=Join-Path $leaf $space.folder
                AP-AssertPlain $dir
                $spaceStart=$rows.Count
                $frames=[Collections.Generic.List[object]]::new()
                $roomPolys=[Collections.Generic.List[object]]::new()
                foreach($kind in 'texts','entities'){
                    $meta=$space.$kind
                    if($meta.file -cne ($kind+'.jsonl') -or !$meta.sha256){if([int]$meta.observed -gt 0){$partial=$true};continue}
                    if([long]$meta.observed -ne [long]$meta.expected){$partial=$true}
                    try{
                        ADT-ReadJsonLines (Join-Path $dir $meta.file) $meta -Entities:($kind -ceq 'entities') | ForEach-Object {
                            $r=$_
                            if($kind -ceq 'entities'){
                                $frame=ADT-Frame $r
                                if($frame){if($frames.Count -lt 400){$frames.Add($frame)}else{$partial=$true}}
                                $poly=ADTV-Polygon $r
                                if($poly){if($roomPolys.Count -lt 1200){$roomPolys.Add($poly)}else{$partial=$true}}
                            }
                            $one=ADT-MakeEntry $d $space $r ($kind -ceq 'entities')
                            if($one -and $seen.Add($one.StableKey)){$rows.Add($one)}
                        }
                    }catch{$partial=$true}
                }
                if($rows.Count -gt $spaceStart){
                    $group=@($rows.GetRange($spaceStart,$rows.Count-$spaceStart).ToArray())
                    ADT-ApplyFloors $group $frames.ToArray() $space $d.Name
                    ADTV-Apply $group $frames.ToArray() $roomPolys.ToArray()
                }
            }
        }catch{$partial=$true}
    }
    # Link only an explicit legend item and an object sharing that key on the same sheet.
    $legends=@{}
    foreach($r in $rows){
        if(!$r.IsLegend -or !$r.Code -or !$r.LegendLabel){continue}
        $k=$r.DrawingId+'|'+$r.Layout+'|'+$r.Code
        if(!$legends.ContainsKey($k)){$legends[$k]=$r}else{$legends[$k]=$false}
    }
    foreach($r in $rows){
        if($r.IsLegend -or !$r.Code){continue}
        $v=$legends[$r.DrawingId+'|'+$r.Layout+'|'+$r.Code]
        if($v){$r.LegendKey=$v.StableKey;$r.LegendLabel=$v.LegendLabel;$r.Category='기호 · '+$r.Code}
    }
    try{ADL-Attach $rows}catch{Write-ArtCraftDiagnosticFailure Extract cad_legend_overlay_failed '-' $_}
    # Resolve all page sources before opening the destination transaction: old
    # intake-cache/role reads can initialize SQLite themselves. Spool bounded
    # page rows to the project's scratch disk, not a whole-project RAM buffer.
    $pdfState=@{Partial=$partial;Indexed=@{}}
    $scratch=Join-Path $Project.Path 'scratch'
    AP-EnsureDir $scratch
    AP-AssertPlain $scratch
    $pdfStagePath=Join-Path $scratch ('.pdf-index-'+[Guid]::NewGuid().ToString('N')+'.tmp')
    $encoding=[Text.UTF8Encoding]::new($false,$true)
    $pdfStage=[IO.FileStream]::new($pdfStagePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,
        [IO.FileShare]::None,65536,[IO.FileOptions]::DeleteOnClose)
    try{
        $pdfWriter=[IO.StreamWriter]::new($pdfStage,$encoding,65536,$true)
        try{
            ADT-CollectPdfRows $Project $Catalog -AllDocuments | ForEach-Object {
                $p=$_
                $json=ConvertTo-Json -InputObject @($p.Lines) -Compress -Depth 3
                $pdfWriter.WriteLine("INSERT INTO ac_tree_pdf VALUES($(AD-Literal $p.DocId),$(AD-Literal $p.Sha),$($p.Page),$(AD-Literal $json),$(AD-Literal $p.Origin));")
                $key=$p.DocId+'|'+$p.Sha;$pdfState.Indexed[$key]=[int]$pdfState.Indexed[$key]+1
                if($p.Partial){$pdfState.Partial=$true}
            }
        }finally{$pdfWriter.Dispose()}
        $pdfStage.Position=0
        # Replace derived index as a single transaction. Operator notes live outside these tables.
        # Optional query accelerator: the source tables above remain authoritative.
        $fts=$false
        if([IO.File]::Exists($db)){
            try{$fts=@(AD-Query $db "SELECT 1 AS ready FROM pragma_module_list WHERE name='fts5';" -ReadOnly).Count -gt 0}catch{}
        }
        $searchTables=@'
CREATE VIRTUAL TABLE IF NOT EXISTS ac_chat_pdf_fts USING fts5(lines,content='ac_tree_pdf',tokenize='trigram');
INSERT INTO ac_chat_pdf_fts(ac_chat_pdf_fts) VALUES('rebuild');
'@

        $null=Invoke-ArtCraftSqlite $db @'
CREATE TABLE IF NOT EXISTS ac_tree_snapshot (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL, partial INTEGER NOT NULL, drawings TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ac_tree_entry (stable_key TEXT PRIMARY KEY, ordinal INTEGER NOT NULL, content TEXT NOT NULL CHECK(json_valid(content)));
CREATE INDEX IF NOT EXISTS ac_tree_entry_ordinal ON ac_tree_entry(ordinal);
CREATE TABLE IF NOT EXISTS ac_tree_pdf (doc_id TEXT NOT NULL, sha TEXT NOT NULL, page INTEGER NOT NULL, lines TEXT NOT NULL CHECK(json_valid(lines)), origin TEXT NOT NULL, PRIMARY KEY(doc_id,page));
BEGIN IMMEDIATE;
DROP TABLE IF EXISTS ac_chat_pdf_fts;
DROP TABLE IF EXISTS ac_chat_cad_fts;
DELETE FROM ac_tree_snapshot;
DELETE FROM ac_tree_entry;
DELETE FROM ac_tree_pdf;
'@ -Write {
        param($writer)
        $num=0
        foreach($entry in $rows){
            $num++
            $json=ConvertTo-Json -InputObject $entry -Compress -Depth 5
            $writer.WriteLine("INSERT INTO ac_tree_entry VALUES($(AD-Literal $entry.StableKey),$num,$(AD-Literal $json));")
        }
            $pdfReader=[IO.StreamReader]::new($pdfStage,$encoding,$false,65536,$true)
            try{
                while($null -ne ($sqlLine=$pdfReader.ReadLine())){$writer.WriteLine($sqlLine)}
            }finally{$pdfReader.Dispose()}
            $writer.WriteLine("INSERT INTO ac_tree_snapshot VALUES(1,$script:ADTRev,$([int]$pdfState.Partial),$(AD-Literal ($scanned -join '|'))); COMMIT;")
        }
    }finally{$pdfStage.Dispose()}
    if($fts){
        try{AD-Exec $db ("BEGIN IMMEDIATE;"+[Environment]::NewLine+$searchTables+[Environment]::NewLine+"COMMIT;")}
        catch{Write-ArtCraftDiagnosticFailure Extract chat_index_accelerator_failed '-' $_}
        try{AD-Exec $db @'
BEGIN IMMEDIATE;
CREATE VIRTUAL TABLE IF NOT EXISTS ac_chat_cad_fts USING fts5(searchable,content='',tokenize='trigram');
INSERT INTO ac_chat_cad_fts(rowid,searchable)
 SELECT rowid,coalesce(json_extract(content,'$.Label'),'')||' '||coalesce(json_extract(content,'$.SourceText'),'')||' '||
 coalesce(json_extract(content,'$.Layout'),'')||' '||coalesce(json_extract(content,'$.ViewTitle'),'')||' '||
 coalesce(json_extract(content,'$.Floor'),'')||' '||coalesce(json_extract(content,'$.Room'),'')||' '||
 coalesce(json_extract(content,'$.Layer'),'')||' '||coalesce(json_extract(content,'$.Block'),'')||' '||
 coalesce(json_extract(content,'$.LegendLabel'),'')||' '||coalesce(json_extract(content,'$.Handle'),'') FROM ac_tree_entry;
COMMIT;
'@}catch{Write-ArtCraftDiagnosticFailure Extract chat_cad_accelerator_failed '-' $_}
    }
    $snapshot=Get-ArtCraftDrawingTreeSnapshot $Project
    $indexed=$pdfState.Indexed
    $pdfTags=Get-ArtCraftIntakeTagMap $Project
    $coverage=@(foreach($d in @($Catalog|Where-Object {$_.Case -ceq $Project.Case -and (Test-ArtCraftPdfDrawing $_ $pdfTags)})){
        [pscustomobject]@{Name=$d.Name;Sha=$d.Sha;Pages=[int]$indexed[([string]$d.Id+'|'+[string]$d.Sha)]}
    })
    $snapshot|Add-Member -NotePropertyName PdfCoverage -NotePropertyValue $coverage -Force
    $snapshot
}
function Resolve-ArtCraftDrawingTreeEntry($Project,$Entry){
    if(!$Project -or !$Entry -or $Entry.StableKey -cnotmatch '^AT[a-f0-9]{64}$'){throw '도면 항목을 다시 선택하세요.'}
    $db=AD-ProjectDb $Project
    $one=@(AD-Query $db "SELECT content FROM ac_tree_entry WHERE stable_key=$(AD-Literal $Entry.StableKey) LIMIT 1;" -ReadOnly)
    if($one.Count -ne 1){throw '현재 프로젝트의 도면 추출 항목이 아닙니다.'}
    $r=$one[0].content|ConvertFrom-Json -ErrorAction Stop
    if($r.DrawingId -cnotmatch '^G[a-f0-9]{32}$' -or $r.DrawingSha -cnotmatch '^[a-f0-9]{64}$' -or $r.Handle -cnotmatch '^[A-F0-9]{1,16}$' -or
       [string]$r.Layout -cnotmatch '^[^\u0000-\u001f]{1,170}$' -or $r.Kind -cnotin 'Text','Attribute','Block' -or
       $r.DrawingId -cne $Entry.DrawingId -or $r.DrawingSha -cne $Entry.DrawingSha){throw '도면 위치 정보가 바뀌었습니다.'}
    $r
}
function Get-ArtCraftDrawingTreeSpecs($Project,$Catalog,$Entry){
    $r=Resolve-ArtCraftDrawingTreeEntry $Project $Entry
    $docIndex=@{}
    $tags=Get-ArtCraftIntakeTagMap $Project
    foreach($d in @($Catalog | Where-Object {ADT-IsSpecPdf $_ $Project $tags})){
        try{$null=E-OriginalPath $Project.Path $d;$docIndex[$d.Id]=$d}catch{}
    }
    if(!$docIndex.Count){return}
    $sourceText=ADT-Normal $r.SourceText
    $needle=[string]$r.Code
    $exact=($needle -cmatch '^[A-Z]{1,10}[-_][0-9]{1,6}[A-Z]?$')
    if(!$exact){
        foreach($possible in @('IDF','MDF','UTP','CCTV','출입통제','접지','광케이블','예비 배관','방화구획','전선관','스프링클러','감지기')){
            if($sourceText -match ('(?<![A-Z0-9])'+[regex]::Escape($possible)+'(?![A-Z0-9])')){$needle=$possible;break}
        }
        if(!$needle -and $r.Tag.Length -ge 3 -and $r.Tag.Length -le 35){$needle=$r.Tag}
    }
    if(!$needle -or $needle.Length -gt 75){return}
    $pattern='(?<![A-Z0-9_-])'+[regex]::Escape($needle)+'(?![A-Z0-9_-])'
    $drawingFields=ADT-ShortSpecFields $sourceText
    $output=[Collections.Generic.List[object]]::new()
    $db=AD-ProjectDb $Project
    $ids=(@($docIndex.Keys|ForEach-Object {AD-Literal $_}) -join ',')
    # Exact/keyword hits are fetched from typed, page-preserving cache.
    $sql="SELECT doc_id,sha,page,lines,origin FROM ac_tree_pdf WHERE doc_id IN ($ids) AND instr(lower(lines),lower($(AD-Literal $needle)))>0 ORDER BY page,doc_id LIMIT 30;"
    foreach($p in @(AD-Query $db $sql -ReadOnly)){
        $d=$docIndex[$p.doc_id]
        if(!$d -or $d.Sha -cne $p.sha -or ([int]$p.page -lt 1)){continue}
        $decoded=ConvertFrom-Json -InputObject $p.lines -ErrorAction Stop
        $lines=@(foreach($rawLine in @($decoded)){[string]$rawLine})
        for($i=0;$i -lt $lines.Count;$i++){
            $line=ADT-Normal $lines[$i]
            if($line -notmatch $pattern){continue}
            $one=ADT-ShortSpecFields $line
            $snippet=$line
            $anchor=@((ADT-Codes $line)|Sort-Object -Unique)
            $anchored=$exact -and $anchor.Count -eq 1 -and $anchor[0] -ceq $needle
            if($anchored -and !$one.Count -and ($i+1) -lt $lines.Count){
                $near=ADT-Normal $lines[$i+1]
                # Treat a bare printed key as a heading, not an arbitrary mention elsewhere.
                if($line -match ($pattern+'\s*$') -and $near -notmatch '^[\s|·\[\(]*[A-Z]{1,10}[-_]\d{1,6}[A-Z]?(?![A-Z0-9_-])' -and
                    $near -notmatch '(?i)(?:제\s*[0-9]+\s*조|적용 범위|교육용|예시 공사|^\d+/\d+$)'){
                    $snippet=($line+' '+$near)
                    $one=ADT-ShortSpecFields $snippet
                }
            }
            $status='관련 문구';$checks=[Collections.Generic.List[object]]::new()
            if($anchored -and
                $snippet -notmatch '(?i)(또는|이상|이하|미만|초과|범위|택\s*1|대체|권장|예외|참고용|적용하지|아닌|아니|제외|금지|필요시|있는 경우|가상 검토)'){
                foreach($key in 'CD관','UTP 등급','UTP 수량'){
                    if(!$drawingFields.ContainsKey($key) -or !$one.ContainsKey($key)){continue}
                    $checks.Add([pscustomobject]@{Field=$key;Drawing=$drawingFields[$key];Spec=$one[$key];Matches=($drawingFields[$key] -ceq $one[$key])})
                }
                if($checks.Count){$status=if(@($checks|Where-Object {!$_.Matches}).Count){'표기 차이'}else{'표기 일치'}}
            }
            $output.Add([pscustomobject]@{DocId=$d.Id;DocName=$d.Name;Sha=$d.Sha;Page=[int]$p.page;
                Quote=(ADT-Trim $snippet 550);Keyword=$needle;Status=$status;FieldChecks=$checks.ToArray();Origin=$p.origin})
            if($output.Count -ge 36){break}
        }
        if($output.Count -ge 36){break}
    }
    $output | Sort-Object @{Expression={if($_.Status -ceq '표기 차이'){0}elseif($_.Status -ceq '표기 일치'){1}else{2}}},DocName,Page |
        Select-Object -First 8
}
function ADT-ViewCommand([int]$Port,[ValidateSet('layout.set','layout.list','entities','zoom')][string]$Command,[hashtable]$Parameters){
    $token=Read-CraftNavigationToken $Port Inspect
    Invoke-CraftTransport -Port $Port -Action Inspect -Request @{id=1;token=$token;method='engine.execute';params=@{command=$Command;params=$Parameters}}
}
function Show-ArtCraftDrawingTreeEntry($Project,$Entry,[int]$Port,[ValidateRange(15,100)][int]$Zoom=85){
    Invoke-ArtCraftRegisteredCadNavigation {
        param($attempt,$reconnect)
        Show-ArtCraftDrawingTreeEntryOnce $Project $Entry $Port $Zoom $attempt -Reconnect:$reconnect
    }
}
function Show-ArtCraftDrawingTreeEntryOnce($Project,$Entry,[int]$Port,[int]$Zoom,$Attempt,[switch]$Reconnect){
    $r=Resolve-ArtCraftDrawingTreeEntry $Project $Entry
    $reg=Get-ArtCraftVerifiedDrawingRegistration $Project ([pscustomobject]@{ProjectId=$Project.Id;DrawingId=$r.DrawingId;Sha=$r.DrawingSha})
    $work=Get-ArtCraftRegisteredDrawingWork $Project $reg
    $id=Open-ArtCraftRegisteredDrawingOnce $Project $reg $Port $Attempt -Reconnect:$Reconnect
    if($r.Layout -cne 'Model'){
        if((Get-CraftIdentity $Port).fingerprint -cne $id.fingerprint){throw '열린 도면이 바뀌었습니다.'}
        $all=@(ADT-ViewCommand $Port 'layout.list' @{})
        if(@($all|Where-Object name -CEQ $r.Layout).Count -ne 1){throw '등록 도면에 이 배치가 없습니다.'}
        $null=ADT-ViewCommand $Port 'layout.set' @{name=$r.Layout}
        $all=@(ADT-ViewCommand $Port 'layout.list' @{})
        if(@($all|Where-Object {$_.current -and $_.name -ceq $r.Layout}).Count -ne 1){throw '이 배치를 화면에서 확인하지 못했습니다.'}
        $id=Get-CraftIdentity $Port $r.Layout
    }elseif($id.info.space -cne 'Model'){throw '모형 화면을 확인하지 못했습니다.'}
    Assert-CraftActivePath $id.info $work.DrawingPath
    if($id.info.dirty -ne $false -or $id.info.blockEditor -or (Get-CraftDiskSha $work.DrawingPath) -cne $r.DrawingSha -or
       (Get-CraftIdentity $Port $r.Layout).fingerprint -cne $id.fingerprint){throw '도면이 바뀌었습니다. 전처리 결과를 다시 확인하세요.'}
    # Select a verified handle from the same revision; inspect the selected object before zooming.
    $selected=Invoke-Craft $Port Select $r.Handle
    if($selected.selected -ne 1 -or $selected.handles[0] -ine $r.Handle){throw '도면에서 이 객체를 선택할 수 없습니다.'}
    $observed=ADT-ViewCommand $Port entities @{selected=$true;limit=2}
    $matches=@($observed.entities|Where-Object { $_.handle -ieq $r.Handle -and $_.layer -ceq $r.Layer })
    if($matches.Count -ne 1){throw '선택한 객체의 번호와 레이어를 확인하지 못했습니다.'}
    $live=$matches[0]
    if($r.Kind -eq 'Block' -and ($live.geometry.type -cne 'insert' -or (ADT-Trim $live.geometry.block 190) -cne $r.Block)){throw '현재 블록이 추출 항목과 다릅니다.'}
    if($r.Kind -eq 'Attribute' -and ($live.geometry.type -cne 'insert' -or
       !@($live.geometry.attribs|Where-Object { (ADT-Trim $_.tag 140) -ceq $r.Tag -and (ADT-Trim $_.text.value 1400) -ceq $r.SourceText }).Count)){
        throw '현재 블록 속성이 추출 항목과 다릅니다.'
    }
    if($r.Kind -eq 'Text' -and $r.CadType -cne $live.type){
        # Rich text can use a friendly space in texts output that entities omits.
        if(($r.CadType -replace '\s','') -ine ($live.type -replace '\s','')){throw '현재 객체 유형이 추출 항목과 다릅니다.'}
    }
    if((Get-CraftIdentity $Port $r.Layout).fingerprint -cne $id.fingerprint){throw '확대 전 도면이 바뀌었습니다.'}
    $null=Invoke-Craft $Port Zoom
    if($Zoom -lt 100){$null=Invoke-Craft $Port ZoomContext ([string]$Zoom)}
    $checked=Get-CraftIdentity $Port $r.Layout
    if($checked.fingerprint -cne $id.fingerprint -or @($checked.info.selection) -inotcontains $r.Handle){throw '이동 후 같은 도면 객체를 확인하지 못했습니다.'}
    $checked
}
