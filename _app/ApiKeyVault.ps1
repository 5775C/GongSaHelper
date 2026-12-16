#Requires -Version 5.1
function Get-ArtCraftKeyIdentity([string]$Key){
    if(!$Key.Trim()){return ''}
    $sha=[Security.Cryptography.SHA256]::Create()
    try{[Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Key.Trim())))}
    finally{$sha.Dispose()}
}
function Assert-CadAskVaultLocalPath([string]$AppDir) {
    $path=[IO.Path]::GetFullPath($AppDir)
    if($path.StartsWith('\\')){throw 'VAULT_LOCAL_FOLDER_REQUIRED'}
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
    if($drive.DriveType -ne [IO.DriveType]::Fixed){throw 'VAULT_LOCAL_FOLDER_REQUIRED'}
    for($p=$path;$p;$p=[IO.Path]::GetDirectoryName($p)){
        $it=Get-Item -LiteralPath $p -Force -ErrorAction Stop
        if($it.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'VAULT_LOCAL_FOLDER_REQUIRED'}
        if($p -eq [IO.Path]::GetPathRoot($p)){break}
    }
    $ini=Get-CadAskConfigPath $path
    $configParent=[IO.Path]::GetDirectoryName($ini)
    if(([IO.Path]::GetPathRoot($configParent) -ine [IO.Path]::GetPathRoot($path)) -or ((Get-Item -LiteralPath $configParent -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'VAULT_LOCAL_FOLDER_REQUIRED'}
    if((Test-Path -LiteralPath $ini) -and ((Get-Item -LiteralPath $ini -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'VAULT_LOCAL_FOLDER_REQUIRED'}
}
function Invoke-ArtCraftApiVaultLock([string]$AppDir,[scriptblock]$Action){
    Assert-CadAskVaultLocalPath $AppDir
    $token=(Get-ArtCraftKeyIdentity ([IO.Path]::GetFullPath($AppDir).TrimEnd('\').ToUpperInvariant())) -replace '[^a-zA-Z0-9]',''
    $mutex=[Threading.Mutex]::new($false,('Local\ArtCraftApiVault2-'+$token))
    $held=$false
    try{
        try{$held=$mutex.WaitOne(3500)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(!$held){throw 'VAULT_BUSY'}
        & $Action
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

# OpenAI and law secrets have separate DPAPI contexts. No machine identifier is required.
function New-ArtCraftApiVault([string]$Key){
    $Key=$Key.Trim()
    if(!$Key -or $Key.Length -gt 500 -or $Key -match '[^!-~]'){throw 'VAULT_INVALID_KEY'}
    Add-Type -AssemblyName System.Security -ErrorAction Stop
    $bytes=[Text.Encoding]::ASCII.GetBytes($Key)
    $entropy=[Text.Encoding]::ASCII.GetBytes('ArtCraft/OpenAI/UserSecret/v3')
    try{
        $sealed=[Security.Cryptography.ProtectedData]::Protect($bytes,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        'v3.'+[Convert]::ToBase64String($sealed)
    }catch{throw 'VAULT_ENCRYPTION_FAILED'}
    finally{[Array]::Clear($bytes,0,$bytes.Length)}
}
function Read-ArtCraftApiVault([string]$Value){
    if(!$Value){return [pscustomobject]@{Status='empty';Key=''}}
    if($Value -cmatch '^v[12]\.' -and $Value.Length -le 4096){return [pscustomobject]@{Status='legacy';Key=''}}
    if($Value.Length -gt 4096 -or $Value -cnotmatch '^v3\.([A-Za-z0-9+/]+={0,2})$'){return [pscustomobject]@{Status='malformed';Key=''}}
    $blob=$Matches[1];$plain=$null
    try{
        Add-Type -AssemblyName System.Security -ErrorAction Stop
        $entropy=[Text.Encoding]::ASCII.GetBytes('ArtCraft/OpenAI/UserSecret/v3')
        $plain=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($blob),$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        if(!$plain -or $plain.Length -gt 500 -or @($plain|Where-Object {$_ -lt 33 -or $_ -gt 126}).Count){throw 'VAULT_INVALID_KEY'}
        [pscustomobject]@{Status='restored';Key=[Text.Encoding]::ASCII.GetString($plain)}
    }catch{[pscustomobject]@{Status='cannot_unlock';Key=''}}
    finally{if($plain){[Array]::Clear($plain,0,$plain.Length)}}
}
function Get-ArtCraftApiVaultForSave([string]$Key,[bool]$Remember,[string]$Saved,[string]$Expected,[string]$StoredIdentity,[bool]$PreserveUnreadable){
    if(!$Remember -and $PreserveUnreadable){return $Saved}
    if($Saved -cne $Expected){throw 'VAULT_CHANGED'}
    if(!$Remember){return ''}
    $id=Get-ArtCraftKeyIdentity $Key
    if(!$id){throw 'VAULT_INVALID_KEY'}
    if($Saved -clike 'v3.*' -and $StoredIdentity -ceq $id){return $Saved}
    New-ArtCraftApiVault $Key
}


function Save-ArtCraftVerifiedOpenAiSettings([string]$AppDir,[string]$Key,[string]$Model,[string]$VerifiedIdentity,[bool]$Remember,[string]$Expected,[string]$StoredIdentity,[bool]$PreserveUnreadable){
    if(!$VerifiedIdentity -or $VerifiedIdentity -cne (Get-ArtCraftKeyIdentity $Key) -or !$Model){throw 'VERIFIED_DRAFT_CHANGED'}
    Invoke-ArtCraftApiVaultLock $AppDir {
        $disk=Read-CadAskConfig -AppDir $AppDir
        $saved=[string]$disk.OpenAiKeyVault
        $writeKey=$Remember -or ($Expected -and !$PreserveUnreadable -and $StoredIdentity)
        if($writeKey){APW-KeyStoreAllowed}
        $next=if($writeKey){Get-ArtCraftApiVaultForSave $Key $Remember $saved $Expected $StoredIdentity $PreserveUnreadable}else{$saved}
        if($next -cne $saved -or [string]$disk.ApiModel -cne $Model){
            $disk.OpenAiKeyVault=[string]$next
            $disk.ApiModel=$Model
            if($disk.AnswerProvider -ceq 'ApiKey'){$disk.Model=$Model}
            Save-CadAskConfig -AppDir $AppDir -Config $disk
        }
        [pscustomobject]@{Vault=[string]$next;Disposition=$(if($Remember){'saved'}elseif($writeKey){'removed'}else{'session'});Model=$Model}
    }
}
function Get-ArtCraftVerifiedSaveFeedback($Record){
    $ex=$Record.Exception
    switch -CaseSensitive ($ex.Message){
        'VAULT_LOCAL_FOLDER_REQUIRED' {'설정은 일반 로컬 앱 폴더에서 저장할 수 있습니다.'}
        'VAULT_CHANGED' {'저장된 키가 바뀌었습니다. 앱을 다시 열어 확인하세요.'}
        'VAULT_BUSY' {'다른 저장 작업이 끝난 뒤 다시 확인하세요.'}
        'VERIFIED_DRAFT_CHANGED' {'확인 중 입력값이 바뀌었습니다. 다시 확인하세요.'}
        'VAULT_ENCRYPTION_FAILED' {'현재 Windows 사용자로 키를 보호하지 못했습니다.'}
        default {if($ex.GetBaseException() -is [UnauthorizedAccessException]){'설정을 쓰지 못했습니다. 쓰기 권한을 확인하세요.'}
            else{'설정을 저장하지 못했습니다.'}}
    }
}
