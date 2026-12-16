#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftPublicDependencies.ps1')
function Find-ArtCraftExtractionPython([string]$AppDir){
    if($AppDir){
        $pack=Join-Path $AppDir 'runtime\python-win-x64\python.exe'
        if((Test-ArtCraftPublicPe $pack) -and [IO.File]::Exists((Join-Path $AppDir 'runtime/python-win-x64/python314.dll')) -and [IO.File]::Exists((Join-Path $AppDir 'runtime/python-win-x64/python314.zip'))){return [pscustomobject]@{Path=$pack;Leading=''}}
    }
    foreach($name in 'python.exe','py.exe'){
        $cmd=@(Get-Command $name -CommandType Application -ErrorAction SilentlyContinue|Where-Object {$_.Source -and (Test-ArtCraftPublicPe $_.Source) -and $_.Source -notmatch '[\\/]WindowsApps[\\/]'}|Select-Object -First 1)
        if($cmd.Count){
            return [pscustomobject]@{Path=$cmd[0].Source;Leading=$(if($name -eq 'py.exe'){'-3 '}else{''})}
        }
    }
}
function Quote-ArtCraftExtractionArg([string]$Value) {
    if(!$Value -or $Value -match '["\x00-\x1f]' -or $Value.EndsWith('\')){throw '추출 도구의 파일 경로가 올바르지 않습니다.'}
    '"'+$Value+'"'
}
function New-ArtCraftExtractionCommand([string]$AppDir,[string]$Manifest,[string]$Output,[string]$CadCliExecutable,[string]$PopplerDir,[string]$ProjectDb,[string]$HancomManifestSha=''){
    $python=Find-ArtCraftExtractionPython $AppDir
    if(!$python){throw '로컬 추출에는 Windows Python 3이 필요합니다. python.exe 또는 py.exe를 PATH에서 찾지 못했습니다.'}
    $extract=Join-Path $AppDir 'artcraft_extract.py'
    if(!(Test-Path -LiteralPath $extract -PathType Leaf) -or !(Test-Path -LiteralPath $Manifest -PathType Leaf)){throw '추출 스크립트 또는 검토 자료 목록이 없습니다.'}
    if(Test-Path -LiteralPath $Output){throw '이미 있는 추출 출력 폴더는 덮지 않습니다.'}
    $start=New-Object Diagnostics.ProcessStartInfo
    $start.FileName=$python.Path;$start.UseShellExecute=$false;$start.CreateNoWindow=$true
    $start.WorkingDirectory=Split-Path -Parent $Manifest
    $start.Arguments=$python.Leading+'-I -X utf8 '+(Quote-ArtCraftExtractionArg $extract)+' --manifest '+(Quote-ArtCraftExtractionArg $Manifest)+' --output '+(Quote-ArtCraftExtractionArg $Output)
    if($ProjectDb){
        AD-AssertLocal $ProjectDb
        $start.Arguments+=' --project-db '+(Quote-ArtCraftExtractionArg $ProjectDb)
    }
    if($CadCliExecutable -and [IO.File]::Exists($CadCliExecutable)){
        $start.Arguments+=' --cad-cli '+(Quote-ArtCraftExtractionArg $CadCliExecutable)
    }
    $start.Arguments+=' --pdf-engine pdfium'
    if($HancomManifestSha -cmatch '^[a-f0-9]{64}$'){
        $runDir=[IO.Path]::GetDirectoryName($Manifest)
        $start.Arguments+=' --hancom-report '+(Quote-ArtCraftExtractionArg (Join-Path $runDir 'hwp-conversion.json'))
        $wrapper=Join-Path $AppDir 'ArtCraftHwpReviewWorker.ps1'
        if(![IO.File]::Exists($wrapper)){throw '한글 PDF 변환 작업 파일이 없습니다.'}
        $packet=ConvertTo-Json -InputObject @{Manifest=$Manifest;Output=$Output;Hash=$HancomManifestSha;Exe=$start.FileName;Arguments=$start.Arguments} -Compress
        $encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($packet))
        if($encoded.Length -gt 28000){throw '한글 파일 분석 경로가 너무 깁니다.'}
        $start.FileName=Join-Path $PSHOME 'powershell.exe'
        $start.Arguments='-NoProfile -STA -WindowStyle Hidden -File '+(Quote-ArtCraftExtractionArg $wrapper)+' -Packet '+$encoded
    }
    $start
}

function Start-ArtCraftOwnedExtraction([Diagnostics.ProcessStartInfo]$Spec){
    if(-not ('ArtCraft.OwnedProcess' -as [type])){
        Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftOwnedProcess.cs') -ErrorAction Stop
    }
    [ArtCraft.OwnedProcess]::Start($Spec)
}
# Incomplete cancelled runs are retained for diagnostics only, never reused as evidence.
function Test-ArtCraftCancelledPacket([string]$Path){
    [IO.File]::Exists((Join-Path $Path 'analysis-cancelled.txt'))
}

function Test-ArtCraftUnconfirmedPacket([string]$Path){
    (Test-ArtCraftCancelledPacket $Path) -or [IO.File]::Exists((Join-Path $Path 'analysis-active.txt'))
}
