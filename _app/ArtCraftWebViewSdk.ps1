#Requires -Version 5.1
function Initialize-ArtCraftWebViewLoader([string]$Core,[string]$WinForms,[string]$LoaderPath){
    [void][Reflection.Assembly]::LoadFrom($Core)
    [void][Reflection.Assembly]::LoadFrom($WinForms)
    [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($LoaderPath)
}
function Get-ArtCraftWebViewSdk {
    if($script:artCraftWebViewSdk){return $script:artCraftWebViewSdk}
    # Chat, Help, and PDF use one SDK bootstrap. Setting the loader again after native load throws.
    $sdk=Join-Path $PSScriptRoot 'webview-sdk'
    $arch=if([IntPtr]::Size -eq 4){'x86'}elseif($env:PROCESSOR_ARCHITECTURE -eq 'ARM64'){'arm64'}else{'x64'}
    $core=Join-Path $sdk 'Microsoft.Web.WebView2.Core.dll'
    $forms=Join-Path $sdk 'Microsoft.Web.WebView2.WinForms.dll'
    Initialize-ArtCraftWebViewLoader $core $forms (Join-Path $sdk $arch)
    $script:artCraftWebViewSdk=[pscustomobject]@{Core=$core;WinForms=$forms}
    $script:artCraftWebViewSdk
}
