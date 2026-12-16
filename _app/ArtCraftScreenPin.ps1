#Requires -Version 5.1
# Captured pixels are passed only to a local post-it draft.
function SP-Init {
    if(!$script:postUi -or $script:screenPin -or $SmokeTest -or $QuestionFirstSmoke){return}
    try {
        if(-not ('ArtCraftScreenPin' -as [type])){
            Add-Type -Path (Join-Path $script:appDir 'ArtCraftScreenPin.cs') -ReferencedAssemblies 'System.dll','System.Drawing.dll','System.Windows.Forms.dll' -ErrorAction Stop
        }
        $script:screenPin=[ArtCraftScreenPin]::new()
        $script:screenPin.add_Status({param($message);Set-Status $message})
        $script:screenPin.CanStartCapture=[Func[bool]]{
            if(!$f -or $f.IsDisposed -or !$f.Enabled){return $false}
            if(!(Test-ArtCraftProjectAccess)){return $false}
            $script:spProject=$script:managedProject
            $true
        }
        $script:screenPin.add_Captured({
            param($bitmap)
            $project=$script:spProject;$script:spProject=$null
            try{Post-CaptureToNote $project $bitmap}catch{Set-Status $_.Exception.Message}
        })
    }catch{Write-ArtCraftDiagnosticFailure App screen_pin_init_failed '-' $_}
}
function SP-StartCapture {
    if(!$script:screenPin){SP-Init}
    if($script:screenPin){$script:screenPin.StartCapture()}
    else{Set-Status '이 환경에서 화면 캡처를 시작하지 못했어요. Win+Shift+S로 캡처한 뒤 메모에 Ctrl+V로 넣을 수 있어요.'}
}
function SP-Stop {
    if($script:screenPin){$script:screenPin.Dispose();$script:screenPin=$null}
}
