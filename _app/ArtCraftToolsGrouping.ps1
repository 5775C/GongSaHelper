#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'ArtCraftPdfSettingsStatus.ps1')
# Reflow only the Tools page. Existing control instances and saving handlers are retained.
function MRG-Cell($Label,$Field,[string]$Caption,$Button=$null,[string]$Hint=''){
    if(!$Label){$Label=[Windows.Forms.Label]::new()}
    $Label.AutoSize=$false;$Label.Text=$Caption
    $Label.TextAlign='TopLeft'
    $Field.AccessibleName=$Caption
    if($Button){
        $Button.AccessibleName=$Button.Text
        if($Button.Name -notin 'ArtCraftPdfTestView','ArtCraftPdfTestExtract','ArtCraftPdfTestCadCli','ArtCraftCadViewerReconnect','ArtCraftBindDrawing','ArtCraftSemanticPackRetry'){$Button.Text='찾아보기…'};$Button.AutoSize=$false
    }
    [pscustomobject]@{Label=$Label;Field=$Field;Button=$Button;Hint=$Hint}
}
function MRG-Group($Surface,[string]$Name,[string]$Title,$Cells,[string]$Note='',[hashtable]$OfficialLinks=$null){
    $box=[Windows.Forms.GroupBox]::new()
    $box.Name=$Name;$box.Text=$Title
    $box.ForeColor=[Drawing.Color]::FromArgb(32,61,92)
    $box.AccessibleName=$Title
    $Surface.Controls.Add($box)
    $ordered=@($Cells)
    foreach($cell in $ordered){
        $box.Controls.Add($cell.Label);$box.Controls.Add($cell.Field)
        if($cell.Button){$box.Controls.Add($cell.Button)}
    }
    $foot=$null
    if($Note){
        if($OfficialLinks){
            $foot=[Windows.Forms.LinkLabel]::new();$foot.Text=$Note;$foot.Links.Clear()
            foreach($label in ($OfficialLinks.Keys|Sort-Object {$Note.IndexOf($_,[StringComparison]::Ordinal)})){
                $start=$Note.IndexOf($label,[StringComparison]::Ordinal)
                if($start -ge 0){[void]$foot.Links.Add($start,$label.Length,$OfficialLinks[$label])}
            }
            $foot.Add_LinkClicked({param($sender,$e)
                $url=[string]$e.Link.LinkData
                if($url -ceq 'https://www.sumatrapdfreader.org/download-free-pdf-viewer'){
                    try{Start-Process -FilePath $url -ErrorAction Stop}catch{}
                }
            })
        }else{$foot=[Windows.Forms.Label]::new();$foot.Text=$Note}
        $foot.ForeColor=[Drawing.Color]::FromArgb(77,91,112)
        $box.Controls.Add($foot)
    }
    [pscustomobject]@{Box=$box;Cells=$ordered;Foot=$foot}
}
function MRG-TextHeight($Label,[int]$Width){
    $flags=[Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::NoPrefix
    $m=[Windows.Forms.TextRenderer]::MeasureText($Label.Text,$Label.Font,[Drawing.Size]::new([Math]::Max(1,$Width),1024),$flags)
    [Math]::Max($Label.Font.Height+3,$m.Height+2)
}
function MRG-Reflow($Stack){
    if(!$Stack.Tag -or $Stack.Tag.Busy -or $Stack.ClientSize.Width -lt 240){return}
    $u=$Stack.Tag
    $u.Busy=$true
    $Stack.SuspendLayout()
    try{
        $scale=[Math]::Max(1.0,$Stack.Font.GetHeight()/13.0)
        $pad=[int](12*$scale);$gap=[int](16*$scale);$small=[int](6*$scale)
        $labelGap=[int](2*$scale);$rowGap=[int](9*$scale)
        $w=[Math]::Max(200,($Stack.ClientSize.Width-$Stack.Padding.Horizontal-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth-3))
        $ui=$u.Surface
        $ui.SuspendLayout()
        try{
            $ui.Width=$w
            $cols=if($w -ge (640*$scale)){2}else{1}
            $groupNames=@('Common','Pdf','Cad')
            $top=0
            foreach($name in $groupNames){
                if($name -eq 'Pdf'){
                    $hh=MRG-TextHeight $u.ExtensionTitle $w
                    $u.ExtensionTitle.SetBounds(0,$top,$w,$hh)
                    $top+=$hh+$small
                }
                $g=$u.$name
                $groupCols=if($name -eq 'Common'){1}else{$cols}
                $g.Box.SuspendLayout()
                try{
                    $cellW=[int][Math]::Floor(($w-2*$pad-($groupCols-1)*$gap)/$groupCols)
                    $rowTop=[int](21*$scale)
                    for($i=0;$i -lt $g.Cells.Count;$i+=$groupCols){
                        $n=[Math]::Min($groupCols,($g.Cells.Count-$i))
                        $lh=0;$fh=0
                        for($j=0;$j -lt $n;$j++){
                            $cell=$g.Cells[$i+$j]
                            $lh=[Math]::Max($lh,(MRG-TextHeight $cell.Label $cellW))
                            $fh=[Math]::Max($fh,[Math]::Max([int](24*$scale),$cell.Field.PreferredHeight))
                            if($cell.Button){$fh=[Math]::Max($fh,$cell.Button.GetPreferredSize([Drawing.Size]::Empty).Height)}
                        }
                        for($j=0;$j -lt $n;$j++){
                            $cell=$g.Cells[$i+$j]
                            $x=$pad+$j*($cellW+$gap)
                            $fieldY=$rowTop+$lh+$labelGap
                            $cell.Label.SetBounds($x,$rowTop,$cellW,$lh)
                            $pw=$cellW
                            if($cell.Button){
                                $bw=[Math]::Max([int](75*$scale),$cell.Button.GetPreferredSize([Drawing.Size]::Empty).Width)
                                $bw=[Math]::Min($bw,[int]($cellW*0.47))
                                $pw=$cellW-$bw-$small
                                $cell.Button.SetBounds($x+$pw+$small,$fieldY,$bw,$fh)
                            }
                            $cell.Field.SetBounds($x,$fieldY,$pw,$fh)
                        }
                        $rowTop+=$lh+$labelGap+$fh+$rowGap
                    }
                    if($g.Foot){
                        $hh=MRG-TextHeight $g.Foot ($w-2*$pad)
                        $g.Foot.SetBounds($pad,$rowTop,($w-2*$pad),$hh)
                        $rowTop+=$hh+$small
                    }
                    $g.Box.SetBounds(0,$top,$w,($rowTop+$small))
                    $top+=$g.Box.Height+$rowGap
                }finally{$g.Box.ResumeLayout($false)}
            }
            $ui.Height=$top
            $u.Columns=$cols
        }finally{$ui.ResumeLayout($false)}
    }finally{$u.Busy=$false;$Stack.ResumeLayout($true)}
}
function MRG-RefreshCad($Ui){
    $view=CVX-Current
    $row=HES-ReadCadViewer $view $null
    $Ui.Path.Text=[string]$view.Path
    $Ui.Mode.Text=HES-CadCaption $view
    $can=CVX-CanChooseProjectViewer
    $Ui.Pick.Enabled=$can;$Ui.Pick.Visible=$can
    $state=switch($row.State){Ok{'success'}Failed{'failed'}default{'pending'}}
    PDS-Status $Ui.Status $state ($row.Caption+' · '+$row.Detail)
}
function MRG-ToolsLayout($Stack,$Config,$Named,$Fields){
    # The existing builders create the same HWND-backed controls and attach their events.
    # A staging panel lets us reorganize only their positions, without rebuilding the form.
    $staging=[Windows.Forms.Panel]::new()
    try{
        $cad=CVX-AddSettings $staging $Config
        $pv=New-ArtCraftPdfViewerSettings $staging $Config
        $pe=EP-SettingsUI $staging $Config
        $pdfStatus=[pscustomobject]@{AppDir=$PSScriptRoot;View=$pv;Extract=$pe;Panels=@{};Box=$null;Job=$null;StartupQueue=[Collections.Generic.Queue[string]]::new()}
        $pe|Add-Member -NotePropertyName StatusUi -NotePropertyValue $pdfStatus
        $viewerStatus=PDS-Controls $pdfStatus 'View'
        $extractStatus=PDS-Controls $pdfStatus 'Extract'
        $cliStatus=PDS-Controls $pdfStatus 'CadCli'
        $pv.Path.Add_TextChanged({param($sender,$e);if($sender.Parent -and $sender.Parent.Tag){PDS-Refresh $sender.Parent.Tag.PdfStatus}})
        $surface=[Windows.Forms.Panel]::new();$surface.Name='ArtCraftToolsSettingsGrid';$surface.Margin=[Windows.Forms.Padding]::Empty
        $Stack.Controls.Add($surface)
        $extTitle=[Windows.Forms.Label]::new();$extTitle.Text='확장자별 설정';$extTitle.Name='ArtCraftToolsExtensions'
        $extTitle.Font=[Drawing.Font]::new($Stack.Font,[Drawing.FontStyle]::Bold);$extTitle.ForeColor=[Drawing.Color]::FromArgb(32,61,92)
        $surface.Controls.Add($extTitle)
        $existing=@{
            Data='자료 폴더 (변경 후 앱 재시작, 기존 자료를 자동 이동하지 않음)'
            Work='도면 작업 사본 폴더 (원본을 보존하고 이 폴더의 사본에서 작업)'
            CadExe='CADCraft 실행 파일 (기본 설치 경로에 없을 때)'
            Port='CADCraft 로컬 제어 포트 (도면 기능을 쓸 때만 필요)'
            Token='CADCraft 토큰 파일 폴더 (토큰 내용은 저장하지 않음)'
            CadConfig='CADCraft 설정 폴더'
        }
        foreach($k in $existing.Keys){if(!$Named[$existing[$k]] -or !$Fields[$k]){throw 'TOOLS_LAYOUT_FIELD_MISSING'}}
        $pdfModeLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -ceq 'PDF 연결 방식'})[0]
        $pdfViewPathLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -like 'PDF 뷰어 실행 파일*'})[0]
        $pdfEngineLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -ceq 'PDF 전처리 엔진'})[0]
        $pdfPlanLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -ceq '전처리 엔진 확인'})[0]
        $cadModeLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -ceq '현재 공사의 도면 뷰어'})[0]
        $customCadLabel=@($staging.Controls | Where-Object {$_ -is [Windows.Forms.Label] -and $_.Text -ceq '사용자 지정 CAD 경로'})[0]
        $semanticSetup=SPK-SettingsControls
        $common=MRG-Group $surface ArtCraftToolGridCommon '공통 앱 설정' @(
            (MRG-Cell $Named[$existing.Data] $Fields.Data '자료 폴더' $null $existing.Data),
            (MRG-Cell $null $semanticSetup.Status '의미 검색 팩' $semanticSetup.Retry '공식 Hugging Face 및 PyPI에서 파일을 받기 전에 동의를 묻고, 설치 전 해시를 검증합니다. 공사 자료는 보내지 않습니다.')
        ) '자료 폴더를 변경하면 앱을 다시 여세요. 기존 자료는 자동으로 옮기지 않습니다.'
        $pdf=MRG-Group $surface ArtCraftToolGridPdf 'PDF (.pdf)' @(
            (MRG-Cell $pdfModeLabel $pv.Mode 'PDF 연결 방식'),
            (MRG-Cell $pdfEngineLabel $pe.Mode 'PDF 전처리 엔진'),
            (MRG-Cell $pdfViewPathLabel $pv.Path 'PDF 뷰어 실행 파일' $pv.Browse '기본값은 공식 SumatraPDF 설치본 또는 런타임 폴더를 찾습니다.'),
            (MRG-Cell $null $viewerStatus.Path '선택한 뷰어 경로' $null '현재 입력값 기준으로 앱이 실행할 경로입니다. 복사할 수 있어요.'),
            (MRG-Cell $null $extractStatus.Path '선택한 전처리 경로' $null '현재 입력값 기준으로 처음 시도할 도구입니다. 실제 분석 결과에는 대체 도구 사용 여부도 나옵니다.'),
            (MRG-Cell $null $viewerStatus.Status '뷰어 연결 상태' $viewerStatus.Test '로컬 샘플 PDF를 잠깐 열어서 확인합니다.'),
            (MRG-Cell $pdfPlanLabel $extractStatus.Status '전처리 연결 상태' $extractStatus.Test '로컬 샘플 PDF 본문을 실제로 읽습니다. 전체 분석이나 AI 서비스 테스트는 아니에요.')
        ) 'SumatraPDF는 공식 배포처에서 받으세요. PDF 전처리는 별도 엔진을 사용합니다. SumatraPDF 공식 다운로드' @{
            'SumatraPDF 공식 다운로드'='https://www.sumatrapdfreader.org/download-free-pdf-viewer'
        }
        $pdf.Box.Tag=[pscustomobject]@{PdfStatus=$pdfStatus}
        PDS-Attach $pdfStatus $pdf.Box
        $reconnect=[Windows.Forms.Button]::new();$reconnect.Text='열기 확인';$reconnect.Name='ArtCraftCadViewerReconnect'
        $rcNote=[Windows.Forms.TextBox]::new();$rcNote.ReadOnly=$true;$rcNote.TabStop=$false
        $resolvedGui=[Windows.Forms.TextBox]::new();$resolvedGui.ReadOnly=$true
        $reconnect.Tag=[pscustomobject]@{Status=$rcNote;Path=$resolvedGui;Mode=$cad.Mode;Pick=$cad.Pick}
        $reconnect.Add_Click({
            param($sender,$e)
            try{
                $selected=CVX-Current
                if(!$selected -or ![IO.File]::Exists([string]$selected.Path)){MRG-RefreshCad $sender.Tag;return}
                PDS-Status $sender.Tag.Status running '선택한 도면 뷰어 여는 중…'
                MR-StartCad
                PDS-ViewerCache 'CadView' $selected.Path Save
                PDS-Status $sender.Tag.Status success ((HES-CadCaption $selected)+' · 열기 요청 확인')
            }catch{
                $msg=$_.Exception.Message
                if($msg -like '*취소했어요*'){MRG-RefreshCad $sender.Tag}
                else{
                    if($selected){PDS-ViewerCache 'CadView' $selected.Path Clear}
                    PDS-Status $sender.Tag.Status failed '뷰어 열기 실패 · 실행 파일과 연결 설정 확인'
                }
            }
            HES-Refresh
        })
        MRG-RefreshCad $reconnect.Tag
        $drawing=MRG-Group $surface ArtCraftToolGridDrawing '도면 (.dwg / .dxf)' @(
            (MRG-Cell $cadModeLabel $cad.Mode '현재 공사의 도면 뷰어' $cad.Pick '공사별로 저장합니다.'),
            (MRG-Cell $Named[$existing.Work] $Fields.Work '도면 작업 사본 폴더' $null $existing.Work),
            (MRG-Cell $customCadLabel $cad.Cad '사용자 지정 CAD 경로' $cad.Browse '직접 지정한 프로그램으로 도면을 엽니다. 자동 좌표 이동은 지원하지 않습니다.'),
            (MRG-Cell $null $resolvedGui '저장된 설정의 도면 뷰어 경로'),
            (MRG-Cell $null $cliStatus.Path '도면 전처리 경로 (CADCraft CLI)'),
            (MRG-Cell $null $cliStatus.Status '도면 분석 점검' $cliStatus.Test '앱 시작 때 자동 검사합니다. 버튼은 CLI 실행과 버전만 다시 확인합니다.'),
            (MRG-Cell $null $rcNote '도면 뷰어 연결' $reconnect '설정을 변경했다면 저장한 뒤 연결하세요.')
        ) '도면 뷰어 선택은 공사별로 저장합니다. 도면 전처리에는 별도의 CADCraft CLI를 사용합니다.'
        $drawing.Box.Tag=$reconnect.Tag
        $drawing.Box.Add_VisibleChanged({param($sender,$e);if($sender.Visible){MRG-RefreshCad $sender.Tag;PDS-Refresh $script:pdfExtractSettings.StatusUi}})
        $tip=[Windows.Forms.ToolTip]::new()
        foreach($g in @($common,$pdf,$drawing)){
            foreach($c in $g.Cells){if($c.Hint){$tip.SetToolTip($c.Label,(Format-ArtCraftToolTip ($c.Hint)));$tip.SetToolTip($c.Field,(Format-ArtCraftToolTip ($c.Hint)))}}
        }
        $Stack.Tag=[pscustomobject]@{Surface=$surface;ExtensionTitle=$extTitle;Common=$common;Pdf=$pdf;Cad=$drawing;Busy=$false;Columns=0;Tip=$tip}
        $Stack.Add_Disposed({param($sender,$ev) if($sender.Tag -and $sender.Tag.Tip){$sender.Tag.Tip.Dispose()}})
        $Stack.Add_ClientSizeChanged({param($sender,$ev) MRG-Reflow $sender})
        $Stack.Add_VisibleChanged({param($sender,$ev) if($sender.Visible){MRG-Reflow $sender}})
        MRG-Reflow $Stack
        [pscustomobject]@{Cad=$cad;PdfViewer=$pv;PdfExtract=$pe}
    }finally{$staging.Dispose()}
}
