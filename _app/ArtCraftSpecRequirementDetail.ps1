#Requires -Version 5.1

function SDT-Create($Page,$Top){
    $split=STQ-InitSplit 'ArtCraftSpecRequirementSplit' 'Horizontal'
    $split.Panel1.Controls.Add($Top)
    $layout=[Windows.Forms.TableLayoutPanel]::new()
    $layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=4;$layout.Padding=[Windows.Forms.Padding]::new(10,4,10,2)
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',24))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',28))
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',28))
    $head=Make-Label '검토 요구사항 상세';$head.Name='ArtCraftSpecRequirementDetailHead';$head.Dock='Fill'
    $detail=[Windows.Forms.TextBox]::new();$detail.Name='ArtCraftSpecRequirementDetail'
    $detail.AccessibleName='선택한 검토 항목 및 확인한 법제처 내용'
    $detail.Multiline=$true;$detail.ScrollBars='Vertical';$detail.ReadOnly=$true;$detail.WordWrap=$true;$detail.Dock='Fill'
    $list=[Windows.Forms.ComboBox]::new();$list.Name='ArtCraftSpecRequirementLawSources';$list.Dock='Fill'
    $list.DropDownStyle='DropDownList';$list.DisplayMember='Label';$list.AccessibleName='선택한 요구사항의 관련 법령'
    $action=[Windows.Forms.FlowLayoutPanel]::new();$action.Dock='Fill';$action.WrapContents=$false
    $open=Add-Button $action '법령 원문 열기';$open.Name='ArtCraftSpecRequirementLawOpen';$open.Enabled=$false
    $layout.Controls.Add($head,0,0);$layout.Controls.Add($detail,0,1);$layout.Controls.Add($list,0,2);$layout.Controls.Add($action,0,3)
    $split.Panel2.Controls.Add($layout)
    $list.Add_SelectedIndexChanged({param($sender,$ev)
        $u=$script:stUi
        if(!$u -or !$u.DetailState -or $u.DetailUpdating){return}
        SDT-Show $u
    })
    $open.Add_Click({SDT-Open})
    $detail.Add_MouseClick({param($sender,$ev)
        $u=$script:stUi
        if($u -and $u.DetailState){SDT-Queue $u}
    })
    $Page.Add_Disposed({SDT-CancelTimer})
    [pscustomobject]@{Split=$split;Head=$head;Detail=$detail;List=$list;Open=$open}
}
function SDT-Key($row){
    $a=[string]$row.Article;$b=[string]$row.Branch
    if($a -match '^제\s*([1-9]\d{0,3})\s*조(?:\s*의\s*([1-9]\d?))?$'){
        $a=$Matches[1]
        if($Matches[2]){$b=$Matches[2]}
    }
    (([string]$row.Title -replace '\s','')+'|'+(SL-Number $a 9999)+'|'+(SL-Number $b 99)+'|'+(SL-ParagraphNumber ([string]$row.Paragraph)))
}
function SDT-Candidates($Requirement){
    $rows=[Collections.Generic.List[object]]::new()
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $text=[string]$Requirement.Quote
    $intent=Get-ArtCraftReviewIntent $text
    # Avoid silently substituting today's edition when the original provision asks for a historical date.
    if($intent.Historical){return}
    $pat='(?<law>[가-힣A-Za-z][가-힣A-Za-z0-9 ()·.,-]{1,84}(?:법|법률|시행령|시행규칙|조례|규칙|규정|고시|훈령|예규|령))'
    foreach($m in [regex]::Matches($text,('\u300c'+$pat+'\u300d\s*(?:제\s*(?<a>[1-9]\d{0,3})\s*조(?:\s*의\s*(?<b>[1-9]\d?))?)?(?:\s*제\s*(?<p>[1-9]\d{0,2})\s*항)?'))){
        $t=[pscustomobject]@{Title=$m.Groups['law'].Value;Article=$m.Groups['a'].Value;Branch=$m.Groups['b'].Value;Paragraph=$m.Groups['p'].Value;Reason='시방서 원문의 명시 인용'}
        if($t.Paragraph -and !$t.Article){$t.Paragraph=''}
        if($known.Add((SDT-Key $t))){$rows.Add($t)}
        if($rows.Count -ge 3){break}
    }
    if($rows.Count -lt 3){
        # Existing canonical query recognizes exact named laws and defined topics; send their titles/sections only.
        foreach($t in @(Get-ArtCraftLawTargets $intent $text | Where-Object {$_ -and $_.Title})){
            # A bare article in the contract must not be attached to a different law named elsewhere in the same item.
            if($intent.Title -and $t.Article -and !$rows.Count){
                $near=($text -replace '\s','')
                if($near -notmatch ([regex]::Escape(([string]$t.Title -replace '\s',''))+'[」,;:]?\s*제'+[int]$t.Article+'조')){continue}
            }
            $c=[pscustomobject]@{Title=$t.Title;Article=$t.Article;Branch=$t.Branch;Paragraph=0;Reason='원문에 직접 나타난 법령명·관련 주제'}
            if($known.Add((SDT-Key $c))){$rows.Add($c)}
            if($rows.Count -ge 3){break}
        }
    }
    if($rows.Count -lt 3){
        foreach($hint in @($Requirement.Laws|Where-Object {$_ -and $_.Name})){
            $t=[pscustomobject]@{Title=[string]$hint.Name;Article=$hint.Article;Branch=$hint.Branch;Paragraph=$hint.Paragraph;Reason='AI가 제안한 관련 후보'}
            if($t.Title -notmatch '^[가-힣A-Za-z0-9][가-힣A-Za-z0-9 ()·.,-]{1,84}(?:법|법률|시행령|시행규칙|조례|규칙|규정|고시|훈령|예규|령)$'){continue}
            if($known.Add((SDT-Key $t))){$rows.Add($t)}
            if($rows.Count -ge 3){break}
        }
    }
    $rows.ToArray()
}
function SDT-Valid($u,$State){
    if(!$u -or !$State -or !$u.DetailState -or $u.DetailState.Key -cne $State.Key -or !(DT-SameProject $State.Project) -or !(DT-SameProject $u.Project)){return $false}
    $p=$State.Requirement
    if(!$p){return $false}
    [bool](@($script:catalog|Where-Object {$_.Case -ceq $State.Project.Case -and $_.Id -ceq $p.DocId -and $_.Sha -ceq $p.DocSha}).Count -eq 1)
}
function SDT-Show($u){
    if(!$u -or !$u.DetailText -or !$u.DetailState){return}
    $s=$u.DetailState;$r=$s.Requirement
    $lines=[Collections.Generic.List[string]]::new()
    $u.DetailHead.Text='검토 요구사항 상세'
    if(!$r){
        $u.DetailText.Text='왼쪽에서 대항목을 고르면 법제처 후보를 확인합니다. 세부 항목도 같은 조회 결과를 공유합니다.'
        $u.DetailLawList.Items.Clear();$u.DetailOpen.Enabled=$false
        return
    }
    if(!$s.ViewCurrent -or !(SDT-Valid $u $s)){
        $u.DetailText.Text='이 시방서의 개정이 바뀌었어요. 목차를 다시 읽어 주세요.'
        $u.DetailLawList.Items.Clear();$u.DetailOpen.Enabled=$false
        return
    }
    if($r.Title){$lines.Add([string]$r.Title)}
    $lines.Add(('원문: '+$r.DocName+' · '+$r.Location))
    if($r.Quote){$lines.Add([string]$r.Quote)}
    if($r.Summary){$lines.Add('');$lines.Add('AI 요지: '+$r.Summary)}
    if($r.Detail){$lines.Add('확인할 내용: '+$r.Detail)}
    $lines.Add('');$lines.Add('법제처 범위: '+$s.LawScope.Title);$lines.Add('법제처: '+$s.Status)
    $c=$u.DetailLawList.SelectedItem
    if($c){
        $lines.Add([string]$c.Label)
        if($c.AsOf -and $c.Effective){$lines.Add('조회일 / 시행일: '+$c.AsOf+' / '+$c.Effective)}
        if($c.Notice){$lines.Add([string]$c.Notice)}
        if($c.Text){$lines.Add('');$lines.Add([string]$c.Text)}
    }
    $u.DetailOpen.Enabled=[bool]($c -and (SL-IsOfficialLink ([string]$c.Url)))
    $u.DetailText.Text=$lines.ToArray() -join [Environment]::NewLine
}
function SDT-PublishRows($u,$Rows,[string]$Status){
    if(!$u.DetailState){return}
    $state=$u.DetailState
    $u.DetailUpdating=$true;$state.Status=$Status
    try{
        $prior=$u.DetailLawList.SelectedItem
        $preferred=if($state.PreferLaw){$state.PreferLaw}elseif($prior){SDT-Key $prior}else{''}
        $u.DetailLawList.Items.Clear()
        $n=0;$sel=-1;$official=-1
        foreach($r in @(SL-CacheRows $Rows)){
            [void]$u.DetailLawList.Items.Add($r)
            if($preferred -and (SDT-Key $r) -ceq $preferred){$sel=$n}
            if($official -lt 0 -and $r.Url){$official=$n}
            $n++
        }
        if($n){$u.DetailLawList.SelectedIndex=if($sel -ge 0){$sel}elseif($official -ge 0){$official}else{0}}
    }finally{$u.DetailUpdating=$false}
    SDT-Show $u
}
function SDT-Open {
    $u=$script:stUi
    if(!$u -or !(SDT-Valid $u $u.DetailState)){return}
    $c=$u.DetailLawList.SelectedItem
    if(!$c -or !(SL-IsOfficialLink ([string]$c.Url))){return}
    try{Open-LawBrowser ([string]$c.Url)}catch{
        $u.DetailState.Status='법제처 페이지를 열지 못했어요.'
        SDT-Show $u
    }
}
function SDT-CancelTimer {
    if($script:sdtTimer -and !$script:sdtJob){$script:sdtTimer.Stop()}
}
function SDT-Follow($u,$Tag){
    if(!$u -or !$u.DetailSplit){return}
    $req=$Tag.Requirement
    if(!$req -and !$Tag.ReviewGroup){
        $u.DetailState=$null;SDT-CancelTimer
        $u.DetailHead.Text='상세'
        $u.DetailLawList.Items.Clear();$u.DetailOpen.Enabled=$false
        $u.DetailText.Text=if($Tag){(@($Tag.Row.Location,$Tag.Row.Body)|Where-Object {$_}) -join [Environment]::NewLine}else{'왼쪽에서 목차 또는 검토사항을 고르세요.'}
        return
    }
    $old=$u.DetailState
    $scope=if($Tag.LawScope){$Tag.LawScope}else{$req}
    $u.DetailState=[pscustomobject]@{Project=$u.Project;Requirement=$req;LawScope=$scope;Key='';ViewCurrent=$false;Status='';PreferLaw='';Candidates=@();Due=$null}
    if(!$req){
        SDT-CancelTimer
        SDT-Show $u;return
    }
    $s=$u.DetailState
    if(!$u.Project){SDT-Show $u;return}
    $s.Candidates=@(SG-Candidates $scope)
    $candidateStamp=(@($s.Candidates|ForEach-Object {SDT-Key $_}) -join ';')
    $s.Key=E-Hash ([Text.Encoding]::UTF8.GetBytes(([string]$u.Project.Id+'|'+[string]$u.Project.Path+'|'+[string]$scope.DocSha+'|'+[string]$scope.Id+'|'+[string]$scope.HeadingPath+'|'+$candidateStamp)))
    $s.ViewCurrent=SDT-Valid $u $s
    if($Tag.LawCandidate){
        foreach($l in @(SL-CacheRows $req.OfficialLaws)){
            if($l.Label -ceq $Tag.LawCandidate.Label){$s.PreferLaw=SDT-Key $l;break}
        }
    }
    $s.Status='대항목의 관련 법령 후보를 확인하는 중…'
    if($old -and $old.Key -ceq $s.Key -and $old.Status){$s.Status=$old.Status}
    if($scope.SectionScope){$scope.OfficialLaws=@(SG-Existing $scope)}
    SDT-PublishRows $u $scope.OfficialLaws $s.Status
    SDT-Queue $u
}
function SDT-Queue($u){
    $s=$u.DetailState
    if(!(SDT-Valid $u $s)){return}
    if(!$s.Candidates.Count){
        $note=if((Get-ArtCraftReviewIntent ([string]$s.LawScope.Quote)).Historical){'과거 기준일이나 별표가 언급돼 현행 원문으로 자동 대체하지 않았어요.'}else{'확인할 수 있는 법령명이나 후보가 아직 없어요.'}
        SDT-PublishRows $u $s.LawScope.OfficialLaws $note
        return
    }
    if(!$script:sdtCache){$script:sdtCache=@{}}
    $today=Get-ArtCraftKoreaDay
    $key=$s.Key+'|'+$today
    $wanted=@($s.Candidates|ForEach-Object {SDT-Key $_})
    $cached=$script:sdtCache[$key]
    if($cached -and $cached.Expires -gt [DateTime]::UtcNow){
        SDT-PublishRows $u $cached.Rows $cached.Status
        return
    }
    $disk=@(SL-CacheRows $s.LawScope.OfficialLaws)
    try{$disk+=@(Read-ArtCraftSpecLawCache $s.Project (SRU-LawKey $s.LawScope))}catch{}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $present=@(foreach($r in $disk){
        $k=SDT-Key $r
        if($r.AsOf -ceq $today -and $r.Url -and $wanted -ccontains $k -and $seen.Add($k)){$r}
    })
    if($present.Count -eq $wanted.Count){
        SDT-PublishRows $u $present '오늘 확인한 공식 원문을 표시합니다. 적용 여부는 별도 검토가 필요합니다.'
        return
    }
    if((Get-ArtCraftActiveLawOc) -notmatch '^[A-Za-z0-9._-]{1,80}$'){
        SDT-PublishRows $u $present '설정에서 법제처 API OC를 입력하면 자동 확인합니다.'
        return
    }
    # Coalesce rapid navigation; a previously started query never overwrites another item's panel.
    if($script:sdtJob -and $script:sdtJob.Key -ceq $key){return}
    $s.Due=[DateTime]::UtcNow.AddMilliseconds(450)
    if(!$script:sdtTimer){
        $script:sdtTimer=[Windows.Forms.Timer]::new();$script:sdtTimer.Interval=150
        $script:sdtTimer.Add_Tick({SDT-Tick})
    }
    $script:sdtTimer.Start()
}
function SDT-Tick {
    $u=$script:stUi
    if($script:sdtJob -and $script:sdtJob.Call.IsCompleted){
        $j=$script:sdtJob;$script:sdtJob=$null
        try{
            $rows=@(SL-CacheRows @($j.Pipe.EndInvoke($j.Call)))
            $good=@($rows|Where-Object Url)
            $status=if($good.Count){'공식 원문 '+$good.Count+'개 확인. 적용 여부는 별도 검토가 필요합니다.'}
                    elseif(@($rows|Where-Object Status -EQ 'lookup_failed').Count){'법제처 API에서 원문을 받지 못했어요. OC와 연결 상태를 확인해 주세요.'}
                    else{'법제처에서 대항목의 정확한 원문을 확인하지 못했어요.'}
            if($script:sdtCache.Count -ge 100){$script:sdtCache.Clear()}
            $script:sdtCache[$j.Key]=[pscustomobject]@{Rows=$rows;Status=$status;Expires=[DateTime]::UtcNow.AddSeconds($(if($good.Count){900}else{90}))}
            if(SDT-Valid $u $j.State){
                if($good.Count){try{[void](Save-ArtCraftSpecLawCache $j.State.Project (SRU-LawKey $j.State.LawScope) $rows)}catch{}}
                SDT-PublishRows $u $rows $status
            }
        }catch{
            if(SDT-Valid $u $j.State){SDT-PublishRows $u @() '법제처 원문 조회에 실패했어요.'}
        }finally{$j.Pipe.Dispose()}
    }
    if($script:sdtJob){return}
    $s=if($u){$u.DetailState}
    if(!(SDT-Valid $u $s) -or !$s.Due){SDT-CancelTimer;return}
    if($s.Due -gt [DateTime]::UtcNow){return}
    $s.Due=$null
    $oc=Get-ArtCraftActiveLawOc
    if($oc -notmatch '^[A-Za-z0-9._-]{1,80}$'){SDT-Queue $u;SDT-CancelTimer;return}
    $p=[PowerShell]::Create()
    try{
        $work={
            param($Main,$Candidates,$Credential)
            $ErrorActionPreference='Stop'
            . $Main -CoreOnly
            Resolve-ArtCraftSpecLawCandidates $Candidates $Credential
        }
        [void]$p.AddScript($work.ToString()).AddArgument($script:scriptFile).AddArgument(@($s.Candidates)).AddArgument($oc)
        $call=$p.BeginInvoke()
        $script:sdtJob=[pscustomobject]@{Pipe=$p;Call=$call;Key=($s.Key+'|'+(Get-ArtCraftKoreaDay));State=$s}
    }catch{
        $p.Dispose();SDT-PublishRows $u @() '법제처 조회를 시작하지 못했어요.'
        SDT-CancelTimer
    }
}
