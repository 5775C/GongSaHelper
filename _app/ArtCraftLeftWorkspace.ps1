#Requires -Version 5.1
# The left side is a view of the local viewer, not a hidden external document upload.
function Set-ArtCraftPreviewBitmap($Picture,[byte[]]$Bytes){
    $m=[IO.MemoryStream]::new($Bytes,$false)
    try{
        $im=[Drawing.Image]::FromStream($m,$true,$true)
        try{$bmp=[Drawing.Bitmap]::new($im)}finally{$im.Dispose()}
    }finally{$m.Dispose()}
    $old=$Picture.Image;$Picture.Image=$bmp
    if($old){$old.Dispose()}
}
function Get-ArtCraftTabContent($Item){
    if($Item.Kind -ceq 'XlsxCell'){return (Get-ArtCraftVerifiedCellTab $Item)}
    if(!$script:leftWorkspace -or ($Item.Id -cne 'cad' -and $Item.Kind -cne 'PdfPage')){return}
    $box=New-Object Windows.Forms.Panel
    $box.Dock='Fill'
    $box.Name='ArtCraftLeftPreview'
    $head=New-Object Windows.Forms.FlowLayoutPanel
    $head.Dock='Top';$head.Height=35;$head.WrapContents=$false;$head.AutoScroll=$true
    $notice=New-Object Windows.Forms.Label
    $notice.Name='ArtCraftLeftNotice';$notice.Dock='Bottom';$notice.Height=27
    $notice.TextAlign='MiddleLeft';$notice.AutoEllipsis=$true;$notice.Padding=[Windows.Forms.Padding]::new(7,0,0,0)
    $img=New-Object Windows.Forms.PictureBox
    $img.Name=if($Item.Id -ceq 'cad'){'ArtCraftCadImage'}else{'ArtCraftPdfImage'}
    $img.Dock='Fill';$img.SizeMode='Zoom';$img.BackColor=[Drawing.Color]::FromArgb(30,39,52)
    $img.Add_Disposed({param($sender,$eventArgs);if($sender.Image){$sender.Image.Dispose()}})
    $img.Add_Paint({
        param($sender,$eventArgs)
        if(!$sender.Image -or !$sender.Parent -or !$sender.Parent.Tag.Boxes){return}
        $i=$sender.Image;$body=$sender.ClientRectangle
        if(!$body.Width -or !$body.Height){return}
        $scale=[Math]::Min($body.Width/[double]$i.Width,$body.Height/[double]$i.Height)
        $w=$scale*$i.Width;$h=$scale*$i.Height;$x=($body.Width-$w)/2;$y=($body.Height-$h)/2
        $brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(105,255,218,44))
        try{foreach($b in $sender.Parent.Tag.Boxes){
            $eventArgs.Graphics.FillRectangle($brush,[single]($x+$b.X*$w),[single]($y+$b.Y*$h),[single]($b.W*$w),[single]($b.H*$h))
        }}finally{$brush.Dispose()}
    })
    $data=[pscustomobject]@{Item=$Item;Picture=$img;Notice=$notice;Project=(Current-Case);Root=$script:root;Loaded=$false;Pending=$false;Boxes=@();Entry=$null;LastKeyword=''}
    $box.Tag=$data
    if($Item.Id -ceq 'cad'){
        $notice.Text='CADCraft의 로컬 화면을 읽습니다. 정밀 조작과 편집은 CADCraft 창에서 하세요.'
        $actual=Add-Button $head '현재 화면';$actual.Tag=$box
        $actual.Add_Click({param($sender,$e);Start-ArtCraftLeftPreview $sender.Tag})
        $full=Add-Button $head '전체 도면';$full.Tag=$box
        $full.Add_Click({param($sender,$e);Start-ArtCraftLeftPreview $sender.Tag -Fit})
        $controls=Add-Button $head '연결·찾기';$controls.Add_Click({Open-ArtCraftResources Cad})
        $focusCad=Add-Button $head 'CADCraft 창 보기'
        $focusCad.Add_Click({
            try{
                $p=Get-CadUiPort
                $i=Get-CraftIdentity $p
                if(!(Test-ArtCraftManagedBinding $p $i)){throw '현재 프로젝트에 연결한 도면을 확인한 뒤 CADCraft 창을 열 수 있습니다.'}
                $null=Invoke-Craft $p FocusWindow
            }catch{Set-Status $_.Exception.Message}
        })
    }else{
        $notice.Text='지정된 PDF 페이지를 로컬에서 여는 중…'
        $pg=New-Object Windows.Forms.Label
        $pg.AutoSize=$true;$pg.Padding=[Windows.Forms.Padding]::new(3,8,2,0);$pg.Text=([string]$Item.Page+'쪽')
        $head.Controls.Add($pg)
        $entry=New-Object Windows.Forms.TextBox
        $entry.Width=160;$entry.MaxLength=100;$entry.AccessibleName='이 페이지의 강조할 글자'
        $entry.Text=[string]$Item.Keyword;$data.Entry=$entry;$head.Controls.Add($entry)
        $go=Add-Button $head '이 쪽에서 강조';$go.Tag=$box
        $go.Add_Click({param($sender,$e);Start-ArtCraftLeftPreview $sender.Tag})
        $entry.Tag=$go
        $entry.Add_KeyDown({param($sender,$e);if($e.KeyCode -eq [Windows.Forms.Keys]::Enter){$e.SuppressKeyPress=$true;$sender.Tag.PerformClick()}})
        $rawButton=Add-Button $head '원본 확인';$rawButton.Tag=$Item
        $rawButton.Add_Click({param($sender,$e)
            try{
                $d=Find-ArtCraftDocument $sender.Tag
                if(!$d){throw '현재 프로젝트에서 원본 버전을 다시 확인하세요.'}
                $raw=E-OriginalPath $script:root $d
                $record=if($sender.Tag.Record){$sender.Tag.Record|ConvertFrom-Json}
                Show-LocalEvidence $d $record $raw $f
            }catch{Set-Status $_.Exception.Message}
        })
    }
    $box.Controls.Add($img);$box.Controls.Add($notice);$box.Controls.Add($head)
    $box.Add_VisibleChanged({param($sender,$e)
        if($sender.Visible -and $sender.IsHandleCreated){
            [void]$sender.BeginInvoke([Action[object]]{param($panel)
                if(!$panel.IsDisposed -and $panel.Visible -and ($panel.Tag.Item.Id -ceq 'cad' -or !$panel.Tag.Loaded)){Start-ArtCraftLeftPreview $panel}
            },[object[]]@($sender))
        }
    })
    $box.Add_HandleCreated({param($sender,$e)
        [void]$sender.BeginInvoke([Action[object]]{param($panel)
            if(!$panel.IsDisposed -and $panel.Visible -and !$panel.Tag.Loaded){Start-ArtCraftLeftPreview $panel}
        },[object[]]@($sender))
    })
    return ,$box
}
function Start-ArtCraftLeftPreview($Panel,[switch]$Fit){
    if(!$Panel -or $Panel.IsDisposed -or $f.Disposing -or !$script:leftTimer){return}
    $d=$Panel.Tag
    if(!$d -or $d.Pending -or $d.Project -cne (Current-Case) -or $d.Root -ine $script:root){return}
    $cadMode=$d.Item.Id -ceq 'cad'
    $doc=$null;$port=0;$fp='';$fingerprintHash='';$word=''
    if($cadMode){
        try{
            $port=Get-CadUiPort
            $b=$script:qfBinding
            if(!$b -or $b.Case -cne $d.Project -or $b.Port -ne $port){throw 'CADCraft에서 저장된 도면을 연 뒤 오른쪽의 현재 도면 연결을 누르세요.'}
            $fp=[string]$b.Fingerprint;$fingerprintHash=[string]$b.FingerprintHash
            if(!$fp -and !$fingerprintHash){throw '현재 도면을 한 번 연결한 뒤 화면을 보세요.'}
        }catch{
            if($d.Picture.Image){$d.Picture.Image.Dispose();$d.Picture.Image=$null}
            $d.Notice.Text=$_.Exception.Message
            return
        }
    }else{
        $doc=Find-ArtCraftDocument $d.Item
        if(!$doc){$d.Notice.Text='원본이 바뀌었거나 없어졌습니다. 자료함에서 다시 확인하세요.';return}
        $word=$d.Entry.Text.Trim()
    }
    if($script:leftJobs.Count -ge 3){$d.Notice.Text='미리보기를 처리 중입니다. 잠시 후 다시 누르세요.';return}
    $pipeline=[PowerShell]::Create()
    try{
        $work={
            param($App,$Root,$Doc,$Page,$Tools,$Word,$CadMode,$Port,$Fingerprint,$FingerprintHash,$Fit)
            $ErrorActionPreference='Stop'
            . $App -CoreOnly
            if($CadMode){
                $now=Get-CraftIdentity $Port
                if($Fingerprint){
                    if($now.fingerprint -cne $Fingerprint){throw 'LEFT_DRAWING_CHANGED'}
                }elseif((AP-Fingerprint $now.fingerprint) -cne $FingerprintHash){throw 'LEFT_DRAWING_CHANGED'}
                $png=Get-CraftOverviewImage $Port $now.fingerprint -CurrentView:(-not $Fit)
                if(!$png){throw 'LEFT_RENDER_FAILED'}
                [pscustomobject]@{Bytes=[Convert]::FromBase64String($png);Boxes=@();Fingerprint=$now.fingerprint;Notice=($now.name+' · '+$(if($Fit){'전체 도면'}else{'현재 화면'})+' · 로컬 미리보기')}
            }else{
                $bytes=Get-ArtCraftPdfPageBytes $Root $Doc $Page $Tools
                $result=Get-ArtCraftPdfHighlight $Root $Doc $Page $Word $Tools
                [pscustomobject]@{Bytes=$bytes;Boxes=$result.Boxes;SourceRatio=$result.Ratio;Notice=$result.Notice}
            }
        }
        $d.Pending=$true
        $d.Boxes=@();$d.Picture.Invalidate()
        $d.Notice.Text=if($cadMode){'CADCraft의 로컬 화면을 받는 중…'}else{'PDF 페이지를 여는 중…'}
        [void]$pipeline.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument($d.Root).AddArgument($doc).AddArgument([int]$d.Item.Page).AddArgument($pdfFolder.Text).AddArgument($word).AddArgument($cadMode).AddArgument($port).AddArgument($fp).AddArgument($fingerprintHash).AddArgument([bool]$Fit)
        $call=$pipeline.BeginInvoke()
        $script:leftJobs.Add([pscustomobject]@{Panel=$Panel;Pipe=$pipeline;Call=$call;Word=$word;Cad=$cadMode})
        $script:leftTimer.Start()
    }catch{
        $pipeline.Dispose()
        $d.Pending=$false;$d.Notice.Text='미리보기를 시작하지 못했습니다.'
    }
}
function Initialize-ArtCraftLeftWorkspace {
    if(!$script:leftWorkspace){return}
    $script:leftJobs=New-Object 'Collections.Generic.List[object]'
    $script:leftTimer=New-Object Windows.Forms.Timer
    $script:leftTimer.Interval=100
    $script:leftTimer.Add_Tick({
        for($i=$script:leftJobs.Count-1;$i -ge 0;$i--){
            $j=$script:leftJobs[$i]
            if(!$j.Call.IsCompleted){continue}
            $script:leftJobs.RemoveAt($i)
            $panel=$j.Panel;$d=$panel.Tag
            try{
                $pack=@($j.Pipe.EndInvoke($j.Call))
                if($panel.IsDisposed -or $d.Project -cne (Current-Case) -or $d.Root -ine $script:root){continue}
                if($pack.Count -ne 1 -or !$pack[0].Bytes){throw 'LEFT_RENDER_FAILED'}
                if($j.Cad){
                    $binding=$script:qfBinding
                    if(!$binding -or $binding.Case -cne $d.Project -or
                      ($binding.Fingerprint -and $binding.Fingerprint -cne $pack[0].Fingerprint) -or
                      (!$binding.Fingerprint -and $binding.FingerprintHash -cne (AP-Fingerprint $pack[0].Fingerprint))){continue}
                }
                $p=$pack[0]
                Set-ArtCraftPreviewBitmap $d.Picture ([byte[]]$p.Bytes)
                $d.Loaded=$true
                $d.Boxes=@()
                $d.Notice.Text=[string]$p.Notice
                if($p.Boxes.Count -and $p.SourceRatio -gt 0){
                    $ratio=$d.Picture.Image.Width/[double]$d.Picture.Image.Height
                    if([Math]::Abs($ratio/$p.SourceRatio-1) -lt .025){$d.Boxes=@($p.Boxes)}
                    else{$d.Notice.Text='페이지는 표시했습니다. 이미지와 문자 좌표 비율이 달라 강조는 생략했습니다.'}
                }
                $d.Picture.Invalidate()
            }catch{
                if(!$panel.IsDisposed){
                    if($d.Picture.Image){$d.Picture.Image.Dispose();$d.Picture.Image=$null}
                    $d.Boxes=@()
                    $msg=$_.Exception.Message
                    if($j.Pipe.Streams.Error.Count){$msg=$j.Pipe.Streams.Error[0].Exception.Message}
                    $d.Notice.Text=if($j.Cad -and $msg -match 'LEFT_DRAWING_CHANGED'){'CADCraft의 도면이 바뀌었습니다. 현재 도면을 다시 연결하세요.'}elseif($j.Cad){'CADCraft 미리보기를 받지 못했습니다. 실행·제어 포트·현재 도면 연결을 확인하세요.'}else{'이 PDF 페이지를 열지 못했습니다. 원본 확인으로 파일이나 발췌를 확인하세요.'}
                }
            }finally{
                $d.Pending=$false
                $j.Pipe.Dispose()
            }
        }
        if(!$script:leftJobs.Count){$script:leftTimer.Stop()}
    })
    $script:artTabs.add_ResourceView([Func[ArtCraftItem,Windows.Forms.Control]]{param($item);Get-ArtCraftTabContent $item})
    $f.Add_FormClosed({
        if($script:leftTimer){$script:leftTimer.Stop();$script:leftTimer.Dispose();$script:leftTimer=$null}
        foreach($j in @($script:leftJobs.ToArray())){
            if(!$j.Call.IsCompleted){
                try{[void]$j.Pipe.BeginStop($null,$null)}catch{}
            }else{$j.Pipe.Dispose()}
        }
    })
}
function Show-ArtCraftCadTab {
    if(!$script:leftWorkspace){return}
    if($script:artShell.Compact){$script:artShell.SetCompact($false)}
    $script:artTabs.ShowCad()
}
function Open-ArtCraftPdfTab($Doc,$Record,[int]$Page){
    if((MR-Enabled) -and $Doc.Ext -ceq '.pdf' -and $Page -ge 1){MR-OpenRegisteredOriginal $Doc $Page;return $true}
    if(!$script:leftWorkspace -or $Doc.Ext -cne '.pdf' -or $Page -lt 1){return $false}
    $item=[ArtCraftItem]::new()
    $item.Id=Get-ArtCraftId ($Doc.Id+'|'+$Doc.Sha+'|PDF|'+$Page)
    $item.Kind='PdfPage';$item.DocumentId=$Doc.Id;$item.Sha=$Doc.Sha
    $short=$Doc.Name
    if($short.Length -gt 26){$short=$short.Substring(0,25)+'…'}
    $item.Title=$short+' · '+$Page+'쪽';$item.Locator='PDF '+$Page+'쪽';$item.Page=$Page
    foreach($quote in @($Record.quoted)){
        if([string]$quote.location -match ('^PDF '+$Page+'쪽(?:\D|$)')){
            $text=([string]$quote.text -split '\r?\n'|Select-Object -First 1).Trim()
            if($text.Length -ge 2 -and $text.Length -le 100 -and $text -ne 'PDF 페이지 이미지로 확인했습니다.'){$item.Keyword=$text;break}
        }
    }
    $item.Record=if($Record){$Record|ConvertTo-Json -Depth 9 -Compress}else{''}
    if(AR-UseReference){AZ-ShowReferenceItem $item;return $true}
    Show-ArtCraftDocumentWorkspace
    $script:artTabs.ShowItem($item)
    $true
}

