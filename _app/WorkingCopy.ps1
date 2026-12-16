#Requires -Version 5.1
# Definitions only. No CAD calls, directory creation, native loading or source reads on import.
function CW-FailSafe {
    param($Failure)
    $code=[string]$Failure.Exception.Message
    if($code -notmatch '^CW_[A-Z0-9_]+$'){$code='CW_FILE_OPERATION_FAILED'}
    throw $code
}
function CW-FullPath {
    param([string]$Path)
    if([string]::IsNullOrWhiteSpace($Path) -or $Path -match '[\x00-\x1f"<>|?*]' -or $Path -match '^\\[\\.?]\\' -or $Path -match '^[A-Za-z]:(?![\\/])'){throw 'CW_PATH_INVALID'}
    $full=[IO.Path]::GetFullPath($Path)
    $root=[IO.Path]::GetPathRoot($full)
    $tail=$full.Substring($root.Length)
    if($tail.Contains(':')){throw 'CW_PATH_INVALID'}
    foreach($part in ($tail -split '[\\/]')){if($part -and $part -match '[. ]$'){throw 'CW_PATH_INVALID'}}
    if($full.Length -gt $root.Length){$full=$full.TrimEnd([char[]]@('\','/'))}
    $full
}
function CW-SamePath {
    param([string]$A,[string]$B)
    [string]::Equals($A,$B,[StringComparison]::OrdinalIgnoreCase)
}
function CW-IsWithin {
    param([string]$Path,[string]$Root)
    if(CW-SamePath $Path $Root){return $true}
    $prefix=$Root.TrimEnd([char[]]@('\','/'))+[IO.Path]::DirectorySeparatorChar
    $Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
}
function CW-AssertNoReparse {
    param([string]$Path,[switch]$AllowMissing)
    $walk=CW-FullPath $Path
    $first=$true
    while($walk){
        $exists=$true
        try{$attributes=[IO.File]::GetAttributes($walk)}catch [IO.FileNotFoundException]{$exists=$false}catch [IO.DirectoryNotFoundException]{$exists=$false}
        if($exists){
            if(($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'CW_REPARSE_POINT'}
            if(-not $first -and ($attributes -band [IO.FileAttributes]::Directory) -eq 0){throw 'CW_PARENT_NOT_DIRECTORY'}
        }elseif(-not $AllowMissing){throw 'CW_PATH_MISSING'}
        $parent=[IO.Path]::GetDirectoryName($walk)
        if(-not $parent -or (CW-SamePath $parent $walk)){break}
        $walk=$parent;$first=$false
    }
}
function CW-EnsureDirectory {
    param([string]$Path)
    CW-AssertNoReparse $Path -AllowMissing
    if([IO.File]::Exists($Path)){throw 'CW_DIRECTORY_EXPECTED'}
    $null=[IO.Directory]::CreateDirectory($Path)
    CW-AssertNoReparse $Path
}
function CW-InitializeNative {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'CW_WINDOWS_REQUIRED'}
    if('CadAskWork.NativeFileV1' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace CadAskWork {
    public static class NativeFileV1 {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInfo {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME AccessTime;
            public System.Runtime.InteropServices.ComTypes.FILETIME WriteTime;
            public uint VolumeSerial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);
        public static void CheckHandle(SafeFileHandle handle, bool singleLink) {
            FileInfo info;
            if (!GetFileInformationByHandle(handle, out info)) throw new IOException("CW_HANDLE_INFORMATION_UNAVAILABLE");
            if ((info.Attributes & 0x400) != 0) throw new IOException("CW_REPARSE_POINT");
            if ((info.Attributes & 0x10) != 0) throw new IOException("CW_REGULAR_FILE_REQUIRED");
            if (singleLink && info.Links != 1) throw new IOException("CW_HARDLINK_REFUSED");
        }
        public static FileStream OpenRead(string path, bool singleLink) {
            // OPEN_REPARSE_POINT prevents following a leaf link. FILE_SHARE_READ prevents
            // concurrent write/delete while hashing or copying this particular file.
            SafeFileHandle handle=CreateFileW(path,0x80000000,1,IntPtr.Zero,3,0x00200000|0x08000000,IntPtr.Zero);
            if (handle.IsInvalid) { handle.Dispose(); throw new IOException("CW_FILE_READ_LOCK_FAILED"); }
            try {
                CheckHandle(handle,singleLink);
                return new FileStream(handle,FileAccess.Read,65536,false);
            } catch { handle.Dispose(); throw; }
        }
    }
}
'@ -ErrorAction Stop
}
function CW-OpenRead {
    param([string]$Path,[bool]$SingleLink=$true)
    CW-AssertNoReparse $Path
    CW-InitializeNative
    try{[CadAskWork.NativeFileV1]::OpenRead($Path,$SingleLink)}catch{
        $e=$_.Exception
        while($e.InnerException){$e=$e.InnerException}
        if($e.Message -match '^CW_[A-Z0-9_]+$'){throw $e.Message}
        throw 'CW_FILE_READ_LOCK_FAILED'
    }
}
function CW-HashStream {
    param([IO.Stream]$Stream)
    $Stream.Position=0;$sha=[Security.Cryptography.SHA256]::Create()
    try{([BitConverter]::ToString($sha.ComputeHash($Stream))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose();$Stream.Position=0}
}
function CW-HashFile {
    param([string]$Path,[bool]$SingleLink=$true)
    $stream=$null
    try{$stream=CW-OpenRead $Path $SingleLink;CW-HashStream $stream}finally{if($stream){$stream.Dispose()}}
}
function CW-CopyOpenStream {
    param([IO.Stream]$Source,[string]$Destination)
    CW-AssertNoReparse ([IO.Path]::GetDirectoryName($Destination))
    $output=$null
    try{
        $output=New-Object IO.FileStream($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        [CadAskWork.NativeFileV1]::CheckHandle($output.SafeFileHandle,$true)
        $Source.Position=0;$Source.CopyTo($output,65536);$output.Flush($true)
        [CadAskWork.NativeFileV1]::CheckHandle($output.SafeFileHandle,$true)
        CW-AssertNoReparse $Destination
        CW-HashStream $output
    }finally{if($output){$output.Dispose()};$Source.Position=0}
}
function CW-WriteNewText {
    param([string]$Path,[string]$Text)
    CW-AssertNoReparse ([IO.Path]::GetDirectoryName($Path))
    CW-InitializeNative
    $stream=$null
    try{
        $stream=New-Object IO.FileStream($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        [CadAskWork.NativeFileV1]::CheckHandle($stream.SafeFileHandle,$true)
        $encoding=New-Object Text.UTF8Encoding($false);$bytes=$encoding.GetBytes($Text)
        $stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)
        CW-AssertNoReparse $Path
    }finally{if($stream){$stream.Dispose()}}
}
function CW-ReadManifest {
    param([string]$Path)
    $stream=$null;$reader=$null
    try{
        $stream=CW-OpenRead $Path
        if($stream.Length -lt 2 -or $stream.Length -gt 16384){throw 'CW_MANIFEST_INVALID'}
        $sha=CW-HashStream $stream
        $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8,$true,4096,$true)
        $json=$reader.ReadToEnd()
        try{$manifest=ConvertFrom-Json -InputObject $json -ErrorAction Stop}catch{throw 'CW_MANIFEST_INVALID'}
        if($manifest -isnot [pscustomobject]){throw 'CW_MANIFEST_INVALID'}
        $keys=@('schema','sessionId','sourceName','sourceSha256','baseline','drawing','history','currentSha256','revision','lastCheckpoint','lastCheckpointSha256')
        if([string]$manifest.schema -in @('2','3')){$keys+=@('readNoteCount','skippedCount','saveWarningCount')}
        elseif([string]$manifest.schema -cne '1'){throw 'CW_MANIFEST_INVALID'}
        if(@($manifest.PSObject.Properties).Count -ne $keys.Count){throw 'CW_MANIFEST_INVALID'}
        foreach($key in $keys){
            if(-not $manifest.PSObject.Properties[$key]){throw 'CW_MANIFEST_INVALID'}
            if([regex]::Matches($json,('"'+[regex]::Escape($key)+'"\s*:')).Count -ne 1){throw 'CW_MANIFEST_INVALID'}
        }
        [pscustomobject]@{Value=$manifest;Sha=$sha}
    }finally{if($reader){$reader.Dispose()};if($stream){$stream.Dispose()}}
}
function Get-CadWorkCopy {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$DrawingPath,[Parameter(Mandatory=$true)][string]$WorkRoot,$RepairForRegistration)
    try{
        $root=CW-FullPath $WorkRoot;$drawing=CW-FullPath $DrawingPath
        if(-not (CW-IsWithin $drawing $root)){return $null}
        CW-AssertNoReparse $root;CW-AssertNoReparse $drawing
        $dir=[IO.Path]::GetDirectoryName($drawing);$session=[IO.Path]::GetFileName($dir)
        if(-not (CW-SamePath ([IO.Path]::GetDirectoryName($dir)) $root) -or $session -cnotmatch '^[a-f0-9]{32}$'){throw 'CW_MANAGED_PATH_INVALID'}
        $manifestPath=Join-Path $dir 'work.json';$read=CW-ReadManifest $manifestPath;$m=$read.Value
        if([string]$m.sessionId -cne $session){throw 'CW_MANIFEST_INVALID'}
        $warningCounts=[ordered]@{ReadNoteCount=0;SkippedCount=0;SaveWarningCount=0}
        if([string]$m.schema -in @('2','3')){
            foreach($key in @($warningCounts.Keys)){
                $value=[string]$m.$key
                if($value -notmatch '^(0|[1-9][0-9]{0,9})$' -or [long]$value -gt [int]::MaxValue){throw 'CW_MANIFEST_INVALID'}
                $warningCounts[$key]=[int]$value
            }
        }
        $name=[string]$m.sourceName
        if(-not $name -or $name.Length -gt 255 -or $name -match '[\x00-\x1f\\/:"<>|?*]' -or $name -match '[. ]$' -or $name -eq '.' -or $name -eq '..'){throw 'CW_MANIFEST_INVALID'}
        $ext=[IO.Path]::GetExtension($name).ToLowerInvariant()
        if($ext -notin @('.dwg','.dxf')){throw 'CW_DRAWING_EXTENSION_UNSUPPORTED'}
        if([string]$m.baseline -cne ('baseline'+$ext) -or [string]$m.drawing -cne ('drawing'+$ext) -or [string]$m.history -cne 'history'){throw 'CW_MANIFEST_INVALID'}
        if(-not (CW-SamePath $drawing (Join-Path $dir ([string]$m.drawing)))){throw 'CW_MANAGED_PATH_INVALID'}
        if([string]$m.sourceSha256 -cnotmatch '^[a-f0-9]{64}$' -or [string]$m.currentSha256 -cnotmatch '^[a-f0-9]{64}$' -or [string]$m.revision -notmatch '^(0|[1-9][0-9]{0,8})$'){throw 'CW_MANIFEST_INVALID'}
        $baseline=Join-Path $dir ([string]$m.baseline);$history=Join-Path $dir 'history'
        $historyRepaired=$false
        if($RepairForRegistration){
            CW-AssertNoReparse $history -AllowMissing
        }else{
            CW-AssertNoReparse $history
        }
        if((CW-HashFile $baseline) -cne [string]$m.sourceSha256){throw 'CW_BASELINE_CHANGED'}
        if(-not [IO.Directory]::Exists($history)){
            # Only a verified, never-revised registered copy may recover an empty directory.
            # Never reconstruct a missing checkpoint, repair a path collision, or alter a drawing.
            if(!$RepairForRegistration -or [IO.File]::Exists($history) -or [string]$m.schema -cne '3' -or [int]$m.revision -ne 0 -or
               [string]$m.lastCheckpoint -or [string]$m.lastCheckpointSha256 -or
               [string]$RepairForRegistration.Session -cne $session -or [string]$RepairForRegistration.Name -cne $name -or
               [string]$RepairForRegistration.Sha -cne [string]$m.sourceSha256 -or [string]$m.currentSha256 -cne [string]$m.sourceSha256){
                throw 'CW_PATH_MISSING'
            }
            $current=CW-HashFile $drawing
            if($current -cne [string]$m.currentSha256){throw 'CW_DRAWING_CHANGED'}
            CW-EnsureDirectory $history
            $historyRepaired=$true
        }
        if([string]$m.lastCheckpoint){
            $cpPattern='^history/r[0-9]{6,9}-[a-f0-9]{32}'+[regex]::Escape($ext)+'$'
            if([string]$m.lastCheckpoint -cnotmatch $cpPattern -or [string]$m.lastCheckpointSha256 -cnotmatch '^[a-f0-9]{64}$' -or [int]$m.revision -lt 1){throw 'CW_MANIFEST_INVALID'}
            $last=Join-Path $dir ([string]$m.lastCheckpoint)
            if((CW-HashFile $last) -cne [string]$m.lastCheckpointSha256){throw 'CW_CHECKPOINT_CHANGED'}
        }elseif([string]$m.lastCheckpointSha256 -or ([string]$m.schema -cne '3' -and [int]$m.revision -ne 0)){throw 'CW_MANIFEST_INVALID'}
        if(!$historyRepaired){$current=CW-HashFile $drawing}
        [pscustomobject]@{
            DrawingPath=$drawing;SourceName=$name;SourceSha=[string]$m.sourceSha256;HistoryRepaired=$historyRepaired
            CurrentSha=$current;RecordedSha=[string]$m.currentSha256;ManifestPath=$manifestPath
            ManifestSha=$read.Sha;Revision=[int]$m.revision;Directory=$dir;WorkRoot=$root;SessionId=$session
            WarningCounts=[pscustomobject]$warningCounts
        }
    }catch{CW-FailSafe $_}
}
function New-CadWorkCopy {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$SourcePath,[Parameter(Mandatory=$true)][string]$WorkRoot)
    $sourceStream=$null
    try{
        $source=CW-FullPath $SourcePath;$root=CW-FullPath $WorkRoot
        if(CW-IsWithin $source $root){return (Get-CadWorkCopy -DrawingPath $source -WorkRoot $root)}
        $name=[IO.Path]::GetFileName($source);$ext=[IO.Path]::GetExtension($name).ToLowerInvariant()
        if($ext -notin @('.dwg','.dxf')){throw 'CW_DRAWING_EXTENSION_UNSUPPORTED'}
        CW-AssertNoReparse $source
        $sourceStream=CW-OpenRead $source $false;$sourceSha=CW-HashStream $sourceStream
        CW-EnsureDirectory $root
        $session=[Guid]::NewGuid().ToString('N');$dir=Join-Path $root $session
        if([IO.Directory]::Exists($dir) -or [IO.File]::Exists($dir)){throw 'CW_SESSION_COLLISION'}
        CW-EnsureDirectory $dir;CW-EnsureDirectory (Join-Path $dir 'history')
        $baseline='baseline'+$ext;$drawing='drawing'+$ext
        if((CW-CopyOpenStream $sourceStream (Join-Path $dir $baseline)) -cne $sourceSha){throw 'CW_SOURCE_CHANGED'}
        if((CW-CopyOpenStream $sourceStream (Join-Path $dir $drawing)) -cne $sourceSha){throw 'CW_SOURCE_CHANGED'}
        if((CW-HashStream $sourceStream) -cne $sourceSha){throw 'CW_SOURCE_CHANGED'}
        CW-AssertNoReparse $source
        $m=[ordered]@{schema=3;sessionId=$session;sourceName=$name;sourceSha256=$sourceSha;baseline=$baseline;drawing=$drawing;history='history';currentSha256=$sourceSha;revision=0;lastCheckpoint='';lastCheckpointSha256='';readNoteCount=0;skippedCount=0;saveWarningCount=0}
        CW-WriteNewText (Join-Path $dir 'work.json') (ConvertTo-Json -InputObject $m -Depth 4)
        Get-CadWorkCopy -DrawingPath (Join-Path $dir $drawing) -WorkRoot $root
    }catch{CW-FailSafe $_}finally{if($sourceStream){$sourceStream.Dispose()}}
}
function CW-RefreshWork {
    param([Parameter(Mandatory=$true)]$Work)
    if(-not $Work.DrawingPath -or -not $Work.WorkRoot){throw 'CW_WORK_OBJECT_INVALID'}
    $current=Get-CadWorkCopy -DrawingPath ([string]$Work.DrawingPath) -WorkRoot ([string]$Work.WorkRoot)
    if(-not $current){throw 'CW_NOT_MANAGED'}
    foreach($key in 'SessionId','SourceSha','Revision','ManifestSha','RecordedSha'){
        if([string]$Work.$key -cne [string]$current.$key){throw 'CW_STALE_WORK'}
    }
    if(-not (CW-SamePath ([string]$Work.ManifestPath) $current.ManifestPath) -or -not (CW-SamePath ([string]$Work.Directory) $current.Directory)){throw 'CW_WORK_OBJECT_INVALID'}
    $current
}
function New-CadWorkCheckpoint {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Work,[Parameter(Mandatory=$true)][string]$ExpectedSha)
    # Old callers must not silently create another drawing copy in single-file mode.
    throw 'CW_CHECKPOINT_CREATION_DISABLED'
}
function Begin-CadWorkSave {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Work,[Parameter(Mandatory=$true)][string]$ExpectedSha)
    $stream=$null
    try{
        if($ExpectedSha -notmatch '^[a-fA-F0-9]{64}$'){throw 'CW_EXPECTED_HASH_INVALID'}
        $current=CW-RefreshWork $Work
        if($current.CurrentSha -ine $ExpectedSha){throw 'CW_CURRENT_HASH_CHANGED'}
        $stream=CW-OpenRead $current.DrawingPath
        $before=CW-HashStream $stream
        if($before -ine $ExpectedSha){throw 'CW_CURRENT_HASH_CHANGED'}
        # This receipt stays in process memory. No DWG/history/manifest file is written here.
        [pscustomobject]@{Mode='SingleFile';ReceiptId=[Guid]::NewGuid().ToString('N');BeforeSha=$before;SessionId=$current.SessionId;Revision=$current.Revision;ManifestSha=$current.ManifestSha;DrawingPath=$current.DrawingPath;WorkRoot=$current.WorkRoot}
    }catch{CW-FailSafe $_}finally{if($stream){$stream.Dispose()}}
}
function Set-CadWorkWarnings {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Work,[long]$ReadNoteCount=0,[long]$SkippedCount=0,[long]$SaveWarningCount=0)
    $temp=$null
    try{
        $observed=[ordered]@{ReadNoteCount=$ReadNoteCount;SkippedCount=$SkippedCount;SaveWarningCount=$SaveWarningCount}
        foreach($value in $observed.Values){if($value -lt 0 -or $value -gt [int]::MaxValue){throw 'CW_WARNING_COUNT_INVALID'}}
        $current=CW-RefreshWork $Work;$changed=$false
        foreach($key in @($observed.Keys)){
            $observed[$key]=[int][Math]::Max([long]$observed[$key],[long]$current.WarningCounts.$key)
            if($observed[$key] -gt $current.WarningCounts.$key){$changed=$true}
        }
        if(-not $changed){return $current}
        $read=CW-ReadManifest $current.ManifestPath
        if($read.Sha -cne $current.ManifestSha){throw 'CW_STALE_WORK'}
        $m=$read.Value;if([string]$m.schema -cne '3'){$m.schema=2}
        $m|Add-Member -NotePropertyName readNoteCount -NotePropertyValue $observed.ReadNoteCount -Force
        $m|Add-Member -NotePropertyName skippedCount -NotePropertyValue $observed.SkippedCount -Force
        $m|Add-Member -NotePropertyName saveWarningCount -NotePropertyValue $observed.SaveWarningCount -Force
        $temp=Join-Path $current.Directory ('manifest-'+[Guid]::NewGuid().ToString('N')+'.tmp')
        CW-WriteNewText $temp (ConvertTo-Json -InputObject $m -Depth 4)
        $recheck=Get-CadWorkCopy -DrawingPath $current.DrawingPath -WorkRoot $current.WorkRoot
        if($recheck.ManifestSha -cne $current.ManifestSha -or $recheck.CurrentSha -cne $current.CurrentSha){throw 'CW_STATE_CHANGED_DURING_SAVE'}
        CW-AssertNoReparse $current.ManifestPath;CW-AssertNoReparse $temp
        [IO.File]::Replace($temp,$current.ManifestPath,[NullString]::Value);$temp=$null
        Get-CadWorkCopy -DrawingPath $current.DrawingPath -WorkRoot $current.WorkRoot
    }catch{CW-FailSafe $_}finally{
        if($temp -and [IO.File]::Exists($temp)){
            try{CW-AssertNoReparse $temp;[IO.File]::Delete($temp)}catch{}
        }
    }
}
function Complete-CadWorkSave {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Work,[Parameter(Mandatory=$true)]$Receipt)
    $temp=$null
    try{
        $current=CW-RefreshWork $Work
        if([string]$Receipt.Mode -cne 'SingleFile' -or [string]$Receipt.ReceiptId -cnotmatch '^[a-f0-9]{32}$'){throw 'CW_SAVE_RECEIPT_INVALID'}
        if([string]$Receipt.SessionId -cne $current.SessionId -or [string]$Receipt.Revision -cne [string]$current.Revision -or [string]$Receipt.ManifestSha -cne $current.ManifestSha){throw 'CW_SAVE_RECEIPT_STALE'}
        if(-not (CW-SamePath ([string]$Receipt.DrawingPath) $current.DrawingPath) -or -not (CW-SamePath ([string]$Receipt.WorkRoot) $current.WorkRoot)){throw 'CW_SAVE_RECEIPT_INVALID'}
        if([string]$Receipt.BeforeSha -cnotmatch '^[a-f0-9]{64}$' -or [string]$Receipt.BeforeSha -cne [string]$Work.CurrentSha){throw 'CW_SAVE_RECEIPT_INVALID'}
        if($current.Revision -ge 999999999){throw 'CW_REVISION_LIMIT'}
        $read=CW-ReadManifest $current.ManifestPath
        if($read.Sha -cne $current.ManifestSha){throw 'CW_STALE_WORK'}
        $m=$read.Value;$m.schema=3;$m.currentSha256=$current.CurrentSha;$m.revision=$current.Revision+1
        # Keep earlier checkpoints unchanged. Schema 1 sessions acquire only warning counters.
        $m|Add-Member -NotePropertyName readNoteCount -NotePropertyValue $current.WarningCounts.ReadNoteCount -Force
        $m|Add-Member -NotePropertyName skippedCount -NotePropertyValue $current.WarningCounts.SkippedCount -Force
        $m|Add-Member -NotePropertyName saveWarningCount -NotePropertyValue $current.WarningCounts.SaveWarningCount -Force
        $temp=Join-Path $current.Directory ('manifest-'+[Guid]::NewGuid().ToString('N')+'.tmp')
        CW-WriteNewText $temp (ConvertTo-Json -InputObject $m -Depth 4)
        # Revalidate all managed files immediately before replacing only this session's manifest.
        $recheck=Get-CadWorkCopy -DrawingPath $current.DrawingPath -WorkRoot $current.WorkRoot
        if($recheck.ManifestSha -cne $current.ManifestSha -or $recheck.CurrentSha -cne $current.CurrentSha){throw 'CW_STATE_CHANGED_DURING_SAVE'}
        CW-AssertNoReparse $current.ManifestPath;CW-AssertNoReparse $temp
        [IO.File]::Replace($temp,$current.ManifestPath,[NullString]::Value);$temp=$null
        Get-CadWorkCopy -DrawingPath $current.DrawingPath -WorkRoot $current.WorkRoot
    }catch{CW-FailSafe $_}finally{
        if($temp -and [IO.File]::Exists($temp)){
            try{CW-AssertNoReparse $temp;[IO.File]::Delete($temp)}catch{}
        }
    }
}
