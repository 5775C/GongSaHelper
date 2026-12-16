#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftProjectReviewDiff.ps1')
$script:prsSession=[Guid]::NewGuid().ToString('N')
function PRS-Schema([string]$Db){
    AD-Exec $Db @'
CREATE TABLE IF NOT EXISTS ac_material_review_state(
    seq INTEGER PRIMARY KEY AUTOINCREMENT, run_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL,
    started_utc TEXT NOT NULL, updated_utc TEXT NOT NULL, stage TEXT NOT NULL, route TEXT NOT NULL,
    local_state TEXT NOT NULL, ai_state TEXT NOT NULL, ready_count INTEGER NOT NULL, file_count INTEGER NOT NULL,
    snapshot_json TEXT NOT NULL, section_run_id TEXT NOT NULL DEFAULT ''
);
'@
}
function PRS-Record($Run,[ValidateSet('begin','local','local_failed','local_cancelled','ai_running','ai_complete','ai_unverified','ai_failed','ai_cancelled')][string]$Event,$Receipt=$null){
    try{
        if(!(UR-Same $Run)){return}
        $project=$script:managedProject
        $db=AD-ProjectDb $project
        $at=[DateTime]::UtcNow.ToString('o')
        $now=AD-Literal $at
        if($Event -ceq 'begin'){
            $set=@(PRS-Inventory $project $Run.ReviewDocs)
            $sig=VR-Signature @(foreach($r in $set){@{kind=$r.Kind;name=$r.Name;sha256=$r.Sha;role=$r.Role}})
            if(!$sig -or $sig -cne (VR-Signature @(HPA-RunSources $Run))){throw 'REVIEW_SNAPSHOT_CHANGED'}
            $id=[Guid]::NewGuid().ToString('N')
            $Run|Add-Member -NotePropertyName MaterialReviewRun -NotePropertyValue $id -Force
            $baseline=ConvertTo-Json -InputObject @($set) -Depth 4 -Compress
            if($baseline.Length -gt 1048576){throw 'REVIEW_SNAPSHOT_LIMIT'}
            PRS-Schema $db
            $route=AD-Literal ([string]$Run.Route)
            $ai=if($Run.Route -ceq 'work-only'){"'not_requested'"}else{"'pending'"}
            $phase=if(!$Run.Resume){ADH-StageName ([string]$Run.ReviewStage)}
            $phaseSql=if($phase){
                $value=AD-Literal (ConvertTo-Json -InputObject @{stage=$phase;updated_utc=$at} -Compress)
                $pidSql=AD-Literal $project.Id
                "INSERT INTO ac_state(name,value) SELECT 'material_review_stage_v1',$value WHERE EXISTS(SELECT 1 FROM ac_state WHERE name='project_id' AND value=$pidSql) ON CONFLICT(name) DO UPDATE SET value=excluded.value;"
            }
            $sql="BEGIN IMMEDIATE;
$phaseSql
INSERT INTO ac_material_review_state(run_id,session_id,started_utc,updated_utc,stage,route,local_state,ai_state,ready_count,file_count,snapshot_json)
VALUES($(AD-Literal $id),$(AD-Literal $script:prsSession),$now,$now,$(AD-Literal ([string]$Run.ReviewStage)),$route,'running',$ai,0,$($set.Count),$(AD-Literal $baseline));
DELETE FROM ac_material_review_state WHERE seq NOT IN (SELECT seq FROM ac_material_review_state ORDER BY seq DESC LIMIT 16)
AND seq IS NOT (SELECT MAX(seq) FROM ac_material_review_state WHERE local_state IN ('complete','partial'));
COMMIT;"
            AD-Exec $db $sql
            if($phase){
                # The per-project commit is authoritative; refresh the list's lightweight cache.
                try{ADH-MarkProjectStage $project $phase $at}catch{Write-ArtCraftDiagnosticFailure SQLite home_stage_cache_failed '-' $_}
                if($script:artHome){Update-ArtCraftHome -RefreshList}
            }
        }else{
            if([string]$Run.MaterialReviewRun -cnotmatch '^[a-f0-9]{32}$'){return}
            $where="run_id=$(AD-Literal ([string]$Run.MaterialReviewRun)) AND session_id=$(AD-Literal $script:prsSession)"
            $set=$null
            switch -CaseSensitive ($Event){
                'local' {
                    $sources=@($Receipt.sources)
                    $good=@($sources|Where-Object status -CEQ 'artifacts_ready').Count
                    $local=if($Receipt.status -ceq 'artifacts_ready'){'complete'}else{'partial'}
                    $section=AD-Literal ([string]$Run.SectionReview.RunId)
                    $set="local_state='$local',ready_count=$good,file_count=$($sources.Count),section_run_id=$section"
                    if($Run.PSObject.Properties['EffectiveSources']){
                        $updated=@(PRS-Inventory $project $Run.ReviewDocs)
                        $baseline=ConvertTo-Json -InputObject $updated -Depth 5 -Compress
                        if($baseline.Length -le 1048576){$set+=(',snapshot_json='+(AD-Literal $baseline))}
                    }
                    $where+=" AND local_state='running'"
                }
                {$_ -cin 'local_failed','local_cancelled'} {
                    $state=$Event.Substring(6)
                    $set="local_state='$state',ai_state='not_requested'"
                    $where+=" AND local_state='running'"
                }
                default {
                    $state=$Event.Substring(3)
                    $set="ai_state='$state'"
                    $where+=" AND local_state IN ('complete','partial') AND ai_state IN ('pending','running')"
                }
            }
            AD-Exec $db "UPDATE ac_material_review_state SET $set,updated_utc=$now WHERE $where;"
        }
        PRST-Queue -Force
    }catch{Write-ArtCraftDiagnosticFailure Extract material_review_state_write_failed '-' $_}
}
function PRS-LegacyRecord($Project){
    $base=Join-Path $Project.Path '검토 준비'
    if(![IO.Directory]::Exists($base)){return}
    AP-AssertPlain $base
    foreach($d in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction Stop|Where-Object {$_.Name -cmatch '^[0-9]{8}-[0-9]{6}-[a-f0-9]{12}$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-ArtCraftUnconfirmedPacket $_.FullName)}|Sort-Object Name -Descending|Select-Object -First 24)){
        try{
            AP-AssertPlain $d.FullName
            if(Test-ArtCraftUnconfirmedPacket $d.FullName){continue}
            $manifestFile=Join-Path $d.FullName '검토자료.json'
            $coverageFile=Join-Path (Join-Path $d.FullName '추출 자료') 'coverage.json'
            AP-AssertPlain $manifestFile;AP-AssertPlain $coverageFile
            $m=AS-ReadJson $manifestFile 4MB
            $r=(AS-ReadJson $coverageFile 4MB).Data
            $files=@($m.Data.sources);$count=$files.Count
            if($m.Data.schema -cne 'artcraft.review-prep.v1' -or $m.Data.project -cne $Project.Case -or !$count -or
                $r.schema -cne 'artcraft.review-extract.v1' -or $r.manifest_sha256 -cne $m.Hash -or
                $r.status -cnotin 'partial','artifacts_ready' -or @($r.sources).Count -ne $count -or
                @($r.sources|Where-Object {$_.source_reverified -ne $true}).Count){continue}
            $snap=@(for($i=0;$i -lt $count;$i++){
                $x=$files[$i];$rc=$r.sources[$i]
                if($rc.sha256 -cne $x.sha256 -or $rc.name -cne $x.name -or $rc.kind -cne $x.kind){throw 'LEGACY_SOURCE_MISMATCH'}
                if(!$x.name -or $x.name -match '[\\/\x00-\x1f]' -or [string]$x.sha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'LEGACY_SOURCE'}
                $leaf=[IO.Path]::GetFileName([string]$x.path)
                $ext=[IO.Path]::GetExtension($leaf)
                $namedPdf=$false
                $id=if($x.kind -ceq 'document' -and $leaf -cmatch '^([a-f0-9]{24})\.[a-z0-9]{2,5}$'){$Matches[1]}
                    elseif($x.kind -ceq 'document' -and $ext -ceq '.pdf' -and $leaf -ceq $x.name -and (Test-ArtCraftIntakeLeaf $leaf)){
                        $dir=[IO.Path]::GetDirectoryName([string]$x.path)
                        $parent=[IO.Path]::GetFileName($dir)
                        if($parent -cmatch '^[a-f0-9]{24}$' -and [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($dir)) -ceq 'originals'){
                            $namedPdf=$true
                            $parent
                        }
                    }
                    elseif($x.kind -ceq 'drawing' -and $leaf -cmatch '^drawing\.(dwg|dxf)$'){
                        $parent=[IO.Path]::GetFileName([IO.Path]::GetDirectoryName([string]$x.path))
                        if($parent -cmatch '^[a-f0-9]{32}$'){'G'+$parent}
                    }
                if(!$id){throw 'LEGACY_ID'}
                PRS-Row ([pscustomobject]@{Id=$id;Kind=$x.kind;Name=$x.name;Sha=$x.sha256;Ext=$ext;NamedPdf=$namedPdf;Role=(PRS-Role $x.kind ([string]$x.role))})
            })
            if(@($snap.Id|Sort-Object -Unique).Count -ne $count){continue}
            $good=@($r.sources|Where-Object status -CEQ 'artifacts_ready').Count
            return [pscustomobject]@{run_id='';session_id='';updated_utc=[IO.File]::GetLastWriteTimeUtc($coverageFile).ToString('o');stage='';local_state=$(if($r.status -ceq 'artifacts_ready'){'complete'}else{'partial'});ai_state='legacy_unknown';ready_count=$good;file_count=$count;snapshot_json=(ConvertTo-Json -InputObject @($snap) -Depth 4 -Compress);section_run_id=''}
        }catch{}
    }
}
function PRS-Read($Project,$Current){
    $db=AD-ProjectDb $Project
    $latest=$baseline=$section=$null
    $lawDocs=@()
    if([IO.File]::Exists($db)){
        $found=@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_material_review_state';" -ReadOnly)
        if($found.Count){
            $rows=@(AD-Query $db "SELECT * FROM ac_material_review_state WHERE seq=(SELECT MAX(seq) FROM ac_material_review_state) OR seq=(SELECT MAX(seq) FROM ac_material_review_state WHERE local_state IN ('complete','partial')) ORDER BY seq DESC;" -ReadOnly)
            if($rows.Count){$latest=$rows[0]}
            $baseline=@($rows|Where-Object {$_.local_state -cin 'complete','partial'}|Select-Object -First 1)[0]
        }
    }
    if([IO.File]::Exists($db)){
        try{
            $lawExists=@(AD-Query $db "SELECT name FROM sqlite_schema WHERE type='table' AND name='ac_spec_document_law';" -ReadOnly)
            $currentDocs=@($Current|Where-Object {$_.Kind -ceq 'document' -and $_.Id -cmatch '^[a-f0-9]{24}$' -and $_.Sha -cmatch '^[a-f0-9]{64}$'})
            if($lawExists.Count -and $currentDocs.Count){
                $values=@(foreach($d in $currentDocs){'('+ (AD-Literal ([string]$d.Id))+','+(AD-Literal ([string]$d.Sha))+')'}) -join ','
                $lawDocs=@(AD-Query $db "WITH visible(id,sha) AS (VALUES $values) SELECT s.doc_id,s.doc_sha,s.state,s.checked_utc FROM ac_spec_document_law AS s JOIN visible AS v ON s.doc_id=v.id AND s.doc_sha=v.sha;" -ReadOnly)
            }
        }catch{}
    }
    if(!$baseline){$baseline=PRS-LegacyRecord $Project}
    if(!$latest){$latest=$baseline}
    if($latest -and [string]$latest.section_run_id -cmatch '^[a-f0-9]{32}$'){
        try{
            $section=@(AD-Query $db "SELECT COUNT(*) AS total, SUM(ai_state='ready') AS ai_ready, SUM(law_state='verified') AS law_ready, SUM(law_state='partial') AS law_partial FROM ac_spec_review_section WHERE run_id=$(AD-Literal ([string]$latest.section_run_id));" -ReadOnly)[0]
        }catch{}
    }
    $delta=$null
    if($baseline){
        $saved=[string]$baseline.snapshot_json
        if(!$saved -or $saved.Length -gt 1048576){throw 'REVIEW_SNAPSHOT_LIMIT'}
        # Windows PowerShell 5.1 emits a JSON array as a single pipeline object.
        # Assign the converted value before normalizing it to a list of rows.
        if(!$saved.TrimStart().StartsWith('[')){throw 'REVIEW_SNAPSHOT_JSON'}
        try{$savedRows=ConvertFrom-Json -InputObject $saved -ErrorAction Stop}catch{throw 'REVIEW_SNAPSHOT_JSON'}
        $delta=PRS-Diff @($savedRows) @($Current) $Project -CheckDisk
    }
    [pscustomobject]@{Latest=$latest;Baseline=$baseline;Sections=$section;LawDocs=@($lawDocs);Delta=$delta;CurrentCount=@($Current).Count}
}
function PRST-Date([string]$Iso){
    $t=[DateTimeOffset]::MinValue
    if([DateTimeOffset]::TryParse($Iso,[ref]$t)){return $t.ToLocalTime().ToString('yyyy-MM-dd HH:mm')}
    '시간 미확인'
}
function PRST-Display($Result,[string]$Session,[bool]$Active){
    if(!$Result.Latest){
        if(!$Result.CurrentCount){return @{Title='전처리 현황 · 아직 첨부한 자료가 없어요';Body='도면이나 참고자료를 먼저 첨부하세요.';Tone='neutral'}}
        return @{Title='전처리 현황 · 분석 기록 없음';Body='등록 자료 '+$Result.CurrentCount+'개. 자료 분석을 실행하면 처리 상태가 이 공사에 저장돼요.';Tone='warn'}
    }
    $r=$Result.Latest;$b=$Result.Baseline;$d=$Result.Delta
    $inProgress=($r.session_id -ceq $Session -and $Active)
    $local=switch -CaseSensitive ($r.local_state){
        'complete'{'로컬 전처리 완료'}
        'partial'{'로컬 전처리 일부 완료'}
        'running'{if($inProgress){'로컬 전처리 중'}else{'로컬 전처리 완료 미확인'}}
        'failed'{'로컬 전처리 실패'}
        'cancelled'{'로컬 전처리 중단'}
        default{'로컬 기록 확인 필요'}
    }
    $ai=switch -CaseSensitive ($r.ai_state){
        'complete'{'AI 초기 검토 답변 저장'}
        'unverified'{'AI 초기 검토 근거 미확인'}
        'failed'{'AI 초기 검토 실패'}
        'cancelled'{'AI 초기 검토 중단'}
        'not_requested'{'AI 요청 안 함'}
        'running'{if($inProgress){'AI 초기 검토 중'}else{'AI 초기 검토 완료 미확인'}}
        'pending'{if($inProgress){'AI 초기 검토 대기'}else{'AI 초기 검토 완료 미확인'}}
        default{'AI 완료 여부 기록 없음'}
    }
    $rows=[Collections.Generic.List[string]]::new()
    $tail=if($r.local_state -cin 'complete','partial'){(' · 추출 범위 완료 {0}/{1}개' -f $r.ready_count,$r.file_count)}else{''}
    $stage=if($r.stage){' · '+$r.stage}else{''}
    $rows.Add((PRST-Date $r.updated_utc)+$stage+' · '+$local+$tail+' · '+$ai)
    if($Result.Sections -and $Result.Sections.total -gt 0){
        $x=$Result.Sections
        if(@($Result.LawDocs|Where-Object {$_}).Count){
            $rows.Add(('시방서 {0}개 구획: AI 요약 {1}개 저장' -f [int]$x.total,[int]$x.ai_ready))
        }else{
            $line=('시방서 {0}개 구획: AI 결과 {1}개 저장 · 법령 원문 {2}개 확인'+$(if($x.law_partial){' · 일부 확인 {3}개'})) -f @([int]$x.total,[int]$x.ai_ready,[int]$x.law_ready,[int]$x.law_partial)
            $rows.Add($line)
        }
    }
    $law=@($Result.LawDocs|Where-Object {$_})
    if($law.Count){
        $labels=@(
            @{Name='후보 저장';States=@('verified_candidates')},@{Name='일부 확인';States=@('partial')},
            @{Name='후보 없음';States=@('empty','no_candidates')},@{Name='OC 미설정';States=@('no_oc')},
            @{Name='완료 미확인';States=@('pending','stale')},@{Name='실패';States=@('failed')},
            @{Name='조회 안 함';States=@('local_only')}
        )
        $chunks=@(foreach($label in $labels){$num=@($law|Where-Object {$_.state -cin $label.States}).Count;if($num){$label.Name+' '+$num+'개'}})
        if($chunks.Count){$rows.Add('시방서 전체 법령 후보: '+($chunks -join ' · ')+' (적용 판정 아님)')}
    }
    $title='전처리 현황 · 재확인 필요';$tone='warn'
    if(!$d){$rows.Add('대조할 완료 기록이 없어요. 자료 분석을 다시 시작할 수 있습니다.')}
    else{
        if(![object]::ReferenceEquals($r,$b) -and $r.run_id -cne $b.run_id){$rows.Add('자료 변경은 마지막으로 로컬 결과가 저장된 '+(PRST-Date $b.updated_utc)+' 기록과 비교했어요.')}
        $n=0
        foreach($k in @('Added','Changed','RoleChanged','RoleUnknown','Removed','Missing','Unverified')){
            $short=switch($k){Added{'추가'} Changed{'변경'} RoleChanged{'분류 변경'} RoleUnknown{'이전 분류 미기록'} Removed{'등록 제외'} Missing{'사본 누락'} Unverified{'확인 불가'}}
            $items=@($d.$k|Where-Object {$_});$n+=$items.Count
            if(!$items.Count){continue}
            $names=@($items|Select-Object -First 4|ForEach-Object {[string]$_.Name})
            $left=if($items.Count -gt 4){' 외 '+($items.Count-4)+'개'}else{''}
            $rows.Add($short+' '+$items.Count+'개: '+($names -join ' · ')+$left)
        }
        if($n){
            $title='전처리 현황 · 자료 변경 또는 확인 필요'
            $rows.Add('현재 자료나 분류와 기존 결과가 다를 수 있어요. 목록을 확인하고 자료 분석을 다시 실행하세요.')
        }else{
            $rows.Add('등록 자료의 관리 사본에 변경이 없어요.')
            if($r.local_state -ceq 'complete' -and $r.ai_state -cnotin 'unverified','failed','cancelled','pending','running'){$title='전처리 현황 · 자료 변경 없음';$tone='ok'}
            else{
                $title='전처리 현황 · 자료 변경 없음, 미완료 단계 확인'
                if($r.local_state -cin 'complete','partial' -and $r.ai_state -cin 'failed','cancelled','pending','running' -and !$inProgress){
                    $rows.Add('자료 분석 시작에서 저장된 전처리로 AI 검토를 이어갈 수 있는지 확인합니다.')
                }
            }
        }
    }
    @{Title=$title;Body=($rows -join [Environment]::NewLine);Tone=$tone}
}
function PRST-Paint([string]$Title,[string]$Body,[string]$Tone){
    $color=switch($Tone){ok{[Drawing.Color]::FromArgb(28,112,70)}warn{[Drawing.Color]::FromArgb(151,87,13)}default{[Drawing.Color]::FromArgb(44,65,92)}}
    if($script:prsHome -and !$script:prsHome.IsDisposed){
        $summary=@(($Body -split '\r?\n')|Select-Object -First 1)[0]
        $script:prsHome.Text=$Title+$(if($summary){[Environment]::NewLine+$summary});$script:prsHome.ForeColor=$color
    }
    if($script:prsDocs -and !$script:prsDocs.Title.IsDisposed){
        $script:prsDocs.Title.Text=$Title;$script:prsDocs.Title.ForeColor=$color
        $script:prsDocs.Body.Text=$Body
        $script:prsDocs.Body.SelectionStart=0;$script:prsDocs.Body.SelectionLength=0
    }
}
function PRST-Home($Label){
    $script:prsHome=$Label
    $Label.MaximumSize=[Drawing.Size]::new(610,0)
    $Label.Parent.Add_ClientSizeChanged({param($sender,$e);if($script:prsHome -and !$script:prsHome.IsDisposed){$script:prsHome.MaximumSize=[Drawing.Size]::new([Math]::Max(220,[Math]::Min(610,$sender.ClientSize.Width-30)),0)}})
    PRST-Paint '전처리 현황 · 공사를 열어 확인' '' neutral
    PRST-Queue -Force
}
function PRST-NewDocRow {
    $box=[Windows.Forms.Panel]::new();$box.Name='ArtCraftProjectReviewStateRow';$box.Height=133
    $title=Make-Label '전처리 현황';$title.Name='ArtCraftProjectReviewStateTitle';$title.Dock='Top';$title.Height=26
    $body=[Windows.Forms.TextBox]::new();$body.Name='ArtCraftProjectReviewStateDetails'
    $body.AccessibleName='마지막 분석과 자료 변경';$body.Multiline=$true;$body.ReadOnly=$true;$body.ScrollBars='Vertical';$body.Dock='Fill'
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Bottom';$bar.Height=36;$bar.WrapContents=$false
    $refresh=Add-Button $bar '자료 현황 다시 확인';$refresh.Name='ArtCraftProjectReviewStateRefresh';$refresh.Add_Click({PRST-Queue -Force})
    $box.Width=[Math]::Max(285,$docsTab.ClientSize.Width-30)
    $docsTab.Add_ClientSizeChanged({param($sender,$e);if($script:prsDocs -and !$script:prsDocs.Box.IsDisposed){$script:prsDocs.Box.Width=[Math]::Max(285,$sender.ClientSize.Width-30)}})
    $box.Controls.Add($body);$box.Controls.Add($bar);$box.Controls.Add($title)
    $script:prsDocs=[pscustomobject]@{Title=$title;Body=$body;Box=$box;Refresh=$refresh}
    $box
}
function PRST-Tick([switch]$Stop){
    $j=$script:prsJob
    if(!$j){return}
    if(!$Stop -and !$j.Handle.IsCompleted){return}
    $script:prsJob=$null;$j.Timer.Dispose()
    $result=$null
    try{
        if($Stop -and !$j.Handle.IsCompleted){[void]$j.PowerShell.BeginStop($null,$null);return}
        $result=@($j.PowerShell.EndInvoke($j.Handle))|Select-Object -Last 1
    }catch{
        if(!$Stop){
            # EndInvoke wraps the worker error. Report known internal codes only, never its raw text.
            $cause=$_.Exception;$code=$null
            for($level=0;$cause -and $level -lt 12;$level++){
                if($cause.Message -cin 'REVIEW_SNAPSHOT_LIMIT','REVIEW_SNAPSHOT_JSON','PRS_INVALID_FILE','PRS_INVALID_KIND','PRS_INVALID_DOCUMENT','PRS_INVALID_DRAWING','PRS_DUPLICATE_ID'){
                    $code=$cause.Message;break
                }
                $cause=$cause.InnerException
            }
            if($code){Write-ArtCraftDiagnostic Extract material_review_state_read_failed '-' -Code $code}
            else{Write-ArtCraftDiagnosticFailure Extract material_review_state_read_failed '-' $_}
        }
    }
    finally{if(!$Stop -or $j.Handle.IsCompleted){$j.PowerShell.Dispose()}}
    if($Stop){return}
    if($script:prsRequest -and $j.Serial -eq $script:prsRequest.Serial){
        if($result){
            try{
                $v=PRST-Display $result $script:prsSession ([bool]($script:urRun -or ($script:job -and $script:job.Kind -cin 'ReviewAccount','ReviewApi')))
                PRST-Paint $v.Title $v.Body $v.Tone
            }catch{PRST-Paint '전처리 현황 · 표시하지 못했어요' '공사 자료의 상태는 변경하지 않았습니다.' warn;Write-ArtCraftDiagnosticFailure Extract material_review_state_render_failed '-' $_}
        }else{PRST-Paint '전처리 현황 · 확인하지 못했어요' '공사 DB와 등록 자료를 확인한 뒤 다시 시도하세요.' warn}
    }else{PRST-Launch}
}
function PRST-Launch {
    if($script:prsJob -or !$script:prsRequest -or !$script:prsRequest.Project){return}
    $r=$script:prsRequest
    $ps=[powershell]::Create()
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=150
    try{
        [void]$ps.AddScript({
            param($app,$project,$current)
            $ErrorActionPreference='Stop'
            foreach($n in 'Config.ps1','ArtCraftDatabase.ps1','ArtCraftProjects.ps1','Evidence.ps1','ArtCraftMultiDrawing.ps1','ArtCraftIntake.ps1','ArtCraftLocalExtraction.ps1','ArtCraftSqliteSearch.ps1','ArtCraftProjectReviewState.ps1'){
                . (Join-Path $app $n)
            }
            PRS-Read $project $current
        }.ToString()).AddArgument($script:appDir).AddArgument($r.Project).AddArgument(@($r.Current))
        $script:prsJob=[pscustomobject]@{Serial=$r.Serial;PowerShell=$ps;Handle=$ps.BeginInvoke();Timer=$timer}
        $timer.Add_Tick({PRST-Tick});$timer.Start()
    }catch{$ps.Dispose();$timer.Dispose();$script:prsJob=$null;Write-ArtCraftDiagnosticFailure Extract material_review_state_start_failed '-' $_;PRST-Paint '전처리 현황 · 확인하지 못했어요' '잠시 뒤 다시 확인하세요.' warn}
}
function PRST-Queue([switch]$Force){
    if(!$script:prsHome -and !$script:prsDocs){return}
    if($SmokeTest -or $QuestionFirstSmoke){return}
    $p=$script:managedProject
    if(!$p){$script:prsRequest=$null;PRST-Paint '전처리 현황 · 공사를 열어 확인' '' neutral;return}
    try{
        $current=@(PRS-Inventory $p $script:catalog)
        $inventoryHash=E-Hash ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @($current) -Depth 4 -Compress)))
        $key=$p.Path+'|'+$p.Id+'|'+$inventoryHash
        if(!$Force -and $script:prsRequest -and $key -ceq $script:prsRequest.Key){return}
        $previous=$script:prsRequest
        $script:prsRequest=[pscustomobject]@{Serial=([Guid]::NewGuid().ToString('N'));Project=$p;Current=$current;Key=$key}
        if($Force -or !$previous -or $p.Path -ine $previous.Project.Path -or $p.Id -cne $previous.Project.Id){
            PRST-Paint '전처리 현황 · 확인 중…' '공사 DB와 등록 사본을 비교하고 있어요.' neutral
        }
        PRST-Launch
    }catch{$script:prsRequest=$null;Write-ArtCraftDiagnosticFailure Extract material_review_state_inventory_failed '-' $_;PRST-Paint '전처리 현황 · 자료 목록을 확인하지 못했어요' '등록 자료를 확인하세요.' warn}
}
