#Requires -Version 5.1
function Add-ArtCraftVerifiedLocation($State,[string]$SourceId,$Doc,[string]$Kind,[int]$Page=0,[string]$Sheet='',[string]$Cell='',[switch]$EvidenceRead){
    if($null -eq $State.Locations){return}
    $derived=''
    if($Kind -ceq 'pdf' -and (HPAR-IsHancom $Doc)){
        $artifact=HPAR-Find $State.Root $Doc
        if(!$artifact){return}
        $derived=$artifact.Sha
    }
    $base=$Kind+'|'+$SourceId+'|'+$Page+'|'+$Sheet+'|'+$Cell
    if($derived){$base+='|'+$derived}
    if($State.LocationKeys.ContainsKey($base)){
        $existing=[string]$State.LocationKeys[$base]
        if($EvidenceRead){$State.Locations[$existing].EvidenceRead=$true}
        return $existing
    }
    $id='V'+($State.Locations.Count+1)
    $State.Locations[$id]=[pscustomobject]@{Doc=$Doc;DocRef=$SourceId;Kind=$Kind;Page=$Page;Sheet=$Sheet;Cell=$Cell;Case=$State.Case;Sha=$Doc.Sha;DerivedSha=$derived;EvidenceRead=[bool]$EvidenceRead}
    $State.LocationKeys[$base]=$id
    $id
}
function Get-ArtCraftLocationEvidence([string]$Root,[string]$Case,$Catalog,$Target){
    if(!$Target -or $Target.Case -cne $Case -or [string]$Target.Sha -cnotmatch '^[a-f0-9]{64}$'){throw '답변을 만든 공사에서 근거를 다시 확인하세요.'}
    $hits=@($Catalog|Where-Object {$_.Case -ceq $Case -and $_.Id -ceq $Target.Doc.Id -and $_.Sha -ceq $Target.Sha})
    if($hits.Count -ne 1){throw '등록된 자료 버전이 달라졌습니다. 다시 질문하세요.'}
    $doc=$hits[0]
    $raw=E-OriginalPath $Root $doc
    if($Target.Kind -ceq 'pdf' -and (HPAR-IsHancom $doc) -and $Target.Page -ge 1){
        $artifact=HPAR-Find $Root $doc
        if(!$artifact -or $artifact.Sha -cne $Target.DerivedSha){throw '한글 PDF 사본이 다시 만들어졌어요. 근거 쪽을 다시 확인해 주세요.'}
        return [pscustomobject]@{Doc=$doc;Raw=$artifact.Path;Kind='pdf';Page=[int]$Target.Page}
    }
    if($Target.Kind -ceq 'pdf' -and $doc.Ext -ceq '.pdf' -and $Target.Page -ge 1){
        return [pscustomobject]@{Doc=$doc;Raw=$raw;Kind='pdf';Page=[int]$Target.Page}
    }
    if($Target.Kind -cne 'xlsx' -or $doc.Ext -cne '.xlsx' -or $Target.Cell -cnotmatch '^([A-Z]{1,3})([1-9][0-9]{0,6})$'){throw '검증할 수 있는 원본 위치가 아닙니다.'}
    $col=0;foreach($letter in $Matches[1].ToCharArray()){$col=$col*26+[int]$letter-64}
    $row=[int]$Matches[2]
    $r=Get-ArtCraftWorkbookWindow $Root $doc ([string]$Target.Sheet) $row $row $col $col
    $found=@(foreach($line in $r.rows){foreach($cell in $line.cells){if($cell.cell -ceq $Target.Cell){$cell}}})
    if($found.Count -ne 1){throw '원본에서 해당 셀을 다시 확인하지 못했습니다.'}
    [pscustomobject]@{Doc=$doc;Raw=$raw;Kind='xlsx';Sheet=$r.sheet;Cell=$found[0]}
}
# Chat links preview a single registered physical page; only its button
# launches the whole file. A caption is just a search hint, never a locator.
function Open-ArtCraftChatPdfPreview($Doc,[int]$Page,$Record=$null,[string]$Anchor=''){
    if(!$Doc -or $Doc.Case -cne (Current-Case)){throw '답변을 만든 공사에서 PDF를 다시 선택하세요.'}
    if($Page -le 0){$Page=1}
    $terms=[Collections.Generic.List[string]]::new()
    $pageLabel='^PDF\s+'+$Page+'\s*쪽(?:\s|·|$)'
    foreach($value in @($Anchor)+@($Record.quoted|Where-Object {[string]$_.location -match $pageLabel}|ForEach-Object {[string]$_.text})){
        $term=([string]$value).Trim()
        if($term.Length -lt 3 -or $term.Length -gt 100 -or $term -match '[\p{Cc}]|^-' -or $term -eq $Doc.Name -or
           $term -match '(?i)(?:원문|원본|전체\s*파일)\s*(?:열기|보기)$|^PDF\s*\d+\s*쪽$|^PDF 페이지 이미지로 확인했습니다[.]?$'){
            continue
        }
        if(!$terms.Contains($term)){$terms.Add($term)}
        if($terms.Count -ge 3){break}
    }
    Open-ArtCraftPdfEvidencePopup $Doc $Page $terms.ToArray() -PreferSumatra -DrawingPair:(MR-IsRegisteredPdfDrawing $Doc)
}


