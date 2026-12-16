#Requires -Version 5.1
function Get-ArtCraftOriginalTextParts([string]$Path){
    $raw=[IO.File]::ReadAllBytes($Path)
    if($raw.Length -gt 16MB){throw 'SOURCE_TOO_LARGE'}
    $ms=New-Object IO.MemoryStream(,$raw)
    $utf8=New-Object Text.UTF8Encoding($false,$true)
    $reader=New-Object IO.StreamReader($ms,$utf8,$true)
    try{
        $i=0
        while($null -ne ($line=$reader.ReadLine())){
            $i++
            # Preserve physical line numbering and original line contents.
            if($line.Length -le 8000){[pscustomobject]@{Location=('줄 '+$i);Text=$line}}
            else{
                for($off=0;$off -lt $line.Length;$off+=8000){
                    $len=[Math]::Min(8000,$line.Length-$off)
                    [pscustomobject]@{Location=('줄 '+$i+' · '+($off+1)+'~'+($off+$len)+'열');Text=$line.Substring($off,$len)}
                }
            }
        }
    }finally{$reader.Dispose()}
}
function Get-ArtCraftCompleteParts([string]$Root,$Doc,[int]$Page=0){
    $path=E-OriginalPath $Root $Doc
    if($Doc.Ext -cin '.txt','.md','.csv','.json'){
        if(!$Page){Get-ArtCraftOriginalTextParts $path}
        return
    }
    $pdf=$Doc.Ext -ceq '.pdf'
    $hancom=HPAR-IsHancom $Doc
    $render=if($hancom){HPAR-Find $Root $Doc}
    if($Page -and !$pdf -and !$render){return}
    $seen=[Collections.Generic.HashSet[int]]::new()
    if($pdf -or $render){
        foreach($entry in (ADT-PacketPdfRows ([pscustomobject]@{Path=$Root;Case=$Doc.Case}) @($Doc) -OnlyPage $Page -ForEvidence -VerifiedHancom $render)){
            if(!$entry -or $entry.DocId -cne $Doc.Id -or $entry.Sha -cne $Doc.Sha){continue}
            if(!$seen.Add([int]$entry.Page)){continue}
            $line=0
            foreach($txt in $entry.Lines){
                if(!$txt.Trim()){continue}
                $line++
                [pscustomobject]@{Location=('PDF '+$entry.Page+'쪽 · '+$line+'번 추출 블록');Text=$txt;
                    Origin=$(if($render){'hancom_rendered_text'}else{'preprocessed_pdf_text'});PhysicalPage=[int]$entry.Page;Partial=[bool]$entry.Partial}
            }
        }
    }
    # Preserve the exact source revision even when falling back to the older intake cache.
    # Supplement unindexed PDF pages; never reinterpret native HWP record numbers as physical pages.
    try{
        foreach($part in @(E-Parts $Root $Doc)){
            if(!$part -or !([string]$part.Text).Trim()){continue}
            if($pdf -and [string]$part.Location -match '^PDF ([1-9][0-9]{0,8})쪽(?:\D|$)'){
                $p=[int]$Matches[1]
                if($seen.Contains($p) -or ($Page -and $p -ne $Page)){continue}
            }elseif($Page -or ($render -and $seen.Count)){continue}
            [pscustomobject]@{Location=[string]$part.Location;Text=[string]$part.Text;Origin='intake_excerpt';Partial=$true}
        }
    }catch{
        # Missing intake cache does not invalidate independently verified page artifacts.
    }
}
function Get-ArtCraftXlsxRelationships($Zip){
    $book=E-ReadXml ($Zip.GetEntry('xl/workbook.xml'))
    $rels=E-ReadXml ($Zip.GetEntry('xl/_rels/workbook.xml.rels'))
    $links=@{}
    foreach($rel in $rels.DocumentElement.ChildNodes){
        if($rel.NodeType -ne 'Element' -or $rel.GetAttribute('TargetMode') -eq 'External'){continue}
        $target=$rel.GetAttribute('Target').TrimStart('/')
        if($target -notlike 'xl/*'){$target='xl/'+$target}
        if($target -cmatch '^xl/worksheets/[^/.\\][^/\\]*\.xml$' -and $target -notmatch '\.\.'){$links[$rel.GetAttribute('Id')]=$target}
    }
    foreach($sheet in $book.SelectNodes("//*[local-name()='sheet']")){
        $link=$sheet.GetAttribute('id','http://schemas.openxmlformats.org/officeDocument/2006/relationships')
        if(!$link){$link=$sheet.GetAttribute('id','http://purl.oclc.org/ooxml/officeDocument/relationships')}
        $name=$sheet.GetAttribute('name');$visibility=$sheet.GetAttribute('state')
        [pscustomobject]@{Name=$name;Visibility=$(if($visibility){$visibility}else{'visible'});Entry=$(if($link){$links[$link]})}
    }
}
function Get-ArtCraftColumnIndex([string]$Cell){
    if($Cell -cnotmatch '^([A-Z]{1,3})[1-9][0-9]*$'){return 0}
    $num=0
    foreach($ch in $Matches[1].ToCharArray()){$num=26*$num+([int]$ch-64)}
    $num
}
# Reads the revision-bound full workbook index. The original copy is still hash-verified by the caller.
function Get-ArtCraftIndexedWorkbookWindow([string]$Root,$Doc,[string]$Sheet,[int]$From,[int]$To,[int]$FromCol,[int]$ToCol,[string]$Search=''){
    if(!(Get-Command AD-RootScope -ErrorAction SilentlyContinue)){return}
    $scope=AD-RootScope $Root
    if(!$scope -or !(Test-Path -LiteralPath $scope.Db -PathType Leaf)){return}
    $db=$scope.Db
    $table=@(AD-Query $db "SELECT 1 AS ready FROM sqlite_schema WHERE type='table' AND name='ac_xlsx_workbook';" -ReadOnly)
    if(!$table.Count){return}
    $k='doc_id='+(AD-Literal ([string]$Doc.Id))+' AND sha='+(AD-Literal ([string]$Doc.Sha))
    $ready=@(AD-Query $db ("SELECT 1 AS ready FROM ac_xlsx_workbook WHERE "+$k+" AND version=1;") -ReadOnly)
    if(!$ready.Count){return}
    if(!$Sheet){
        $rows=@(AD-Query $db ("SELECT name,visibility,readable,rows,last_row FROM ac_xlsx_sheet WHERE "+$k+" ORDER BY ordinal;") -ReadOnly)
        return @{sheets=@(foreach($s in $rows){@{name=$s.name;visibility=$s.visibility;readable=[bool]$s.readable;physical_row_count=$s.rows;last_row_with_xml=$s.last_row}});source='sqlite_full'}
    }
    if($From -lt 1 -or $To -lt $From -or $To -gt 1048576 -or ((!$Search -and $To-$From -gt 79) -or ($Search -and $To-$From -gt 3999)) -or $FromCol -lt 1 -or $ToCol -lt $FromCol -or $ToCol -gt 16384 -or (!$Search -and $ToCol-$FromCol -gt 39)){throw 'XLSX_RANGE_INVALID'}
    $one=@(AD-Query $db ("SELECT ordinal,name,visibility,readable,rows,last_row FROM ac_xlsx_sheet WHERE "+$k+" AND name="+(AD-Literal $Sheet)+";") -ReadOnly)
    if($one.Count -ne 1 -or !$one[0].readable){throw 'XLSX_RANGE_INVALID'}
    $meta=$one[0];$ordinal=[int]$meta.ordinal
    $where=$k+" AND sheet=$ordinal"
    $cells=$where+" AND row_no BETWEEN $From AND $To AND col_no BETWEEN $FromCol AND $ToCol AND (coalesce(value,'')<>'' OR formula IS NOT NULL)"
    if($Search){
        $needle=AD-Literal $Search
        $cells+=" AND (instr(lower(coalesce(value,'')),lower($needle))>0 OR instr(lower(coalesce(formula,'')),lower($needle))>0)"
    }
    # The database is complete. This query returns bounded cell values with explicit continuation so nothing is silently clipped.
    $single=(!$Search -and $From -eq $To -and $FromCol -eq $ToCol)
    $charCap=if($single){65536}else{14500}
    $responseLimit=if($single){65536}else{14500}
    $data=@(AD-Query $db ("SELECT row_no,address,substr(value,1,$charCap) AS value,substr(formula,1,$charCap) AS formula,length(coalesce(value,''))+length(coalesce(formula,''))+32 AS size FROM ac_xlsx_cell WHERE "+$cells+" ORDER BY row_no,col_no LIMIT 181;") -ReadOnly)
    $used=0;$next=0;$oversize=0
    $groups=[Collections.Generic.List[object]]::new()
    foreach($group in ($data|Group-Object row_no)){
        $n=[int]$group.Name
        $len=0;foreach($r in $group.Group){$len+=[int]$r.size}
        $queryClipped=($data.Count -eq 181 -and [int]$data[-1].row_no -eq $n)
        if($queryClipped -or $used+$len -gt $responseLimit){
            $next=$n
            if(!$used){$oversize=$n}
            break
        }
        $used+=$len
        $groups.Add([ordered]@{row=$n;cells=@(foreach($r in $group.Group){[ordered]@{cell=$r.address;value=[string]$r.value;formula=$r.formula}})})
    }
    $merge=@(AD-Query $db ("SELECT address FROM ac_xlsx_merge WHERE "+$where+" AND first_row<=$To AND last_row>=$From ORDER BY first_row,address LIMIT 100;") -ReadOnly)
    if($Search -and !$next -and [int]$meta.last_row -gt $To){$next=$To+1}
    @{sheet=$meta.name;visibility=$meta.visibility;rows=$groups.ToArray();first_row=$From;last_row_requested=$To;first_col=$FromCol;last_col=$ToCol;
      physical_row_count=[int]$meta.rows;last_row_with_xml=[int]$meta.last_row;next_row=$next;narrow_columns_at_row=$oversize;merged=@($merge|ForEach-Object {$_.address});
      source='sqlite_full';note='Indexed from original stored values, without interpreting formula, styles, or the displayed number format. A wide or long result needs a narrower cell range.'}
}
function Get-ArtCraftWorkbookWindow([string]$Root,$Doc,[string]$Sheet,[int]$From,[int]$To,[int]$FromCol,[int]$ToCol,[string]$Search=''){
    if($Doc.Ext -ne '.xlsx'){throw 'XLSX_SOURCE_REQUIRED'}
    $path=E-OriginalPath $Root $Doc
    $indexed=Get-ArtCraftIndexedWorkbookWindow $Root $Doc $Sheet $From $To $FromCol $ToCol $Search
    if($indexed){return $indexed}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($path)
    try{
        $sheets=@(Get-ArtCraftXlsxRelationships $zip)
        if(!$Sheet){return @{sheets=@(foreach($s in $sheets){@{name=$s.Name;visibility=$s.Visibility;readable=[bool]$s.Entry}})}}
        $selected=@($sheets|Where-Object {$_.Name -ceq $Sheet -and $_.Entry})
        if($selected.Count -ne 1 -or $From -lt 1 -or $To -lt $From -or $To -gt 1048576 -or ((!$Search -and $To-$From -gt 79) -or ($Search -and $To-$From -gt 3999)) -or $FromCol -lt 1 -or $ToCol -lt $FromCol -or $ToCol -gt 16384 -or (!$Search -and $ToCol-$FromCol -gt 39)){throw 'XLSX_RANGE_INVALID'}
        $sheetEntry=$zip.GetEntry([string]$selected[0].Entry)
        $xml=E-ReadXml $sheetEntry
        $shared=New-Object 'Collections.Generic.List[string]'
        $si=$zip.GetEntry('xl/sharedStrings.xml')
        if($si){
            $doc=E-ReadXml $si
            foreach($s in $doc.SelectNodes("/*[local-name()='sst']/*[local-name()='si']")){
                $shared.Add((@($s.SelectNodes(".//*[local-name()='t']")|ForEach-Object {$_.InnerText}) -join ''))
            }
        }
        $count=0;$max=0;$used=0;$next=0;$oversize=0
        $rows=@(foreach($row in $xml.SelectNodes("//*[local-name()='sheetData']/*[local-name()='row']")){
            $n=0
            if(![int]::TryParse($row.GetAttribute('r'),[ref]$n) -or $n -lt 1){continue}
            $count++;$max=[Math]::Max($max,$n)
            if($n -lt $From -or $n -gt $To -or $next){continue}
            $items=@(foreach($cell in $row.SelectNodes("./*[local-name()='c']")){
                $id=$cell.GetAttribute('r');$i=Get-ArtCraftColumnIndex $id
                if($i -lt $FromCol -or $i -gt $ToCol){continue}
                $typ=$cell.GetAttribute('t')
                $val=$cell.SelectSingleNode('./*[local-name()="v"]')
                $formula=$cell.SelectSingleNode('./*[local-name()="f"]')
                $s=if($val){$val.InnerText}else{''}
                if($typ -eq 's'){
                    $index=0
                    if(![int]::TryParse($s,[ref]$index) -or $index -lt 0 -or $index -ge $shared.Count){throw 'XLSX_SHARED_STRING_UNAVAILABLE'}
                    $s=$shared[$index]
                }elseif($typ -eq 'inlineStr'){$s=@($cell.SelectNodes('.//*[local-name()="t"]')|ForEach-Object {$_.InnerText}) -join ''}
                if($Search -and ([string]$s).IndexOf($Search,[StringComparison]::OrdinalIgnoreCase) -lt 0 -and (!$formula -or $formula.InnerText.IndexOf($Search,[StringComparison]::OrdinalIgnoreCase) -lt 0)){continue}
                if($s -or $formula){[ordered]@{cell=$id;value=$s;formula=$(if($formula){$formula.InnerText})}}
            })
            if(!$items.Count){continue}
            $size=0;foreach($c in $items){$size+=([string]$c.value).Length+([string]$c.formula).Length+32}
            if($used+$size -gt 14500){
                $next=$n
                if(!$used){$oversize=$n}
                continue
            }
            $used+=$size
            [ordered]@{row=$n;cells=$items}
        })
        $merge=@($xml.SelectNodes('//*[local-name()="mergeCell"]') | ForEach-Object {$_.GetAttribute('ref')} | Where-Object {
            ($_ -match '^[A-Z]+([0-9]+):[A-Z]+([0-9]+)$') -and [int]$Matches[1] -le $To -and [int]$Matches[2] -ge $From
        } | Select-Object -First 100)
        if($Search -and !$next -and $max -gt $To){$next=$To+1}
        @{sheet=$Sheet;visibility=$selected[0].Visibility;rows=$rows;first_row=$From;last_row_requested=$To;first_col=$FromCol;last_col=$ToCol;physical_row_count=$count;last_row_with_xml=$max;next_row=$next;narrow_columns_at_row=$oversize;merged=$merge;note='Cell values are original stored values. Formulas were not evaluated; raw numeric/date values might not match Excel display formatting.'}
    }finally{$zip.Dispose()}
}
function Get-ArtCraftPdfPageCount([string]$Path){
    EP-PdfiumPageCount $PSScriptRoot $Path
}
function Get-ArtCraftSourceManifest($State,[int]$Start=1){
    $k=@($State.Map.Keys)
    $start=[Math]::Max(1,$Start)
    $stop=[Math]::Min($k.Count,$start+49)
    $rows=@(for($i=$start;$i -le $stop;$i++){
        $id=[string]$k[$i-1];$doc=$State.Map[$id]
        $stored=if($State.FileTags){$State.FileTags['D'+$doc.Id]}
        $hpdf=if(HPAR-IsHancom $doc){HPAR-Find $State.Root $doc -MetadataOnly}
        $extraction=if($hpdf){'한글 PDF 사본 있음 · 쪽 또는 이미지 확인 우선, 본문 위치가 record이면 원본 텍스트 발췌에 한함'}else{$doc.Status}
        $role=Get-ArtCraftActionSourceRole $State $id $doc
        @{id=$id;name=$doc.Name;kind=$doc.Ext;has_local_rendered_pdf=[bool]$hpdf;status=$extraction;role_hint=$role;role_source=$doc.IntakeRoleSource;
          drawing_pdf=($doc.Ext -ieq '.pdf' -and $role -ceq '도면 PDF');
          topic_tags=@(if($stored -and $stored.Sha -ceq $doc.Sha){$stored.Tags})}
    })
    @{total_registered=$k.Count;sources=$rows;next_source=$(if($stop -lt $k.Count){$stop+1}else{0})}
}
function New-ArtCraftInitialSourcePrefix($State){
    # Build complete stable first-pass context only within conservative app budgets.
    # PDF originals are never attached by this prefix. Both modes use verified local text and page tools.
    # Never represent a partial prefix as full. The source tools stay available either way.
    $items=New-Object 'Collections.Generic.List[object]'
    $bytes=0;$chars=0
    if(!$State.Map.Count){return @{coverage='no_registered_sources';Items=@()}}
    if($State.Map.Count -gt 18){return @{coverage='source_tools_required';Items=@()}}
    foreach($id in $State.Map.Keys){
        $d=$State.Map[$id]
        try{
            $path=E-OriginalPath $State.Root $d
            $size=(Get-Item -LiteralPath $path).Length
            $bytes+=$size
            if($bytes -gt 5MB){return @{coverage='source_tools_required';Items=@()}}
            $label=$id+' | '+$d.Name+' | '+$d.Sha+' | '+(Get-ArtCraftActionSourceRole $State $id $d)
            if($d.Ext -in '.txt','.md','.csv','.json'){
                if($size -gt 80000){return @{coverage='source_tools_required';Items=@()}}
                                $raw=[IO.File]::ReadAllBytes($path)
                if((E-Hash $raw) -cne $d.Sha){return @{coverage='source_tools_required';Items=@()}}
                $m=New-Object IO.MemoryStream(,$raw)
                $reader=New-Object IO.StreamReader($m,(New-Object Text.UTF8Encoding($false,$true)),$true)
                try{$txt=$reader.ReadToEnd()}finally{$reader.Dispose()}
                $chars+=$txt.Length
                if($chars -gt 75000){return @{coverage='source_tools_required';Items=@()}}
                $items.Add(@{type='input_text';text=('Registered original '+$label+[char]10+$txt)})
            }else{return @{coverage='source_tools_required';Items=@()}}
        }catch{return @{coverage='source_tools_required';Items=@()}}
    }
    @{coverage='all_registered_originals';Items=$items.ToArray()}
}
