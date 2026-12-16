#Requires -Version 5.1
# Definitions only. No network, writes, UI, or eager document access on import.
function Read-CadCraftKnowledgeBundle {
    param([string]$AppDir='')
    try {
        if([string]::IsNullOrWhiteSpace($AppDir)){$AppDir=$PSScriptRoot}
        $root=[IO.Path]::GetFullPath((Join-Path $AppDir 'knowledge/cadcraft-0.21.0'))
        $manifestPath=Join-Path $root 'manifest.json'
        if(-not [IO.File]::Exists($manifestPath)){throw 'CK_BUNDLE_MISSING'}
        $manifestBytes=[IO.File]::ReadAllBytes($manifestPath)
        if($manifestBytes.Length -gt 131072){throw 'CK_MANIFEST_INVALID'}
        $sha=[Security.Cryptography.SHA256]::Create()
        try {
            $manifestHash=([BitConverter]::ToString($sha.ComputeHash($manifestBytes))).Replace('-','').ToLowerInvariant()
            if($manifestHash -cne '7a03b7dfa991718ae8a7e4a5799bdc7b2eb9cb67c393766db01e1a12547ef4a1'){throw 'CK_MANIFEST_CHANGED'}
            $utf8=New-Object Text.UTF8Encoding($false,$true)
            $manifest=$utf8.GetString($manifestBytes)|ConvertFrom-Json -ErrorAction Stop
            if($manifest.schema -ne 1 -or $manifest.version -cne '0.21.0' -or @($manifest.files).Count -ne 23){throw 'CK_MANIFEST_INVALID'}
            $texts=@{}
            $seen=@{}
            $prefix=$root.TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
            foreach($entry in $manifest.files){
                $rel=[string]$entry.path
                if($rel -notmatch '^[a-zA-Z0-9_.\-/]+$' -or [IO.Path]::IsPathRooted($rel) -or @($rel -split '[/\\]'|Where-Object {$_ -eq '..' -or $_ -eq '.'}).Count -gt 0 -or $seen.ContainsKey($rel)){throw 'CK_MANIFEST_INVALID'}
                $seen[$rel]=$true
                $path=[IO.Path]::GetFullPath((Join-Path $root $rel))
                if(-not $path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or -not [IO.File]::Exists($path)){throw 'CK_DOCUMENT_MISSING'}
                $bytes=[IO.File]::ReadAllBytes($path)
                if($bytes.Length -gt 1048576 -or $bytes.Length -ne [long]$entry.bytes){throw 'CK_DOCUMENT_CHANGED'}
                $hash=([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant()
                if($hash -cne [string]$entry.sha256){throw 'CK_DOCUMENT_CHANGED'}
                if($rel -eq [string]$manifest.prompt -or $rel -eq [string]$manifest.guide){$texts[$rel]=$utf8.GetString($bytes)}
            }
            if(-not $texts.ContainsKey([string]$manifest.prompt) -or -not $texts.ContainsKey([string]$manifest.guide)){throw 'CK_MANIFEST_INVALID'}
            return [pscustomobject]@{Version='0.21.0';Prompt=[string]$texts[[string]$manifest.prompt];Guide=[string]$texts[[string]$manifest.guide]}
        } finally {$sha.Dispose()}
    } catch {
        $reason=[string]$_.Exception.Message
        if($reason -cmatch '^CK_[A-Z_]+$'){throw $reason}
        throw 'CK_LOCAL_READ_FAILED'
    }
}

function Get-CadCraftKnowledgePrompt {
    param([string]$AppDir='')
    return [string](Read-CadCraftKnowledgeBundle -AppDir $AppDir).Prompt
}

function Get-CadCraftKnowledgeHelp {
    param([string]$AppDir='')
    $bundle=Read-CadCraftKnowledgeBundle -AppDir $AppDir
    return [pscustomobject]@{Title='CADCraft official guide 0.21.0';Text=$bundle.Guide;Version=$bundle.Version}
}
