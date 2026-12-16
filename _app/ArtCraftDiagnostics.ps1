#Requires -Version 5.1
# This file accepts only structured diagnostic values. Never record exception text, input, response, or paths.
function Get-ArtCraftDiagnosticPath {
    $app=[IO.Path]::GetFullPath($PSScriptRoot)
    $program=if([IO.File]::Exists((Join-Path $app 'packaged-layout-v1'))){[IO.Path]::GetDirectoryName($app)}else{$app}
    Join-Path (Join-Path $program '로그') 'artcraft.log'
}


# Detailed collection has no access to project names, paths or payloads. Use the structured fields only.
function Get-ArtCraftDetailedDiagnosticDirectory {
    $p=Get-ArtCraftDiagnosticPath
    if($p){Join-Path (Split-Path -Parent $p) 'Detailed'}
}
function Test-ArtCraftDetailedDiagnosticEnabled {
    [AppDomain]::CurrentDomain.GetData('ArtCraft.Details.Enabled.v1') -eq $true
}
function Set-ArtCraftDetailedDiagnosticState([bool]$Enabled,[string]$BuildFile=''){
    $domain=[AppDomain]::CurrentDomain
    $was=Test-ArtCraftDetailedDiagnosticEnabled
    if(!$domain.GetData('ArtCraft.Details.Session.v1')){
        $domain.SetData('ArtCraft.Details.Session.v1',[guid]::NewGuid().ToString('N').Substring(0,12))
    }
    if($BuildFile){
        try{
            $hash=(Get-FileHash -LiteralPath $BuildFile -Algorithm SHA256 -ErrorAction Stop).Hash
            if($hash -cmatch '^[A-F0-9]{64}$'){$domain.SetData('ArtCraft.Details.Build.v1',$hash)}
        }catch{}
    }
    $domain.SetData('ArtCraft.Details.Enabled.v1',$Enabled)
    if($Enabled -and !$was){
        $build=[string]$domain.GetData('ArtCraft.Details.Build.v1')
        if($build){Write-ArtCraftDetailedDiagnostic -Area App -Event detail_build -Code $build}
        Write-ArtCraftDetailedDiagnostic -Area App -Event detail_enabled
    }
}
function ADG-PlainPath([string]$Path){
    $p=[IO.Path]::GetFullPath($Path)
    if($p.StartsWith('\\')){return $false}
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($p))).DriveType -eq [IO.DriveType]::Network){return $false}
    while($p){
        try{$attrs=[IO.File]::GetAttributes($p)}
        catch [IO.FileNotFoundException]{$attrs=$null}
        catch [IO.DirectoryNotFoundException]{$attrs=$null}
        if($null -ne $attrs -and ($attrs -band [IO.FileAttributes]::ReparsePoint)){return $false}
        $q=[IO.Path]::GetDirectoryName($p)
        if(!$q -or $q -ceq $p){break}
        $p=$q
    }
    $true
}
# One current and one previous file per stream; all writes stay local to the install.
function ADG-AppendBounded([string]$Path,[string]$LineText,[int]$Limit,[switch]$Detailed){
    if(!$Path -or !(ADG-PlainPath $Path)){return}
    $parent=[IO.Path]::GetDirectoryName($Path)
    $old=$Path+'.1'
    $utf=[Text.UTF8Encoding]::new($false)
    $nbytes=$utf.GetByteCount($LineText)
    if($nbytes -gt $Limit){return}
    $lock=[Threading.Mutex]::new($false,'Local\ArtCraftDetailedLogsV1')
    $held=$false
    try{
        try{$held=$lock.WaitOne(60)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(!$held -or ($Detailed -and !(Test-ArtCraftDetailedDiagnosticEnabled)) -or
            !(ADG-PlainPath $Path) -or !(ADG-PlainPath $old)){return}
        [void][IO.Directory]::CreateDirectory($parent)
        if([IO.File]::Exists($Path) -and (([IO.FileInfo]::new($Path)).Length+$nbytes -gt $Limit)){
            if([IO.File]::Exists($old)){[IO.File]::Replace($Path,$old,$null)}
            else{[IO.File]::Move($Path,$old)}
        }
        [IO.File]::AppendAllText($Path,$LineText,$utf)
    }finally{if($held){$lock.ReleaseMutex()};$lock.Dispose()}
}
function ADG-Category([string]$Area){
    switch -CaseSensitive ($Area){
        'App' {'app'}
        'Intake' {'intake'}
        'Extract' {'preprocess'}
        {$_ -cin 'Api','Account'} {'ai'}
        {$_ -cin 'Evidence','SQLite'} {'evidence'}
        {$_ -cin 'Cad','Pdf','Law','Tools'} {'tools'}
    }
}
function Write-ArtCraftDetailedDiagnostic {
    param([string]$Area,[string]$Event,[string]$Id='-',[int]$ElapsedMs=-1,[string]$Code='-',
        [int]$Number=-1,[int]$Total=-1,[int]$Line=-1,[int]$Round=-1,[int]$OutputLimit=-1,[int]$OutputTokens=-1,
        [string]$Module='',[string]$Inner='',[string]$ParentId='')
    if(!(Test-ArtCraftDetailedDiagnosticEnabled)){return}
    try{
        $category=ADG-Category $Area
        if(!$category -or $Event -cnotmatch '^[a-z][a-z0-9_.-]{0,39}$' -or
            $Id -cnotmatch '^(?:-|[a-f0-9]{12})$' -or $Code -cnotmatch '^(?:-|[A-Z0-9][A-Z0-9_.-]{0,63})$'){return}
        $session=[string][AppDomain]::CurrentDomain.GetData('ArtCraft.Details.Session.v1')
        if($session -cnotmatch '^[a-f0-9]{12}$'){return}
        $rec=[ordered]@{ts=[DateTimeOffset]::UtcNow.ToString('o');session=$session;area=$Area;event=$Event;id=$Id}
        if($Code -ne '-'){$rec.code=$Code}
        if($ParentId -cmatch '^[a-f0-9]{12}$'){$rec.parent_id=$ParentId}
        if($Module -cmatch '^(?:ArtCraft[A-Za-z0-9]{1,38}|CadAsk|ChatGptPlan|Evidence|Config)\.ps1$'){$rec.module=$Module}
        if($Inner -cin @('TIMEOUTEXCEPTION','IOEXCEPTION','FILENOTFOUNDEXCEPTION','UNAUTHORIZEDACCESSEXCEPTION','INVALIDOPERATIONEXCEPTION','WEBEXCEPTION','FORMATEXCEPTION','ARGUMENTEXCEPTION','RUNTIMEEXCEPTION','METHODINVOCATIONEXCEPTION','DIRECTORYNOTFOUNDEXCEPTION','NOTSUPPORTEDEXCEPTION','SYSTEMEXCEPTION','TASKCANCELEDEXCEPTION','PROCESSFAILED','JSONREADEREXCEPTION','JSONSERIALIZATIONEXCEPTION','EXCEPTION')){$rec.inner=$Inner}
        $nums=[ordered]@{elapsed_ms=$ElapsedMs;count=$Number;total=$Total;line=$Line;round=$Round;output_limit=$OutputLimit;output_tokens=$OutputTokens}
        foreach($key in $nums.Keys){$value=$nums[$key];if($value -ge 0 -and $value -le 10000000){$rec[$key]=$value}}
        $root=Get-ArtCraftDetailedDiagnosticDirectory
        if(!$root){return}
        $lineText=(ConvertTo-Json -InputObject $rec -Compress)+[Environment]::NewLine
        ADG-AppendBounded (Join-Path $root ($category+'.jsonl')) $lineText 512KB -Detailed
    }catch{} # Never fail user work when logging is unavailable.
}

function Write-ArtCraftDiagnostic {
    param([string]$Area,[string]$Event,[string]$Id='-',[int]$ElapsedMs=-1,
          [string]$Code='-',[int]$Number=-1,[int]$Total=-1,[int]$Line=-1,[int]$Round=-1,[int]$OutputLimit=-1,[int]$OutputTokens=-1,
          [string]$Module='',[string]$Inner='',[string]$ParentId='')
    try{
        if($Area -cnotmatch '^[A-Z][A-Za-z0-9]{0,23}$' -or $Event -cnotmatch '^[a-z][a-z0-9_.-]{0,39}$' -or
           $Id -cnotmatch '^(?:-|[a-f0-9]{12})$' -or $Code -cnotmatch '^(?:-|[A-Z0-9][A-Z0-9_.-]{0,63})$'){return}
        Write-ArtCraftDetailedDiagnostic $Area $Event $Id $ElapsedMs $Code $Number $Total $Line $Round $OutputLimit $OutputTokens $Module $Inner $ParentId
        if(!$script:artCraftDiagnosticLines){$script:artCraftDiagnosticLines=[Collections.Generic.Queue[string]]::new()}
        $parts=@([DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm:ss.fff zzz'),"area=$Area","event=$Event","id=$Id")
        if($ElapsedMs -ge 0){$parts+="elapsed_ms=$ElapsedMs"}
        if($Code -ne '-'){$parts+="code=$Code"}
        if($Number -ge 0){$parts+="count=$Number"}
        if($Total -ge 0){$parts+="total=$Total"}
        if($Line -ge 1){$parts+="line=$Line"}
        if($Round -ge 1){$parts+="round=$Round"}
        if($OutputLimit -ge 1){$parts+="output_limit=$OutputLimit"}
        if($OutputTokens -ge 0){$parts+="output_tokens=$OutputTokens"}
        $msg=$parts -join ' '
        $script:artCraftDiagnosticLines.Enqueue($msg)
        while($script:artCraftDiagnosticLines.Count -gt 500){[void]$script:artCraftDiagnosticLines.Dequeue()}
        ADG-AppendBounded (Get-ArtCraftDiagnosticPath) ($msg+[Environment]::NewLine) 1MB
    }catch{} # Diagnostics must not turn a successful operation into a failure.
}

function Get-ArtCraftDiagnosticErrorCode($Record,[string]$Message=''){
    if(!$Message -and $Record){$Message=[string]$Record.Exception.Message}
    if($Message -match '(?:OpenAI|모델 목록) HTTP ([1-5][0-9]{2})\b'){return 'HTTP_'+$Matches[1]}
    if($Message -cmatch '\b(CHATGPT_(?:LOGIN_CANCELLED|LOGIN_DENIED|LOGIN_TIMEOUT|PLAN_NOT_CONNECTED|PLAN_NOT_ALLOWED|PLAN_LIMIT|RECONNECT_REQUIRED|LOCAL_LOGOUT_ONLY|STREAM_INTERRUPTED|RESPONSE_INCOMPLETE|TOOL_BUDGET|TOOL_PACKET_INVALID|ID_EXPIRED|ID_NOT_YET_VALID|ID_TIME_ORDER|ID_AUDIENCE_INVALID|ID_NONCE_INVALID|ID_ISSUER_INVALID|ID_SIGNATURE_INVALID|ID_CRYPTO_UNAVAILABLE|ID_TOKEN_INVALID))\b'){return $Matches[1]}
    if($Record -and $Record.Exception){
        $t=$Record.Exception.GetType().Name
        if($t -in 'TimeoutException','IOException','FileNotFoundException','UnauthorizedAccessException','InvalidOperationException','WebException','FormatException','ArgumentException','RuntimeException','MethodInvocationException'){return $t.ToUpperInvariant()}
    }
    'UNCLASSIFIED'
}

function Write-ArtCraftDiagnosticFailure([string]$Area,[string]$Event,[string]$Id,$Record,[string]$Message='',[int]$ElapsedMs=-1,[string]$ParentId=''){
    $line=-1;$module='';$inner=''
    try{
        $name=[IO.Path]::GetFileName([string]$Record.InvocationInfo.ScriptName)
        if($name -cmatch '^(?:ArtCraft[A-Za-z0-9]{1,38}|CadAsk|ChatGptPlan|Evidence|Config)\.ps1$'){
            $module=$name;$line=[int]$Record.InvocationInfo.ScriptLineNumber
        }
        if((Test-ArtCraftDetailedDiagnosticEnabled) -and $Record.Exception){
            $inner=$Record.Exception.GetBaseException().GetType().Name.ToUpperInvariant()
        }
    }catch{}
    $code=if(Get-Command ARA-ErrorCode -ErrorAction SilentlyContinue){ARA-ErrorCode $Record $Message}
    if(!$code){$code=Get-ArtCraftDiagnosticErrorCode $Record $Message}
    Write-ArtCraftDiagnostic $Area $Event $Id $ElapsedMs $code -Line $line -Module $module -Inner $inner -ParentId $ParentId
}

# Read only the format emitted by this diagnostic writer, not arbitrary disk text
# or developer AI capture payloads (which are stored separately).
function ADG-SafeRecentLine([string]$Line){
    if($Line.Length -gt 600 -or $Line -cnotmatch '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} [+-]\d{2}:\d{2} area=[A-Z][A-Za-z0-9]{0,23} event=[a-z][a-z0-9_.-]{0,39} id=(?:-|[a-f0-9]{12})(?: (?:elapsed_ms|count|total|line|round|output_limit|output_tokens)=[0-9]{1,10}| code=[A-Z0-9][A-Z0-9_.-]{0,63})*$'){return}
    if($Line -match '(?:\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\bAIza[A-Z0-9_-]{30,}|\bsk-[A-Z0-9_-]{12,}|\beyJ[A-Z0-9_-]+\.[A-Z0-9_-]+\.[A-Z0-9_-]+)'){return}
    $Line
}
function Read-ArtCraftDiagnosticText {
    $nl=[Environment]::NewLine
    $header="공사자료 AI 검토 도우미 진단 로그 · Windows PowerShell "+$PSVersionTable.PSVersion+" · Windows "+[Environment]::OSVersion.Version+
        $nl+"질문·답변·원문·인증정보·파일 경로는 기록하지 않습니다. 시간은 이 PC 기준입니다."+$nl+$nl
    $header+='저장 위치: 실행.cmd 옆 로그 폴더'+$nl
    $header+='상세 로깅: '+$(if(Test-ArtCraftDetailedDiagnosticEnabled){'켜짐'}else{'꺼짐'})+' · 상세 기록은 ZIP으로 내보낼 수 있습니다.'+$nl+$nl
    $path=Get-ArtCraftDiagnosticPath
    try{
        if($path -and (ADG-PlainPath $path) -and [IO.File]::Exists($path) -and ([IO.FileInfo]::new($path)).Length -le 1MB){
            $lines=@(Get-Content -LiteralPath $path -Tail 100 -Encoding UTF8 -ErrorAction Stop | ForEach-Object {ADG-SafeRecentLine $_})
            if($lines.Count){return $header+($lines -join $nl)}
        }
    }catch{}
    if($script:artCraftDiagnosticLines -and $script:artCraftDiagnosticLines.Count){
        $lines=@($script:artCraftDiagnosticLines.ToArray() | Select-Object -Last 100 | ForEach-Object {ADG-SafeRecentLine $_})
        if($lines.Count){return $header+'현재 실행의 메모리 기록입니다.'+$nl+($lines -join $nl)}
    }
    $header+'표시할 진단 기록이 없습니다.'
}
function ADG-SaveDetailedSetting([bool]$Enabled){
    Invoke-ArtCraftApiVaultLock $script:appDir {
        $disk=Read-CadAskConfig -AppDir $script:appDir
        $disk.DetailedDiagnostics=$Enabled
        Save-CadAskConfig -AppDir $script:appDir -Config $disk
    }
    $script:appConfig.DetailedDiagnostics=$Enabled
    Set-ArtCraftDetailedDiagnosticState $Enabled
}
function ADG-UpdateCaptureLabel($Controls){
    if(AICAP-Active (AICAP-State)){
        $Controls.Detail.Text='상세 로깅 사용 · AI 캡처 켜짐'
        $Controls.Capture.Text='개발용 AI 캡처가 켜져 있습니다. 다시 휠클릭하면 중지됩니다. 일반 로그와 진단 ZIP에는 포함되지 않습니다.'
    }else{
        $Controls.Detail.Text='상세 로깅 사용'
        $Controls.Capture.Text='개발자용: 상세 로깅을 휠클릭하면 별도 AI 요청·응답 캡처를 설정합니다. 테스트 자료에만 사용하세요.'
    }
}
function Show-ArtCraftDiagnostics($Owner){
    if(!$Owner -or $Owner.IsDisposed){return}
    foreach($owned in $Owner.OwnedForms){
        if(!$owned.IsDisposed -and $owned.Name -ceq 'ArtCraftDiagnostics'){if($owned.WindowState -eq 'Minimized'){$owned.WindowState='Normal'};$owned.BringToFront();$owned.Activate();return}
    }
    $dlg=[Windows.Forms.Form]::new();$dlg.Name='ArtCraftDiagnostics';$dlg.Text='공사자료 AI 검토 도우미 · 진단 로그'
    $dlg.StartPosition='CenterParent';$dlg.Size=[Drawing.Size]::new(870,560);$dlg.MinimumSize=[Drawing.Size]::new(500,365)
    $dlg.Font=$Owner.Font
    $grid=[Windows.Forms.TableLayoutPanel]::new()
    $grid.Dock='Fill';$grid.Padding=[Windows.Forms.Padding]::new(8);$grid.ColumnCount=1;$grid.RowCount=5
    [void]$grid.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    for($i=0;$i -lt 4;$i++){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize))}
    [void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $dlg.Controls.Add($grid)
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Fill';$bar.AutoSize=$true;$bar.AutoSizeMode='GrowAndShrink';$bar.WrapContents=$true
    $grid.Controls.Add($bar,0,0)
    $detail=[Windows.Forms.CheckBox]::new();$detail.Name='ArtCraftDetailedDiagnostics';$detail.AutoSize=$true
    $detail.Margin=[Windows.Forms.Padding]::new(3,8,9,4)
    $detail.AccessibleDescription='일반 상세 로깅을 설정합니다. 휠클릭은 별도의 개발용 AI 캡처 안내를 엽니다.'
    $detail.Checked=[bool]$script:appConfig.DetailedDiagnostics;$bar.Controls.Add($detail)
    $copy=[Windows.Forms.Button]::new();$copy.AutoSize=$true;$copy.Text='최근 로그 복사';$bar.Controls.Add($copy)
    Add-ArtCraftDiagnosticExportButton $bar $dlg
    $help=[Windows.Forms.Button]::new();$help.Name='ArtCraftDiagnosticsGuide';$help.AutoSize=$true;$help.Text='로그 사용방법'
    $bar.Controls.Add($help)
    $guide=[Windows.Forms.Label]::new();$guide.AutoSize=$true;$guide.Dock='Fill'
    $guide.Text='오류를 재현하기 전에 상세 로깅을 켜고, 재현한 뒤 진단 ZIP을 저장하세요.'
    $grid.Controls.Add($guide,0,1)
    $capture=[Windows.Forms.Label]::new();$capture.AutoSize=$true;$capture.Dock='Fill'
    $grid.Controls.Add($capture,0,2)
    $status=[Windows.Forms.Label]::new();$status.Name='ArtCraftDiagnosticStatus';$status.AutoSize=$true;$status.Dock='Fill'
    $grid.Controls.Add($status,0,3)
    $recent=[Windows.Forms.GroupBox]::new();$recent.Name='ArtCraftDiagnosticsRecent';$recent.Text='최근 진단 로그 (최대 100줄)';$recent.Dock='Fill'
    $recent.Padding=[Windows.Forms.Padding]::new(8,6,8,8)
    $grid.Controls.Add($recent,0,4)
    $body=[Windows.Forms.TextBox]::new();$body.Name='ArtCraftDiagnosticsText';$body.AccessibleName='최근 진단 로그'
    $body.Multiline=$true;$body.ReadOnly=$true;$body.WordWrap=$false;$body.ScrollBars='Both';$body.Dock='Fill'
    $body.Text=Read-ArtCraftDiagnosticText;$recent.Controls.Add($body)
    $clock=[Windows.Forms.Timer]::new();$clock.Interval=1000
    $dlg.Tag=[pscustomobject]@{Body=$body;Timer=$clock;Detail=$detail;Capture=$capture;Status=$status};$clock.Tag=$dlg
    ADG-UpdateCaptureLabel $dlg.Tag
    $grid.Add_SizeChanged({param($sender,$evt)
        $size=[Drawing.Size]::new([Math]::Max(100,$sender.ClientSize.Width-24),0)
        foreach($ctl in $sender.Controls){if($ctl -is [Windows.Forms.Label] -and $ctl.MaximumSize -ne $size){$ctl.MaximumSize=$size}}
    })
    $detail.Add_CheckedChanged({param($sender,$evt)
        if($sender.Tag -ceq 'rollback'){return}
        $u=$sender.FindForm().Tag
        $next=[bool]$sender.Checked;$before=[bool]$script:appConfig.DetailedDiagnostics
        try{
            ADG-SaveDetailedSetting $next
            $u.Status.Text=if($next){'상세 로깅을 켰어요. 지금부터 발생한 단계와 오류를 기록합니다.'}else{'상세 로깅을 껐어요. 이미 수집한 기록은 진단 ZIP으로 저장할 수 있습니다.'}
        }catch{
            $sender.Tag='rollback'
            try{$sender.Checked=$before}finally{$sender.Tag=$null}
            $u.Status.Text='상세 로깅 설정을 저장하지 못했어요. 기존 설정을 유지합니다.'
        }
    })
    $detail.Add_MouseUp({param($sender,$evt)
        if($evt.Button -ne [Windows.Forms.MouseButtons]::Middle){return}
        $form=$sender.FindForm()
        $form.Tag.Status.Text=AICAP-Toggle $form
        ADG-UpdateCaptureLabel $form.Tag
    })
    $copy.Add_Click({param($sender,$evt)
        $u=$sender.FindForm().Tag
        try{[Windows.Forms.Clipboard]::SetText($u.Body.Text);$u.Status.Text='최근 진단 로그를 복사했어요.'}
        catch{$u.Status.Text='복사하지 못했어요. 로그에서 직접 선택해 복사하세요.'}
    })
    $help.Add_Click({param($sender,$evt)
        $dialog=$sender.FindForm();$main=$dialog.Owner
        $dialog.Close()
        if($main -and !$main.IsDisposed){$main.Activate();IA-Show 'About' -Heading 'AI에게 프로그램 수정 맡기기'}
    })
    $clock.Add_Tick({param($sender,$evt)
        $panel=$sender.Tag
        if(!$panel -or $panel.IsDisposed){$sender.Stop();return}
        $u=$panel.Tag;$body=$u.Body
        ADG-UpdateCaptureLabel $u
        try{$updated=Read-ArtCraftDiagnosticText}catch{
            $updated='진단 로그를 읽지 못했어요. 분석은 계속됩니다. 이 창을 닫고 다시 열어보세요.'
        }
        if($body.Text -cne $updated){
            $start=$body.SelectionStart;$len=$body.SelectionLength
            $bottom=(!$body.Focused -or ($start+$len -ge $body.TextLength -and !$len))
            $body.Text=$updated
            if($bottom){$body.SelectionStart=$body.TextLength;$body.ScrollToCaret()}
            else{$body.Select([Math]::Min($start,$body.TextLength),[Math]::Min($len,[Math]::Max(0,$body.TextLength-$start)))}
        }
    })
    $dlg.Add_FormClosed({param($sender,$evt);$sender.Tag.Timer.Stop();$sender.Tag.Timer.Tag=$null;$sender.Tag.Timer.Dispose()})
    $dlg.Show($Owner)
    $body.SelectionStart=$body.TextLength;$body.ScrollToCaret()
    $clock.Start()
}
