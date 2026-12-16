#Requires -Version 5.1
# Local-only explorer: catalog metadata and allowlisted read-only project queries, never sent to AI.
function DBQ-Preset([string]$Label,[string]$Hint,[string[]]$Requires,[string]$Sql){
    [pscustomobject]@{Label=$Label;Hint=$Hint;Requires=$Requires;Sql=$Sql.Trim()}
}
function DBQ-SemanticSql {
@'
SELECT (SELECT dimension FROM meta WHERE slot=1) AS "벡터 차원", count(*) AS "색인 조각", count(DISTINCT registration) AS "자료 수", count(CASE WHEN registration GLOB 'G*' THEN 1 END) AS "DWG 조각", count(CASE WHEN registration NOT GLOB 'G*' THEN 1 END) AS "PDF 조각" FROM chunks;
'@.Trim()
}
function DBQ-Presets {
    DBQ-Preset '어떤 자료 색인이 만들어졌나?' '미생성은 아직 분석하지 않았거나 그 자료 유형이 없는 상태일 수 있습니다. 해당 자료를 첨부한 상태라면 자료 분석을 실행하고 다시 확인하세요. 생성됨은 개별 파일 추출 성공을 뜻하지 않습니다.' @() @'
SELECT 'PDF 쪽' AS "색인", CASE WHEN EXISTS (SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_tree_pdf') THEN '생성됨' ELSE '미생성' END AS "상태"
UNION ALL SELECT 'CAD 항목', CASE WHEN EXISTS (SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_tree_entry') THEN '생성됨' ELSE '미생성' END
UNION ALL SELECT 'Excel 시트', CASE WHEN EXISTS (SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_xlsx_sheet') THEN '생성됨' ELSE '미생성' END
UNION ALL SELECT '자료 분석 이력', CASE WHEN EXISTS (SELECT 1 FROM sqlite_schema WHERE type='table' AND name='ac_material_review_state') THEN '생성됨' ELSE '미생성' END;
'@
    DBQ-Preset '의미 벡터 색인 구축 현황' '별도 의미 색인 DB에 저장된 조각 수입니다. 0건이면 색인된 조각이 없고, 아직 저장되지 않았다면 자료 탭에서 의미 검색을 켜고 분석한 뒤 구축 완료를 확인하세요. 조각 수는 원본 쪽·도형 수가 아니며, 지금 질문에 의미 검색을 썼다는 뜻은 아닙니다.' @() (DBQ-SemanticSql)
    DBQ-Preset '현재 공사 테이블 목록' '현재 DB에 존재하는 테이블 이름을 봅니다. 내부 테이블만 보이면 먼저 자료 분석을 실행하세요. 이 쿼리는 테이블 안의 원문이나 민감자료를 읽지 않습니다.' @() @'
SELECT name AS "테이블", type AS "유형" FROM sqlite_schema WHERE type='table' ORDER BY name;
'@
    DBQ-Preset '최근 분석이 어디에서 멈췄나?' '로컬 처리 완료인데 AI만 실패·중단이면 등록 자료가 그대로일 때 이어서 분석하세요. 처리 파일 수가 전체보다 적으면 먼저 미처리 자료를 확인하세요.' @('ac_material_review_state') @'
SELECT updated_utc AS "최근 갱신 UTC", stage AS "공사 단계", route AS "연결",
       local_state AS "로컬 처리", ai_state AS "AI 검토",
       ready_count AS "처리 파일", file_count AS "전체 파일"
FROM ac_material_review_state ORDER BY seq DESC LIMIT 30;
'@
    DBQ-Preset 'PDF 판독 상태를 파일별로 요약' '렌더 실패·미측정이 있으면 원본 PDF가 열리는지와 PDFium 동작을 확인하세요. AI 후보 수가 많다고 모두 전송된 것은 아닙니다.' @('ac_pdf_page_risk') @'
SELECT doc_id AS "자료 ID", role AS "분류", count(*) AS "진단 쪽",
       sum(CASE WHEN queueable=1 THEN 1 ELSE 0 END) AS "AI 후보",
       sum(CASE WHEN state IN ('render_unavailable','unmeasured') THEN 1 ELSE 0 END) AS "렌더 실패·미측정"
FROM ac_pdf_page_risk WHERE policy='pdfium-page-flag-v1'
GROUP BY doc_id, role ORDER BY 5 DESC, 4 DESC, 1;
'@
    DBQ-Preset '아직 AI 판독이 끝나지 않은 PDF 쪽' '후보인데 결과가 없으면 전송 승인·중단 여부를, 결과가 있어도 실패 상태면 오류 기록을 확인하세요. 빈 결과는 이 색인 범위에서만 미완료 후보가 없다는 뜻입니다.' @('ac_pdf_page_risk','ac_pdf_visual_candidate') @'
SELECT f.doc_id AS "자료 ID", f.page AS "실제 쪽", f.role AS "분류",
       f.score AS "후보 점수", f.reasons_json AS "로컬 사유"
FROM ac_pdf_page_risk f
WHERE f.policy='pdfium-page-flag-v1' AND f.queueable=1
  AND NOT EXISTS (
    SELECT 1 FROM ac_pdf_visual_candidate a
    WHERE a.doc_id=f.doc_id AND a.sha=f.sha AND a.page=f.page
      AND a.state IN ('candidates','unreadable')
  )
ORDER BY f.score DESC, f.doc_id, f.page;
'@
    DBQ-Preset 'PDF에서 추출된 글줄이 없는 쪽' '빈 줄뿐이거나 저장된 줄 수가 0이면 스캔 도면, 문자층 없음 또는 추출 실패일 수 있습니다. 이 결과만으로 원본이 빈 쪽이라고 판단하지 마세요.' @('ac_tree_pdf') @'
SELECT doc_id AS "자료 ID", page AS "실제 쪽", origin AS "추출 출처",
       json_array_length(lines) AS "저장 줄 수"
FROM ac_tree_pdf
WHERE json_valid(lines)=1 AND json_array_length(lines)=0
ORDER BY doc_id, page;
'@
    DBQ-Preset 'CAD 도면 색인 저장 현황' '색인 대상 DWG/DXF 수는 이 색인에 기록된 수로, 전체 등록 도면 수나 AI 원본 조회 성공 여부는 아닙니다. 부분 추출은 도면·PDF 색인의 공통 상태입니다. 색인 항목 수는 CAD 원본의 총 객체 수가 아닙니다.' @('ac_tree_snapshot','ac_tree_entry') @'
SELECT version AS "색인 버전", partial AS "부분 추출 (CAD/PDF)",
       CASE
           WHEN trim(coalesce(drawings,''))='' THEN 0
           WHEN json_valid(drawings)=1 THEN
               CASE WHEN json_type(drawings)='array' THEN json_array_length(drawings)
                    ELSE '확인 필요' END
           ELSE 1+length(drawings)-length(replace(drawings,'|',''))
       END AS "색인 대상 DWG/DXF 수",
       (SELECT count(*) FROM ac_tree_entry) AS "색인 항목 수"
FROM ac_tree_snapshot ORDER BY id;
'@
    DBQ-Preset 'Excel에서 읽히지 않거나 숨겨진 시트' '색인 가능이 0이면 파일 형식·보호 여부·전처리 기록을 확인하세요. 숨겨진 시트는 오류가 아닐 수 있습니다.' @('ac_xlsx_sheet') @'
SELECT doc_id AS "자료 ID", name AS "시트", visibility AS "표시 상태",
       readable AS "색인 가능", rows AS "추출 행 수", last_row AS "마지막 행"
FROM ac_xlsx_sheet WHERE readable=0 OR visibility<>'visible' OR rows=0
ORDER BY readable, doc_id, ordinal;
'@
    DBQ-Preset '이전 검색 색인의 누락·개정 불일치' '행이 나오면 이전 로컬 유사어 색인에 원본 연결이 없거나 개정이 맞지 않습니다. 현재 등록 파일을 확인하고 다시 분석하세요. 원본이 삭제됐다는 뜻은 아닙니다.' @('ac_search_row','ac_search_source') @'
SELECT r.source_id AS "자료 ID", min(r.name) AS "파일", count(*) AS "확인할 발췌 수",
       CASE WHEN s.id IS NULL THEN '색인 원본 없음' ELSE '개정 불일치' END AS "상태"
FROM ac_search_row r LEFT JOIN ac_search_source s ON s.id=r.source_id
WHERE s.id IS NULL OR r.sha<>s.sha
GROUP BY r.source_id, CASE WHEN s.id IS NULL THEN '색인 원본 없음' ELSE '개정 불일치' END
ORDER BY 3 DESC, 1;
'@
}
function DBQ-TableSql($Table,[long]$Offset){
    if(!$Table -or !$Table.readable -or [string]$Table.name -cnotmatch '^[a-z][a-z0-9_]+$' -or $Offset -lt 0){return ''}
    $keys=@(foreach($k in @($Table.order)){if([string]$k -cmatch '^[A-Za-z_][A-Za-z0-9_]*$'){'"'+$k+'"'}})
    ('SELECT * FROM "{0}"' -f $Table.name)+$(if($keys.Count){' ORDER BY '+($keys -join ', ')})+(' LIMIT 201 OFFSET {0};' -f $Offset)
}
function DBQ-InternalTableSql($Table){
    if(!$Table -or $Table.readable -or [string]$Table.name -cnotmatch '^[A-Za-z_][A-Za-z0-9_]{1,120}$'){return ''}
    "SELECT name AS `"테이블`", type AS `"유형`", '내부: 데이터 행 비공개' AS `"조회 범위`" FROM sqlite_schema WHERE type='table' AND name='"+$Table.name+"';"
}
function DBQ-UpdatePager($U){
    if(!$U){return}
    $match=$U.Table -and $U.Table.readable -and ($U.Query.Text -ceq (DBQ-TableSql $U.Table $U.Offset))
    $U.Prev.Enabled=[bool]($match -and !$U.Job -and $U.Offset -gt 0)
    $U.Next.Enabled=[bool]($match -and !$U.Job -and $U.More)
}
function DBQ-SetTableQuery($U,$Table){
    $U.Table=$Table;$U.Offset=0L;$U.More=$false
    $U.Hint.Text=if($Table){$Table.hint}else{''}
    if($Table -and $Table.readable){$U.Query.Text=DBQ-TableSql $Table 0}
    else{
        $U.Query.Text=DBQ-InternalTableSql $Table
        DBQ-ResetGrid $U
        $U.Status.Text='내부 테이블은 구조 정보만 표시해요. 원시 행은 공개하지 않습니다.'
    }
    DBQ-UpdatePager $U
}
function DBQ-ChooseTable($U,$Table){
    $U.PickerSync=$true
    try{
        $U.Picker.SelectedIndex=-1
        if($U.TablePreset){$U.Picker.Items.Remove($U.TablePreset);$U.TablePreset=$null}
        $sql=if($Table -and $Table.readable){DBQ-TableSql $Table 0}else{DBQ-InternalTableSql $Table}
        if($sql){
            $title=if($Table.readable){'전체 데이터 조회'}else{'테이블 정보 확인'}
            $U.TablePreset=[pscustomobject]@{Label=($title+' · '+$Table.name);Table=$Table;Hint=$Table.hint;Sql=$sql}
            $U.Picker.Items.Insert(0,$U.TablePreset)
            $U.Picker.SelectedIndex=0
        }
        $U.PresetLabel.Text=if($U.Picker.Items.Count){'추천 쿼리'}else{'추천 쿼리 없음'}
    }finally{$U.PickerSync=$false}
    DBQ-SetTableQuery $U $Table
}
function DBQ-FillCatalog($U,$Answer){
    $U.Picker.Items.Clear();$U.Tables.Items.Clear();$U.TablePreset=$null
    if($Answer.status -cne 'ok'){DBQ-Render $U $Answer;return}
    $ready=@{}
    foreach($table in @($Answer.tables)){
        if(!$table -or !$table.name){continue}
        if($table.readable){$ready[[string]$table.name]=$true}
        $table|Add-Member -NotePropertyName Display -NotePropertyValue ([string]$table.name+$(if(!$table.readable){'  (내부)'}))
        [void]$U.Tables.Items.Add($table)
    }
    foreach($preset in @(DBQ-Presets)){
        if(!@($preset.Requires|Where-Object {!$ready[$_]}).Count){[void]$U.Picker.Items.Add($preset)}
    }
    if($U.Picker.Items.Count){
        $U.PickerSync=$true
        try{$U.Picker.SelectedIndex=0;$U.Query.Text=$U.Picker.Items[0].Sql;$U.Hint.Text=$U.Picker.Items[0].Hint}
        finally{$U.PickerSync=$false}
    }
    $U.TablesLabel.Text='테이블 '+$U.Tables.Items.Count+'개'
    $U.PresetLabel.Text=if($U.Picker.Items.Count){'추천 쿼리'}else{'추천 쿼리 없음'}
    $U.Status.Text=if($ready.Count){'왼쪽에서 테이블을 고르거나 추천 점검을 선택하세요.'}else{'조회 가능한 자료 색인이 아직 없습니다. 기본 점검 쿼리로 생성 여부를 확인하세요.'}
    if($Answer.more){$U.Status.Text+=' · 목록은 처음 300개까지 표시합니다.'}
}
function DBQ-ProjectKey($Project){
    if($Project){[string]$Project.Id+'|'+[string]$Project.Path}else{''}
}
function DBQ-ResetGrid($U){
    $U.Result.Rows.Clear()
    $U.Result.Columns.Clear()
}
function DBQ-StopProcess($U){
    if(!$U.Job){return}
    $old=$U.Job;$U.Job=$null
    try{if(!$old.Process.HasExited){$old.Process.Kill()}}catch{}
    $old.Process.Dispose()
    $U.Execute.Enabled=[bool]$U.ProjectKey
    DBQ-UpdatePager $U
}
function DBQ-MatchProject($U){
    $current=DBQ-ProjectKey $script:managedProject
    if($current -cne $U.ProjectKey){
        DBQ-StopProcess $U
        DBQ-ResetGrid $U
        $U.ProjectKey=$current
        $U.Table=$null;$U.TablePreset=$null;$U.Offset=0L;$U.More=$false
        $U.Picker.Items.Clear();$U.Tables.Items.Clear();$U.Query.Clear();$U.Hint.Text=''
        $U.TablesLabel.Text='테이블';$U.PresetLabel.Text='추천 쿼리'
        $U.NeedsCatalog=[bool]$current
        DBQ-UpdatePager $U
        $U.Status.Text=if($current){'현재 공사: '+$script:managedProject.Name+' · 데이터베이스를 변경하지 않습니다.'}else{'홈에서 공사를 열어 주세요.'}
    }
    $U.Execute.Enabled=[bool]($current -and !$U.Job)
    [bool]$current
}
function DBQ-Render($U,$Answer){
    DBQ-ResetGrid $U
    if($Answer.status -cne 'ok'){
        $U.Status.Text=switch -Exact ($Answer.status){
            select_only {'SELECT로 시작하는 한 문장만 실행할 수 있습니다.'}
            not_allowed {'이 화면에 허용된 자료 테이블과 읽기 전용 함수만 사용할 수 있습니다.'}
            semantic_missing {'의미 색인 DB가 아직 없어요. 자료 탭에서 의미 검색을 켜고 분석한 뒤 구축 완료를 확인하세요.'}
            semantic_unavailable {'현재 공사의 의미 색인 DB를 확인하지 못했어요. 구축이 끝난 뒤 다시 조회하세요.'}
            no_db {'공사 데이터베이스가 아직 없습니다. 공사를 열거나 자료를 분석해 주세요.'}
            missing_table {'해당 테이블이 아직 없습니다. 자료 유형에 맞는 전처리를 먼저 해 주세요.'}
            timeout {'조회 시간이 초과됐습니다. WHERE 조건을 더 좁혀 주세요.'}
            busy {'지금 공사 DB가 사용 중입니다. 잠시 뒤 다시 시도해 주세요.'}
            too_many_columns {'표시할 열이 너무 많습니다. 필요한 열만 지정해 주세요.'}
            sql_error {'SQL 구문이나 테이블·열 이름을 확인해 주세요.'}
            default {'조회 결과를 읽지 못했습니다.'}
        }
        return
    }
    $cols=@($Answer.columns);$i=0
    foreach($col in $cols){
        $null=$U.Result.Columns.Add(('C'+$i),[string]$col)
        $U.Result.Columns[$i].Width=if($cols.Count -le 2){340}else{150}
        $U.Result.Columns[$i].SortMode=[Windows.Forms.DataGridViewColumnSortMode]::NotSortable
        $i++
    }
    foreach($row in $Answer.rows){
        $cells=New-Object 'object[]' $cols.Count
        for($i=0;$i -lt $cols.Count;$i++){$cells[$i]=if($null -eq $row[$i]){'NULL'}else{[string]$row[$i]}}
        $null=$U.Result.Rows.Add($cells)
    }
    $U.Status.Text=('결과 {0}행' -f $U.Result.Rows.Count)+$(if($Answer.more){' · 처음 200행만 표시'}else{''})+$(if($Answer.shortened){' · 긴 셀 또는 바이너리는 줄여 표시'}else{''})
}
function DBQ-Start([switch]$Catalog) {
    $u=$script:dbqUi
    if(!$u -or !(DBQ-MatchProject $u) -or $u.Job){return}
    DBQ-ResetGrid $u
    $q=[string]$u.Query.Text
    if($Catalog){$u.NeedsCatalog=$false}
    elseif($q -notmatch '^\s*SELECT\b'){DBQ-Render $u @{status='select_only'};return}
    $pageQuery=(-not $Catalog -and $u.Table -and $q -ceq (DBQ-TableSql $u.Table $u.Offset))
    $u.More=$false
    $p=$null
    try{
        $db=AD-ProjectDb $script:managedProject
        if(![IO.File]::Exists($db)){DBQ-Render $u @{status='no_db'};return}
        $exe=Find-ArtCraftExtractionPython $script:appDir
        if(!$exe){$u.Status.Text='앱의 로컬 Python 실행 도구가 없습니다.';return}
        $tool=Join-Path $script:appDir 'artcraft_db_query.py'
        if(![IO.File]::Exists($tool)){throw 'DB_QUERY_TOOL_MISSING'}
        $si=[Diagnostics.ProcessStartInfo]::new()
        $si.FileName=$exe.Path;$si.Arguments=$exe.Leading+'-I -X utf8 '+(Quote-ArtCraftExtractionArg $tool)+' '+(Quote-ArtCraftExtractionArg $db)
        $si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardInput=$true
        $si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true;$si.StandardOutputEncoding=[Text.Encoding]::UTF8
        $p=[Diagnostics.Process]::new();$p.StartInfo=$si
        if(!$p.Start()){throw 'DB_QUERY_PROCESS_FAILED'}
        $stdout=$p.StandardOutput.ReadToEndAsync();$stderr=$p.StandardError.ReadToEndAsync()
        $writer=[IO.StreamWriter]::new($p.StandardInput.BaseStream,[Text.UTF8Encoding]::new($false))
        $payload=if($Catalog){@{catalog=$true}}elseif($q.Trim() -ceq (DBQ-SemanticSql)){@{semantic=$true;project_id=[string]$script:managedProject.Id;sql=$q.Trim()}}else{@{sql=$q}}
        try{$writer.Write((ConvertTo-Json -InputObject $payload -Compress))}finally{$writer.Dispose()}
        $u.Job=[pscustomobject]@{Process=$p;Out=$stdout;Err=$stderr;Clock=[Diagnostics.Stopwatch]::StartNew();Catalog=[bool]$Catalog;PageQuery=$pageQuery;Query=$q}
        $u.Execute.Enabled=$false;DBQ-UpdatePager $u
        $u.Status.Text=if($Catalog){'현재 공사의 테이블 목록을 읽는 중…'}else{'읽기 전용으로 조회하는 중…'}
    }catch{
        if($p){try{if(!$p.HasExited){$p.Kill()}}catch{};$p.Dispose()}
        $u.Status.Text='현재 공사 데이터베이스를 열지 못했습니다.'
    }
}
function DBQ-Tick {
    $u=$script:dbqUi
    if(!$u -or !(DBQ-MatchProject $u)){return}
    if(!$u.Job){
        if($u.NeedsCatalog -and $tabs.SelectedTab -eq $u.Page){DBQ-Start -Catalog}
        return
    }
    $task=$u.Job
    if($task.Clock.Elapsed.TotalSeconds -gt 8){
        DBQ-StopProcess $u;DBQ-Render $u @{status='timeout'};return
    }
    if(!$task.Process.HasExited -or !$task.Out.IsCompleted -or !$task.Err.IsCompleted){return}
    try{
        if($task.Process.ExitCode -ne 0 -or $task.Out.IsFaulted -or !$task.Out.Result){throw 'QUERY_RESULT_MISSING'}
        $answer=ConvertFrom-Json -InputObject $task.Out.Result -ErrorAction Stop
        if($task.Catalog){DBQ-FillCatalog $u $answer}
        elseif($u.Query.Text -ceq $task.Query){
            DBQ-Render $u $answer
            if($task.PageQuery -and $answer.status -ceq 'ok'){
                $u.More=[bool]$answer.more
                if($u.Result.Rows.Count){$u.Status.Text='행 '+($u.Offset+1)+'–'+($u.Offset+$u.Result.Rows.Count)+$(if($answer.more){' · 다음 200행 있음'}else{' · 마지막 묶음'})+$(if($answer.shortened){' · 긴 셀 또는 바이너리는 미리보기로 표시'}else{''})}
            }
        }
    }catch{$u.Status.Text='조회 결과를 읽지 못했습니다.'}
    finally{DBQ-StopProcess $u}
}
function DBQ-Goto([int]$Direction){
    $u=$script:dbqUi
    if(!$u -or $u.Job -or !$u.Table -or $u.Query.Text -cne (DBQ-TableSql $u.Table $u.Offset)){return}
    if(($Direction -eq 1 -and !$u.More) -or ($Direction -eq -1 -and $u.Offset -le 0) -or $Direction -notin -1,1){return}
    $u.Offset+=200L*$Direction
    $u.Query.Text=DBQ-TableSql $u.Table $u.Offset
    DBQ-Start
}
function DBQ-Show {
    if(!(Test-ArtCraftProjectAccess)){return}
    if(!$script:dbqUi){
        $page=[Windows.Forms.TabPage]::new('데이터베이스');$page.Name='ArtCraftDatabasePage'
        $shell=[Windows.Forms.TableLayoutPanel]::new();$shell.Dock='Fill';$shell.Padding=[Windows.Forms.Padding]::new(12)
        $shell.ColumnCount=2;$shell.RowCount=1
        [void]$shell.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',29))
        [void]$shell.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',71))
        $left=[Windows.Forms.TableLayoutPanel]::new();$left.Dock='Fill';$left.ColumnCount=1;$left.RowCount=3
        foreach($h in 29,-1,35){[void]$left.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
        $tableTitle=Make-Label '테이블';$tableTitle.Dock='Fill'
        $tables=[Windows.Forms.ListBox]::new();$tables.Name='ArtCraftDatabaseTableList';$tables.Dock='Fill'
        $tables.DisplayMember='Display';$tables.HorizontalScrollbar=$true;$tables.IntegralHeight=$false
        $tables.AccessibleDescription='현재 공사의 테이블입니다. 내부 테이블의 원시 행은 표시하지 않습니다.'
        $refresh=[Windows.Forms.Button]::new();$refresh.Text='테이블 새로고침';$refresh.Dock='Fill'
        $left.Controls.Add($tableTitle,0,0);$left.Controls.Add($tables,0,1);$left.Controls.Add($refresh,0,2)
        $layout=[Windows.Forms.TableLayoutPanel]::new();$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=6
        foreach($h in 35,70,105,34,42,-1){[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
        $bar=[Windows.Forms.TableLayoutPanel]::new();$bar.Dock='Fill';$bar.ColumnCount=2
        [void]$bar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',100))
        [void]$bar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
        $label=Make-Label '추천 쿼리';$label.Dock='Fill'
        $pick=[Windows.Forms.ComboBox]::new();$pick.Name='ArtCraftDatabasePreset';$pick.Dock='Fill';$pick.DropDownStyle='DropDownList';$pick.DisplayMember='Label'
        $bar.Controls.Add($label,0,0);$bar.Controls.Add($pick,1,0)
        $hint=[Windows.Forms.TextBox]::new();$hint.Name='ArtCraftDatabaseQueryExplanation';$hint.Dock='Fill';$hint.ReadOnly=$true;$hint.Multiline=$true;$hint.ScrollBars='Vertical'
        $hint.AccessibleName='데이터와 점검 결과 설명'
        $editor=[Windows.Forms.TextBox]::new();$editor.Name='ArtCraftDatabaseQuery';$editor.AccessibleName='읽기 전용 SELECT 쿼리'
        $editor.Dock='Fill';$editor.Multiline=$true;$editor.ScrollBars='Both';$editor.WordWrap=$false;$editor.MaxLength=12000
        $actions=[Windows.Forms.FlowLayoutPanel]::new();$actions.Dock='Fill';$actions.AutoScroll=$true;$actions.WrapContents=$false
        $execute=Add-Button $actions '조회 (Ctrl+Enter)';$execute.Name='ArtCraftDatabaseExecute'
        $prev=Add-Button $actions '이전 200행';$prev.Name='ArtCraftDatabasePrev';$prev.Enabled=$false
        $next=Add-Button $actions '다음 200행';$next.Name='ArtCraftDatabaseNext';$next.Enabled=$false
        $status=Make-Label '';$status.Name='ArtCraftDatabaseStatus';$status.Dock='Fill';$status.AutoEllipsis=$true
        $result=[Windows.Forms.DataGridView]::new();$result.Name='ArtCraftDatabaseResult';$result.Dock='Fill'
        $result.ReadOnly=$true;$result.AllowUserToAddRows=$false;$result.AllowUserToDeleteRows=$false
        $result.RowHeadersVisible=$false;$result.AutoGenerateColumns=$false;$result.ClipboardCopyMode='EnableAlwaysIncludeHeaderText'
        $layout.Controls.Add($bar,0,0);$layout.Controls.Add($hint,0,1);$layout.Controls.Add($editor,0,2)
        $layout.Controls.Add($status,0,3);$layout.Controls.Add($actions,0,4);$layout.Controls.Add($result,0,5)
        $shell.Controls.Add($left,0,0);$shell.Controls.Add($layout,1,0);$page.Controls.Add($shell)
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=150;$timer.Add_Tick({DBQ-Tick})
        $script:dbqUi=[pscustomobject]@{Page=$page;Picker=$pick;PresetLabel=$label;Tables=$tables;TablesLabel=$tableTitle;Table=$null;TablePreset=$null;PickerSync=$false;Offset=0L;More=$false;NeedsCatalog=$true;Hint=$hint;Query=$editor;Status=$status;Result=$result;Execute=$execute;Prev=$prev;Next=$next;Timer=$timer;Job=$null;ProjectKey=$null}
        $pick.Add_SelectedIndexChanged({
            param($sender,$eventArgs)
            $u=$script:dbqUi
            if(!$u -or $u.PickerSync -or !$sender.SelectedItem){return}
            DBQ-StopProcess $u;DBQ-ResetGrid $u
            if($sender.SelectedItem.Table){
                DBQ-SetTableQuery $u $sender.SelectedItem.Table
                DBQ-Start
                return
            }
            $u.Table=$null;$u.Offset=0L;$u.More=$false
            $u.Query.Text=$sender.SelectedItem.Sql;$u.Hint.Text=$sender.SelectedItem.Hint
            $u.Status.Text='설명을 읽고 조회를 누르세요. 이 결과는 DB를 변경하지 않습니다.'
            DBQ-UpdatePager $u
        })
        $tables.Add_SelectedIndexChanged({
            param($sender,$e)
            if(!$sender.SelectedItem){return}
            $u=$script:dbqUi;DBQ-StopProcess $u
            DBQ-ChooseTable $u $sender.SelectedItem
            if($u.Query.Text){DBQ-Start}
        })
        $refresh.Add_Click({$u=$script:dbqUi;DBQ-StopProcess $u;$u.Table=$null;$u.Offset=0L;$u.More=$false;$u.Query.Clear();$u.Hint.Text='';DBQ-Start -Catalog})
        $execute.Add_Click({DBQ-Start})
        $prev.Add_Click({DBQ-Goto -1});$next.Add_Click({DBQ-Goto 1})
        $editor.Add_TextChanged({DBQ-UpdatePager $script:dbqUi})
        $editor.Add_KeyDown({param($sender,$e);if($e.Control -and $e.KeyCode -eq [Windows.Forms.Keys]::Enter){$e.SuppressKeyPress=$true;DBQ-Start}})
        $page.Add_Disposed({
            $u=$script:dbqUi
            if($u){$u.Timer.Stop();$u.Timer.Dispose();DBQ-StopProcess $u}
            $script:dbqUi=$null
        })
        $tabs.TabPages.Add($page);$timer.Start()
    }
    $tabs.SelectedTab=$script:dbqUi.Page
    if((DBQ-MatchProject $script:dbqUi) -and !$script:dbqUi.Job){DBQ-Start -Catalog}
    MR-SyncRibbon
}
