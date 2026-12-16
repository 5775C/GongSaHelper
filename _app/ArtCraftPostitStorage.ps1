#Requires -Version 5.1
# Non-evidence notes, local to the verified project database only.

function PN-Schema([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_postit_note(
  id TEXT PRIMARY KEY CHECK(length(id)=32 AND id NOT GLOB '*[^a-f0-9]*'),
  title TEXT NOT NULL CHECK(length(title) BETWEEN 1 AND 120),
  body TEXT NOT NULL CHECK(length(body)<=32000),
  color TEXT NOT NULL CHECK(color IN ('yellow','green','blue','pink','gray')),
  pinned INTEGER NOT NULL CHECK(pinned IN (0,1)),
  revision INTEGER NOT NULL CHECK(revision>0),
  created TEXT NOT NULL,
  updated TEXT NOT NULL
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS ac_postit_recent ON ac_postit_note (updated DESC,id ASC);
CREATE TABLE IF NOT EXISTS ac_postit_image(
  note_id TEXT NOT NULL REFERENCES ac_postit_note(id) ON DELETE CASCADE,
  image_id TEXT NOT NULL CHECK(length(image_id)=32 AND image_id NOT GLOB '*[^a-f0-9]*'),
  sha256 TEXT NOT NULL CHECK(length(sha256)=64 AND sha256 NOT GLOB '*[^a-f0-9]*'),
  png BLOB NOT NULL CHECK(typeof(png)='blob' AND length(png) BETWEEN 33 AND 8388608),
  PRIMARY KEY(note_id,image_id)
) WITHOUT ROWID;
'@
}
function PN-Exists([string]$Db){
    if(![IO.File]::Exists($Db)){return $false}
    @(AD-Query $Db "SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_postit_note';" -ReadOnly).Count -eq 1
}
function PN-CheckIdentity([string]$Db,[string]$Id){
    $rows=@(AD-Query $Db "SELECT value AS project_id FROM ac_state WHERE name='project_id';" -ReadOnly)
    if($rows.Count -ne 1 -or $rows[0].project_id -cne $Id){throw '다른 공사의 SQLite 파일입니다. 포스트잇을 열지 않았어요.'}
}
function PN-RequireId([string]$Id){
    if($Id -cnotmatch '^[a-f0-9]{32}$'){throw '포스트잇 식별자가 올바르지 않아요.'}
}
function PN-ToNote($Row){
    [pscustomobject]@{Id=[string]$Row.id;Title=[string]$Row.title;Body=[string]$Row.body;Color=[string]$Row.color;Pinned=([int]$Row.pinned -eq 1);Revision=[long]$Row.revision;Updated=[string]$Row.updated}
}
function PN-List($Project){
    $db=AD-ProjectDb $Project
    if(!(PN-Exists $db)){return}
    PN-CheckIdentity $db $Project.Id
    foreach($row in @(AD-Query $db 'SELECT id,title,body,color,pinned,revision,updated FROM ac_postit_note ORDER BY updated DESC,id ASC;' -ReadOnly)){
        PN-ToNote $row
    }
}
function PN-Hash([byte[]]$Bytes){
    $h=[Security.Cryptography.SHA256]::Create()
    try{[BitConverter]::ToString($h.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
}
function PN-ValidateDimensions([long]$W,[long]$H){
    if($W -lt 1 -or $H -lt 1 -or $W -gt 6000 -or $H -gt 6000 -or $W*$H -gt 16000000){
        throw '사진은 가로·세로 각각 6,000픽셀, 총 1,600만 픽셀 이내로 캡처해 주세요.'
    }
}
function PN-ValidatePng([byte[]]$Bytes,[switch]$Decode){
    if(!$Bytes -or $Bytes.Length -lt 33 -or $Bytes.Length -gt 8MB -or
       [BitConverter]::ToString($Bytes,0,8) -cne '89-50-4E-47-0D-0A-1A-0A' -or
       [BitConverter]::ToString($Bytes,8,8) -cne '00-00-00-0D-49-48-44-52'){
        throw '올바른 PNG 사진을 8MB 이내로 붙여넣어 주세요.'
    }
    $dims=@(foreach($o in 16,20){[long]$Bytes[$o]*16777216+[long]$Bytes[$o+1]*65536+[long]$Bytes[$o+2]*256+[long]$Bytes[$o+3]})
    PN-ValidateDimensions $dims[0] $dims[1]
    if(!$Decode){return}
    $stream=[IO.MemoryStream]::new($Bytes,$false);$img=$null
    try{
        $img=[Drawing.Image]::FromStream($stream,$false,$true)
        if($img.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid -or
           $img.Width -ne $dims[0] -or $img.Height -ne $dims[1]){throw 'PNG_DIMENSIONS'}
    }catch{throw '사진 데이터를 온전히 읽지 못했어요. 다시 캡처해 주세요.'}
    finally{if($img){$img.Dispose()};$stream.Dispose()}
}
function PN-EncodeImage([Drawing.Image]$Bitmap){
    if(!$Bitmap){throw '클립보드에 사진이 없어요.'}
    PN-ValidateDimensions $Bitmap.Width $Bitmap.Height
    $clean=$null;$stream=[IO.MemoryStream]::new()
    try{
        # Draw into a new bitmap so metadata or source links are never stored.
        $clean=[Drawing.Bitmap]::new($Bitmap.Width,$Bitmap.Height,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g=[Drawing.Graphics]::FromImage($clean)
        try{$g.CompositingMode=[Drawing.Drawing2D.CompositingMode]::SourceCopy;$g.DrawImageUnscaled($Bitmap,0,0)}finally{$g.Dispose()}
        $clean.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
        if($stream.Length -gt 8MB){throw '사진 한 장은 8MB까지 저장할 수 있어요. 캡처 범위를 줄여 주세요.'}
        return ,$stream.ToArray()
    }finally{if($clean){$clean.Dispose()};$stream.Dispose()}
}
function PN-ReadImage($Project,[string]$Id,[string]$Key){
    PN-RequireId $Id;PN-RequireId $Key
    $db=AD-ProjectDb $Project
    if(!(PN-Exists $db)){throw '이 포스트잇의 사진을 찾지 못했어요.'}
    PN-CheckIdentity $db $Project.Id
    $rows=@(AD-Query $db "SELECT hex(png) AS image_hex,sha256 FROM ac_postit_image WHERE note_id='$Id' AND image_id='$Key' AND length(png) BETWEEN 33 AND 8388608;" -ReadOnly)
    if($rows.Count -ne 1){throw '이 포스트잇의 사진을 찾지 못했어요.'}
    $hex=[string]$rows[0].image_hex
    if($hex.Length -gt 16777216 -or ($hex.Length%2) -ne 0){throw '사진 데이터가 올바르지 않아요.'}
    try{[byte[]]$bytes=[System.Runtime.Remoting.Metadata.W3cXsd2001.SoapHexBinary]::Parse($hex).Value}catch{throw '사진 데이터가 올바르지 않아요.'}
    if((PN-Hash $bytes) -cne $rows[0].sha256){throw '사진 무결성을 확인하지 못했어요.'}
    PN-ValidatePng $bytes
    return ,$bytes
}
function PN-Save($Project,$Note,[System.Collections.IDictionary]$Images){
    $title=([string]$Note.Title).Trim();$body=[string]$Note.Body;$color=[string]$Note.Color
    if(!$title -or $title.Length -gt 120 -or $title -match '[\x00-\x1f\x7f]'){throw '제목을 1~120자로 한 줄에 입력해 주세요.'}
    if($body.Length -gt 32000 -or $body.IndexOf([char]0) -ge 0){throw '본문은 32,000자까지 입력할 수 있어요.'}
    if($color -cnotin @('yellow','green','blue','pink','gray')){throw '메모 배경색을 선택해 주세요.'}
    $id=[string]$Note.Id;$isNew=!$id;$revision=0L
    if($isNew){$id=[guid]::NewGuid().ToString('N')}
    else{
        PN-RequireId $id
        if(![long]::TryParse([string]$Note.Revision,[ref]$revision) -or $revision -lt 1 -or $revision -ge [long]::MaxValue){throw '메모의 수정 번호가 올바르지 않아요.'}
    }
    $db=AD-ProjectDb $Project
    $keys=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($m in [regex]::Matches($body,'!\[\[사진:([a-f0-9]{32})\]\]')){[void]$keys.Add($m.Groups[1].Value)}
    if($keys.Count -gt 8){throw '포스트잇 하나에 사진은 8장까지 붙일 수 있어요.'}
    $existing=@{}
    if(!$isNew){
        if(!(PN-Exists $db)){throw '다른 곳에서 삭제되거나 수정된 메모예요. 다시 열어 주세요.'}
        PN-CheckIdentity $db $Project.Id
        $cur=@(AD-Query $db "SELECT revision FROM ac_postit_note WHERE id='$id';" -ReadOnly)
        if($cur.Count -ne 1 -or [long]$cur[0].revision -ne $revision){throw '다른 곳에서 삭제되거나 수정된 메모예요. 다시 열어 주세요.'}
        foreach($r in @(AD-Query $db "SELECT image_id,length(png) AS size FROM ac_postit_image WHERE note_id='$id';" -ReadOnly)){$existing[[string]$r.image_id]=[long]$r.size}
    }
    $pending=[ordered]@{};$total=0L
    foreach($key in $keys){
        # Previously stored images are immutable; a new paste always has a new ID.
        if($existing.ContainsKey($key)){$total+=$existing[$key];continue}
        if(!$Images -or !$Images.Contains($key) -or $Images[$key] -isnot [byte[]]){throw '본문에 저장할 수 없는 사진 표시가 있어요. 사진을 다시 붙여넣거나 해당 줄을 지워 주세요.'}
        [byte[]]$bytes=$Images[$key]
        PN-ValidatePng $bytes -Decode
        $pending[$key]=[pscustomobject]@{Bytes=$bytes;Sha=(PN-Hash $bytes)};$total+=$bytes.Length
    }
    if($total -gt 24MB){throw '포스트잇 하나에 사진을 합쳐 24MB까지 저장할 수 있어요.'}
    if($isNew){
        # A first note can be the first database write in a new project. Initialize
        # the canonical project schema and identity before adding note tables.
        AD-Initialize (AD-RootScope $Project.Path)
        PN-CheckIdentity $db $Project.Id
        PN-Schema $db
    }
    $now=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture)
    $pin=[int]($Note.Pinned -eq $true)
    if($isNew){$head="INSERT INTO ac_postit_note(id,title,body,color,pinned,revision,created,updated) VALUES('$id',$(AD-Literal $title),$(AD-Literal $body),'$color',$pin,1,'$now','$now');"}
    else{
        $head=@"
CREATE TEMP TABLE postit_guard(ok INTEGER CHECK(ok=1));
INSERT INTO postit_guard VALUES((SELECT count(*) FROM ac_postit_note WHERE id='$id' AND revision=$revision));
UPDATE ac_postit_note SET title=$(AD-Literal $title),body=$(AD-Literal $body),color='$color',revision=revision+1,updated='$now' WHERE id='$id' AND revision=$revision;
"@
    }
    $keep=if($keys.Count){' AND image_id NOT IN ('+(($keys|ForEach-Object {"'$_'"}) -join ',')+')'}else{''}
    $null=Invoke-ArtCraftSqlite $db ("PRAGMA secure_delete=FAST; BEGIN IMMEDIATE;"+$head) {
        param($writer)
        $writer.WriteLine("DELETE FROM ac_postit_image WHERE note_id='$id'$keep;")
        foreach($key in $pending.Keys){
            $entry=$pending[$key]
            $hex=[BitConverter]::ToString($entry.Bytes).Replace('-','')
            $writer.WriteLine("INSERT INTO ac_postit_image(note_id,image_id,sha256,png) VALUES('$id','$key','$($entry.Sha)',X'$hex');")
        }
        $writer.WriteLine('COMMIT;')
    }
    $rows=@(AD-Query $db "SELECT id,title,body,color,pinned,revision,updated FROM ac_postit_note WHERE id='$id';" -ReadOnly)
    if($rows.Count -ne 1){throw '저장한 포스트잇을 확인하지 못했어요.'}
    PN-ToNote $rows[0]
}
function PN-Pin($Project,[string]$Id,[bool]$Pinned){
    PN-RequireId $Id
    $db=AD-ProjectDb $Project
    if(!(PN-Exists $db)){throw '포스트잇을 찾지 못했어요.'}
    PN-CheckIdentity $db $Project.Id
    $bit=[int]$Pinned
    AD-Exec $db @"
BEGIN IMMEDIATE;
CREATE TEMP TABLE postit_guard(ok INTEGER CHECK(ok=1));
INSERT INTO postit_guard VALUES((SELECT count(*) FROM ac_postit_note WHERE id='$Id'));
UPDATE ac_postit_note SET pinned=$bit WHERE id='$Id';
COMMIT;
"@
}
function PN-Delete($Project,[string]$Id,[long]$Revision){
    PN-RequireId $Id
    if($Revision -lt 1){throw '메모의 수정 번호가 올바르지 않아요.'}
    $db=AD-ProjectDb $Project
    if(!(PN-Exists $db)){throw '삭제할 포스트잇을 찾지 못했어요.'}
    PN-CheckIdentity $db $Project.Id
    AD-Exec $db @"
PRAGMA secure_delete=FAST;
BEGIN IMMEDIATE;
CREATE TEMP TABLE postit_guard(ok INTEGER CHECK(ok=1));
INSERT INTO postit_guard VALUES((SELECT count(*) FROM ac_postit_note WHERE id='$Id' AND revision=$Revision));
DELETE FROM ac_postit_note WHERE id='$Id' AND revision=$Revision;
COMMIT;
"@
}