function Show-ArtCraftVerifiedLocation($Evidence,$Owner,$Record,[switch]$ChatOriginal,[string]$PdfAnchor=''){
    $wanted=@()
    if($Evidence.Kind -ceq 'pdf' -and [int]$Evidence.Page -gt 0){
        $pageLabel='^PDF\s+'+[int]$Evidence.Page+'\s*쪽(?:\s|·|$)'
        $wanted=@($Record.quoted|Where-Object {[string]$_.location -match $pageLabel}|ForEach-Object {[string]$_.text}|
            Where-Object {$_ -and $_ -ne 'PDF 페이지 이미지로 확인했습니다.'})
    }
    if($ChatOriginal -and $Evidence.Kind -ceq 'pdf'){
        Open-ArtCraftChatPdfPreview $Evidence.Doc $Evidence.Page $Record $PdfAnchor
        return
    }
    if(MR-Enabled){
        if($Evidence.Kind -ceq 'xlsx'){
            if(!$artCraftExcelTrace){$artCraftExcelTrace=New-ArtCraftExcelTrace 'CHAT_OR_REFERENCE'}
            $result=Open-ArtCraftExcelOriginal $Evidence
            $message=Show-ArtCraftExcelLocationStatus $result
            Set-Status $message
            Show-ArtCraftExcelProtectionNotice $result $Evidence.Doc $Owner $Evidence
            return
        }
        MR-OpenRegisteredOriginal $Evidence.Doc $Evidence.Page $wanted
        return
    }
    if($Evidence.Kind -ceq 'pdf'){
        if($script:leftWorkspace -and (Open-ArtCraftPdfTab $Evidence.Doc $Record $Evidence.Page)){Set-Status ('PDF 원본 '+$Evidence.Page+'쪽 탭을 표시했습니다.');return}
        $bytes=Get-ArtCraftPdfPageBytes $script:root $Evidence.Doc $Evidence.Page $pdfFolder.Text
        if(!$bytes){throw '원본 PDF의 해당 페이지를 표시하지 못했습니다.'}
        Show-ArtCraftSideEvidence $Evidence.Doc $Record $Evidence.Raw $Evidence.Page -VerifiedImageBytes $bytes
        Set-Status ('PDF 원본 '+$Evidence.Page+'쪽을 열었습니다.')
        return
    }
    if(AR-UseReference){
        $panel=New-ArtCraftVerifiedCellView $Evidence
        AZ-SetReferenceControl $panel ('참고자료 · '+$Evidence.Doc.Name+' · '+$Evidence.Cell.cell) $Evidence.Doc.Id
        Set-Status ('XLSX 원본 셀 '+$Evidence.Cell.cell+'을 읽기 전용으로 열었습니다.')
        return
    }
    if($script:leftWorkspace -and $script:artTabs){
        $item=[ArtCraftItem]::new()
        $item.Id=Get-ArtCraftId ($Evidence.Doc.Id+'|'+$Evidence.Doc.Sha+'|XLSX|'+$Evidence.Sheet+'|'+$Evidence.Cell.cell)
        $item.Kind='XlsxCell';$item.DocumentId=$Evidence.Doc.Id;$item.Sha=$Evidence.Doc.Sha
        $short=[string]$Evidence.Doc.Name;if($short.Length -gt 23){$short=$short.Substring(0,22)+'…'}
        $item.Title=$short+' · '+$Evidence.Cell.cell;$item.Locator=$Evidence.Sheet+'!'+$Evidence.Cell.cell
        $item.Record=@{Sheet=$Evidence.Sheet;Cell=$Evidence.Cell.cell;Case=$Evidence.Doc.Case}|ConvertTo-Json -Compress
        Show-ArtCraftDocumentWorkspace
        $script:artTabs.ShowItem($item)
    }else{
        if($script:sideEvidence -and !$script:sideEvidence.IsDisposed){$script:sideEvidence.Close()}
        $win=[Windows.Forms.Form]::new()
        $win.Name='ArtCraftVerifiedCell';$win.Text=$Evidence.Doc.Name+' · '+$Evidence.Sheet+'!'+$Evidence.Cell.cell
        $win.StartPosition='CenterParent';$win.Width=520;$win.Height=260;$win.Font=$f.Font
        $win.Controls.Add((New-ArtCraftVerifiedCellView $Evidence))
        $script:sideEvidence=$win;$win.Show($Owner)
    }
    Set-Status ('XLSX 원본 셀 '+$Evidence.Cell.cell+'을 읽기 전용으로 열었습니다.')
}