function Get-ArtCraftPdfHighlight([string]$Root,$Doc,[int]$Page,[string]$Word,[string]$Tools){
    if(!$Word -or $Word.Length -gt 100){return @{Boxes=@();Ratio=0;Notice='PDF 원본 페이지 · 위 칸에 글자를 넣으면 이 페이지에서 강조합니다.'}}
    $boxes=@();$ratio=0
    try{
        $source=if($Doc.Ext -ceq '.pdf'){E-OriginalPath $Root $Doc}
                 elseif(HPAR-IsHancom $Doc){(HPAR-Find $Root $Doc).Path}
        if(!$source){throw 'PDF_PAGE_UNAVAILABLE'}
        $response=EP-Pdfium $PSScriptRoot @('--find-page',$source,[string]$Page,$Word) 15000 131072
        if(!$response -or $response.page -ne $Page){throw 'PDF_PAGE_UNAVAILABLE'}
        if($response.ratio -gt 0){$ratio=[double]$response.ratio}
        elseif($response.width -gt 0 -and $response.height -gt 0){$ratio=[double]$response.width/[double]$response.height}
        # Do not pipe a single JSON row: one box is still an array of four numbers.
        $rows=$response.boxes
        if($rows -isnot [array]){throw 'PDF_BOXES_INVALID'}
        $boxes=@(for($i=0;$i -lt [Math]::Min(60,$rows.Count);$i++){
            $b=$rows[$i]
            if($b -isnot [array] -or $b.Count -ne 4){continue}
            $numeric=$true
            foreach($n in $b){if($n -isnot [int] -and $n -isnot [long] -and $n -isnot [float] -and $n -isnot [double] -and $n -isnot [decimal]){$numeric=$false;break}}
            if(!$numeric){continue}
            $x=[double]$b[0];$y=[double]$b[1];$r=[double]$b[2];$d=[double]$b[3]
            if($x -ge 0 -and $y -ge 0 -and $r -le 1 -and $d -le 1 -and $r -gt $x -and $d -gt $y){@{X=$x;Y=$y;W=($r-$x);H=($d-$y)}}
        })
    }catch{}
    $notice=if($boxes.Count){'PDF 원문 일치 위치 '+$boxes.Count+'곳'}else{'일치하는 문자 위치를 확인하지 못했어요. 스캔본은 원문 이미지를 확인하세요.'}
    @{Boxes=$boxes;Ratio=$ratio;Notice=$notice}
}

