#Requires -Version 5.1
# Excel runs only on an explicit click. Never convert the workbook or modify the registered copy.
function Write-ArtCraftExcelTrace([string]$Event,[string]$Code,$Err=$null,[string]$Module='ArtCraftExcelOriginal.ps1'){
    if(!(Get-Command Test-ArtCraftDetailedDiagnosticEnabled -ErrorAction SilentlyContinue) -or !(Test-ArtCraftDetailedDiagnosticEnabled)){return}
    try{
        $id=if($artCraftExcelTrace -and $artCraftExcelTrace.Id){$artCraftExcelTrace.Id}else{'-'}
        $elapsed=if($artCraftExcelTrace -and $artCraftExcelTrace.Timer){[int][Math]::Min(10000000,$artCraftExcelTrace.Timer.ElapsedMilliseconds)}else{-1}
        $line=-1
        if($Err){
            $line=[int]$Err.InvocationInfo.ScriptLineNumber
            $ex=$Err.Exception
            while($ex.InnerException){$ex=$ex.InnerException}
            # HRESULT and allowlisted exception class only. Never write error messages or paths.
            $type=$ex.GetType().Name.ToUpperInvariant()
            if($type -cnotin 'COMEXCEPTION','IOEXCEPTION','FILEFORMATEXCEPTION','FILENOTFOUNDEXCEPTION','UNAUTHORIZEDACCESSEXCEPTION','ARGUMENTEXCEPTION','INVALIDOPERATIONEXCEPTION','METHODINVOCATIONEXCEPTION','RUNTIMEEXCEPTION','PROPERTYNOTFOUNDEXCEPTION','PROPERTYASSIGNMENTEXCEPTION','INVALIDDATAEXCEPTION','WIN32EXCEPTION'){$type='EXCEPTION'}
            $Code=$Code+'_'+$type+'_'+('{0:X8}' -f [int]$ex.HResult)
        }
        Write-ArtCraftDetailedDiagnostic -Area Evidence -Event $Event -Id $id -ElapsedMs $elapsed -Code $Code -Line $line -Module $Module
    }catch{}
}
function New-ArtCraftExcelTrace([string]$Entry){
    if(!(Get-Command Test-ArtCraftDetailedDiagnosticEnabled -ErrorAction SilentlyContinue) -or !(Test-ArtCraftDetailedDiagnosticEnabled)){return}
    $artCraftExcelTrace=@{Id=[guid]::NewGuid().ToString('N').Substring(0,12);Timer=[Diagnostics.Stopwatch]::StartNew()}
    Write-ArtCraftExcelTrace 'excel_entry' ($Entry+'_TRACE_V1')
    foreach($module in 'ArtCraftExcelOriginal.ps1','ArtCraftVerifiedLinks.ps1','ArtCraftAnalysisBrowser.ps1'){
        try{
            $digest=(Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $module) -Algorithm SHA256 -ErrorAction Stop).Hash
            Write-ArtCraftExcelTrace 'excel_module_disk' $digest $null $module
        }catch{}
    }
    $artCraftExcelTrace
}
function Test-ArtCraftPlainExcelWorkbook([string]$Path,[ref]$Failure) {
    $reason='PackageUnreadable'
    if($Failure){$Failure.Value=$reason}
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    $archive=$null
    try {
        $archive=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Read,$true)
        $reason='PackageStructure'
        if($archive.Entries.Count -gt 1200){$reason='PackageLimit';return $false}
        if(!$archive.GetEntry('[Content_Types].xml') -or !$archive.GetEntry('xl/workbook.xml')){return $false}
        $types=E-ReadXml ($archive.GetEntry('[Content_Types].xml'))
        $main=@($types.DocumentElement.ChildNodes|Where-Object {$_.NodeType -eq 'Element' -and $_.GetAttribute('PartName') -ceq '/xl/workbook.xml'})
        if($main.Count -ne 1 -or $main[0].GetAttribute('ContentType') -cne 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml'){return $false}
        $expanded=[long]0
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $officeRel='http://schemas.openxmlformats.org/officeDocument/2006/relationships'
        $strictRel='http://purl.oclc.org/ooxml/officeDocument/relationships'
        $excelExt='http://schemas.microsoft.com/office/2006/relationships/xlExternalLinkPath'
        # MS-OI29500 Part 1 Section 12.4: these two relationships identify a
        # workbook-link base path, not macros, OLE, DDE or data connections.
        $externalBookTypes=@("$officeRel/externalLinkPath","$strictRel/externalLinkPath","$excelExt/xlStartup","$excelExt/xlPathMissing")
        foreach($entry in $archive.Entries){
            $name=$entry.FullName
            $reason='PackageStructure'
            if(!$seen.Add($name) -or $name -match '\\|^(?:/|[a-z]:)|(^|/)\.\.(/|$)'){return $false}
            $expanded+=$entry.Length
            if($expanded -gt 96MB){$reason='PackageLimit';return $false}
            if($name -match '(?:^|/)(?:vbaproject[^/]*|vbaData\.xml|macrosheets|intlmacrosheets|connections\.xml|queryTables|embeddings|activeX|webextensions)(?:/|$)'){$reason='PackageActiveContent';return $false}
            $reason='PackageExternalContent'
            if($name -match '^xl/externalLinks/'){
                if($name -match '^xl/externalLinks/externalLink[0-9]+\.xml$'){
                    if($entry.Length -gt 4MB){return $false}
                    $links=E-ReadXml $entry
                    $bookLink=@($links.DocumentElement.ChildNodes|Where-Object NodeType -eq Element)
                    if($links.DocumentElement.LocalName -cne 'externalLink' -or $bookLink.Count -ne 1 -or $bookLink[0].LocalName -cne 'externalBook'){return $false}
                }elseif($name -notmatch '^xl/externalLinks/(?:_rels/)?$|^xl/externalLinks/_rels/externalLink[0-9]+\.xml\.rels$'){return $false}
            }
            if($name -like '*.rels'){
                if($entry.Length -gt 1MB){return $false}
                $rels=E-ReadXml $entry
                foreach($r in @($rels.DocumentElement.ChildNodes|Where-Object NodeType -eq Element)){
                    if($r.GetAttribute('TargetMode') -ieq 'External'){
                        $type=$r.GetAttribute('Type')
                        if($type -cin "$officeRel/hyperlink","$strictRel/hyperlink"){continue}
                        if($name -cnotmatch '^xl/externalLinks/_rels/(externalLink[0-9]+\.xml)\.rels$' -or $type -cnotin $externalBookTypes){return $false}
                        $linkPart=$archive.GetEntry('xl/externalLinks/'+$Matches[1])
                        if(!$linkPart -or $linkPart.Length -gt 4MB){return $false}
                        $linkDoc=E-ReadXml $linkPart
                        $linkBody=@($linkDoc.DocumentElement.ChildNodes|Where-Object NodeType -eq Element)
                        if($linkDoc.DocumentElement.LocalName -cne 'externalLink' -or $linkBody.Count -ne 1 -or $linkBody[0].LocalName -cne 'externalBook'){return $false}
                        $ref=$linkBody[0].GetAttribute('id',$officeRel)
                        if(!$ref){$ref=$linkBody[0].GetAttribute('id',$strictRel)}
                        if(!$ref -or $ref -cne $r.GetAttribute('Id')){return $false}
                    }
                }
            }
            if($name -match '^xl/(?:worksheets/[^/]+|workbook)\.xml$'){
                # Worksheet formulas can invoke network-backed Excel functions without a package relationship.
                $reason='PackageFormulaOrXml'
                if($entry.Length -gt 24MB){$reason='PackageLimit';return $false}
                $document=E-ReadXml $entry
                foreach($f0 in $document.SelectNodes("//*[local-name()='f' or local-name()='definedName']")){
                    if($f0.InnerText -match '(?i)\b(?:WEBSERVICE|IMAGE|RTD|STOCKHISTORY)\s*\(|\|[^!]{0,160}!'){return $false}
                }
            }
        }
        $reason=''
        return $true
    } finally {if($Failure){$Failure.Value=$reason};if($archive){$archive.Dispose()};$stream.Dispose()}
}
function Get-ArtCraftExcelWindowPid([IntPtr]$Handle){
    if($Handle -eq [IntPtr]::Zero){return 0}
    if(-not ('ArtCraftExcelWindowOwner' -as [type])){
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ArtCraftExcelWindowOwner {
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr handle, out uint process);
  public static uint Pid(IntPtr handle) { uint process; return GetWindowThreadProcessId(handle,out process)==0 ? 0 : process; }
  delegate bool Child(IntPtr hwnd, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Child callback, IntPtr data);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, System.Text.StringBuilder name, int max);
  [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint objectId, ref Guid iid, [MarshalAs(UnmanagedType.IDispatch)] out object native);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
  [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
  public static IntPtr WorkbookWindow(IntPtr root, uint pid) {
    if(root==IntPtr.Zero || Pid(root)!=pid) return IntPtr.Zero;
    IntPtr output=IntPtr.Zero;
    Child f=delegate(IntPtr h, IntPtr unused) {
      var name=new System.Text.StringBuilder(32);
      if(Pid(h)==pid && GetClassName(h,name,name.Capacity)>0 && name.ToString()=="EXCEL7") { output=h; return false; }
      return true;
    };
    EnumChildWindows(root,f,IntPtr.Zero); GC.KeepAlive(f);
    return output;
  }
  public static object NativeWindow(IntPtr hwnd) {
    if(hwnd==IntPtr.Zero) return null;
    Guid i=new Guid("00020400-0000-0000-C000-000000000046");
    object o; return AccessibleObjectFromWindow(hwnd,0xFFFFFFF0u,ref i,out o)==0 ? o : null;
  }
  public static void Raise(IntPtr hwnd, uint pid) {
    if(hwnd==IntPtr.Zero || Pid(hwnd)!=pid) return;
    if(IsIconic(hwnd)) ShowWindowAsync(hwnd,9);
    SetForegroundWindow(hwnd);
  }
}
'@
    }
    [ArtCraftExcelWindowOwner]::Pid($Handle)
}
function New-ArtCraftExcelComSession { New-Object -ComObject Excel.Application -ErrorAction Stop }
function Close-ArtCraftExcelComReference($Reference){
    if($null -ne $Reference -and [Runtime.InteropServices.Marshal]::IsComObject($Reference)){
        try{[void][Runtime.InteropServices.Marshal]::ReleaseComObject($Reference)}catch{}
    }
}
function Get-ArtCraftLiveExcelSessions {
    $processes=@(Get-Process -Name Excel -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId})
    if(!$processes.Count){return}
    $seen=[Collections.Generic.HashSet[int]]::new()
    # Multiple Excel instances may exist. The ROT alone can return only one.
    try{
        $active=[Runtime.InteropServices.Marshal]::GetActiveObject('Excel.Application')
        $pid0=Get-ArtCraftExcelWindowPid ([IntPtr][long]$active.Hwnd)
        if($pid0 -in $processes.Id -and $seen.Add([int]$pid0)){[pscustomobject]@{App=$active;Pid=[int]$pid0}}
    }catch{}
    foreach($p in $processes){
        if($seen.Contains($p.Id)){continue}
        try{
            [void](Get-ArtCraftExcelWindowPid $p.MainWindowHandle)
            $child=[ArtCraftExcelWindowOwner]::WorkbookWindow($p.MainWindowHandle,[uint32]$p.Id)
            $native=[ArtCraftExcelWindowOwner]::NativeWindow($child)
            if(!$native){continue}
            $app=$native.Application
            if((Get-ArtCraftExcelWindowPid ([IntPtr][long]$app.Hwnd)) -eq $p.Id -and $seen.Add($p.Id)){[pscustomobject]@{App=$app;Pid=$p.Id}}
        }catch{}
    }
}
function Get-ArtCraftExcelSafeLocalPath([string]$Candidate){
    if($Candidate -notmatch '^[A-Za-z]:[\\/]' -or [IO.Path]::GetExtension($Candidate) -ine '.xlsx'){return}
    $p=[IO.Path]::GetFullPath($Candidate)
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($p))
    if($drive.DriveType -notin 'Fixed','Removable','Ram'){return}
    $item=Get-Item -LiteralPath $p -ErrorAction Stop
    if($item.PSIsContainer -or $item.Length -gt 16MB -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){return}
    # Do not walk an indirection to a remote or unrelated workbook.
    $folder=$item.Directory
    while($folder){
        if($folder.Attributes -band [IO.FileAttributes]::ReparsePoint){return}
        $folder=$folder.Parent
    }
    $item.FullName
}
function Get-ArtCraftExcelSharedSha([string]$Path){
    $s=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    $hash=[Security.Cryptography.SHA256]::Create()
    try{[BitConverter]::ToString($hash.ComputeHash($s)).Replace('-','').ToLowerInvariant()}
    finally{$hash.Dispose();$s.Dispose()}
}
function Get-ArtCraftExcelProvenance([string]$Path){
    # Do not use a copied file's absent mark as evidence about the source that was copied.
    try{
        if(!$Path -or $Path -notmatch '^[A-Za-z]:[\\/]' -or
            !([IO.Path]::GetExtension($Path) -ieq '.xlsx')){return 'unverified'}
        $local=Get-ArtCraftExcelSafeLocalPath $Path
        if(!$local){return 'unverified'}
        $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($local))
        if($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -notin 'NTFS','ReFS'){return 'unverified'}
        $streams=@(Get-Item -LiteralPath $local -Stream '*' -ErrorAction Stop)
        if(!$streams.Count){return 'unverified'}
        if(@($streams|Where-Object {$_.Stream -ieq 'Zone.Identifier'}).Count){return 'marked'}
        if(!@($streams|Where-Object {$_.Stream -in ':$DATA','$DATA'}).Count){return 'unverified'}
        'local_unmarked'
    }catch{'unverified'}
}
function Test-ArtCraftExcelInternetZoneMark([string]$Path){
    try{
        if((Get-ArtCraftExcelProvenance $Path) -cne 'marked'){return $false}
        $lines=@(Get-Content -LiteralPath $Path -Stream 'Zone.Identifier' -TotalCount 16 -ErrorAction Stop)
        $zoneSection=$false
        foreach($line in $lines){
            if([string]$line -match '^\s*\[([^\]]+)\]\s*$'){$zoneSection=$Matches[1] -ieq 'ZoneTransfer';continue}
            if($zoneSection -and [string]$line -match '^\s*ZoneId\s*=\s*([34])\s*$'){return $true}
        }
    }catch{}
    $false
}
function Get-ArtCraftExcelNoticePath($Result,[string]$Sha){
    # Only the same verified local registration can be inspected. Never act on the cached Excel copy.
    try{
        if(!$Result.InspectPath -or $Sha -cnotmatch '^[a-f0-9]{64}$'){return}
        $p=Get-ArtCraftExcelSafeLocalPath ([string]$Result.InspectPath)
        if($p -and (Get-ArtCraftExcelSharedSha $p) -ceq $Sha){return $p}
    }catch{}
}
function Test-ArtCraftExcelManualOpenOption($Result){
    ($Result.Reason -ceq 'WorkbookRejected' -and $Result.Safety -ceq 'PackageExternalContent') -or
        $Result.Reason -cin 'ExcelUnavailable','ExcelOpenFailed','ExcelSecuritySetupFailed'
}
function Start-ArtCraftExcelDefaultOpen([string]$Path){
    # Explicit user action only. Give the verified registered original to Windows, with no Excel automation switches.
    $start=[Diagnostics.ProcessStartInfo]::new()
    $start.UseShellExecute=$true
    $start.Verb='open'
    $start.FileName=$Path
    [void][Diagnostics.Process]::Start($start)
    $true
}
function Start-ArtCraftExcelNoticeAction([string]$Action,$Result,[string]$Sha,[IntPtr]$OwnerHandle){
    $path=Get-ArtCraftExcelNoticePath $Result $Sha
    if(!$path){return $false}
    if($Action -ceq 'OpenFile'){
        if(!(Test-ArtCraftExcelManualOpenOption $Result)){return $false}
        if(!$Result.OpenDoc -or [string]$Result.OpenDoc.Sha -cne $Sha){return $false}
        $named=Get-ArtCraftExcelOpenSource $path $Result.OpenDoc
        return (Start-ArtCraftExcelDefaultOpen $named)
    }
    if($Action -ceq 'Properties'){
        if(-not ('ArtCraftExcelFileProperties' -as [type])){
            Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ArtCraftExcelFileProperties {
    [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    [return:MarshalAs(UnmanagedType.Bool)]
    public static extern bool SHObjectProperties(IntPtr hwnd, uint type, string path, string page);
}
'@
        }
        return [ArtCraftExcelFileProperties]::SHObjectProperties($OwnerHandle,2,$path,$null)
    }
    if($Action -ceq 'Folder'){
        $start=[Diagnostics.ProcessStartInfo]::new()
        $start.UseShellExecute=$true
        $start.Verb='open'
        $start.FileName=[IO.Path]::GetDirectoryName($path)
        [void][Diagnostics.Process]::Start($start)
        return $true
    }
    $false
}
function Get-ArtCraftProtectedExcelSource($Window){
    if(!$Window){return}
    try{
        $path=[string]$Window.SourcePath;$name=[string]$Window.SourceName
        if($path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\)' -or !$name -or $name -ne [IO.Path]::GetFileName($name)){return}
        $full=if([IO.Path]::GetFileName($path) -ieq $name){$path}else{Join-Path $path $name}
        if([IO.Path]::GetExtension($full) -ieq '.xlsx'){[IO.Path]::GetFullPath($full)}
    }catch{}
}
function Find-ArtCraftProtectedExcelWindow($App,[string]$Path,[string]$DisplayName,[string]$Sha){
    try{
        $windows=$App.ProtectedViewWindows
        for($i=1;$i -le [Math]::Min(128,[int]$windows.Count);$i++){
            $w=$windows.Item($i)
            $src=Get-ArtCraftProtectedExcelSource $w
            if(!$src){continue}
            if($src -ieq $Path){return $w}
            if([IO.Path]::GetFileName($src) -ieq $DisplayName){
                try{
                    $verified=Get-ArtCraftExcelSafeLocalPath $src
                    if($verified -and (Get-ArtCraftExcelSharedSha $verified) -ceq $Sha){return $w}
                }catch{}
            }
        }
    }catch{}
}
function Show-ArtCraftProtectedExcelWindow($Window,$App,$Result){
    if(!$Window){return}
    $Result.Opened=$true;$Result.Reason='ExcelProtectedView'
    try{$App.Visible=$true}catch{}
    try{$Window.Activate()}catch{}
}
function Get-ArtCraftExcelPathKey([string]$Path){
    try{
        if($Path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\.][^\\]*\\[^\\]+\\)' -or [IO.Path]::GetExtension($Path) -ine '.xlsx'){return}
        $full=[IO.Path]::GetFullPath($Path)
        if($full -match '^([A-Za-z]):[\\/]'){
            $drive=Get-PSDrive -Name $Matches[1] -PSProvider FileSystem -ErrorAction SilentlyContinue
            $unc=[string]$drive.DisplayRoot
            if($unc -match '^\\\\[^\\.][^\\]*\\[^\\]+'){
                return [IO.Path]::GetFullPath([IO.Path]::Combine($unc,$full.Substring(3)))
            }
        }
        $full
    }catch{}
}
function Find-ArtCraftOpenExcelBook([string]$Path,[string]$DisplayName,[string]$Sha,[switch]$ExactOnly){
    $expected=Get-ArtCraftExcelPathKey $Path
    if(!$expected){return}
    $exact=[Collections.Generic.List[object]]::new()
    $same=[Collections.Generic.List[object]]::new()
    foreach($session in @(Get-ArtCraftLiveExcelSessions)){
        try{
            $books=$session.App.Workbooks
            for($i=1;$i -le [int]$books.Count;$i++){
                $b=$books.Item($i)
                $f=[string]$b.FullName
                $entryKey=Get-ArtCraftExcelPathKey $f
                if(!$entryKey){continue}
                $name=[IO.Path]::GetFileName($f)
                $normalized=[IO.Path]::GetFullPath($f)
                if($entryKey -ieq $expected){
                    $exact.Add([pscustomobject]@{Book=$b;App=$session.App;Pid=$session.Pid;Path=$normalized})
                }elseif(!$ExactOnly -and $name -ieq $DisplayName -and $DisplayName){
                    try{
                        $normalized=Get-ArtCraftExcelSafeLocalPath $normalized
                        if($normalized -and [bool]$b.Saved -and (Get-ArtCraftExcelSharedSha $normalized) -ceq $Sha){
                            $same.Add([pscustomobject]@{Book=$b;App=$session.App;Pid=$session.Pid;Path=$normalized})
                        }
                    }catch{}
                }
            }
        }catch{}
    }
    if($exact.Count -eq 1){return $exact[0]}
    if($exact.Count -gt 1 -or $same.Count -gt 1){return [pscustomobject]@{Ambiguous=$true}}
    if($same.Count -eq 1){return $same[0]}
}
function Invoke-ArtCraftExistingExcelGoto($Match,[string]$Sheet,[string]$Cell,[string]$Sha){
    if(!$Match -or $Match.Ambiguous){return 'ExcelAmbiguous'}
    $app=$Match.App;$book=$Match.Book;$previous=$null;$changed=$false
    try{
        if(!$app.Ready -or !$book.Saved){return 'ExcelBusyOrChanged'}
        if([IO.Path]::GetFullPath([string]$book.FullName) -ine $Match.Path -or (Get-ArtCraftExcelSharedSha $Match.Path) -cne $Sha){return 'ExcelBusyOrChanged'}
        $ws=$book.Worksheets.Item($Sheet)
        if(!$ws -or [string]$ws.Name -cne $Sheet -or [int]$ws.Visible -ne -1){return 'ExcelSheetUnavailable'}
        $range=$ws.Range($Cell)
        if(!$range){return 'ExcelSheetUnavailable'}
        if(!$app.Ready -or !$book.Saved -or [IO.Path]::GetFullPath([string]$book.FullName) -ine $Match.Path){return 'ExcelBusyOrChanged'}
        $previous=[bool]$app.EnableEvents
        if($previous){$app.EnableEvents=$false;$changed=$true}
        [void]$app.Goto($range,$true)
        $seen=[string]$app.ActiveCell.Address($false,$false)
        if([IO.Path]::GetFullPath([string]$app.ActiveWorkbook.FullName) -ine $Match.Path -or [string]$app.ActiveSheet.Name -cne $Sheet -or $seen -cne $Cell){return 'ExcelMoveUnverified'}
        if($Match.Pid -gt 0){try{[ArtCraftExcelWindowOwner]::Raise([IntPtr][long]$app.Hwnd,[uint32]$Match.Pid)}catch{}}
        ''
    }catch{'ExcelBusyOrChanged'}
    finally{if($changed){try{$app.EnableEvents=$previous}catch{}}}
}
function Get-ArtCraftExcelOriginalFileName($Doc){
    $name=[string]$Doc.Name
    if(!$name -or $name -ne [IO.Path]::GetFileName($name) -or $name -match '[<>:"/\\|?*\x00-\x1f]|[ .]$' -or $name.Length -gt 160 -or
        $name -match '^(?i)(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)' -or [IO.Path]::GetExtension($name) -ine '.xlsx'){return '등록자료.xlsx'}
    $name
}
function Get-ArtCraftExcelOpenSource([string]$Raw,$Doc,[switch]$ExistingOnly){
    if(!$Raw -or !$Doc -or $Doc.Sha -cnotmatch '^[a-f0-9]{64}$' -or [IO.Path]::GetExtension($Raw) -ine '.xlsx'){throw 'XLSX_SOURCE_INVALID'}
    $name=Get-ArtCraftExcelOriginalFileName $Doc
    $local=Get-ArtCraftExcelSafeLocalPath $Raw
    if($local -and [IO.Path]::GetFileName($local) -ceq $name){return $local}
    $rawItem=Get-Item -LiteralPath $Raw -ErrorAction Stop
    if($rawItem.PSIsContainer -or $rawItem.Length -gt 16MB -or ($rawItem.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'XLSX_SOURCE_INVALID'}
    $root=Join-Path $env:LOCALAPPDATA 'GongsaReview\ExcelNamedCopies'
    if($root -notmatch '^[A-Za-z]:[\\/]' -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root)).DriveType -ne 'Fixed'){throw 'XLSX_LOCAL_COPY_UNAVAILABLE'}
    $key=[Security.Cryptography.SHA256]::Create()
    try{$scope=[BitConverter]::ToString($key.ComputeHash([Text.Encoding]::UTF8.GetBytes(([string]$Doc.Case+'|'+[string]$Doc.Id+'|'+[string]$Doc.Sha)))).Replace('-','').ToLowerInvariant()}
    finally{$key.Dispose()}
    $needsMark=((Get-ArtCraftExcelProvenance $Raw) -cne 'local_unmarked' -or [string]$Doc.ExcelOrigin -cne 'local_unmarked')
    if($needsMark){$scope+='-protected'}
    $folder=Join-Path $root $scope
    foreach($f in $folder,$root,(Split-Path -Parent $root),$env:LOCALAPPDATA){
        if((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'XLSX_LOCAL_COPY_UNAVAILABLE'}
    }
    $dst=Join-Path $folder $name
    if($ExistingOnly -and !(Test-Path -LiteralPath $dst)){return}
    if((Get-ArtCraftExcelSharedSha $Raw) -cne $Doc.Sha){throw 'XLSX_SOURCE_CHANGED'}
    if(!(Test-Path -LiteralPath $dst)){
        $null=[IO.Directory]::CreateDirectory($folder)
        $tmp=Join-Path $folder ([Guid]::NewGuid().ToString('N')+'.xlsx')
        try{
            [IO.File]::Copy($Raw,$tmp,$false)
            if((Get-ArtCraftExcelSharedSha $tmp) -cne $Doc.Sha){throw 'XLSX_SOURCE_CHANGED'}
            if($needsMark -and !(Test-ArtCraftExcelInternetZoneMark $tmp)){
                Set-Content -LiteralPath $tmp -Stream Zone.Identifier -Value @('[ZoneTransfer]','ZoneId=3') -Encoding Ascii -ErrorAction Stop
            }
            if($needsMark -and !(Test-ArtCraftExcelInternetZoneMark $tmp)){throw 'XLSX_PROVENANCE_UNAVAILABLE'}
            [IO.File]::SetAttributes($tmp,[IO.FileAttributes]::ReadOnly)
            try{[IO.File]::Move($tmp,$dst)}catch{if(!(Test-Path -LiteralPath $dst)){throw}}
        }finally{
            if([IO.File]::Exists($tmp)){[IO.File]::SetAttributes($tmp,[IO.FileAttributes]::Normal);[IO.File]::Delete($tmp)}
        }
    }
    $local=Get-ArtCraftExcelSafeLocalPath $dst
    if(!$local -or (Get-ArtCraftExcelSharedSha $local) -cne $Doc.Sha -or
        !([IO.File]::GetAttributes($local) -band [IO.FileAttributes]::ReadOnly) -or
        ($needsMark -and !(Test-ArtCraftExcelInternetZoneMark $local))){throw 'XLSX_LOCAL_COPY_UNAVAILABLE'}
    $local
}
function Write-ArtCraftExcelResult($Result){
    if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){
        $why=if($Result.Reason){([string]$Result.Reason).ToUpperInvariant()}else{'OK'}
        Write-ArtCraftDiagnostic Evidence excel_open '-' -Code $why
    }
}
function Get-ArtCraftExcelOpeningMode([bool]$Plain,[string]$Inspection,[bool]$ProtectProvenance){
    if($Plain){
        if($ProtectProvenance){return 'Protected'}
        return 'ReadOnly'
    }
    # An untrusted feature isn't evidence that the XLSX container is invalid.
    # Let Excel render it in its native Protected View; never enable editing or links.
    if($Inspection -cin 'PackageExternalContent','PackageActiveContent','PackageFormulaOrXml'){return 'Protected'}
    'Reject'
}
function Open-ArtCraftExcelOriginal($Evidence){
    if(!$artCraftExcelTrace){$artCraftExcelTrace=New-ArtCraftExcelTrace 'ORIGINAL'}
    $sheet=[string]$Evidence.Sheet
    $cell=if($Evidence.Cell -is [string]){[string]$Evidence.Cell}else{[string]$Evidence.Cell.cell}
    $want=![bool]$Evidence.OpenOnly
    $result=[pscustomobject]@{Opened=$false;Reused=$false;Moved=$false;Sheet=$sheet;Cell=$cell;Reason='WorkbookRejected';Safety='';InspectPath='';Navigation='';OpenDoc=$null}
    if($want){
        if(!$sheet -or $sheet.Length -gt 31 -or $sheet -match '[\x00-\x1f]' -or $cell -cnotmatch '^([A-Z]{1,3})([1-9][0-9]{0,6})$'){
            $result.Reason='ExcelLocatorInvalid';Write-ArtCraftExcelResult $result;return $result
        }
        $letters=$Matches[1];$row=[int]$Matches[2];$col=0
        foreach($ch in $letters.ToCharArray()){$col=26*$col+[int]$ch-64}
        if($col -gt 16384 -or $row -gt 1048576){$result.Reason='ExcelLocatorInvalid';Write-ArtCraftExcelResult $result;return $result}
    }
    $hold=$null;$app=$null;$books=$null;$book=$null;$sheets=$null;$ws=$null;$range=$null
    $owned=$false;$secureChanged=$false;$eventsChanged=$false;$reusedBook=$false
    try{
        $result.Reason='WorkbookLocalCopyFailed'
        $raw=[string]$Evidence.Raw
        if(!$raw -or [IO.Path]::GetExtension($raw) -ine '.xlsx' -or [string]$Evidence.Doc.Sha -cnotmatch '^[a-f0-9]{64}$'){return $result}
        $path=[IO.Path]::GetFullPath($raw)
        $mark=Get-ArtCraftExcelProvenance $path
        $needsProtected=($mark -cne 'local_unmarked' -or [string]$Evidence.Doc.ExcelOrigin -cne 'local_unmarked')
        $origin=[string]$Evidence.Doc.ExcelOrigin
        if($origin -cnotin 'local_unmarked','marked','unverified'){$origin='missing'}
        Write-ArtCraftExcelTrace 'excel_provenance' ($mark.ToUpperInvariant()+'_'+$origin.ToUpperInvariant())
        $result.Reason='WorkbookRevisionChanged'
        if((Get-ArtCraftExcelSharedSha $path) -cne $Evidence.Doc.Sha){return $result}
        Write-ArtCraftExcelTrace 'excel_revision' 'MATCH'
        $result.InspectPath=$path;$result.OpenDoc=$Evidence.Doc
        $result.Reason='WorkbookRejected'
        $safety='PackageUnreadable'
        try{$accepted=Test-ArtCraftPlainExcelWorkbook $path ([ref]$safety)}
        catch{$accepted=$false;Write-ArtCraftExcelTrace 'excel_package_error' 'INSPECT' $_}
        Write-ArtCraftExcelTrace 'excel_package' $(if($accepted){'NORMAL'}else{([string]$safety).ToUpperInvariant()})
        $result.Safety=$safety
        $openMode=Get-ArtCraftExcelOpeningMode $accepted $safety $needsProtected
        Write-ArtCraftExcelTrace 'excel_open_mode' $openMode.ToUpperInvariant()
        if($openMode -ceq 'Reject'){return $result}
        if(!$accepted){
            # Workbooks excludes protected-view windows. Only select in the already-open matching workbook.
            if($want -and $safety -ceq 'PackageExternalContent'){
                $requested=Get-ArtCraftExcelPathKey $path
                $match=Find-ArtCraftOpenExcelBook $path ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha) -ExactOnly
                if(!$match){
                    try{
                        $named=Get-ArtCraftExcelOpenSource $path $Evidence.Doc -ExistingOnly
                        if($named){
                            $requested=Get-ArtCraftExcelPathKey $named
                            $match=Find-ArtCraftOpenExcelBook $named ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha) -ExactOnly
                        }
                    }catch{}
                }
                if($match -and $match.Ambiguous){$result.Navigation='ExcelAmbiguous'}
                elseif($requested -and $match -and (Get-ArtCraftExcelPathKey ([string]$match.Path)) -ieq $requested){
                    $moved=Invoke-ArtCraftExistingExcelGoto $match $sheet $cell ([string]$Evidence.Doc.Sha)
                    if(!$moved){$result.Opened=$true;$result.Reused=$true;$result.Moved=$true;$result.Reason='';return $result}
                    else{$result.Navigation=$moved}
                }else{$result.Navigation='ExcelOpenInstanceNotFound'}
            }
        }
        foreach($live in @(Get-ArtCraftLiveExcelSessions)){
            $protected=Find-ArtCraftProtectedExcelWindow $live.App $path ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha)
            if($protected){
                Show-ArtCraftProtectedExcelWindow $protected $live.App $result
                $result.Reused=$true
                return $result
            }
        }
        $match=$null
        if($accepted){$match=Find-ArtCraftOpenExcelBook $path ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha)}
        if($match){
            if(!$want -and !$match.Ambiguous){
                $result.Opened=$true;$result.Reused=$true;$result.Reason=''
                if($match.Pid -gt 0){try{[ArtCraftExcelWindowOwner]::Raise([IntPtr][long]$match.App.Hwnd,[uint32]$match.Pid)}catch{}}
                return $result
            }
            $reason=Invoke-ArtCraftExistingExcelGoto $match $sheet $cell ([string]$Evidence.Doc.Sha)
            if(!$reason){$result.Opened=$true;$result.Reused=$true;$result.Moved=$true;$result.Reason=''}
            else{$result.Reason=$reason}
            return $result
        }
        $result.Reason='WorkbookLocalCopyFailed'
        Write-ArtCraftExcelTrace 'excel_named_copy' 'START'
        $path=Get-ArtCraftExcelOpenSource $path $Evidence.Doc
        Write-ArtCraftExcelTrace 'excel_named_copy' 'READY'
        $result.Reason='WorkbookLocked'
        $hold=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$actual=[BitConverter]::ToString($sha.ComputeHash($hold)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
        if($actual -cne $Evidence.Doc.Sha){$result.Reason='WorkbookRevisionChanged';return $result}
        $before=@(Get-Process -Name Excel -ErrorAction SilentlyContinue | ForEach-Object Id)
        $result.Reason='ExcelUnavailable'
        try{$app=New-ArtCraftExcelComSession}catch{Write-ArtCraftExcelTrace 'excel_com' 'CREATE_FAILED' $_}
        Write-ArtCraftExcelTrace 'excel_com' $(if($app){'CREATED'}else{'NO_INSTANCE'})
        $result.Reason='ExcelBusyOrShared'
        $owner=0
        if($app){try{$owner=Get-ArtCraftExcelWindowPid ([IntPtr][long]$app.Hwnd)}catch{}}
        if(!$app -or !$owner){
            $sessions=@(Get-ArtCraftLiveExcelSessions)
            if($sessions.Count -eq 1){$app=$sessions[0].App;$owner=$sessions[0].Pid}
            else{
                if(!$app){$result.Reason='ExcelUnavailable'}
                return $result
            }
        }
        $owned=($owner -gt 0 -and $owner -notin $before -and !$app.Visible)
        $books=$app.Workbooks
        if(!$owned){
            # A COM activation can return an existing Excel instance. Never close or quit it.
            if(!$app.Ready){return $result}
            for($i=1;$i -le [int]$books.Count;$i++){
                $existing=$books.Item($i)
                try{
                    if([IO.Path]::GetFullPath([string]$existing.FullName) -ieq $path){$book=$existing;$reusedBook=$true;break}
                }catch{}
            }
            if($reusedBook -and $accepted){
                $result.Reused=$true
                if(!$want){$result.Opened=$true;$result.Reason='';return $result}
                $reason=Invoke-ArtCraftExistingExcelGoto ([pscustomobject]@{App=$app;Book=$book;Path=$path;Pid=$owner}) $sheet $cell ([string]$Evidence.Doc.Sha)
                if(!$reason){$result.Opened=$true;$result.Moved=$true;$result.Reason=''}
                else{$result.Reason=$reason}
                return $result
            }
        }
        if($openMode -ceq 'Protected'){
            $result.Reason='ExcelProtectedViewUnavailable'
            try{
                $m=[Type]::Missing
                # Never fall back to ordinary opening after a protected-view failure.
                Write-ArtCraftExcelTrace 'excel_com_open' 'PROTECTED_START'
                $protected=$app.ProtectedViewWindows.Open($path,$m,$false,$m)
                $actualProtectedPath=Get-ArtCraftProtectedExcelSource $protected
                if($actualProtectedPath -ieq $path){Show-ArtCraftProtectedExcelWindow $protected $app $result}
                else{Write-ArtCraftExcelTrace 'excel_com_open' 'PROTECTED_NOT_MATCHED'}
            }catch{Write-ArtCraftExcelTrace 'excel_com_open' 'PROTECTED_FAILED' $_}
            return $result
        }
        $result.Reason='ExcelSecuritySetupFailed'
        $prevSecurity=$app.AutomationSecurity;$prevEvents=$app.EnableEvents
        $app.AutomationSecurity=3;$secureChanged=$true
        $app.EnableEvents=$false;$eventsChanged=$true
        $result.Reason='ExcelOpenFailed'
        $m=[Type]::Missing
        # UpdateLinks=0, ReadOnly=true, IgnoreReadOnlyRecommended=true, Notify=false, AddToMru=false.
        Write-ArtCraftExcelTrace 'excel_com_open' 'READ_ONLY_START'
        $book=$books.Open($path,0,$true,$m,$m,$m,$true,$m,$m,$m,$false,$m,$false)
        if(!$book -or !$book.ReadOnly -or [IO.Path]::GetFullPath([string]$book.FullName) -ine $path){
            $protected=Find-ArtCraftProtectedExcelWindow $app $path ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha)
            if($protected){Show-ArtCraftProtectedExcelWindow $protected $app $result}
            return $result
        }
        $app.Visible=$true
        $result.Opened=$true;$result.Reason=''
        if($want){
            $result.Reason='ExcelSheetUnavailable'
            $sheets=$book.Worksheets
            $ws=$sheets.Item($sheet)
            if(!$ws -or [string]$ws.Name -cne $sheet -or [int]$ws.Visible -ne -1){return $result}
            $result.Reason='ExcelMoveUnverified'
            $range=$ws.Range($cell)
            [void]$app.Goto($range,$true)
            if([IO.Path]::GetFullPath([string]$app.ActiveWorkbook.FullName) -ieq $path -and [string]$app.ActiveSheet.Name -ceq $sheet -and [string]$app.ActiveCell.Address($false,$false) -ceq $cell){$result.Moved=$true;$result.Reason=''}
        }
        if($owner -gt 0){try{[ArtCraftExcelWindowOwner]::Raise([IntPtr][long]$app.Hwnd,[uint32]$owner)}catch{}}
        return $result
    }catch{
        Write-ArtCraftExcelTrace 'excel_original_error' ([string]$result.Reason).ToUpperInvariant() $_
        if($app -and $result.Reason -ceq 'ExcelOpenFailed'){
            $protected=Find-ArtCraftProtectedExcelWindow $app $path ([string]$Evidence.Doc.Name) ([string]$Evidence.Doc.Sha)
            if($protected){Show-ArtCraftProtectedExcelWindow $protected $app $result}
        }
        return $result
    }
    finally{
        if($app -and $secureChanged){try{$app.AutomationSecurity=$prevSecurity}catch{}}
        if($app -and $eventsChanged){try{$app.EnableEvents=$prevEvents}catch{}}
        if($owned -and !$result.Opened){if($book -and !$reusedBook){try{$book.Close($false)}catch{}};if($app){try{$app.Quit()}catch{}}}
        foreach($ref in @($range,$ws,$sheets,$book,$books,$app)){Close-ArtCraftExcelComReference $ref}
        if($hold){$hold.Dispose()}
        Write-ArtCraftExcelTrace 'excel_open_result' $(if($result.Moved){'MOVED'}elseif($result.Reason){([string]$result.Reason).ToUpperInvariant()}else{'OPENED'})
        if($result.Navigation){Write-ArtCraftExcelTrace 'excel_navigation' ([string]$result.Navigation).ToUpperInvariant()}
        Write-ArtCraftExcelResult $result
    }
}
