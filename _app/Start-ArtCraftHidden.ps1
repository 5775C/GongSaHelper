#Requires -Version 5.1
param([Parameter(Mandatory=$true)][ValidateSet('App','CAD','Check')][string]$Target,[string]$ViewerExecutablePath)
# This preflight uses the same file and host as the actual startup, without loading project data.
if($Target -ceq 'Check'){exit 0}
$splash=$null
try {
    . (Join-Path $PSScriptRoot 'ArtCraftPublicDependencies.ps1')
    . (Join-Path $PSScriptRoot 'ArtCraftLocalExtraction.ps1')
    do {
        $base=@(Get-ArtCraftPublicBaseDependencies $PSScriptRoot)
        if(!@($base | Where-Object Required).Count){break}
        if((Show-ArtCraftPublicDependencyGuide $PSScriptRoot $base -AllowRecheck) -ne 'Retry'){return}
    }while($true)
    try{
        . (Join-Path $PSScriptRoot 'ArtCraftStartupSplash.ps1')
        $splash=Start-ArtCraftSplash
    }catch{}
    if($splash){$splash.State.Step='modules'}
    & (Join-Path $PSScriptRoot 'CadAsk.ps1') -StartupSplashState $(if($splash){$splash.State})
}catch{
    if($splash){Stop-ArtCraftSplash $splash;$splash=$null}
    Add-Type -AssemblyName System.Windows.Forms
    $msg=if($_.Exception -is [System.Management.Automation.PSSecurityException] -or $_.FullyQualifiedErrorId -match 'UnauthorizedAccess|SecurityError'){
        'Windows 또는 조직 실행 정책이 앱 파일을 차단했어요. 보안 설정을 끄지 말고, 승인된 배포본인지 담당자에게 확인하세요.'
    }elseif($_.Exception -is [IO.FileNotFoundException] -or $_.FullyQualifiedErrorId -match 'PathNotFound|CommandNotFoundException'){
        '실행에 필요한 파일을 찾지 못했어요. ZIP 전체를 PC의 로컬 폴더에 풀고 README의 설치 위치를 확인하세요.'
    }else{
        '앱을 시작하지 못했어요. 전체 파일을 로컬 폴더에 풀었는지 확인하고, README의 시작 오류 안내를 참고하세요.'
    }
    [void][Windows.Forms.MessageBox]::Show($msg,'공사자료 AI 검토 도우미','OK','Error')
    exit 2
}finally{
    if($splash){Stop-ArtCraftSplash $splash}
}
