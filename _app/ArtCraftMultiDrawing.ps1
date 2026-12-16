#Requires -Version 5.1
# Registry stores only app-owned working-copy IDs, never caller-supplied paths.
. (Join-Path $PSScriptRoot 'WorkingCopy.ps1')

function Get-ArtCraftDrawingRegistrySnapshot($Project){
    AD-CatalogSnapshot (Join-Path $Project.Path '도면_목록.json')
}
function Read-ArtCraftDrawingRegistry($Project,$Snapshot){
    if($null -eq $Snapshot.Body){return}
    $data=ConvertFrom-Json -InputObject ([string]$Snapshot.Body) -ErrorAction Stop
    if(!$data -or $data.Schema -cne 'artcraft-project-drawings-1' -or $data.ProjectId -cne $Project.Id -or @($data.Rows).Count -gt 80){throw '공사의 도면 목록을 확인하지 못했습니다.'}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($r in @($data.Rows)){
        if($null -eq $r){continue}
        if([string]$r.Session -cnotmatch '^[a-f0-9]{32}$' -or !$seen.Add([string]$r.Session) -or [string]$r.Sha -cnotmatch '^[a-f0-9]{64}$' -or $r.Ext -cnotin '.dwg','.dxf' -or !$r.Name -or $r.Name.Length -gt 255 -or $r.Name -match '[\\/\x00-\x1f]'){throw '공사의 도면 등록 정보가 올바르지 않습니다.'}
        [pscustomobject]@{Id=('G'+$r.Session);Session=[string]$r.Session;Sha=[string]$r.Sha;Ext=[string]$r.Ext;Name=[string]$r.Name}
    }
}
function Get-ArtCraftDrawingRegistry($Project) {
    if(!$Project){return}
    Read-ArtCraftDrawingRegistry $Project (Get-ArtCraftDrawingRegistrySnapshot $Project)
}
function Set-ArtCraftDrawingRegistry($Project,$Rows,$Snapshot,[switch]$PassThru) {
    $expected=[IO.Path]::GetFullPath((Join-Path $Project.Path '도면_목록.json'))
    if(!$Snapshot -or [string]$Snapshot.Path -ine $expected -or !$Snapshot.Scope -or $Snapshot.Scope.Id -cne $Project.Id){
        throw '도면 목록의 변경 기준을 확인하지 못했습니다.'
    }
    $base=@(Read-ArtCraftDrawingRegistry $Project $Snapshot)
    $current=$Snapshot
    for($attempt=0;$attempt -lt 4;$attempt++){
        $live=@(Read-ArtCraftDrawingRegistry $Project $current)
        $next=AD-MergeCatalogRows $base $Rows $live 'Session' 80
        # Identical source added by different processes may appear as two random
        # working-copy sessions. Count it as a duplicate, not two registrations.
        $baseIds=AD-MapCatalogRows $base 'Session'
        foreach($incoming in @($Rows|Where-Object {$_ -and !$baseIds.ContainsKey($_.Session)})){
            if(@($next|Where-Object {$_.Session -cne $incoming.Session -and $_.Sha -ceq $incoming.Sha -and $_.Name -ieq $incoming.Name -and $_.Ext -ceq $incoming.Ext}).Count){
                throw 'DRAWING_CATALOG_DUPLICATE'
            }
        }

        $body=[ordered]@{Schema='artcraft-project-drawings-1';ProjectId=$Project.Id;Rows=@($next | ForEach-Object {[ordered]@{Session=$_.Session;Sha=$_.Sha;Ext=$_.Ext;Name=$_.Name}})}
        $json=ConvertTo-Json -InputObject $body -Depth 12 -Compress
        if($json -ceq $current.Body -or (AD-CompareExchangeCatalog $current $json)){
            if($PassThru){$next}
            return
        }
        $current=Get-ArtCraftDrawingRegistrySnapshot $Project
        if(!$current.Scope -or $current.Scope.Id -cne $Project.Id -or $current.Scope.Db -ine $Snapshot.Scope.Db){
            throw '공사 폴더가 바뀌어 도면 목록을 저장하지 않았습니다.'
        }
    }
    throw '다른 창에서 도면 목록을 변경 중입니다. 목록을 새로고침한 뒤 다시 시도하세요.'
}
function Get-ArtCraftRegisteredDrawingWork($Project,$Row,[switch]$RepairMissingEmptyHistory) {
    if(!$Project -or !$Row -or $Row.Session -cnotmatch '^[a-f0-9]{32}$' -or $Row.Ext -cnotin '.dwg','.dxf'){throw '등록한 도면이 아닙니다.'}
    $root=Join-Path $Project.Path '도면_작업본'
    $path=Join-Path (Join-Path $root $Row.Session) ('drawing'+$Row.Ext)
    $repair=if($RepairMissingEmptyHistory){$Row}
    $w=Get-CadWorkCopy -DrawingPath $path -WorkRoot $root -RepairForRegistration $repair
    if(!$w -or $w.SessionId -cne $Row.Session -or $w.SourceName -cne $Row.Name -or $w.SourceSha -cne $Row.Sha -or $w.CurrentSha -cne $Row.Sha -or $w.RecordedSha -cne $Row.Sha){
        throw '등록했던 도면의 내용이 바뀌었습니다. 새 개정본을 다시 등록하세요.'
    }
    $w
}
function Add-ArtCraftRegisteredDrawings($Project,[string[]]$Paths) {
    if(!$Project){throw '공사를 먼저 만들거나 여세요.'}
    $counts=@{Added=0;Duplicate=0;Failed=0}
    foreach($source in $Paths){
        try{
            $snapshot=Get-ArtCraftDrawingRegistrySnapshot $Project
            $rows=@(Read-ArtCraftDrawingRegistry $Project $snapshot)
            if($rows.Count -ge 80){$counts.Failed++;continue}
            $sha=CW-HashFile $source
            $name=[IO.Path]::GetFileName($source)
            $ext=[IO.Path]::GetExtension($name).ToLowerInvariant()
            if(@($rows|Where-Object {$_.Sha -ceq $sha -and $_.Name -ieq $name -and $_.Ext -ceq $ext}).Count){$counts.Duplicate++;continue}
            $w=New-CadWorkCopy -SourcePath $source -WorkRoot (Join-Path $Project.Path '도면_작업본')
            if(!$w -or $w.SourceSha -cne $sha -or $w.CurrentSha -cne $sha -or $w.RecordedSha -cne $sha){throw '등록 도중 도면이 바뀌었습니다.'}
            $entry=[pscustomobject]@{Id=('G'+$w.SessionId);Session=$w.SessionId;Sha=$sha;Ext=$ext;Name=$w.SourceName}
            Set-ArtCraftDrawingRegistry $Project ($rows+@($entry)) $snapshot
            $counts.Added++
        }catch{if($_.Exception.Message -ceq 'DRAWING_CATALOG_DUPLICATE'){$counts.Duplicate++}else{$counts.Failed++}}
    }
    [pscustomobject]$counts
}
function Remove-ArtCraftDrawingRegistration($Project,[string]$Id){
    if(!$Project -or $Id -cnotmatch '^G[a-f0-9]{32}$'){throw '등록한 도면이 아닙니다.'}
    $snapshot=Get-ArtCraftDrawingRegistrySnapshot $Project
    $all=@(Read-ArtCraftDrawingRegistry $Project $snapshot)
    if(-not @($all | Where-Object Id -CEQ $Id).Count){throw '등록한 도면이 아닙니다.'}
    Set-ArtCraftDrawingRegistry $Project @($all | Where-Object Id -CNE $Id) $snapshot
}
function Get-ArtCraftVerifiedDrawingRegistration($Project,$Target){
    if(!$Target -or !$Project -or $Target.ProjectId -cne $Project.Id){throw '이 답변을 만든 공사로 돌아가세요.'}
    $rows=@(Get-ArtCraftDrawingRegistry $Project | Where-Object Id -CEQ $Target.DrawingId)
    if($rows.Count -ne 1 -or $rows[0].Sha -cne $Target.Sha){throw '이 답변이 인용한 등록 도면이 없거나 개정이 달라졌습니다.'}
    $rows[0]
}
function Invoke-ArtCraftRegisteredCadNavigation([scriptblock]$Operation){
    $attempt=@{OpenPending=$false}
    try{return (& $Operation $attempt $false)}
    catch{
        if(!$f -or $SmokeTest -or $QuestionFirstSmoke -or !(Get-CraftReconnectReason $_) -or !(CVX-IsBundledCraft)){throw}
        $cause=Get-CraftReconnectReason $_
        $null=Set-Status '내장 CAD 뷰어 응답 없음 · 다시 연결하는 중…'
        if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){Write-ArtCraftDiagnostic Cad viewer_reconnect_started -Code $cause}
        try{
            $result=& $Operation $attempt $true
            $null=Set-Status '내장 CAD 뷰어를 다시 연결해 도면을 열었어요.'
            if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){Write-ArtCraftDiagnostic Cad viewer_reconnect_ok}
            return $result
        }catch{
            if(Get-Command Write-ArtCraftDiagnostic -ErrorAction SilentlyContinue){Write-ArtCraftDiagnostic Cad viewer_reconnect_failed}
            if(!(Get-CraftReconnectReason $_) -and !$attempt.OpenPending){throw}
            throw '내장 CAD 뷰어에 한 번 다시 연결했지만 도면 열기를 확인하지 못했어요. 열려 있는 창을 확인해 주세요. 기존 도면을 닫거나 저장하지 않았어요.'
        }
    }
}
function Open-ArtCraftRegisteredDrawing($Project,$Row,[int]$Port){
    Invoke-ArtCraftRegisteredCadNavigation {
        param($attempt,$reconnect)
        Open-ArtCraftRegisteredDrawingOnce $Project $Row $Port $attempt -Reconnect:$reconnect
    }
}
function Open-ArtCraftRegisteredDrawingOnce($Project,$Row,[int]$Port,$Attempt,[switch]$Reconnect){
    $w=Get-ArtCraftRegisteredDrawingWork $Project $Row
    if($f -and !$SmokeTest -and !$QuestionFirstSmoke){CVX-EnsureCraft $Port -Reconnect:$Reconnect}
    $current=if($Attempt.OpenPending){
        # An earlier open might have arrived; confirm it instead of replaying it.
        Wait-CraftWorkDrawing $Port $w.DrawingPath
    }else{Invoke-Craft -Port $Port -Action Inspect}
    $Attempt.OpenPending=$false
    if($current.dirty -ne $false -or $current.blockEditor){throw 'CADCraft에서 편집 중인 도면을 먼저 저장하거나 닫아 주세요. 자동 저장하거나 버리지 않았습니다.'}
    if(!$current.path -or (Get-CraftCanonicalPath ([string]$current.path)) -ine $w.DrawingPath){
        try{
            $null=Invoke-Craft -Port $Port -Action Open -Value $w.DrawingPath -WorkRoot $w.WorkRoot -ExpectedSha $w.CurrentSha -ExpectedManifestSha $w.ManifestSha -ExpectedState (Get-CraftStateStamp $current) -RequireCleanOpen
            $Attempt.OpenPending=$true
        }catch{
            if((Get-CraftReconnectReason $_ 'Open') -cin 'send','receive','eof'){$Attempt.OpenPending=$true}
            throw
        }
        $current=Wait-CraftWorkDrawing $Port $w.DrawingPath
        $Attempt.OpenPending=$false
    }
    if($current.dirty -ne $false -or $current.blockEditor){throw '편집이 끝난 뒤 등록 도면을 열어 주세요.'}
    if($current.space -cne 'Model'){
        $null=Invoke-Craft -Port $Port -Action Model -WorkRoot $w.WorkRoot -ExpectedActivePath $w.DrawingPath -ExpectedSha $w.CurrentSha -ExpectedState (Get-CraftStateStamp $current) -ExpectedManifestSha $w.ManifestSha
    }
    $identity=Get-CraftIdentity $Port
    if((Get-CraftCanonicalPath ([string]$identity.info.path)) -ine $w.DrawingPath -or (Get-CraftDiskSha $w.DrawingPath) -cne $Row.Sha){throw '등록 도면이 확인되지 않았습니다.'}
    $identity
}
function Format-ArtCraftCliArg([string]$Value){
    if($Value -match '[\x00-\x1f]'){throw '도면 검색 입력이 올바르지 않습니다.'}
    # Windows CRT quoting: double literal backslashes only before a quote/end.
    '"'+[regex]::Replace($Value,'(\\*)("|$)',{param($m)
        $a=$m.Groups[1].Value
        if($m.Groups[2].Value){return $a+$a+'\"'}
        $a+$a
    })+'"'
}
function Invoke-ArtCraftDrawingCli([string]$Cli,[string[]]$Arguments,[string]$Cwd,[int]$Timeout=16000){
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$Cli;$info.Arguments=(@($Arguments | ForEach-Object {Format-ArtCraftCliArg $_}) -join ' ')
    $info.WorkingDirectory=$Cwd;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true);$info.StandardErrorEncoding=[Text.Encoding]::UTF8
    $p=[Diagnostics.Process]::new()
    try{
        $p.StartInfo=$info
        if(!$p.Start()){throw '도면 문자 검색기를 시작하지 못했습니다.'}
        $o=$p.StandardOutput.ReadToEndAsync();$e=$p.StandardError.ReadToEndAsync()
        if(!$p.WaitForExit($Timeout)){try{$p.Kill()}catch{};throw '도면 문자 검색 시간이 초과됐습니다.'}
        if(!$o.Wait(1500) -or !$e.Wait(1500) -or $p.ExitCode -ne 0 -or $o.Result.Length -gt 1048576){throw '도면 문자를 확인하지 못했습니다.'}
        [string]$o.Result
    }finally{$p.Dispose()}
}
function Find-ArtCraftRegisteredDrawingText($Project,$Row,[string]$Cli,[string]$Term){
    $stage='CLI_PATH';$scratch=$null
    try{
        if(!(Test-ArtCraftPublicPe $Cli)){throw 'CADCraft 전처리용 cadcraft-cli.exe를 찾지 못했습니다.'}
        $stage='SEARCH_TERM'
        $Term=$Term.Trim()
        if(!$Term -or $Term.Length -gt 90 -or $Term -match '[\x00-\x1f]'){throw '도면 검색어는 1~90자로 입력하세요.'}
        $stage='WORK_COPY'
        $work=Get-ArtCraftRegisteredDrawingWork $Project $Row
        $stage='TEMP_DIRECTORY'
        $scratch=Join-Path ([IO.Path]::GetTempPath()) ('artcraft-drawing-'+[Guid]::NewGuid().ToString('N'))
        $null=[IO.Directory]::CreateDirectory($scratch)
        $stage='CLI_VERSION'
        $version=Invoke-ArtCraftDrawingCli $Cli @('--version') $scratch 3500
        if($version.Trim() -cne 'cadcraft-cli 0.21.0 (8c0f7658a3cadea9c9b303bd1cc80b5108328bc6)'){throw '현재 등록 도면 검색은 CADCraft CLI 0.21.0이 필요합니다.'}
        $stage='COPY_AND_HASH'
        $copy=Join-Path $scratch ('source'+$Row.Ext)
        [IO.File]::Copy($work.DrawingPath,$copy,$false)
        if((CW-HashFile $copy) -cne $Row.Sha){throw '등록 도면의 사본이 바뀌었습니다.'}
        $stage='TEMP_CONFIG'
        $config=Join-Path $scratch 'config'
        $null=[IO.Directory]::CreateDirectory($config)
        $filter='texts '+(@{contains=$Term;limit=12}|ConvertTo-Json -Compress)
        $stage='CLI_SEARCH'
        $raw=Invoke-ArtCraftDrawingCli $Cli @('run','--config-dir',$config,'--cmd','layout.set {"name":"Model"}','--cmd','layout.list','--cmd',$filter,$copy) $scratch
        $stage='CLI_OUTPUT'
        $match=$null;$modelVerified=$false
        foreach($l in ($raw -split '\r?\n')){
            if(!$l.Trim()){continue}
            $obj=$l|ConvertFrom-Json -ErrorAction Stop
            if($l.TrimStart().StartsWith('[')){
                if($modelVerified -or ($null -ne $obj -and @($obj|Where-Object { !$_.PSObject.Properties['current'] -or $_.current -ne $false }).Count)){throw '도면의 모형 공간을 확인하지 못했습니다.'}
                $modelVerified=$true
                continue
            }
            if($obj.PSObject.Properties['texts']){
                if($null -ne $match){throw '도면 검색 결과가 올바르지 않습니다.'}
                $match=$obj
            }
        }
        if(!$modelVerified -or $null -eq $match -or $match.count -lt 0 -or @($match.texts).Count -gt 12){throw '도면 검색 결과를 확인하지 못했습니다.'}
        $stage='FINAL_HASH'
        if((CW-HashFile $work.DrawingPath) -cne $Row.Sha){throw '검색 중 등록 도면이 바뀌었습니다.'}
        $stage='REFERENCE_BUILD'
        $prefix=[Guid]::NewGuid().ToString('N').Substring(0,10).ToUpperInvariant()
        $refs=@{};$lines=[Collections.Generic.List[string]]::new()
        $sameName=@(Get-ArtCraftDrawingRegistry $Project | Where-Object Name -IEQ $Row.Name).Count -gt 1
        foreach($hit in @($match.texts)){
            if([string]$hit.handle -cnotmatch '^[A-Fa-f0-9]{1,16}$' -or !$hit.text){continue}
            $id='C'+$prefix+'-'+($refs.Count+1)
            $label=ConvertTo-QfSafeLabel ([string]$hit.text) 90
            $refs[$id]=[pscustomobject]@{row=$hit;query=$Term;registration=[pscustomobject]@{ProjectId=$Project.Id;DrawingId=$Row.Id;Sha=$Row.Sha;Name=$Row.Name;SameName=$sameName}}
            $lines.Add(('['+$id+'] '+(ConvertTo-QfSafeLabel $Row.Name 55)+' · '+$label))
        }
        [pscustomobject]@{references=$refs;lines=$lines.ToArray();total=[int]$match.count;name=$Row.Name;query=$Term}
    }catch{
        $_.Exception.Data['ArtCraftCadStage']=$stage
        throw
    }finally{
        if($scratch -and [IO.Directory]::Exists($scratch)){Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
function Get-ArtCraftCadRowKey($Row){
    # Compare object payload independent of JSON property enumeration order.
    if(!$Row -or !$Row.handle -or !$Row.text){return}
    [ordered]@{handle=([string]$Row.handle).ToUpperInvariant();type=[string]$Row.type;text=[string]$Row.text;layer=[string]$Row.layer;at=@($Row.at);tag=[string]$Row.tag;style=[string]$Row.style;height=$Row.height;rotation=$Row.rotation}|ConvertTo-Json -Depth 8 -Compress
}
function Show-ArtCraftRegisteredDrawingHit($Project,$Hit,[int]$Port,[int]$Zoom){
    Invoke-ArtCraftRegisteredCadNavigation {
        param($attempt,$reconnect)
        Show-ArtCraftRegisteredDrawingHitOnce $Project $Hit $Port $Zoom $attempt -Reconnect:$reconnect
    }
}
function Show-ArtCraftRegisteredDrawingHitOnce($Project,$Hit,[int]$Port,[int]$Zoom,$Attempt,[switch]$Reconnect){
    $row=Get-ArtCraftVerifiedDrawingRegistration $Project $Hit.registration
    $identity=Open-ArtCraftRegisteredDrawingOnce $Project $row $Port $Attempt -Reconnect:$Reconnect
    $live=Search-CraftEvidence -Port $Port -Search $Hit.query
    if($live.identity.fingerprint -cne $identity.fingerprint){throw '도면이 바뀌었습니다. 다시 검색하세요.'}
    $key=Get-ArtCraftCadRowKey $Hit.row
    $linked=@($live.references.Keys|Where-Object {(Get-ArtCraftCadRowKey $live.references[$_].row) -ceq $key})
    if(!$key -or $linked.Count -ne 1){throw '등록 도면을 열었지만 해당 글자 위치를 다시 확인하지 못했습니다.'}
    Show-CraftReference $live $linked[0] -ZoomPercent $Zoom
    $identity
}
function Set-ArtCraftMultiActionScope($State,$Project,[string]$Cli,[int]$Port,$EvidenceScope=$null){
    if($Project){try{$State.FileTags=Get-ArtCraftTagsForProject $Project}catch{}}
    # Capture the whole producer: if/else output can unwrap one PSCustomObject.
    # Windows PowerShell 5.1 does not supply a Count property for that singleton.
    if($EvidenceScope){$drawings=@($EvidenceScope.Drawings | Where-Object {$null -ne $_})}
    else{$drawings=@(Get-ArtCraftDrawingRegistry $Project | Where-Object {$null -ne $_})}
    if($drawings.Count){
        $State.Drawings=@($drawings)
        $State.DrawingProject=$Project
        $State.DrawingCli=$Cli
        $State.DrawingPort=$Port
    }
}
function Merge-ArtCraftDrawingSearch($State,$Result){
    if(!$State.Cad){
        $State.Cad=[pscustomobject]@{port=$State.DrawingPort;identity=$null;query='등록 도면';references=@{};lines=@();total=0;work=$null;preparation=$null}
    }
    $shown=@()
    foreach($line in @($Result.lines)){
        if($line -notmatch '^\[(C[A-F0-9]{10}-\d{1,2})\]'){continue}
        if($State.Cad.references.Count -ge 96){break}
        $id=$Matches[1]
        $State.Cad.references[$id]=$Result.references[$id]
        $shown+=$line
    }
    $State.Cad.lines+=@($shown)
    $State.Cad.total+=$Result.total
    $shown
}

function Invoke-ArtCraftLocalProjectSearch($State,[string]$Term,$Progress){
    $drawings=@($State.Drawings | Where-Object { $null -ne $_ })
    $total=$drawings.Count
    $max=[Math]::Min($total,12)
    $failed=0
    for($i=0;$i -lt $max;$i++){
        if($Progress){$Progress.Label=('등록 도면 문자 찾는 중 · {0}/{1}' -f ($i+1),$max)}
        $phase='LOOKUP_UNTAGGED'
        try{
            $r=Find-ArtCraftRegisteredDrawingText $State.DrawingProject $drawings[$i] $State.DrawingCli $Term
            $phase='RESULT_MERGE'
            $null=Merge-ArtCraftDrawingSearch $State $r
        }catch{
            $err=$_
            $failed++
            $stage=[string]$err.Exception.Data['ArtCraftCadStage']
            if($stage -cnotin 'CLI_PATH','SEARCH_TERM','WORK_COPY','TEMP_DIRECTORY','CLI_VERSION','COPY_AND_HASH','TEMP_CONFIG','CLI_SEARCH','CLI_OUTPUT','FINAL_HASH','REFERENCE_BUILD'){$stage=$phase}
            if($Progress -and $Progress.TraceId -and (Test-ArtCraftDetailedDiagnosticEnabled)){
                # Structured exception metadata only; never paths, search text, or raw messages.
                $module=[IO.Path]::GetFileName([string]$err.InvocationInfo.ScriptName)
                $line=if($module -cmatch '^(?:ArtCraft[A-Za-z0-9]{1,38}|CadAsk|Evidence|Config)\.ps1$'){[int]$err.InvocationInfo.ScriptLineNumber}else{-1}
                $inner=$err.Exception.GetBaseException().GetType().Name.ToUpperInvariant()
                Write-ArtCraftDetailedDiagnostic -Area Cad -Event registered_scan_failure -Id $Progress.TraceId -Code $stage -Number ($i+1) -Total $total -Module $module -Line $line -Inner $inner
            }
        }
    }
    if(!$State.Cad){$State.Cad=[pscustomobject]@{port=$State.DrawingPort;identity=$null;query=$Term;references=@{};lines=@();total=0;work=$null;preparation=$null}}
    [pscustomobject]@{Cad=$State.Cad;Attempted=$max;Drawings=$total;Failed=$failed}
}
