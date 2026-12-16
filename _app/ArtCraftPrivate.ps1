#Requires -Version 5.1
# Outside project roots, extraction jobs, backups and all evidence catalogs.
function PV-Home {
    Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'GongsaReview\Private'
}
function PV-Root($Project){
    if(!$Project.Id){throw '공사를 먼저 열어 주세요.'}
    $id=E-Hash ([Text.Encoding]::UTF8.GetBytes([string]$Project.Id))
    Join-Path (PV-Home) $id.Substring(0,24)
}
function PV-InVault($File){
    [IO.Path]::GetFullPath($File.FullName).StartsWith(((PV-Home)+'\'),[StringComparison]::OrdinalIgnoreCase)
}
function PV-Store($Project,$Files){
    $root=PV-Root $Project
    $public=@{}
    foreach($row in (@(E-Catalog $Project.Path)+@(Get-ArtCraftDrawingRegistry $Project))){
        if($row.Sha){$public[$row.Sha]=$true}
        if($row.HancomSource.Sha){$public[$row.HancomSource.Sha]=$true}
    }
    foreach($file in $Files){
        if((PV-InVault $file) -or !(Test-ArtCraftIntakeLeaf $file.Name) -or ($file.Extension -notin $script:EAllowed -and $file.Extension -notin '.zip','.dwg','.dxf')){throw 'PRIVATE_FORMAT'}
        $source=[IO.File]::OpenRead($file.FullName)
        try{
            $sha=(Get-FileHash -InputStream $source -Algorithm SHA256 -ErrorAction Stop).Hash
            if($public[$sha]){throw 'PRIVATE_EXISTING'}
            $dir=Join-Path $root $sha
            [void][IO.Directory]::CreateDirectory($dir)
            $dest=Join-Path $dir $file.Name
            if([IO.File]::Exists($dest) -and (Get-FileHash -LiteralPath $dest -ErrorAction Stop).Hash -eq $sha){continue}
            $source.Position=0
            $target=[IO.File]::Open($dest,'CreateNew','Write','None')
            try{$source.CopyTo($target)}finally{$target.Dispose()}
        }finally{$source.Dispose()}
    }
}
function PV-Protected($Root,$Stream,$Blocked=$null){
    $digest=(Get-FileHash -InputStream $Stream -Algorithm SHA256 -ErrorAction Stop).Hash
    if($Blocked -and $Blocked[$digest]){return $true}
    Test-Path -LiteralPath (Join-Path $Root $digest) -PathType Container -ErrorAction Stop
}
function PV-Choose($Owner,$Paths,$Project,$Busy){
    $stats=@{Unsupported=0;Limited=0}
    $files=@(Get-ArtCraftIntakeQueue $Paths $stats)
    if(!$files.Count){[void][Windows.Forms.MessageBox]::Show($Owner,'첨부할 파일이 없습니다.');return}
    $d=[Windows.Forms.Form]::new()
    try{
        $d.Text='첨부 전 민감 지정 · 체크한 파일은 로컬 보관함에만 저장';$d.StartPosition='CenterParent';$d.Font=$Owner.Font
        $d.ClientSize=[Drawing.Size]::new(740,480);$d.MinimumSize=[Drawing.Size]::new(600,400)
        $d.AutoScaleMode='Dpi'
        $intro=[Windows.Forms.Label]::new();$intro.SetBounds(16,12,708,85);$intro.Anchor='Top,Left,Right'
        $intro.Text='☑ 민감자료는 이 PC에만 복사합니다. AI 분석·채팅·검색 근거에서 제외됩니다.'+[Environment]::NewLine+'체크하지 않은 파일은 일반 공사 자료에 등록됩니다. ZIP은 파일 전체에 적용됩니다.'+[Environment]::NewLine+"총 $($files.Count)개 · 건너뜀 $($stats.Unsupported)건 · 제한 $($stats.Limited)건"
        $list=[Windows.Forms.CheckedListBox]::new();$list.Name='PrivateFiles';$list.CheckOnClick=$true
        $list.SetBounds(16,100,708,306);$list.HorizontalScrollbar=$true;$list.Anchor='Top,Bottom,Left,Right'
        foreach($file in $files){[void]$list.Items.Add($file.FullName)}
        $all=[Windows.Forms.CheckBox]::new();$all.Text='전체 민감자료';$all.SetBounds(16,420,180,40);$all.Anchor='Bottom,Left'
        $all.Add_CheckedChanged({for($k=0;$k -lt $list.Items.Count;$k++){$list.SetItemChecked($k,$all.Checked)}})
        $ok=[Windows.Forms.Button]::new();$ok.Text='추가';$ok.DialogResult='OK';$ok.SetBounds(480,420,114,40);$ok.Anchor='Bottom,Right'
        $cancel=[Windows.Forms.Button]::new();$cancel.Text='취소';$cancel.DialogResult='Cancel';$cancel.SetBounds(610,420,114,40);$cancel.Anchor='Bottom,Right'
        $d.Controls.AddRange(@($intro,$list,$all,$ok,$cancel));$d.CancelButton=$cancel
        if($d.ShowDialog($Owner) -ne 'OK'){return}
        if($list.CheckedItems.Count){
            if($Busy -or !$Project -or $script:managedProject.Id -cne $Project.Id){
                [void][Windows.Forms.MessageBox]::Show($Owner,'공사를 열고 기존 첨부가 끝난 뒤 다시 추가하세요. 일반 자료로 등록하지 않았습니다.');return
            }
            try{
                $Owner.UseWaitCursor=$true
                PV-Store $Project @($files[[int[]]@($list.CheckedIndices)])
                Show-ArtCraftIntakeStatus "민감자료 $($list.CheckedItems.Count)개를 이 PC에 보관했습니다. AI 분석 제외"
            }catch{
                $msg=if($_.Exception.Message -eq 'PRIVATE_EXISTING'){'동일한 파일이 일반 자료에 있습니다. 먼저 일반 자료에서 제외하세요. 기존 전송·분석 기록은 회수되지 않습니다.'}else{'민감자료 저장이 중단됐습니다. 파일 형식·경로·저장 공간과 보관함을 확인하세요.'}
                [void][Windows.Forms.MessageBox]::Show($Owner,$msg);return
            }finally{$Owner.UseWaitCursor=$false}
        }
        for($k=0;$k -lt $files.Count;$k++){if(!$list.GetItemChecked($k)){$files[$k].FullName}}
    }finally{$d.Dispose()}
}