function New-ArtCraftVerifiedCellView($Evidence,[string]$Failure=''){
    $view=[Windows.Forms.TextBox]::new();$view.Name='ArtCraftOriginalCellView';$view.Multiline=$true;$view.ReadOnly=$true;$view.ScrollBars='Both';$view.Dock='Fill';$view.Font=$f.Font
    if($Failure){$view.Text=$Failure;return $view}
    $displayValue=if([string]$Evidence.Cell.value -ne ''){$Evidence.Cell.value}else{'(저장 결과 없음)'}
    $displayFormula=if($Evidence.Cell.formula){'='+$Evidence.Cell.formula}else{'(수식 없음)'}
    $view.Text=@($Evidence.Doc.Name,('시트·셀: '+$Evidence.Sheet+'!'+$Evidence.Cell.cell),('저장 값: '+$displayValue),('수식: '+$displayFormula),'','등록한 XLSX에서 다시 읽은 값입니다. 수식을 재계산하거나 실행하지 않았습니다.') -join [Environment]::NewLine
    $view
}
function Get-ArtCraftVerifiedCellTab($Item){
    try{
        if(!$Item.Record -or $Item.Record.Length -gt 1000){throw 'LOCATOR'}
        $pos=ConvertFrom-Json $Item.Record -ErrorAction Stop
        $t=[pscustomobject]@{Case=[string]$pos.Case;Doc=[pscustomobject]@{Id=$Item.DocumentId};Sha=$Item.Sha;Kind='xlsx';Sheet=[string]$pos.Sheet;Cell=[string]$pos.Cell}
        New-ArtCraftVerifiedCellView (Get-ArtCraftLocationEvidence $script:root (Current-Case) $script:catalog $t)
    }catch{New-ArtCraftVerifiedCellView $null '등록한 원본 또는 셀을 다시 확인할 수 없습니다. 자료를 확인한 뒤 다시 질문하세요.'}
}

function Show-ArtCraftExcelLocationStatus($Result){
    $where=if($Result.Sheet -and $Result.Cell){' · '+$Result.Sheet+'!'+$Result.Cell}else{''}
    if($Result.Reason -ceq 'ExcelProtectedView'){
        return ('Excel을 제한된 보기로 열었어요'+$where+'. 출처를 신뢰하는 파일이라면 Excel에서 [편집 사용]을 누르세요. Excel 창을 닫지 말고 이 파란 링크를 다시 더블클릭하면 해당 셀로 이동합니다.')
    }
    if($Result.Reason -ceq 'ExcelProtectedViewUnavailable'){
        if($Result.Safety -cin 'PackageExternalContent','PackageActiveContent','PackageFormulaOrXml'){
            return ('Excel에서 보호된 보기로 열지 못했어요'+$where+'. 아래의 근거 셀 값은 확인할 수 있어요.')
        }
        return ('보호된 창을 열지 못했어요'+$where+'. 보안 설정은 바꾸지 않았어요.')
    }
    if($Result.Moved -and $Result.Reused){return '열려 있던 Excel에서 이동했어요'+$where}
    if($Result.Moved){return 'Excel을 읽기 전용으로 열고 이동했어요'+$where}
    if($Result.Opened){
        if($Result.Reason){return ('Excel은 열었지만 지정 셀에 이동하지 못했어요'+$where+' ['+$Result.Reason+']')}
        if($Result.Reused){return '열려 있던 Excel을 표시했어요'}
        return 'Excel을 읽기 전용으로 열었어요'
    }
    $reason=switch -Exact ($Result.Reason){
        'ExcelUnavailable' {'Excel 자동화에 연결하지 못했어요. Excel이 설치된 같은 Windows 사용자에서 실행해 주세요.';break}
        'ExcelBusyOrChanged' {'열린 Excel을 편집 중이거나 저장된 개정이 바뀌었어요.';break}
        'ExcelAmbiguous' {'같은 통합문서가 여러 창에 열려 있어 어느 창인지 확인할 수 없어요.';break}
        'WorkbookRejected' {
            $detail=switch -Exact ($Result.Safety){
                'PackageActiveContent' {'자동화에서 허용하지 않는 연결·포함 개체·활성 콘텐츠가 있어요.';break}
                'PackageExternalContent' {'외부 통합문서 연결 때문에 앱이 새 Excel 창에서 셀로 자동 이동하지 못했어요.';break}
                'PackageFormulaOrXml' {'일부 수식이나 내부 XML을 안전하게 확인하지 못했어요.';break}
                'PackageLimit' {'파일 내부 구조가 앱 검사 한도를 넘었어요.';break}
                default {'Excel 파일 내부 구조의 안전성을 확인하지 못했어요.'}
            }
            $detail+' 앱에서 열지 않았습니다.'
            break
        }
        'WorkbookLocalCopyFailed' {'검증한 등록본을 열거나 로컬 읽기 사본을 만들지 못했어요.';break}
        'WorkbookRevisionChanged' {'등록본 개정이 바뀌었어요. 자료에서 다시 등록해 주세요.';break}
        'WorkbookLocked' {'파일이 다른 프로그램에 잠겨 있어요.';break}
        default {'Excel에서 통합문서를 열거나 위치를 확인하지 못했어요.'}
    }
    $reason+$where+' ['+$Result.Reason+']'
}

