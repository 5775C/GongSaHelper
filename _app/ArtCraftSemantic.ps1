#Requires -Version 5.1
$script:SemanticWorker=Join-Path $PSScriptRoot 'semantic/artcraft_semantic.py'
function SE-Pack {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){return}
    $root=Join-Path $PSScriptRoot 'runtime/semantic-pack'
    $exe=Join-Path $root 'python/python.exe';$model=Join-Path $root 'model'
    foreach($part in @($root,(Join-Path $root 'python'),$exe,$model,(Join-Path $model 'model.onnx'),(Join-Path $model 'tokenizer.json'),$script:SemanticWorker)){
        if(!(Test-Path -LiteralPath $part)){return}
        AP-AssertPlain $part
    }
    if(!(Test-ArtCraftPublicPe $exe)){return}
    foreach($name in 'model.onnx','tokenizer.json'){if([IO.FileInfo]::new((Join-Path $model $name)).Length -eq 0){return}}
    @{Exe=$exe;Model=$model}
}
function SE-AvailableThreads {
    $n=[Environment]::ProcessorCount
    try{
        $v=[uint64][Diagnostics.Process]::GetCurrentProcess().ProcessorAffinity.ToInt64()
        $c=0;while($v){$c++;$v=$v -band ($v-1)}
        if($c){$n=[Math]::Min($n,$c)}
    }catch{}
    [int]$n
}
function SE-FastDefault([string]$Saved){
    if($Saved -ceq 'on'){return $true}
    if($Saved -ceq 'off'){return $false}
    ((SE-AvailableThreads) -ge 8)
}
function SE-Threads([bool]$Fast){
    $n=SE-AvailableThreads
    $ceiling=[Math]::Max(1,[Math]::Min(4,$n-4))
    if($Fast){return [int]$ceiling}
    [int][Math]::Min(2,$ceiling)
}
function SE-Scope($Project){
    $hidden=PM-Hashes $Project
    $d=@(E-Catalog $Project.Path)
    $cad=@(Get-ArtCraftDrawingRegistry $Project)
    foreach($x in $d+$cad){
        if(!$x -or ($x.Case -and $x.Case -cne $Project.Case) -or $hidden.ContainsKey([string]$x.Sha)){continue}
        if($x.Id -cmatch '^G[a-f0-9]{32}$' -or ($x.Ext -ceq '.pdf' -and !$x.VerifiedLaw -and $x.Id -cmatch '^[a-f0-9]{24}$')){
            if($x.Sha -cmatch '^[a-f0-9]{64}$' -and $x.Name -and ([string]$x.Name).Length -le 300){
                [ordered]@{i=[string]$x.Id;s=[string]$x.Sha;n=[string]$x.Name}
            }
        }
    }
}
function SE-StartProcess($Project,$Pack,[ValidateSet('build','query')][string]$Mode,[int]$Threads,[string]$Request=''){
    $args0=@('-B',$script:SemanticWorker,$Mode,'--root',$Project.Path,'--project',$Project.Id,'--model',$Pack.Model,'--threads',[string]$Threads,'--parent',[string]$PID)
    if($Request){$args0+=@('--request',$Request)}
    $quoted=@(foreach($a in $args0){
        if([string]::IsNullOrEmpty($a) -or $a -match '["\x00-\x1f]' -or $a.EndsWith('\')){throw 'SEMANTIC_LOCAL_PATH'}
        '"'+$a+'"'
    })
    $si=[Diagnostics.ProcessStartInfo]::new();$si.FileName=$Pack.Exe;$si.Arguments=$quoted -join ' '
    $si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
    $si.RedirectStandardInput=($Mode -ceq 'query');$si.StandardOutputEncoding=[Text.Encoding]::UTF8
    $si.EnvironmentVariables['PYTHONUTF8']='1'
    $p=[Diagnostics.Process]::new();$p.StartInfo=$si
    try{
        if(!$p.Start()){throw 'SEMANTIC_PROCESS'}
        try{$p.PriorityClass=[Diagnostics.ProcessPriorityClass]::BelowNormal}catch{}
        @{Process=$p;Err=$p.StandardError.ReadToEndAsync()}
    }catch{$p.Dispose();throw}
}
function SE-Stop($Proc){
    if(!$Proc){return}
    try{if(!$Proc.Process.HasExited){$Proc.Process.Kill()}}catch{}
    try{$Proc.Process.Dispose()}catch{}
}
function SE-BuildDiagnostic($Run,[string]$State,[string]$Code,[int]$ElapsedMs=-1,[int]$Number=-1,[int]$Total=-1){
    if(!$Run -or [string]$Run.DiagId -cnotmatch '^[a-f0-9]{12}$'){return}
    $allowed=switch -CaseSensitive ($State){
        running {@('BUILD_STARTED')}
        skipped {@('OPTION_OFF','PACK_NOT_READY','OPTION_DISABLED_DURING_RUN','NO_PDF_OR_DWG','PDF_PREP_NOT_READY','SOURCE_INDEX_FAILED','UPSTREAM_FAILED','SEARCH_IN_USE','PACK_MISSING','NO_ELIGIBLE_SOURCES')}
        ok {@('INDEX_REUSED','BUILD_READY','BUILD_EMPTY')}
        failed {@('PACK_CHECK_FAILED','SOURCE_SCOPE_FAILED','INDEX_CHECK_FAILED','REQUEST_WRITE_FAILED','WORKER_LAUNCH_FAILED','WORKER_EXIT_NONZERO','WORKER_RESULT_INVALID','WORKER_UNAVAILABLE','STAMP_WRITE_FAILED')}
        cancelled {@('USER_CANCELLED','OPTION_DISABLED_DURING_RUN','PROJECT_CHANGED','SUPERSEDED','BUILD_STOPPED')}
        default {return}
    }
    if($allowed -cnotcontains $Code){$Code='UNCLASSIFIED'}
    $event=switch -CaseSensitive ($State){
        running {'semantic_build_started'};skipped {'semantic_build_skipped'};ok {'semantic_build_completed'}
        failed {'semantic_build_failed'};cancelled {'semantic_build_cancelled'}
    }
    Write-ArtCraftDiagnostic Extract $event $Run.DiagId -ElapsedMs $ElapsedMs -Code $Code -Number $Number -Total $Total
}
function SE-StopBuild($Run=$null,[switch]$Silent,[string]$Reason='BUILD_STOPPED'){
    $j=$script:artSemanticBuild
    if(!$j -or ($Run -and ![object]::ReferenceEquals($j.Run,$Run))){return}
    $script:artSemanticBuild=$null
    try{$j.Timer.Stop();$j.Timer.Dispose()}catch{}
    SE-Stop $j.Handle
    try{if([IO.File]::Exists($j.Request)){[IO.File]::Delete($j.Request)}}catch{}
    if(!$Silent){
        UP-Set $j.Run Semantic cancelled '의미 벡터: 구축을 중단했어요. 기존 색인은 유지합니다.' -SemanticCode $Reason
        if($script:urUi.SemanticStatus){$script:urUi.SemanticStatus.Text='의미 색인 중단 · 기존 검색 유지'}
    }
}
function SE-TryBuild($Run){
    if(!$Run -or !$Run.SemanticOptIn -or !$Run.SemanticPdfReady -or !$Run.SemanticIndexReady -or $Run.SemanticStarted -or
        $Run.CancelRequested -or !(UR-Same $Run) -or !$script:urUi.Semantic.Checked){return}
    # A warm chat and a new builder must not load two copies of the model on the same PC.
    if($script:job -and $script:job.Context -and $script:job.Context.LocalAction -and $script:job.Context.LocalAction.SemReady){UP-Set $Run Semantic skipped '의미 벡터: 기존 색인이 사용 중이라 이번 구축은 건너뛰었어요.' -SemanticCode 'SEARCH_IN_USE';return}
    $Run|Add-Member NoteProperty SemanticStarted $true -Force
    $failure='PACK_CHECK_FAILED';$proc=$null;$request=''
    try{
        $project=$script:managedProject;$pack=SE-Pack
        if(!$pack){UP-Set $Run Semantic skipped '의미 벡터: 오프라인 팩이 없어요.' -SemanticCode 'PACK_MISSING';return}
        $failure='SOURCE_SCOPE_FAILED'
        $null=AD-ProjectDb $project
        $rows=@(SE-Scope $project | Sort-Object { $_.i })
        if(!$rows.Count){UP-Set $Run Semantic skipped '의미 벡터: 구축 가능한 자료가 없어요.' -SemanticCode 'NO_ELIGIBLE_SOURCES' -SemanticCount 0;return}
        $failure='INDEX_CHECK_FAILED'
        $stamp=Join-Path $project.Path 'artcraft-semantic-1.1.ready'
        $db=AD-ProjectDb $project
        $flags=@(if(@(AD-Query $db "SELECT 1 AS ok FROM sqlite_schema WHERE type='table' AND name='ac_pdf_page_risk';" -ReadOnly).Count){
            AD-Query $db 'SELECT doc_id,sha,page,state,queueable,score,threshold FROM ac_pdf_page_risk ORDER BY doc_id,sha,page;' -ReadOnly
        })
        $sig=E-Hash ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{version='native-v1';rows=$rows;flags=$flags} -Depth 6 -Compress)))
        $side=Join-Path $project.Path 'artcraft-semantic-1.1.sqlite3'
        if([IO.File]::Exists($stamp) -and [IO.File]::Exists($side)){
            AP-AssertPlain $stamp;AP-AssertPlain $side
            if(([IO.FileInfo]::new($stamp)).Length -eq 64 -and [IO.File]::ReadAllText($stamp) -ceq $sig){
                UP-Set $Run Semantic ok '의미 벡터: 같은 자료의 기존 색인을 재사용했어요.' -SemanticCode 'INDEX_REUSED' -SemanticCount $rows.Count
                if($script:urUi.SemanticStatus){$script:urUi.SemanticStatus.Text='의미 색인 준비 · 같은 자료의 기존 색인 재사용'}
                return
            }
        }
        SE-StopBuild -Reason SUPERSEDED
        $failure='REQUEST_WRITE_FAILED'
        $folder=Join-Path $project.Path 'scratch';AP-EnsureDir $folder
        $request=Join-Path $folder ('semantic-build-'+[guid]::NewGuid().ToString('N')+'.json')
        [IO.File]::WriteAllText($request,(ConvertTo-Json -InputObject @{scope=$rows} -Depth 5 -Compress),[Text.UTF8Encoding]::new($false))
        $failure='WORKER_LAUNCH_FAILED'
        $threads=SE-Threads ([bool]$Run.SemanticFast)
        $proc=SE-StartProcess $project $pack 'build' $threads $request
        $t=[Windows.Forms.Timer]::new();$t.Interval=400
        $script:artSemanticBuild=@{Process=$proc.Process;Handle=$proc;Output=$proc.Process.StandardOutput.ReadToEndAsync();Timer=$t;Run=$Run;Request=$request;Stamp=$stamp;Sig=$sig}
        UP-Set $Run Semantic running '의미 벡터 구축 중 · AI 검토와 병렬로 진행해요.' -SemanticCode 'BUILD_STARTED' -SemanticCount $rows.Count -SemanticTotal $threads
        if($script:urUi.SemanticStatus){$script:urUi.SemanticStatus.Text='의미 색인 구축 중 · 검색과 AI 검토는 계속할 수 있어요.'}
        $t.Add_Tick({
            $j=$script:artSemanticBuild
            if(!$j){return}
            if(!(UR-Same $j.Run) -or $j.Run.CancelRequested){SE-StopBuild -Reason $(if($j.Run.CancelRequested){'USER_CANCELLED'}else{'PROJECT_CHANGED'});return}
            if(!$j.Process.HasExited -or !$j.Output.IsCompleted){return}
            $text='의미 색인을 만들지 못했어요. 기존 검색은 그대로예요.'
            $state='failed';$diag='WORKER_RESULT_INVALID';$new=-1;$reused=-1
            try{
                if($j.Process.ExitCode){$diag='WORKER_EXIT_NONZERO'}
                $out=ConvertFrom-Json -InputObject $j.Output.Result -ErrorAction Stop
                if(!$j.Process.ExitCode -and $out.status -ceq 'ready'){
                    $new=[int]$out.new;$reused=[int]$out.reused
                    $diag='STAMP_WRITE_FAILED'
                    if([IO.File]::Exists($j.Stamp)){AP-AssertPlain $j.Stamp}
                    [IO.File]::WriteAllText($j.Stamp,$j.Sig,[Text.Encoding]::ASCII)
                    $state='ok'
                    $diag=if($new -or $reused){'BUILD_READY'}else{'BUILD_EMPTY'}
                    $text=('의미 색인 준비 · 신규 {0} · 재사용 {1} · 다음 질문부터 적용' -f $new,$reused)
                }elseif($out.status -ceq 'unavailable'){$diag='WORKER_UNAVAILABLE'}
            }catch{}
            SE-StopBuild -Silent
            UP-Set $j.Run Semantic $state $text -SemanticCode $diag -SemanticCount $new -SemanticTotal $reused
            if($script:urUi.SemanticStatus){$script:urUi.SemanticStatus.Text=$text}
        })
        $t.Start()
    }catch{
        try{if($proc){SE-Stop $proc};if($request -and [IO.File]::Exists($request)){[IO.File]::Delete($request)}}catch{}
        UP-Set $Run Semantic failed '의미 색인을 시작하지 못했어요. 기존 검색은 그대로예요.' -SemanticCode $failure
        if($script:urUi.SemanticStatus){$script:urUi.SemanticStatus.Text='의미 색인을 시작하지 못했어요. 기존 검색은 그대로예요.'}
    }
}
function SE-NumericConcept([string]$Term){
    # Keep the full original query in SQLite. Scope is not enforced by the
    # embedding; original tools must verify the exact floor and revision.
    $x=$Term -replace '(?i)\b(?:level|floor|zone|section)\s+\d+[A-Z]?(?![\w])',' '
    $x=$x -replace '(?:지\s*하\s*|지\s*상\s*)?\d+\s*(?:층|호실|번\s*(?:구역|구간|블록)|구역|구간|블록)(?:에서|으로|에는|에|의|은|는|을|를|과|와)?',' '
    $x=$x -replace '제?\s*\d+\s*(?:조|항|쪽|페이지|년|호|번)(?:에서|의|을|를|과|와)?',' '
    $x=$x -replace '(?i)(?<![a-z0-9])\d+(?:[.,]\d+)?\s*(?:mm|cm|km|m|kv|kw|a|v|ea|㎡|㎟|㎜|개|대|장|도)(?![a-z0-9])',' '
    $x=$x -replace '(?i)(?<![a-z0-9])(?:[a-z][a-z0-9]*[-_.]?\d+[a-z0-9]*|\d+(?:[.,]\d+)?[a-z]*)(?:[-_.][a-z0-9]+)*(?![a-z0-9])',' '
    $x=$x -replace '(?:도면에서|도면의|자료에서|문서에서|위치를\s*찾아\s*줘|찾아\s*줘|검색해\s*줘|보여\s*줘|알려\s*줘|확인해\s*줘|어디\s*있어(?:요)?|어디야|어딨어)',' '
    $x=($x -replace '[^\p{L}\p{M}\s]',' ' -replace '(?i)(?:^|\s)(?:도면|자료|문서|번호|표기|위치|도면명|도면번호|치수|규격|값|대조|비교|찾기|검색|확인|어디|시트|셀|항목|쪽)(?=\s|$)',' ' -replace '\s+',' ').Trim()
    $words=@($x -split '\s+'|Where-Object {$_ -match '[가-힣]{2,}|[A-Za-z]{3,}'})
    # Count meaningful words for eligibility but preserve one-character
    # semantic words (for example the 물 in 물 새는 거).
    if($words.Count -ge 2 -or ($words.Count -eq 1 -and $words[0] -match '[가-힣]{4,}')){return $x}
    ''
}
function SE-QueryTerm([string]$Term){
    $text=$Term.Trim()
    if($text.Length -lt 5 -or $text -match '[\"「」“”]|(?i)(?:^|\s)(?:AND|OR|IN)(?:\s|$)'){return ''}
    if($text -match '\d'){return (SE-NumericConcept $text)}
    if($text -notmatch '[가-힣]' -and @($text -split '\s+').Count -lt 3){return ''}
    $text
}
function SE-ExactTerm([string]$Term){
    !(SE-QueryTerm $Term)
}
function SE-MarkAction($Context,[string]$Kind){
    if(!$Context -or !$Context.LocalAction -or $Kind -cnotin 'Answer','ReviewAccount','ReviewApi'){return}
    $ctx=$Context.LocalAction
    $enabled=[bool]($script:spkReady -and $script:urUi -and $script:urUi.Semantic -and $script:urUi.Semantic.Checked)
    $p=$script:managedProject
    if(!$enabled -or !$p -or $p.Case -cne $ctx.Case){return}
    $ctx.SemConfigured=$true
    if($script:artSemanticBuild -and !$script:artSemanticBuild.Process.HasExited){return}
    try{
        if(!(SE-Pack)){return}
        $file=Join-Path $p.Path 'artcraft-semantic-1.1.sqlite3'
        if(![IO.File]::Exists($file)){return}
        AP-AssertPlain $file
        $null=AD-ProjectDb $p
        $ctx.SemReady=$true
        if(!$ctx.IndexProject){$ctx.IndexProject=$p}
    }catch{}
}
function SE-ReadCandidates($State,$Project,[string]$Term,$Map,$Cad,$Lexical){
    if(!$State.SemReady){return}
    $semanticTerm=SE-QueryTerm $Term
    if(!$semanticTerm){return}
    try{
        $pack=SE-Pack
        if(!$pack){return}
        $chosen=@(foreach($x in @(SE-Scope $Project)){
            if(($Map[$x.i] -and $Map[$x.i].Doc.Sha -ceq $x.s) -or ($Cad[$x.i] -and $Cad[$x.i].Sha -ceq $x.s)){$x}
        })
        if(!$chosen.Count){return}
        if(!$State.SemProcess -or $State.SemProcess.Process.HasExited){
            if($State.SemProcess){SE-Stop $State.SemProcess}
            $State.SemProcess=SE-StartProcess $Project $pack 'query' (SE-Threads $false)
        }
        $p=$State.SemProcess.Process
        $packet=ConvertTo-Json -InputObject @{scope=$chosen;term=$semanticTerm} -Depth 5 -Compress
        $b=[Text.Encoding]::UTF8.GetBytes($packet+[Environment]::NewLine)
        $p.StandardInput.BaseStream.Write($b,0,$b.Length);$p.StandardInput.BaseStream.Flush()
        $pending=$p.StandardOutput.ReadLineAsync()
        if(!$pending.Wait(12000) -or !$pending.Result -or $pending.Result.Length -gt 64000){throw 'SEMANTIC_LOCAL_TIMEOUT'}
        $resp=ConvertFrom-Json -InputObject $pending.Result -ErrorAction Stop
        if($resp.status -cne 'ok'){throw 'SEMANTIC_LOCAL_UNAVAILABLE'}
        $refresh=@{}
        foreach($x in @(SE-Scope $Project)){$refresh[$x.i]=$x.s}
        $count=0
        foreach($hit in @($resp.hits)){
            if($count -ge 3){break}
            $id=[string]$hit.i;$sha=[string]$hit.s
            if(!$refresh.ContainsKey($id) -or $refresh[$id] -cne $sha){continue}
            $row=$Map[$id];$draw=$Cad[$id]
            $page=[int]$hit.physical_page
            if($row -and $row.Doc.Sha -ceq $sha -and $page -gt 0 -and $hit.kind -ceq 'pdf' -and
              !@($Lexical|Where-Object {$_.id -ceq $row.Ref -and $_.physical_page -eq $page}).Count){
                $count++
                @{id=$row.Ref;kind='pdf';file=(ConvertTo-QfSafeLabel $row.Doc.Name 140);physical_page=$page;
                  provenance='semantic_candidate';matched_by='semantic';location=('PDF '+$page+'쪽');excerpt=(ConvertTo-QfSafeLabel $hit.excerpt 180)}
            }elseif($draw -and $draw.Sha -ceq $sha -and $hit.kind -ceq 'cad' -and
              !@($Lexical|Where-Object {$_.id -ceq $id -and $_.excerpt -ceq [string]$hit.excerpt}).Count){
                $count++
                @{id=$id;kind='drawing_candidate';file=(ConvertTo-QfSafeLabel $draw.Name 140);
                  provenance='semantic_candidate';matched_by='semantic';location=(ConvertTo-QfSafeLabel $hit.location 110);excerpt=(ConvertTo-QfSafeLabel $hit.excerpt 180)}
            }
        }
    }catch{
        SE-Stop $State.SemProcess
        $State.SemProcess=$null
        $State.SemReady=$false
    }
}