# Only links with an exact evidence term request the local one-page popup.
function Open-ArtCraftPdfEvidencePopup($Doc,[int]$Page,[string[]]$Term,[switch]$PreferSumatra,[switch]$DrawingPair){
    $root=$script:root
    $frame=[Windows.Forms.Form]::new()
    $frame.Name='ArtCraftPdfEvidencePopup';$frame.Text=((ConvertTo-QfSafeLabel $Doc.Name 110)+' · '+$Page+'쪽')
    $frame.StartPosition='CenterParent';$frame.Size=[Drawing.Size]::new(740,850)
    $frame.MinimumSize=[Drawing.Size]::new(400,380);$frame.Font=$f.Font
    $bar=[Windows.Forms.FlowLayoutPanel]::new();$bar.Dock='Top';$bar.Height=40;$bar.WrapContents=$false
    $open=Add-Button $bar '전체 파일 열기'
    $notice=[Windows.Forms.Label]::new();$notice.AutoSize=$true;$notice.Text='PDFium으로 해당 쪽을 표시하는 중…';$bar.Controls.Add($notice)
    $box=[Windows.Forms.PictureBox]::new();$box.Dock='Fill';$box.SizeMode='Zoom';$box.BackColor=[Drawing.Color]::FromArgb(230,232,236)
    $frame.Controls.Add($box);$frame.Controls.Add($bar)
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=130
    $ps=[PowerShell]::Create()
    $state=[pscustomobject]@{PreferSumatra=[bool]$PreferSumatra;DrawingPair=[bool]$DrawingPair;Frame=$frame;Doc=$Doc;Root=$root;Page=$Page;Box=$box;Notice=$notice;Timer=$timer;Ps=$ps;Call=$null;Boxes=@()}
    $frame.Tag=$state
    $open.Tag=$state
    $open.Add_Click({param($sender,$evt)
        $v=$sender.Tag
        if($script:root -ine $v.Root -or (Current-Case) -cne $v.Doc.Case){$v.Frame.Close();return}
        if(!@($script:catalog|Where-Object {$_.Case -ceq $v.Doc.Case -and $_.Id -ceq $v.Doc.Id -and $_.Sha -ceq $v.Doc.Sha}).Count){$v.Notice.Text='등록된 PDF의 개정이 달라졌어요.';return}
        try{$h=Open-ArtCraftExternalPdf $v.Root $v.Doc $v.Page -PreferSumatra:$v.PreferSumatra -WithPreview:$v.DrawingPair;if($h.Message){$v.Notice.Text=$h.Message}}
        catch{$v.Notice.Text=$_.Exception.Message}
    })
    $box.Tag=$state
    $box.Add_Paint({param($sender,$e)
        $v=$sender.Tag;$im=$sender.Image
        if(!$im -or !$v.Boxes.Count){return}
        $zoom=[Math]::Min($sender.ClientSize.Width/[double]$im.Width,$sender.ClientSize.Height/[double]$im.Height)
        $w=$im.Width*$zoom;$h=$im.Height*$zoom
        $x=($sender.ClientSize.Width-$w)/2;$y=($sender.ClientSize.Height-$h)/2
        $brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(105,255,215,0))
        try{foreach($b in $v.Boxes){
            $e.Graphics.FillRectangle($brush,[single]($x+$b.X*$w),[single]($y+$b.Y*$h),[single]($b.W*$w),[single]($b.H*$h))
        }}finally{$brush.Dispose()}
    })
    $timer.Tag=$state
    $timer.Add_Tick({param($sender,$evt)
        $v=$sender.Tag
        if($script:root -ine $v.Root -or (Current-Case) -cne $v.Doc.Case){$v.Frame.Close();return}
        if(!$v.Call -or !$v.Call.IsCompleted){return}
        try{
            $received=@($v.Ps.EndInvoke($v.Call))
            if($received.Count -ne 1 -or !$received[0].Bytes){throw 'PAGE_UNAVAILABLE'}
            # Avoid painting a late result after the registered revision changed.
            if(!@($script:catalog|Where-Object {$_.Case -ceq $v.Doc.Case -and $_.Id -ceq $v.Doc.Id -and $_.Sha -ceq $v.Doc.Sha}).Count){$v.Frame.Close();return}
            $p=$received[0]
            Set-ArtCraftPreviewBitmap $v.Box ([byte[]]$p.Bytes)
            $ratio=$v.Box.Image.Width/[double]$v.Box.Image.Height
            if($p.Ratio -gt 0 -and [Math]::Abs($ratio/$p.Ratio-1) -lt .025){$v.Boxes=@($p.Boxes)}
            $v.Notice.Text=if($v.Boxes.Count){'원문 일치 위치 '+$v.Boxes.Count+'곳'}else{'원문 이미지를 표시했습니다. 강조 위치는 확인하지 못했어요.'}
            $v.Box.Invalidate()
        }catch{$v.Notice.Text='PDFium에서 이 쪽을 표시하지 못했어요.'}
        finally{
            if($v.Ps){$v.Ps.Dispose();$v.Ps=$null}
            $v.Call=$null
        }
    })
    $frame.Add_FormClosed({param($sender,$evt)
        $v=$sender.Tag
        if([object]::ReferenceEquals($script:mrPdfPreview,$sender)){$script:mrPdfPreview=$null}
        $v.Timer.Stop();$v.Timer.Dispose()
        if($v.Ps){
            if($v.Call -and !$v.Call.IsCompleted){try{[void]$v.Ps.BeginStop($null,$null)}catch{}}
            else{$v.Ps.Dispose()}
            $v.Ps=$null
        }
        if($v.Box.Image){$v.Box.Image.Dispose();$v.Box.Image=$null}
    })
    try{
        [void]$ps.AddScript({
            param($mainFile,$root,$doc,$page,$term)
            $ErrorActionPreference='Stop'
            . $mainFile -CoreOnly
            $bytes=Get-ArtCraftPdfPageBytes $root $doc $page ''
            $mark=@{Boxes=@();Ratio=0}
            foreach($hint in $term){
                $mark=Get-ArtCraftPdfHighlight $root $doc $page $hint ''
                if($mark.Boxes.Count){break}
            }
            # Renderer and highlight may use separate reads; both must still bind to this revision.
            $null=if($doc.Ext -ceq '.pdf'){E-OriginalPath $root $doc}else{HPAR-Find $root $doc}
            [pscustomobject]@{Bytes=$bytes;Boxes=$mark.Boxes;Ratio=$mark.Ratio}
        }.ToString()).AddArgument($script:scriptFile).AddArgument($root).AddArgument($Doc).AddArgument($Page).AddArgument($Term)
        $state.Call=$ps.BeginInvoke()
        $placed=MR-PlacePdfPreview $frame ([bool]$DrawingPair)
        $frame.Show($f);$timer.Start()
        $prior=$script:mrPdfPreview;$script:mrPdfPreview=$frame
        if($placed -and $prior -and !$prior.IsDisposed){$prior.Close()}
    }catch{
        $timer.Dispose();$ps.Dispose();$frame.Dispose();throw
    }
}
