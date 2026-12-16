#Requires -Version 5.1
param([Parameter(Mandatory=$true)][string]$Job)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'ArtCraftHancomPdf.ps1')
$state='blocked_or_failed'
$code=2;$hwp=$null;$docs=$null;$doc=$null;$ownsDoc=$false;$expected=''
$jobPath=HP-CheckLocalFile $Job
$scratch=[IO.Path]::GetDirectoryName($jobPath)
$outcome=Join-Path $scratch 'result.json'
function Set-HancomStage([string]$Name){[IO.File]::WriteAllText((Join-Path $scratch 'stage.txt'),$Name,[Text.Encoding]::ASCII)}
try{
    if((Get-Item -LiteralPath $jobPath).Length -gt 8192 -or [IO.Path]::GetFileName($jobPath) -cne 'job.json' -or [IO.Path]::GetFileName($scratch) -cnotmatch '^\.hwp-pdf-[a-f0-9]{32}$'){throw 'HP_JOB'}
    $data=[IO.File]::ReadAllText($jobPath,[Text.Encoding]::UTF8)|ConvertFrom-Json
    if($data.Ext -cnotin '.hwp','.hwpx' -or $data.Input -cne (Join-Path $scratch ('input'+$data.Ext)) -or $data.Output -cne (Join-Path $scratch 'temp.pdf') -or (Test-Path -LiteralPath $data.Output)){throw 'HP_PATH'}
    $expected=HP-CheckLocalFile ([string]$data.Input)
    Set-HancomStage 'preflight'
    $mode=if([Environment]::Is64BitProcess){'Registry64'}else{'Registry32'}
    if($data.Install.RegistryView -cne $mode){throw 'HP_REG_VIEW'}
    $plan=HP-Registration $mode
    if(!$plan -or $plan.Path -ine $data.Install.Path -or $plan.Clsid -cne $data.Install.Clsid -or $plan.Version -cne $data.Install.Version){throw 'HP_INSTALL_CHANGED'}
    Add-Type -Path (Join-Path $PSScriptRoot 'ArtCraftHancomPdfSafety.cs') -ReferencedAssemblies @('System.dll','System.Xml.dll','System.IO.Compression.dll') -ErrorAction Stop
    $state='input_rejected'
    if(![ArtCraftHancomPdfSafety]::SafeToOpen($expected,[string]$data.Ext)){throw 'HP_UNSAFE_FORMAT'}
    $state='blocked_or_failed'
    Set-HancomStage 'activate'
    $hwp=[ArtCraftHancomPdfSafety]::StartLocalHancom([string]$plan.Clsid)
    if(!$hwp){throw 'HP_COM'}
    try {
        $v=[string]$hwp.Version
        if($v -match '^(11|12|13)[\.\s,]' -and (HP-MajorToYear ([int]$Matches[1])) -cne $plan.Version){throw 'HP_COM_VERSION'}
    }catch{if($_.Exception.Message -eq 'HP_COM_VERSION'){throw}}
    Set-HancomStage 'new_document'
    $docs=$hwp.XHwpDocuments
    # Never operate on the caller's active document.
    $doc=$docs.Add($false)
    if(!$doc -or -not [Runtime.InteropServices.Marshal]::IsComObject($doc) -or $doc.FullName){throw 'HP_DOC'}
    $ownsDoc=$true
    $format=if($data.Ext -ceq '.hwp'){'HWP'}else{'HWPX'}
    # Do not disable version, trust, macro or file-access warnings.
    Set-HancomStage 'open_document'
    $opened=$doc.Open($expected,$format,'lock:false;suspendpassword:true')
    if(($opened -is [bool] -and !$opened) -or (HP-CheckLocalFile ([string]$doc.FullName)) -ine $expected){throw 'HP_OPEN'}
    try{if($hwp.IsPrivateInfoProtected){throw 'HP_PRIVATE'}}catch{if($_.Exception.Message -eq 'HP_PRIVATE'){throw}}
    Set-HancomStage 'save_pdf'
    $saved=$doc.SaveAs([string]$data.Output,'PDF','')
    if(($saved -is [bool] -and !$saved) -or !(HP-PdfReady ([string]$data.Output))){throw 'HP_SAVE'}
    $state='converted';$code=0
    Set-HancomStage 'closing_document'
}catch{}finally{
    if($ownsDoc -and $doc){
        try{
            $now=[string]$doc.FullName
            if((!$now -and !$doc.Modified) -or ($now -and (HP-CheckLocalFile $now) -ieq $expected)){[void]$doc.Close($true)}
        }catch{}
    }
    foreach($com in @($doc,$docs,$hwp)){
        if($com -and [Runtime.InteropServices.Marshal]::IsComObject($com)){try{[void][Runtime.InteropServices.Marshal]::ReleaseComObject($com)}catch{}}
    }
    if([IO.Directory]::Exists($scratch)){
        [IO.File]::WriteAllText($outcome,([ordered]@{Status=$state}|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
    }
}
exit $code