function Get-ArtCraftExcelProtectionNoticeText($Result,[bool]$Marked){
    $message=(Show-ArtCraftExcelLocationStatus $Result)+[Environment]::NewLine+[Environment]::NewLine
    if($Result.Reason -cin 'ExcelProtectedView','ExcelProtectedViewUnavailable' -and $Marked){
        return $message+'이 등록 파일에 Windows 인터넷 보안 표시가 있어요. 출처를 신뢰하고 기관 정책이 허용할 때만 [파일 속성]의 일반 탭에서 "차단 해제"가 있는지 확인하세요. 앱이 대신 해제하지 않습니다.'
    }
    if($Result.Reason -ceq 'WorkbookRejected' -and $Result.Safety -ceq 'PackageExternalContent'){
        $why=switch -Exact ($Result.Navigation){
            'ExcelOpenInstanceNotFound' {'같은 등록 파일이 열린 일반 Excel 창을 찾지 못했어요. ';break}
            'ExcelBusyOrChanged' {'열린 파일이 편집 중이거나 저장본이 달라졌어요. ';break}
            'ExcelAmbiguous' {'같은 파일이 여러 창에 열려 있어요. ';break}
            'ExcelSheetUnavailable' {'Excel에서 해당 시트를 선택할 수 없어요. ';break}
            'ExcelMoveUnverified' {'Excel에서 이동한 위치를 확인하지 못했어요. ';break}
            default {''}
        }
        return $message+$why+'[파일만 열기]는 현재 등록본을 기본 앱으로 엽니다. 외부 링크는 원본 확인에 필요하지 않으면 업데이트하지 마세요.'
    }
    if($Result.Reason -ceq 'WorkbookRejected'){
        return $message+'이번 중단 사유는 앱의 통합 문서 검사예요. 다운로드 차단 해제로 해결된다는 뜻은 아닙니다. 파일이 손상됐는지, 암호나 외부 연결이 있는지 출처에 확인하고 검토용 .xlsx 사본을 받으세요.'
    }
    if($Result.Reason -ceq 'WorkbookRevisionChanged'){return $message+'현재 공사에 등록한 개정본을 확인하고 필요하면 새 개정을 등록하세요.'}
    if($Result.Reason -ceq 'WorkbookLocked'){return $message+'편집 중인 창을 닫거나 파일 읽기 권한을 확인한 뒤 다시 시도하세요.'}
    if($Result.Reason -ceq 'ExcelProtectedView' -or $Result.Reason -ceq 'ExcelProtectedViewUnavailable'){
        return $message+'이 파일에서 해제 안내를 할 수 있는 Windows 인터넷 보안 표시는 확인되지 않았어요. 출처와 Excel에 표시되는 경고, 기관 보안 정책을 확인하세요.'
    }
    return $message+'읽기 권한, 파일의 암호·손상 여부, Excel에서 표시되는 경고를 확인하세요.'
}
function Invoke-ArtCraftExcelNoticeClick($Sender,$EventArgs){
    $t=$Sender.Tag
    try{
        if(Start-ArtCraftExcelNoticeAction $t.Action $t.Result $t.Sha $t.Dialog.Handle){
            if($t.Action -ceq 'OpenFile'){$t.Dialog.Close()}
            return
        }
    }catch{}
    $t.Status.Text='지금은 열 수 없어요. 등록 파일이 그대로 있고 읽기 권한이 있는지 확인하세요.'
}
function Show-ArtCraftExcelProtectionNotice($Result,$Doc,$Owner=$null,$Evidence=$null){
    if(!$Result -or $Result.Reason -cnotin 'ExcelProtectedView','ExcelProtectedViewUnavailable','WorkbookRejected',
        'WorkbookRevisionChanged','WorkbookLocked','WorkbookLocalCopyFailed','ExcelOpenFailed','ExcelSecuritySetupFailed','ExcelUnavailable',
        'ExcelBusyOrChanged','ExcelAmbiguous','ExcelSheetUnavailable','ExcelMoveUnverified'){return}
    if(!$Owner){$Owner=$script:f}
    if(!$Owner -or !$Owner.Visible -or $Owner.IsDisposed){return}
    $path=Get-ArtCraftExcelNoticePath $Result ([string]$Doc.Sha)
    $marked=($path -and (Test-ArtCraftExcelInternetZoneMark $path))
    $dialog=[Windows.Forms.Form]::new()
    try{
        $dialog.Text='Excel 원본 열기 안내'
        $dialog.StartPosition='CenterParent'
        $dialog.FormBorderStyle='FixedDialog'
        $dialog.MinimizeBox=$false;$dialog.MaximizeBox=$false;$dialog.ShowInTaskbar=$false
        $dialog.ClientSize=[Drawing.Size]::new(530,252)
        $dialog.Font=$Owner.Font
        $message=[Windows.Forms.TextBox]::new()
        $message.ReadOnly=$true;$message.Multiline=$true;$message.WordWrap=$true
        $message.ScrollBars='Vertical';$message.TabStop=$false
        $message.SetBounds(16,16,498,155)
        $message.Text=Get-ArtCraftExcelProtectionNoticeText $Result $marked
        $dialog.Controls.Add($message)
        $offset=0
        if($Evidence -and $Evidence.Cell -and $Evidence.Cell -isnot [string]){
            $offset=118
            $dialog.ClientSize=[Drawing.Size]::new(530,(252+$offset))
            $details=[Windows.Forms.Panel]::new()
            $details.SetBounds(16,180,498,108)
            $details.Controls.Add((New-ArtCraftVerifiedCellView $Evidence))
            $dialog.Controls.Add($details)
        }
        $status=[Windows.Forms.Label]::new()
        $status.SetBounds(16,(180+$offset),498,28)
        $dialog.Controls.Add($status)
        if($path){
            $entries=@(@{Action='Properties';Text='파일 속성';X=16},@{Action='Folder';Text='파일이 있는 폴더';X=148})
            if(Test-ArtCraftExcelManualOpenOption $Result){$entries+=@{Action='OpenFile';Text='파일만 열기';X=280}}
            foreach($entry in $entries){
                $button=[Windows.Forms.Button]::new()
                $button.Text=$entry.Text
                $button.SetBounds($entry.X,(214+$offset),124,28)
                $button.Tag=@{Action=$entry.Action;Result=$Result;Sha=[string]$Doc.Sha;Dialog=$dialog;Status=$status}
                $button.Add_Click(${function:Invoke-ArtCraftExcelNoticeClick})
                $dialog.Controls.Add($button)
            }
        }
        $close=[Windows.Forms.Button]::new()
        $close.Text='닫기';$close.DialogResult='OK'
        $close.SetBounds(428,(214+$offset),86,28)
        $dialog.Controls.Add($close)
        $dialog.AcceptButton=$close;$dialog.CancelButton=$close
        $dialog.ActiveControl=$close
        Write-ArtCraftExcelTrace 'excel_notice' 'SHOW_DIALOG' $null 'ArtCraftVerifiedLinks.ps1'
        [void]$dialog.ShowDialog($Owner)
    }catch{Write-ArtCraftExcelTrace 'excel_notice' 'DIALOG_FAILED' $_ 'ArtCraftVerifiedLinks.ps1';throw}
    finally{$dialog.Dispose()}
}
