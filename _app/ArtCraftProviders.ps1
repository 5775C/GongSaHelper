#Requires -Version 5.1
function MP-ManualModelPath {
    Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'GongsaReview\Keys\manual-models.json'
}
function MP-TestManualModel([string]$Route,[string]$Slug){
    if($Slug -cnotmatch '\A[a-z0-9][a-z0-9._-]{0,95}\z'){return $false}
    switch -CaseSensitive ($Route){
        'ApiKey' {return ($Slug -cmatch '\A(?:gpt-|o[0-9])' -and $Slug -cnotmatch 'gemini|claude|fable')}
        'Gemini' {return ($Slug -cmatch '\Agemini-[0-9]')}
        'Claude' {return ($Slug -cmatch '\Aclaude-(?:(?:opus|sonnet|haiku)-[0-9]|[0-9][a-z0-9.-]*-(?:opus|sonnet|haiku)(?:-|\z))' -and $Slug -cnotmatch 'fable')}
        default {return $false}
    }
}
function MP-ManualModels {
    $result=@{}
    try{
        $path=MP-ManualModelPath
        if(!$path -or ![IO.File]::Exists($path)){return $result}
        $info=[IO.FileInfo]::new($path)
        if($info.Length -gt 8192 -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)){return $result}
        $obj=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8)|ConvertFrom-Json -ErrorAction Stop
        if($obj.Schema -cne 'artcraft.api-manual-models.v1'){return $result}
        foreach($route in 'ApiKey','Gemini','Claude'){
            $id=$obj.$route
            if($id -is [string] -and (MP-TestManualModel $route $id)){$result[$route]=$id}
        }
    }catch{}
    $result
}
function MP-Models($Route,[switch]$IncludeManual){
    switch -CaseSensitive ($Route){
        Gemini {'gemini-4-neon';'gemini-4-carbon'}
        Claude {'claude-opus-5-5';'claude-sonnet-5-5'}
        default {throw '지원하지 않는 API입니다.'}
    }
    if($IncludeManual){
        $id=(MP-ManualModels)[$Route]
        if($id){$id}
    }
}
function MP-Assert($Route,[string]$Slug){
    if($Route -cin 'Gemini','Claude'){
        foreach($id in MP-Models $Route -IncludeManual){if($id.Equals($Slug)){return}}
    }elseif((!$Route -or $Route -cin 'ApiKey','ChatGPTPlan') -and $Slug -notmatch 'gemini|claude|fable'){return}
    throw '선택한 연결에서 허용되지 않은 모델입니다.'
}
function MP-SecretPath($Route){
    $null=MP-Models $Route
    Add-Type -AssemblyName System.Security
    Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "GongsaReview\Keys\$Route.dpapi"
}
function MP-Key($Route){
    $path=MP-SecretPath $Route
    if(!(Test-Path -LiteralPath $path)){return ''}
    try{
        $v=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($path),[Text.Encoding]::UTF8.GetBytes("ArtCraft.$Route"),'CurrentUser')
        [Text.Encoding]::UTF8.GetString($v)
    }catch{throw '저장한 키를 읽지 못했습니다. 다시 등록해 주세요.'}
}
