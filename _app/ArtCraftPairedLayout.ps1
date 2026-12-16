#Requires -Version 5.1
# Raise an already connected CAD window without rearranging it or the assistant.
function Show-ArtCraftDocumentWorkspace {
    if(MR-Enabled){return}
    if(AZ-HasReference){AZ-ResetReference;return}
    if(!$script:leftWorkspace){return}
    $script:artShell.LeaveFullscreen()
    if($script:artShell.Compact){$script:artShell.SetCompact($false)}
    if($f.IsHandleCreated -and $f.Visible){$f.Activate()}
}
function Show-ArtCraftCadSurface([int]$Port=0,$Known=$null){
    try{
        $w=AZ-CadTarget
        if($Port -and $Port -ne $w.Port){return $false}
        if($Known -and !(Test-ArtCraftManagedBinding $w.Port $Known)){return $false}
        [ArtCraftCadDock]::RaiseVerified($w.Port,$w.Exe,$w.Handle)
    }catch{return $false}
}
