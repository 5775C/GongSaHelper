#requires -Version 5.1
[CmdletBinding()]param([string]$Wheelhouse='', [string]$ModelDirectory='')
$ErrorActionPreference='Stop'
$app=Join-Path $PSScriptRoot '_app'
$runtime=Join-Path $app 'runtime'
$target=Join-Path $runtime 'semantic-pack'
if(!$Wheelhouse){
    if($ModelDirectory){Write-Warning '별도 모델 폴더는 -Wheelhouse와 함께 지정할 때만 사용합니다.'}
    $python=Join-Path $runtime 'python-win-x64\python.exe'
    $worker=Join-Path $app 'semantic\semantic_pack_setup.py'
    if(![IO.File]::Exists($python) -or [IO.FileInfo]::new($python).Length -eq 0 -or ![IO.File]::Exists($worker)){throw 'Windows x64 임베디드 Python 3.14와 준비 스크립트를 확인하세요.'}
    $json=& $python -I -X utf8 -B $worker install
    $exitCode=$LASTEXITCODE
    $result=$json|ConvertFrom-Json -ErrorAction Stop
    if($exitCode -ne 0 -or $result.status -cne 'ready'){
        . (Join-Path $app 'ArtCraftSemanticSetup.ps1')
        throw (SPK-Text $result.status $result.endpoint $result.detail)
    }
    "Ready: $target"
    return
}
# Existing offline wheelhouse mode never contacts any distribution service.
if(Test-Path -LiteralPath $target){throw '기존 semantic-pack 폴더를 먼저 별도로 보관하세요. 덮어쓰지 않습니다.'}
$from=Join-Path $runtime 'python-win-x64'
if(!(Test-Path -LiteralPath (Join-Path $from 'python314._pth')) -or ![IO.File]::Exists((Join-Path $from 'python.exe')) -or [IO.FileInfo]::new((Join-Path $from 'python.exe')).Length -eq 0){throw '앱의 Windows x64 Python 3.14를 확인하세요.'}
$stage=Join-Path $runtime ('.semantic-pack-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
try{
    $site=Join-Path $stage 'site';$py=Join-Path $stage 'python'
    Copy-Item -LiteralPath $from -Destination $py -Recurse
    [IO.File]::AppendAllText((Join-Path $py 'python314._pth'),([Environment]::NewLine+'../site'+[Environment]::NewLine),[Text.Encoding]::ASCII)
    $args0=@('-3.14','-m','pip','--disable-pip-version-check','install','--only-binary=:all:','--target',$site)
    $args0+=@('--no-index','--find-links',(Resolve-Path -LiteralPath $Wheelhouse).Path)
    $args0+=@('onnxruntime==1.32.0','numpy==2.5.5','tokenizers==0.23.3')
    & py @args0
    if($LASTEXITCODE){throw 'Windows용 라이브러리를 준비하지 못했습니다.'}
    $model=Join-Path $stage 'model';[void][IO.Directory]::CreateDirectory($model)
    $locked=@{'model.onnx'='ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665';'tokenizer.json'='0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39'}
    $modelSource=if($ModelDirectory){(Resolve-Path -LiteralPath $ModelDirectory).Path}elseif($Wheelhouse){Join-Path (Resolve-Path -LiteralPath $Wheelhouse).Path 'model'}
    foreach($leaf in @('tokenizer.json','model.onnx')){
        $dst=Join-Path $model $leaf
        Copy-Item -LiteralPath (Join-Path $modelSource $leaf) -Destination $dst
        if((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ine $locked[$leaf]){throw "모델 해시가 일치하지 않습니다: $leaf"}
    }
    $env:HF_HUB_OFFLINE='1';$env:HF_HUB_DISABLE_TELEMETRY='1';$env:TOKENIZERS_PARALLELISM='false'
    & (Join-Path $py 'python.exe') -B -c 'import sys; from pathlib import Path; sys.path.insert(0,sys.argv[1]); from e5_local import LocalE5; y=LocalE5(Path(sys.argv[2]),2).embed([''sample pipe''],queries=True); assert y.shape==(1,384); print(''PASS: local E5'')' (Join-Path $app 'semantic') $model
    if($LASTEXITCODE){throw '오프라인 모델 시작 시험에 실패했습니다.'}
    if(Test-Path -LiteralPath $target){throw '도중에 대상 폴더가 생성됐습니다. 덮어쓰지 않습니다.'}
    Move-Item -LiteralPath $stage -Destination $target
    "Ready: $target"
}finally{
    if(Test-Path -LiteralPath $stage){Remove-Item -LiteralPath $stage -Recurse -Force}
}
