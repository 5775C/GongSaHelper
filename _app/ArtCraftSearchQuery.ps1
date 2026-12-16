#Requires -Version 5.1
# A small search grammar, not executable SQL. Every user token becomes an AD-Literal.
function AUQ-Fail {throw '검색식 문법을 확인해 주세요. 옆의 쿼리 도움말에서 예시를 볼 수 있어요.'}
function AUQ-Advanced([string]$Text){
    [bool]($Text -match '(?i)(?:^|[\s(])(?:AND|OR|IN)(?=$|[\s(),])' -or $Text.Contains('"'))
}
function AUQ-Tokens([string]$Text){
    if(!$Text.Trim() -or $Text.Length -gt 360 -or $Text -match '[\x00-\x1f]'){AUQ-Fail}
    $pattern='\G(?:\s+|(?<quoted>"(?:[^"]|"")*")|(?<punct>[(),])|(?<word>[^\s"(),]+))'
    $matches=[regex]::Matches($Text,$pattern)
    $end=0;$tokens=[Collections.Generic.List[object]]::new()
    foreach($m in $matches){
        if($m.Index -ne $end){AUQ-Fail}
        $end=$m.Index+$m.Length
        if($m.Groups['quoted'].Success){
            $value=$m.Value.Substring(1,$m.Value.Length-2).Replace('""','"')
            if(!$value.Trim() -or $value.Length -gt 120){AUQ-Fail}
            $tokens.Add([pscustomobject]@{Kind='text';Value=$value})
        }elseif($m.Groups['punct'].Success){$tokens.Add([pscustomobject]@{Kind=$m.Value;Value=$m.Value})}
        elseif($m.Groups['word'].Success){
            $tag=$m.Value.ToUpperInvariant()
            if($m.Value.Length -gt 120){AUQ-Fail}
            $kind=if($tag -cin 'AND','OR','IN'){$tag}elseif($m.Value -ceq '파일' -or $tag -ceq 'FILE'){'field'}elseif($m.Value -ceq '분류'){'category'}else{'text'}
            $tokens.Add([pscustomobject]@{Kind=$kind;Value=$m.Value})
        }
    }
    if($end -ne $Text.Length -or !$tokens.Count -or $tokens.Count -gt 72){AUQ-Fail}
    $tokens.Add([pscustomobject]@{Kind='end';Value=''})
    return ,$tokens.ToArray()
}
function AUQ-Current($State){$State.Tokens[$State.At]}
function AUQ-Literal($State,[string]$Kind='text'){
    $t=AUQ-Current $State
    if($t.Kind -cnotin 'text','field','category'){AUQ-Fail}
    $State.At++;$State.Leaves++
    if($State.Leaves -gt 24){AUQ-Fail}
    if($Kind -ceq 'text'){$State.HasText=$true}
    if($Kind -ceq 'category' -and $t.Value -cnotin @(AUQ-Roles)){AUQ-Fail}
    [pscustomobject]@{Kind=$Kind;Value=[string]$t.Value}
}
function AUQ-Primary($State,[int]$Depth){
    if($Depth -gt 6){AUQ-Fail}
    $kind=(AUQ-Current $State).Kind
    if($kind -ceq '('){
        $State.At++
        $node=AUQ-Expr $State ($Depth+1)
        if((AUQ-Current $State).Kind -cne ')'){AUQ-Fail}
        $State.At++;return $node
    }
    $field=($kind -cin 'field','category' -and $State.Tokens[($State.At+1)].Kind -ceq 'IN')
    if($field -or $kind -ceq 'IN'){
        $termKind=if(!$field){'text'}elseif($kind -ceq 'category'){'category'}else{'file'}
        if($field){$State.At++}
        $State.At++
        if((AUQ-Current $State).Kind -cne '('){AUQ-Fail}
        $State.At++
        $terms=[Collections.Generic.List[object]]::new()
        while($true){
            $terms.Add((AUQ-Literal $State $termKind))
            if($terms.Count -gt 12){AUQ-Fail}
            $k=(AUQ-Current $State).Kind
            if($k -ceq ')'){$State.At++;break}
            if($k -cne ','){AUQ-Fail}
            $State.At++
        }
        return [pscustomobject]@{Kind='OR';Nodes=$terms.ToArray()}
    }
    AUQ-Literal $State
}
function AUQ-And($State,[int]$Depth){
    $terms=[Collections.Generic.List[object]]::new()
    $terms.Add((AUQ-Primary $State $Depth))
    while($true){
        $k=(AUQ-Current $State).Kind
        if($k -ceq 'AND'){$State.At++}
        elseif($k -cnotin 'text','field','category','IN','('){break}
        $terms.Add((AUQ-Primary $State $Depth))
    }
    if($terms.Count -eq 1){return $terms[0]}
    [pscustomobject]@{Kind='AND';Nodes=$terms.ToArray()}
}
function AUQ-Expr($State,[int]$Depth){
    $terms=[Collections.Generic.List[object]]::new()
    $terms.Add((AUQ-And $State $Depth))
    while((AUQ-Current $State).Kind -ceq 'OR'){
        $State.At++;$terms.Add((AUQ-And $State $Depth))
    }
    if($terms.Count -eq 1){return $terms[0]}
    [pscustomobject]@{Kind='OR';Nodes=$terms.ToArray()}
}
function AUQ-Parse([string]$Text){
    $state=[pscustomobject]@{Tokens=(AUQ-Tokens $Text);At=0;Leaves=0;HasText=$false}
    $tree=AUQ-Expr $state 0
    if((AUQ-Current $state).Kind -cne 'end'){AUQ-Fail}
    [pscustomobject]@{Tree=$tree;HasText=$state.HasText}
}
function AUQ-Sql($Node,[ValidateSet('searchable','cell')][string]$Scope='searchable'){
    $content=if($Scope -ceq 'cell'){"coalesce(c.value,'')||' '||coalesce(c.formula,'')||' '||h.name||'!'||c.address"}else{'searchable'}
    $name=if($Scope -ceq 'cell'){'d.n'}else{'n'}
    switch -CaseSensitive ($Node.Kind){
        'text' {"instr(lower($content),lower($(AD-Literal ([string]$Node.Value))))>0"}
        'file' {"lower($name)=lower($(AD-Literal ([string]$Node.Value)))"}
        'category' {
            $v=AD-Literal ([string]$Node.Value)
            if($Scope -ceq 'cell'){"d.r=$v"}
            else{"i IN (SELECT i FROM docs WHERE r=$v UNION ALL SELECT i FROM drawings WHERE r=$v)"}
        }
        {$_ -cin 'AND','OR'} {
            $parts=@(foreach($node0 in $Node.Nodes){AUQ-Sql $node0 $Scope})
            '('+($parts -join (' '+$Node.Kind+' '))+')'
        }
        default {AUQ-Fail}
    }
}
function AUQ-Quote([string]$Text){
    '"'+$Text.Replace('"','""')+'"'
}
function AUQ-Build([string]$All,[string]$Any,[string]$Files,[string[]]$Roles=@()){
    $clauses=[Collections.Generic.List[string]]::new()
    $a=@($All -split '\r?\n'|ForEach-Object {$_.Trim()}|Where-Object {$_}|ForEach-Object {AUQ-Quote $_})
    $b=@($Any -split '\r?\n'|ForEach-Object {$_.Trim()}|Where-Object {$_}|ForEach-Object {AUQ-Quote $_})
    $f0=@($Files -split '\r?\n'|ForEach-Object {$_.Trim()}|Where-Object {$_}|ForEach-Object {AUQ-Quote $_})
    foreach($word in $a){$clauses.Add($word)}
    if($b.Count){$clauses.Add('IN ('+($b -join ', ')+')')}
    if($f0.Count){$clauses.Add('파일 IN ('+($f0 -join ', ')+')')}
    if($Roles.Count){$clauses.Add('분류 IN ('+(@($Roles|ForEach-Object {AUQ-Quote $_}) -join ', ')+')')}
    if(!$clauses.Count){throw '검색어, 파일 또는 자료 분류를 지정하세요.'}
    $text=$clauses -join ' AND '
    [void](AUQ-Parse $text)
    $text
}
function AUQ-HelpText {
    @(
        '통합검색은 SQLite 색인에서 아래 검색식만 지원합니다. SELECT 같은 일반 SQL은 자료 → 데이터베이스에서 사용하세요.'
        ''
        'CCTV 배관   ·   두 단어 모두 포함. AND를 생략해도 같습니다.'
        'CCTV OR 인터폰   ·   둘 중 하나 이상 포함'
        'CCTV AND (배관 OR 배선)   ·   괄호 안을 먼저 계산'
        '"통신 인입"   ·   띄어쓰기까지 이어진 문구를 찾기'
        'IN ("CCTV", "카메라")   ·   목록에서 하나 이상 포함'
        '배관 AND 파일 IN ("시방서.pdf", "통신도면.dwg")   ·   지정한 파일에 한정'
        '배관 AND 분류 IN ("시방서", "도면 PDF")   ·   자료 탭의 분류에 한정'
        ''
        '스캔 PDF의 저장된 AI 판독 결과는 후보로 표시합니다. 숫자·치수는 원본 쪽에서 다시 확인하세요.'
        'AND가 OR보다 우선합니다. AND는 같은 색인 항목(문장·쪽 발췌·셀·도면 개체 등)에 적용됩니다. 연산자를 검색어로 쓰려면 따옴표로 감싸세요.'
    ) -join [Environment]::NewLine
}
function Show-ArtCraftQueryHelp($Owner){
    [void][Windows.Forms.MessageBox]::Show($Owner,(AUQ-HelpText),'통합검색 쿼리 도움말','OK','Information')
}
function AUQ-Roles {
    if($script:ArtCraftIntakeRoles){$script:ArtCraftIntakeRoles}
    else{'시방서','내역·수량','도면 PDF','표·시트','검토·공문','사진·이미지','참고자료'}
    'CAD 도면'
}
function AUQ-CurrentLine($Box){
    $text=[string]$Box.Text;$at=[int]$Box.SelectionStart
    $left=if($at -gt 0){$text.LastIndexOf([char]10,$at-1)+1}else{0}
    $right=$text.IndexOf([char]10,$at)
    if($right -lt 0){$right=$text.Length}
    if($right -gt $left -and $text[$right-1] -eq [char]13){$right--}
    [pscustomobject]@{Start=$left;Length=$right-$left;Text=$text.Substring($left,$right-$left)}
}
function AUQ-Suggest($Form){
    if(!$Form -or !$Form.Tag -or !$Form.Tag.Suggest){return}
    $st=$Form.Tag;$picker=$st.Suggest;$picker.BeginUpdate()
    try{
        $picker.Items.Clear()
        $raw=(AUQ-CurrentLine $st.Boxes[2]).Text.Trim()
        $needle=($raw -replace '^\[\[','' -replace '\]\]$','').Trim()
        $roles=@($st.Roles.CheckedItems)
        $found=@($st.Files|Where-Object {$_.Role -cin $roles -and (!$needle -or $_.Name.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0)}|
            Sort-Object @{Expression={if($_.Name.StartsWith($needle,[StringComparison]::OrdinalIgnoreCase)){0}else{1}}},Name,Role |
            Select-Object -First 40)
        foreach($x in $found){[void]$picker.Items.Add($x)}
        if($picker.Items.Count){$picker.SelectedIndex=0}
    }finally{$picker.EndUpdate()}
}
function AUQ-AcceptFile($Form){
    $st=$Form.Tag;$pick=$st.Suggest.SelectedItem
    if(!$pick){return}
    $box=$st.Boxes[2];$line=AUQ-CurrentLine $box
    $box.Select($line.Start,$line.Length);$box.SelectedText=$pick.Name
    $tail=$line.Start+$pick.Name.Length
    if($tail -eq $box.Text.Length){$box.Select($tail,0);$box.SelectedText=[Environment]::NewLine}
    [void]$box.Focus()
    AUQ-UpdateWizard $Form
}
function AUQ-UpdateWizard($Form){
    if(!$Form -or !$Form.Tag -or !$Form.Tag.Preview){return}
    $st=$Form.Tag
    try{
        $checked=@($st.Roles.CheckedItems)
        if(!$checked.Count){throw '자료 분류를 하나 이상 선택하세요.'}
        $roles=if($checked.Count -lt $st.Roles.Items.Count){$checked}else{@()}
        $files=@($st.Boxes[2].Lines|ForEach-Object {$_.Trim()}|Where-Object {$_}|Select-Object -Unique)
        if($st.HasCatalog){
            foreach($f in $files){
                if(!@($st.Files|Where-Object {$_.Name -ieq $f -and $_.Role -cin $checked}).Count){throw '파일명 후보를 선택하거나 분류 체크를 확인하세요.'}
            }
        }
        $st.Preview.Text=AUQ-Build $st.Boxes[0].Text $st.Boxes[1].Text ($files -join [Environment]::NewLine) $roles
        $st.Info.Text='검색식을 확인한 뒤 실행하세요.';$st.Ok.Enabled=$true
    }catch{$st.Info.Text=$_.Exception.Message;$st.Preview.Clear();$st.Ok.Enabled=$false}
}
function New-ArtCraftQueryWizard($Owner,$Files=$null,[switch]$UseCatalog){
    $form=[Windows.Forms.Form]::new()
    $form.Name='ArtCraftSearchWizard';$form.Text='고급검색 마법사'
    $form.StartPosition='CenterParent';$form.Size=[Drawing.Size]::new(830,565);$form.MinimumSize=[Drawing.Size]::new(670,535)
    if($Owner){$form.Font=$Owner.Font}
    $grid=[Windows.Forms.TableLayoutPanel]::new();$grid.Dock='Fill';$grid.Padding=[Windows.Forms.Padding]::new(14)
    $grid.RowCount=5;$grid.ColumnCount=3
    foreach($width in 27,27,46){[void]$grid.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',$width))}
    foreach($h in 30,-1,55,24,42){[void]$grid.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $form.Controls.Add($grid)
    $boxgroup=[Windows.Forms.TableLayoutPanel]::new();$boxgroup.Dock='Fill';$boxgroup.ColumnCount=1;$boxgroup.RowCount=5
    foreach($h in 20,133,20,56,-1){[void]$boxgroup.RowStyles.Add([Windows.Forms.RowStyle]::new($(if($h -lt 0){'Percent'}else{'Absolute'}),$(if($h -lt 0){100}else{$h})))}
    $grid.Controls.Add($boxgroup,2,1)
    $rolebar=[Windows.Forms.FlowLayoutPanel]::new();$rolebar.Dock='Fill';$rolebar.Margin=[Windows.Forms.Padding]::Empty;$rolebar.WrapContents=$false
    $rlabel=[Windows.Forms.Label]::new();$rlabel.Text='자료 분류';$rlabel.AutoSize=$true;$rolebar.Controls.Add($rlabel)
    foreach($x in @(@{Text='모두 선택';Value=$true},@{Text='모두 해제';Value=$false})){
        $link=[Windows.Forms.LinkLabel]::new();$link.Text=$x.Text;$link.AutoSize=$true;$link.Tag=$x.Value
        $link.Add_LinkClicked({param($o,$e);$f0=$o.FindForm();$list=$f0.Tag.Roles
            for($j=0;$j -lt $list.Items.Count;$j++){$list.SetItemChecked($j,[bool]$o.Tag)}
            AUQ-Suggest $f0;AUQ-UpdateWizard $f0
        })
        $rolebar.Controls.Add($link)
    }
    $boxgroup.Controls.Add($rolebar,0,0)
    $roles=[Windows.Forms.CheckedListBox]::new();$roles.CheckOnClick=$true;$roles.Dock='Fill';$roles.IntegralHeight=$false
    $roles.Name='ArtCraftFindRoles';$roles.AccessibleName='검색할 자료 분류'
    foreach($role in @(AUQ-Roles)){[void]$roles.Items.Add($role,$true)}
    $boxgroup.Controls.Add($roles,0,1)
    $flabel=[Windows.Forms.Label]::new();$flabel.Text='특정 파일명 · 자동완성 (선택 사항)';$flabel.Dock='Fill';$boxgroup.Controls.Add($flabel,0,2)
    $suggest=[Windows.Forms.ListBox]::new();$suggest.Dock='Fill';$suggest.IntegralHeight=$false
    $suggest.Name='ArtCraftFindFileSuggestions';$suggest.AccessibleName='파일명 후보 · 더블클릭으로 입력';$suggest.DisplayMember='Caption';$suggest.HorizontalScrollbar=$true
    $boxgroup.Controls.Add($suggest,0,4)
    $boxes=@(for($i=0;$i -lt 3;$i++){
        $label=[Windows.Forms.Label]::new();$label.Text=@('모두 포함 (AND)','하나 이상 (OR / IN)','지정 파일만 (IN)')[$i];$label.Dock='Fill'
        $grid.Controls.Add($label,$i,0)
        $b=[Windows.Forms.TextBox]::new();$b.Name=@('ArtCraftFindAll','ArtCraftFindAny','ArtCraftFindFiles')[$i];$b.Multiline=$true;$b.AcceptsReturn=$true
        $b.MaxLength=360;$b.ScrollBars='Vertical';$b.Dock='Fill';$b.AccessibleName=$label.Text+' · 한 줄에 하나'
        if($i -eq 2){$boxgroup.Controls.Add($b,0,3)}else{$grid.Controls.Add($b,$i,1)}
        $b
    })
    $preview=[Windows.Forms.TextBox]::new();$preview.Name='ArtCraftFindPreview';$preview.AccessibleName='만들어진 검색식'
    $preview.ReadOnly=$true;$preview.Multiline=$true;$preview.Dock='Fill';$preview.ScrollBars='Vertical';$grid.Controls.Add($preview,0,2);$grid.SetColumnSpan($preview,3)
    $info=[Windows.Forms.Label]::new();$info.Name='ArtCraftFindHint';$info.Dock='Fill';$info.Text='한 줄에 하나씩 입력하세요.';$info.AutoEllipsis=$true
    $grid.Controls.Add($info,0,3);$grid.SetColumnSpan($info,3)
    $actions=[Windows.Forms.FlowLayoutPanel]::new();$actions.Dock='Fill'
    $grid.Controls.Add($actions,0,4);$grid.SetColumnSpan($actions,3)
    $ok=Add-Button $actions '이 검색식으로 검색';$ok.Name='ArtCraftFindApply';$ok.Enabled=$false
    Paint-Primary $ok
    $cancel=Add-Button $actions '취소';$cancel.DialogResult='Cancel';$form.CancelButton=$cancel
    $form.Tag=[pscustomobject]@{Boxes=$boxes;Preview=$preview;Info=$info;Ok=$ok;Roles=$roles;Suggest=$suggest;Files=@($Files);HasCatalog=[bool]$UseCatalog}
    foreach($b in $boxes){$b.Add_TextChanged({param($sender,$e) $f0=$sender.FindForm();if($sender.Name -ceq 'ArtCraftFindFiles'){AUQ-Suggest $f0};AUQ-UpdateWizard $f0})}
    $roles.Add_ItemCheck({param($o,$e);$f0=$o.FindForm();if($f0 -and $f0.IsHandleCreated){
        [void]$f0.BeginInvoke([Action[object]]{param($f1);AUQ-Suggest $f1;AUQ-UpdateWizard $f1},[object[]]@($f0))
    }})
    $boxes[2].Add_KeyUp({param($o,$e);if($e.KeyCode -in 'Left','Right','Home','End'){AUQ-Suggest ($o.FindForm())}})
    $boxes[2].Add_MouseUp({param($o,$e);AUQ-Suggest ($o.FindForm())})
    $boxes[2].Add_KeyDown({
        param($o,$e)
        $f0=$o.FindForm();$x=$f0.Tag.Suggest
        if($x.Items.Count -and $e.KeyCode -eq 'Down' -and !$e.Shift){[void]$x.Focus();$e.SuppressKeyPress=$true}
        elseif($x.Items.Count -and $e.KeyCode -eq 'Enter' -and !$e.Shift -and (AUQ-CurrentLine $o).Text.Trim()){
            AUQ-AcceptFile $f0;$e.SuppressKeyPress=$true
        }
    })
    $suggest.Add_DoubleClick({param($o,$e);AUQ-AcceptFile ($o.FindForm())})
    $suggest.Add_KeyDown({param($o,$e);if($e.KeyCode -eq 'Enter'){AUQ-AcceptFile ($o.FindForm());$e.SuppressKeyPress=$true}})
    $form.Add_Shown({param($o,$e);AUQ-Suggest $o;AUQ-UpdateWizard $o})
    $ok.Add_Click({
        param($sender,$e)
        $f0=$sender.FindForm();$st=$f0.Tag
        if($sender.Enabled -and $st.Preview.Text){$f0.Tag=[string]$st.Preview.Text;$f0.DialogResult='OK'}
    })
    $form
}
function Show-ArtCraftQueryWizard($Owner,$Files){
    $dlg=New-ArtCraftQueryWizard $Owner $Files -UseCatalog
    try{if($dlg.ShowDialog($Owner) -eq 'OK'){return [string]$dlg.Tag}}
    finally{$dlg.Dispose()}
}
