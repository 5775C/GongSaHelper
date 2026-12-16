#Requires -Version 5.1
# Official, opt-in portable installations. No arbitrary URL or destination is accepted.
function PAD-Spec([string]$Id){
    switch -CaseSensitive ($Id){
        Python {return @{Name='Python 3.14.11 x64 임베디드';Url='https://www.python.org/ftp/python/3.14.11/python-3.14.11-embed-amd64.zip';Hosts=@('www.python.org');Bytes=12663205;Sha='52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964';Folder='python-win-x64';Prefix='';Required=@('python.exe','pythonw.exe','python314.dll','python314.zip','python314._pth','LICENSE.txt');Allowed=@('python.exe','pythonw.exe','LICENSE.txt','SOURCE.txt');Notice='https://docs.python.org/release/3.14.11/license.html'}}
        CadCraft {return @{Name='CADCraft 0.21.0 x64 포터블';Url='https://github.com/storytold/cadcraft/releases/download/v0.21.0/cadcraft-0.21.0-windows-x64-portable.zip';Hosts=@('github.com','release-assets.githubusercontent.com','objects.githubusercontent.com');Bytes=91111794;Sha='643844ba39f53e830cc950a31be0219b1768fd9ef250964ce0d417115be79ef2';Folder='CADCraft';Prefix='cadcraft-0.21.0-windows-x64-portable/';Required=@('cadcraft.exe','cadcraft-cli.exe','portable.txt','NOTICE','LICENSE-APACHE','LICENSE-MIT');Allowed=@('cadcraft.exe');Notice='https://github.com/storytold/cadcraft/releases/tag/v0.21.0'}}
        Sumatra {return @{Name='SumatraPDF 3.6.1 x64 포터블';Url='https://www.sumatrapdfreader.org/dl/rel/3.6.1/SumatraPDF-3.6.1-64.zip';Hosts=@('www.sumatrapdfreader.org');Bytes=10031830;Sha='98b33a518d42986856d225064b0cd2d3643ecf78cbf84ab873d26cc51877a544';Folder='SumatraPDF';Prefix='';Required=@('SumatraPDF.exe');Only='SumatraPDF-3.6.1-64.exe';OnlySha='719f689b34f47be8ca105ce8484948474dafde0e106bab599e4a89326070c3d0';Allowed=@('SumatraPDF.exe');Notice='https://github.com/sumatrapdfreader/sumatrapdf/releases/tag/3.6.1rel'}}
        default {throw 'OFFICIAL_DEPENDENCY_ID'}
    }
}
function PAD-AssertSource([uri]$Uri,$Spec){
    if(!$Uri.IsAbsoluteUri -or $Uri.Scheme -cne 'https' -or !$Uri.IsDefaultPort -or $Uri.UserInfo -or
       $Uri.DnsSafeHost -notin $Spec.Hosts){throw 'OFFICIAL_DOWNLOAD_REDIRECT'}
}
function PAD-AssertPlain([string]$Path){
    $walk=[IO.Path]::GetFullPath($Path)
    while($walk){
        $x=Get-Item -LiteralPath $walk -Force -ErrorAction SilentlyContinue
        if($x -and ($x.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'OFFICIAL_DEPENDENCY_PATH'}
        $next=[IO.Path]::GetDirectoryName($walk)
        if(!$next -or $next -eq $walk){break}
        $walk=$next
    }
}
function PAD-Download($Spec,[string]$Path,[scriptblock]$Progress=$null){
    $uri=[uri]$Spec.Url;$response=$null
    try{
        for($i=0;$i -lt 5;$i++){
            PAD-AssertSource $uri $Spec
            $req=[Net.HttpWebRequest]::Create($uri)
            $req.AllowAutoRedirect=$false;$req.Timeout=20000;$req.ReadWriteTimeout=30000
            $req.UserAgent='GongsaReview-Public-Dependency/1.22'
            $response=$req.GetResponse()
            $status=[int]$response.StatusCode
            if($status -in 301,302,303,307,308){
                try{$uri=[uri]::new($uri,[string]$response.Headers['Location'])}finally{$response.Dispose();$response=$null}
                continue
            }
            if($status -ne 200){throw 'OFFICIAL_DOWNLOAD_HTTP'}
            break
        }
        if(!$response -or ($response.ContentLength -ge 0 -and $response.ContentLength -ne $Spec.Bytes)){throw 'OFFICIAL_DOWNLOAD_SIZE'}
        $inputStream=$response.GetResponseStream()
        try{
            $out=[IO.File]::Open($Path,[IO.FileMode]::CreateNew)
            try{
                $clock=[Diagnostics.Stopwatch]::StartNew();$buffer=[byte[]]::new(131072);$len=[long]0
                while(($n=$inputStream.Read($buffer,0,$buffer.Length)) -gt 0){
                    $len+=$n;if($len -gt $Spec.Bytes -or $clock.Elapsed.TotalMinutes -gt 8){throw 'OFFICIAL_DOWNLOAD_SIZE'}
                    $out.Write($buffer,0,$n)
                    if($Progress){$null=& $Progress 'download' $len ([long]$Spec.Bytes)}
                }
                if($len -ne $Spec.Bytes){throw 'OFFICIAL_DOWNLOAD_SIZE'}
            }finally{$out.Dispose()}
        }finally{$inputStream.Dispose()}
    }finally{if($response){$response.Dispose()}}
}
function PAD-StageZip($Spec,[string]$Archive,[string]$Stage){
    if(([IO.FileInfo]::new($Archive)).Length -ne $Spec.Bytes -or (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash -ine $Spec.Sha){throw 'OFFICIAL_DOWNLOAD_HASH'}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($Archive)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $sum=[long]0
    try{
        if($zip.Entries.Count -gt 180){throw 'OFFICIAL_ARCHIVE_STRUCTURE'}
        foreach($e in $zip.Entries){
            $name=$e.FullName.Replace('\','/')
            if(!$name.StartsWith($Spec.Prefix,[StringComparison]::Ordinal) -or ($e.ExternalAttributes -shr 16 -band 0xF000) -eq 0xA000){throw 'OFFICIAL_ARCHIVE_STRUCTURE'}
            $rel=$name.Substring($Spec.Prefix.Length)
            if(!$rel -and $name.EndsWith('/')){continue}
            if($rel -match '(^/|(?:^|/)\.{1,2}(?:/|$)|[:\x00-\x1f"<>|?*]|//|[ .](?:/|$))'){throw 'OFFICIAL_ARCHIVE_STRUCTURE'}
            if($rel.EndsWith('/')){continue}
            if($Spec.Only){
                if($rel -cne $Spec.Only){throw 'OFFICIAL_ARCHIVE_STRUCTURE'}
                $rel='SumatraPDF.exe'
            }
            if(!$seen.Add($rel)){throw 'OFFICIAL_ARCHIVE_STRUCTURE'}
            $sum+=$e.Length
            if($sum -gt 536870912){throw 'OFFICIAL_ARCHIVE_SIZE'}
            $out=Join-Path $Stage $rel
            $null=[IO.Directory]::CreateDirectory((Split-Path -Parent $out))
            $src=$e.Open()
            try{
                $fp=[IO.File]::Open($out,[IO.FileMode]::CreateNew)
                try{$src.CopyTo($fp)}finally{$fp.Dispose()}
            }finally{$src.Dispose()}
        }
    }finally{$zip.Dispose()}
    foreach($n in $Spec.Required){
        $part=Join-Path $Stage $n
        if(![IO.File]::Exists($part) -or [IO.FileInfo]::new($part).Length -eq 0){throw 'OFFICIAL_ARCHIVE_REQUIRED'}
    }
    if($Spec.OnlySha -and (Get-FileHash -LiteralPath (Join-Path $Stage 'SumatraPDF.exe') -Algorithm SHA256).Hash -ine $Spec.OnlySha){throw 'OFFICIAL_DOWNLOAD_HASH'}
}
function PAD-CheckTarget($Spec,[string]$Target){
    PAD-AssertPlain $Target
    foreach($x in @(Get-ChildItem -LiteralPath $Target -Force -ErrorAction SilentlyContinue)){
        if($x.PSIsContainer -or ($x.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
           $x.Name -notin $Spec.Allowed -or ($x.Extension -ieq '.exe' -and $x.Length -ne 0)){throw 'OFFICIAL_EXISTING_FILES'}
    }
}
function Install-ArtCraftPublicDependency([string]$Id,[string]$AppDir,[scriptblock]$Progress=$null){
    $spec=PAD-Spec $Id
    $runtime=Join-Path $AppDir 'runtime';$target=Join-Path $runtime $spec.Folder
    PAD-CheckTarget $spec $target
    $job=Join-Path $runtime ('.official-setup-'+[Guid]::NewGuid().ToString('N'))
    $stage=Join-Path $job 'stage';$backup=Join-Path $job 'previous';$archive=Join-Path $job 'upstream.zip'
    $null=[IO.Directory]::CreateDirectory($stage)
    try{
        if($Progress){$null=& $Progress 'connect' 0 ([long]$spec.Bytes)}
        if($Progress){PAD-Download $spec $archive $Progress}else{PAD-Download $spec $archive}
        if($Progress){$null=& $Progress 'verify' ([long]$spec.Bytes) ([long]$spec.Bytes)}
        PAD-StageZip $spec $archive $stage
        if($Progress){$null=& $Progress 'install' ([long]$spec.Bytes) ([long]$spec.Bytes)}
        PAD-CheckTarget $spec $target
        $exists=[IO.Directory]::Exists($target)
        if($exists){
            foreach($item in @(Get-ChildItem -LiteralPath $target -Force | Where-Object Extension -NE '.exe')){
                $dest=Join-Path $stage $item.Name
                if([IO.File]::Exists($dest)){
                    if((Get-FileHash -LiteralPath $dest).Hash -cne (Get-FileHash -LiteralPath $item.FullName).Hash){throw 'OFFICIAL_EXISTING_FILES'}
                }else{[IO.File]::Copy($item.FullName,$dest,$false)}
            }
            [IO.Directory]::Move($target,$backup)
            try{PAD-CheckTarget $spec $backup}catch{[IO.Directory]::Move($backup,$target);throw}
        }
        try{[IO.Directory]::Move($stage,$target)}catch{
            if($exists -and ![IO.Directory]::Exists($target)){[IO.Directory]::Move($backup,$target)}
            throw
        }
        if($exists -and [IO.Directory]::Exists($backup)){Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue}
    }finally{
        # If rollback could not be completed, retain the untouched old directory.
        if(![IO.Directory]::Exists($backup)){Remove-Item -LiteralPath $job -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
