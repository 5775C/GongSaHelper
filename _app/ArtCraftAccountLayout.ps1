#Requires -Version 5.1
# Keep the billing notice outside the scrollable cards.
function MAC-Row([string]$Kind,$Controls){
    [pscustomobject]@{Kind=$Kind;Controls=@($Controls|Where-Object {$_})}
}
function MAC-Text([string]$Text){
    $label=[Windows.Forms.Label]::new();$label.Text=$Text;$label.AutoSize=$false
    $label.ForeColor=[Drawing.Color]::FromArgb(77,91,112)
    return ,$label
}
function MAC-ResultColor([string]$State){
    switch -CaseSensitive ($State){
        ok {[Drawing.Color]::FromArgb(21,106,61)}
        fail {[Drawing.Color]::Firebrick}
        default {[Drawing.Color]::FromArgb(77,91,112)}
    }
}
function MAC-ResultRow([string]$Key,$Button,[string]$Initial=''){
    $label=MAC-Text $Initial
    $label.Name='ArtCraftSettingsResult'+$Key
    $script:mpUi.Results[$Key]=$label
    MAC-Row Feedback @($Button,$label)
}
function MAC-Result([string]$Key,[string]$State,[string]$Text){
    $ui=$script:mpUi
    if($ui -and $ui.Results -and $ui.Results.ContainsKey($Key)){
        $label=$ui.Results[$Key]
        if(!$label.IsDisposed){
            $changed=$label.Text -cne $Text
            $label.Text=$Text;$label.ForeColor=MAC-ResultColor $State
            if($changed){
                if($Key -ceq 'Password'){MAC-Header}
                elseif($ui.Body.Tag){MAC-Reflow $ui.Body}
            }
            return
        }
    }
    if($settingsStatus){
        $settingsStatus.Text=$Text
        if($Key -ceq 'Save' -and $script:mrSettingKey -ceq 'Account'){
            $settingsStatus.ForeColor=MAC-ResultColor $State
        }
    }
}
function MAC-JobKey($Job){
    switch -CaseSensitive ($Job.Kind){
        Models {if($Job.Plan){'AccountModels'}else{'ApiModels'}}
        PlanLogin {'Connect'}
        PlanLogout {'Disconnect'}
        LawOcCheck {if($Job.Context.SaveAfter -and !$Job.Context.OnlyLaw){'Save'}else{'LawTest'}}
        ApiProbe {'ApiTest'}
    }
}
function MAC-PlaceFeedback($Button,$Label,[int]$Left,[int]$Top,[int]$Width,[int]$Gap,[double]$Scale){
    $bw=[Math]::Min($Width,(MAC-Width $Button $Scale))
    $bh=[Math]::Max([int](28*$Scale),$Button.Font.Height+8)
    $Button.SetBounds($Left,$Top,$bw,$bh)
    if(!$Label.Text){$Label.SetBounds($Left,$Top,0,0);return $bh}
    $rest=$Width-$bw-$Gap
    if($rest -ge [int](90*$Scale)){
        $lh=[Math]::Max($bh,(MRG-TextHeight $Label $rest))
        $Label.SetBounds(($Left+$bw+$Gap),$Top,$rest,$lh)
        return $lh
    }
    $lh=MRG-TextHeight $Label $Width
    $Label.SetBounds($Left,($Top+$bh+$Gap),$Width,$lh)
    ($bh+$Gap+$lh)
}
function MAC-Card($Surface,[string]$Name,[string]$Title,$Rows){
    $box=[Windows.Forms.GroupBox]::new()
    $box.Name=$Name;$box.Text=$Title;$box.AccessibleName=$Title
    $box.ForeColor=[Drawing.Color]::FromArgb(32,61,92)
    $Surface.Controls.Add($box)
    $tab=0
    foreach($row in $Rows){
        foreach($c in $row.Controls){$c.AutoSize=$false;$box.Controls.Add($c);$c.TabIndex=$tab;$tab++}
    }
    [pscustomobject]@{Box=$box;Rows=@($Rows)}
}
function MAC-Width($Control,[double]$Scale){
    $flags=[Windows.Forms.TextFormatFlags]::SingleLine -bor [Windows.Forms.TextFormatFlags]::NoPrefix
    $text=[Windows.Forms.TextRenderer]::MeasureText($Control.Text,$Control.Font,[Drawing.Size]::Empty,$flags).Width
    $extra=if($Control -is [Windows.Forms.CheckBox]){26}else{18}
    [int][Math]::Ceiling($text+($extra*$Scale))
}
function MAC-LayoutCard($Card,[int]$Width,[double]$Scale){
    $box=$Card.Box;$left=[int](12*$Scale);$gap=[int](6*$Scale)
    $w=[Math]::Max(120,($Width-2*$left));$y=[int](24*$Scale)
    $box.SuspendLayout()
    try{
        foreach($row in $Card.Rows){
            $cs=$row.Controls
            if(!$cs.Count){continue}
            if($row.Kind -eq 'Text'){
                $h=MRG-TextHeight $cs[0] $w
                $cs[0].SetBounds($left,$y,$w,$h);$y+=$h+$gap
            }elseif($row.Kind -eq 'Feedback'){
                $y+=(MAC-PlaceFeedback $cs[0] $cs[1] $left $y $w $gap $Scale)+$gap
            }elseif($row.Kind -eq 'Field'){
                $h=[Math]::Max([int](26*$Scale),$cs[0].PreferredHeight)
                $bw=if($cs.Count -gt 1){MAC-Width $cs[1] $Scale}else{0}
                if($bw -and $w-$bw-$gap -ge [int](138*$Scale)){
                    $fw=$w-$bw-$gap
                    $cs[0].SetBounds($left,$y,$fw,$h)
                    $cs[1].SetBounds($left+$fw+$gap,$y,$bw,$h)
                }else{
                    $cs[0].SetBounds($left,$y,$w,$h)
                    if($bw){$y+=$h+$gap;$cs[1].SetBounds($left,$y,[Math]::Min($bw,$w),$h)}
                }
                $y+=$h+$gap
            }else{
                $x=0;$lineHeight=0
                foreach($c in $cs){
                    $cw=[Math]::Min($w,(MAC-Width $c $Scale))
                    $ch=[Math]::Max([int](27*$Scale),$c.Font.Height+6)
                    if($x -gt 0 -and $x+$cw -gt $w){$y+=$lineHeight+$gap;$x=0;$lineHeight=0}
                    $c.SetBounds($left+$x,$y,$cw,$ch)
                    $x+=$cw+$gap;$lineHeight=[Math]::Max($lineHeight,$ch)
                }
                $y+=$lineHeight+$gap
            }
        }
    }finally{$box.ResumeLayout($false)}
    [int]($y+$gap)
}
function MAC-Reflow($Stack){
    if(!$Stack -or !$Stack.Tag -or $Stack.Tag.Busy -or $Stack.ClientSize.Width -lt 220){return}
    $u=$Stack.Tag;$u.Busy=$true
    $scale=[Math]::Max(1.0,$Stack.Font.GetHeight()/13.0)
    $gap=[int](12*$scale)
    $w=[Math]::Max(200,($Stack.ClientSize.Width-$Stack.Padding.Horizontal-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth-4))
    $pair=$w -ge [int](570*$scale)
    $u.Surface.SuspendLayout()
    try{
        $cw=if($pair){[int][Math]::Floor(($w-$gap)/2)}else{$w}
        $top=if($u.CostOverview){(MAC-PlaceCostOverview $u.CostOverview $w)+$gap}else{0}
        $y=$top
        foreach($card in $u.Account,$u.Api){
            $h=MAC-LayoutCard $card $cw $scale
            $card.Box.SetBounds(0,$y,$cw,$h);$y+=$h+$gap
        }
        $x=if($pair){$cw+$gap}else{0}
        $right=if($pair){$top}else{$y}
        foreach($card in $u.Gemini,$u.Claude){
            $h=MAC-LayoutCard $card ($w-$x) $scale
            $card.Box.SetBounds($x,$right,($w-$x),$h);$right+=$h+$gap
        }
        if(!$pair){$y=$right}
        $lh=MAC-LayoutCard $u.Law $cw $scale
        $u.Law.Box.SetBounds(0,$y,$cw,$lh)
        $bottom=[Math]::Max($y+$lh,$right)
        $ah=MAC-PlaceFeedback $u.Advanced $u.AdvancedResult 0 ($bottom+$gap) $w $gap $scale
        $u.Surface.Size=[Drawing.Size]::new($w,($bottom+$gap+$ah+2))
        $u.Columns=if($pair){2}else{1}
        $Stack.AutoScrollMinSize=[Drawing.Size]::new(0,$u.Surface.Height+$Stack.Padding.Vertical)
    }finally{$u.Surface.ResumeLayout($false);$u.Busy=$false}
}
function MAC-Header {
    $ui=$script:mpUi
    if(!$ui -or $ui.Head.IsDisposed){return}
    $head=$ui.Head;$w=[Math]::Max(180,($head.ClientSize.Width-32))
    $h=MRG-TextHeight $ui.Warning $w
    $y=6
    if($ui.PasswordButton){
        $y+=(MAC-PlaceFeedback $ui.PasswordButton $ui.Results.Password 16 $y $w 6 1.0)+5
    }
    $ui.Warning.SetBounds(16,$y,$w,$h)
    $head.Height=$ui.Warning.Bottom+6
}
function MAC-ScrollLaw($Panel){
    $stack=$script:mpUi.Body
    if(!$stack -or !$stack.Tag.Law){return}
    $stack.AutoScrollPosition=[Drawing.Point]::new(0,$stack.Tag.Law.Box.Top)
}
function MAC-BillingNotice {
    @(
        '⚠ 반복 검토는 ChatGPT 계정 연동(Work·Codex)을 권장합니다. 계정 한도가 적용되며, API 사용료는 구독료와 별도로 청구됩니다.'
        'API 요청 전 예상 요금을 확인하세요. 학습용 데이터 공유를 끈 유료 프로젝트만 사용하세요.'
    ) -join [Environment]::NewLine
}
function MAC-CostRows {
    $scenario=@(
        @{name='drawing.pdf';kind='document';role='도면 PDF';pdfPages=24}
        @{name='specification.pdf';kind='document';role='시방서';pdfPages=24}
    )
    $providers=@(
        @{Route='ApiKey';Name='OpenAI';Models=@('GPT-6.3 Astra','GPT-6.2 Sol')}
        @{Route='Gemini';Name='Google';Models=@('Gemini 4 Carbon','Gemini 4 Neon')}
        @{Route='Claude';Name='Anthropic';Models=@('Claude Opus 5.5','Claude Sonnet 5.5')}
    )
    foreach($p in $providers){
        $ids=@(AVP-ProviderModels $p.Route)
        if($ids.Count -ne 2){continue}
        $draw=AVP-PageQuote $ids[0];$doc=AVP-PageQuote $ids[1]
        for($i=0;$i -lt 2;$i++){
            $id=$ids[$i]
            $rate=Get-ArtCraftApiRates $id
            $prep=$null;$question=$null
            if($rate -and $rate.Input -gt 0 -and $rate.Output -gt 0){
                $question=ACQ-ForecastValue ((244000d*$rate.Input+11700d*$rate.Output)/1000000d)
                if($null -ne $draw -and $null -ne $doc){
                    $base=Get-ArtCraftInitialReviewEstimate $id $scenario -SectionReview
                    $prep=ACQ-Round (ACQ-ForecastValue ($base.Raw+2d*$draw+2d*$doc))
                }
            }
            [pscustomobject]@{Provider=$p.Name;Model=$p.Models[$i];Preprocess=$prep;Question=$question}
        }
    }
}
function MAC-CostText($Usd,$Rate=(AFX-Read).latest){
    if($null -eq $Usd){return '미확인'}
    '$'+([decimal]$Usd).ToString('0.00',[Globalization.CultureInfo]::InvariantCulture)+(AFX-Suffix ([decimal]$Usd) $Rate)
}
function MAC-RefreshFxCostOverview($u){
    if(!$u -or $u.Box.IsDisposed){return}
    $rate=(AFX-Read).latest
    $u.Title.Text=if($rate){'모델별 예상 요금 (달러 / 원화 참고)'}else{'모델별 예상 요금 (USD)'}
    $u.Note.Text=$u.BaseNote+[Environment]::NewLine+(AFX-Note $rate)
    for($i=0;$i -lt $u.Rows.Count;$i++){
        $u.Grid.Rows[$i].Cells['Prep'].Value=MAC-CostText $u.Rows[$i].Preprocess $rate
        $u.Grid.Rows[$i].Cells['Question'].Value=MAC-CostText $u.Rows[$i].Question $rate
    }
}
function MAC-NewCostOverview($Surface){
    $box=[Windows.Forms.Panel]::new();$box.Name='ArtCraftModelCostPanel'
    $title=MAC-Text '모델별 예상 요금 (USD)';$title.Font=[Drawing.Font]::new($Surface.Font,[Drawing.FontStyle]::Bold)
    $notice=MAC-Text ('⚠ 대략적인 금액입니다.'+[Environment]::NewLine+'요청 조건에 따라 차이가 크게 발생할 수 있습니다.')
    $notice.Name='ArtCraftModelCostEstimateCaution';$notice.AccessibleName='대략적인 예상 요금 안내'
    $notice.BackColor=[Drawing.Color]::FromArgb(255,244,191)
    $notice.ForeColor=[Drawing.Color]::FromArgb(108,72,0)
    $notice.Padding=[Windows.Forms.Padding]::new(8,4,8,4)
    $notice.TextAlign='MiddleLeft'
    $grid=[Windows.Forms.DataGridView]::new();$grid.Name='ArtCraftModelCostTable';$grid.AccessibleName='모델별 자료 전처리와 질문 예상 요금'
    $grid.ReadOnly=$true;$grid.AllowUserToAddRows=$false;$grid.AllowUserToDeleteRows=$false
    $grid.AllowUserToResizeRows=$false;$grid.AllowUserToOrderColumns=$false
    $grid.MultiSelect=$false;$grid.RowHeadersVisible=$false;$grid.ScrollBars='Horizontal'
    $grid.AutoSizeColumnsMode='Fill';$grid.BackgroundColor=[Drawing.Color]::White
    $grid.BorderStyle='FixedSingle';$grid.ColumnHeadersHeightSizeMode='DisableResizing'
    $grid.RowsDefaultCellStyle.BackColor=[Drawing.Color]::White
    $grid.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(243,247,252)
    foreach($def in @(@{Key='Provider';Label='제공사';Width=72;Weight=21},@{Key='Model';Label='권장 모델';Width=138;Weight=37},
            @{Key='Prep';Label='자료 전처리';Width=143;Weight=28},@{Key='Question';Label='질문 1건';Width=138;Weight=26})){
        $c=[Windows.Forms.DataGridViewTextBoxColumn]::new()
        $c.Name=$def.Key;$c.HeaderText=$def.Label;$c.MinimumWidth=$def.Width;$c.FillWeight=$def.Weight;$c.SortMode='NotSortable'
        if($def.Key -in 'Prep','Question'){$c.DefaultCellStyle.Alignment='MiddleRight';$c.HeaderCell.Style.Alignment='MiddleRight'}
        [void]$grid.Columns.Add($c)
    }
    $rows=@(MAC-CostRows)
    foreach($row in $rows){[void]$grid.Rows.Add([object[]]@($row.Provider,$row.Model,'',''))}
    $box.Controls.AddRange([Windows.Forms.Control[]]@($title,$notice,$grid))
    $note=MAC-Text (('전처리 예시: 도면 PDF·시방서 각 24쪽, AI 쪽별 판독은 각 2쪽, 예비검토 포함. 로컬 추출 자체는 과금되지 않습니다.'),('질문 예시: 1건 누적 입력 24.4만·출력 1.17만 토큰. 예상 요금은 앱 단가 기준 근사치이며 실제 청구액과 다를 수 있습니다.') -join [Environment]::NewLine)
    $detailCaution=MAC-Text '⚠ 서비스별 캐시 재사용 여부와 요청에서 참고하는 파일에 따라 실제 요금이 크게 달라질 수 있습니다. 위 금액은 참고용입니다.'
    $detailCaution.Name='ArtCraftModelCostDetailCaution'
    $detailCaution.ForeColor=[Drawing.Color]::FromArgb(108,72,0)
    $box.Controls.Add($note)
    $box.Controls.Add($detailCaution)
    $Surface.Controls.Add($box)
    $u=[pscustomobject]@{Box=$box;Title=$title;Notice=$notice;Grid=$grid;Note=$note;DetailCaution=$detailCaution;BaseNote=$note.Text;Rows=$rows}
    MAC-RefreshFxCostOverview $u
    $u
}
function MAC-PlaceCostOverview($u,[int]$Width){
    if(!$u){return 0}
    $u.Box.SuspendLayout()
    try{
        $inner=[Math]::Max(160,$Width)
        $noticeW=[Math]::Min($inner,[Math]::Max(350,8+$u.Notice.Font.Height*28))
        $noticeH=(MRG-TextHeight $u.Notice ([Math]::Max(1,$noticeW-$u.Notice.Padding.Horizontal)))+$u.Notice.Padding.Vertical
        $titleWidth=[Math]::Max(1,$inner-8-$noticeW)
        $titleNeeded=[Windows.Forms.TextRenderer]::MeasureText($u.Title.Text,$u.Title.Font).Width
        if($titleWidth -ge $titleNeeded){
            $titleH=MRG-TextHeight $u.Title $titleWidth
            $u.Title.SetBounds(0,0,$titleWidth,$titleH)
            $u.Notice.SetBounds(($inner-$noticeW),0,$noticeW,$noticeH)
        }else{
            $titleH=MRG-TextHeight $u.Title $inner
            $u.Title.SetBounds(0,0,$inner,$titleH)
            $u.Notice.SetBounds(($inner-$noticeW),($titleH+4),$noticeW,$noticeH)
        }
        $headerBottom=[Math]::Max($u.Title.Bottom,$u.Notice.Bottom)
        $rowH=[Math]::Max(24,($u.Grid.Font.Height+8))
        foreach($row in $u.Grid.Rows){$row.Height=$rowH}
        $u.Grid.ColumnHeadersHeight=$rowH
        $min=0
        foreach($column in $u.Grid.Columns){$min+=$column.MinimumWidth}
        $scroll=if($inner -lt ($min+3)){[Windows.Forms.SystemInformation]::HorizontalScrollBarHeight}else{0}
        $u.Grid.SetBounds(0,$headerBottom+4,$inner,([int]($rowH*($u.Grid.Rows.Count+1)+$scroll+3)))
        $noteH=MRG-TextHeight $u.Note $inner
        $u.Note.SetBounds(0,$u.Grid.Bottom+4,$inner,$noteH)
        $detailH=MRG-TextHeight $u.DetailCaution $inner
        $u.DetailCaution.SetBounds(0,($u.Note.Bottom+4),$inner,$detailH)
        $u.Box.SetBounds(0,0,$Width,($u.DetailCaution.Bottom+2))
        [int]$u.Box.Height
    }finally{$u.Box.ResumeLayout($false)}
}
function MAC-Settings($Panel,$Controls,[string]$InitialStatus){
    $Stack=[Windows.Forms.Panel]::new();$Stack.AutoScroll=$true;$Stack.Dock='Fill'
    $Stack.Padding=[Windows.Forms.Padding]::new(16,4,16,10)
    $head=[Windows.Forms.Panel]::new();$head.Dock='Top'
    $warning=MAC-Text (MAC-BillingNotice)
    $warning.Name='ArtCraftBillingNotice';$warning.Font=[Drawing.Font]::new($Panel.Font,[Drawing.FontStyle]::Bold)
    $warning.ForeColor=[Drawing.Color]::Firebrick
    $Panel.Controls.Add($Stack);$Panel.Controls.Add($head)
    $head.Controls.Add($warning)
    $prefs=try{if(!$SmokeTest -and !$QuestionFirstSmoke){[IO.File]::ReadAllText((MPU-PreferencePath))|ConvertFrom-Json -ErrorAction Stop}}catch{$null}
    $desired=if($prefs.Route -cin 'ApiKey','ChatGPTPlan','Gemini','Claude'){$prefs.Route}elseif($provider.SelectedIndex -eq 1){'ApiKey'}else{'ChatGPTPlan'}
    $password=[Windows.Forms.Button]::new();$password.Text=APW-Caption;$password.Name='ArtCraftApiRequestPassword'
    $password.AccessibleDescription='선택 설정입니다. 켜면 유료 채팅 전송이나 자료 분석 시작 때 한 번 확인합니다. ChatGPT 계정 연동과 모델 목록 조회에는 적용하지 않습니다.'
    $password.Add_Click({param($sender,$ev);APW-Edit $sender;MAC-Header})
    $head.Controls.Add($password)
    $passwordResult=MAC-Text ''; $passwordResult.Name='ArtCraftSettingsResultPassword';$head.Controls.Add($passwordResult)
    $script:mpUi=@{Rows=@{};Results=@{Password=$passwordResult};Body=$Stack;Head=$head;Warning=$warning;OpenKey=$Controls.Key;Desired=$desired;Connected=$false;PasswordButton=$password}
    $Controls.Key.Add_TextChanged({MPU-Refresh})
    $head.Add_ClientSizeChanged({MAC-Header})
    $Panel.Add_VisibleChanged({param($sender,$ev);if($sender.Visible){if($script:mpUi.PasswordButton){$script:mpUi.PasswordButton.Text=APW-Caption};MAC-Header;MPU-Refresh -CheckAccount;MAC-Reflow $script:mpUi.Body}})
    $surface=[Windows.Forms.Panel]::new();$surface.Name='ArtCraftAccountSettingsGrid'
    $surface.Location=[Drawing.Point]::new(16,4)
    $Stack.Controls.Add($surface)
    $costOverview=MAC-NewCostOverview $surface
    $account=MAC-Card $surface 'ArtCraftChatGptAccountCard' 'ChatGPT 계정 연동 (Work·Codex)' @(
        (MAC-Row Text (MAC-Text '계정의 Work·Codex 한도를 사용합니다.'))
        (MAC-ResultRow Connect $Controls.Connect)
        (MAC-Row Actions @($Controls.Probe,$Controls.Cancel))
        (MAC-ResultRow Disconnect $Controls.Disconnect)
        (MAC-Row Text $Controls.Trace)
        (MAC-Row Text (MAC-Text '계정 기본 모델 · 조회는 선택 사항'))
        (MAC-Row Field $Controls.AccountModel)
        (MAC-ResultRow AccountModels $Controls.AccountModels)
    )
    $apiRows=@(
        (MAC-Row Text (MAC-Text 'API 키'))
        (MAC-Row Field $Controls.Key)
        (MAC-Row Actions @($Controls.Remember,$Controls.ApiGuide))
        (MAC-Row Text (MAC-Text '기본 모델 · 조회는 선택 사항'))
        (MAC-Row Field $Controls.ApiModel)
        (MAC-ResultRow ApiTest $Controls.ApiTest)
    )
    if($InitialStatus){$apiRows+=@(MAC-Row Text (MAC-Text $InitialStatus))}
    $api=MAC-Card $surface 'ArtCraftOpenAiApiCard' 'OpenAI API' $apiRows
    $gem=MPU-Card $surface Gemini $prefs
    $claude=MPU-Card $surface Claude $prefs
    $script:mpUi.SavedPrefs=MPU-Preferences $script:mpUi
    $apply=[Windows.Forms.LinkLabel]::new()
    $apply.Name='ArtCraftLawApply';$apply.Text='법제처 OC 발급 신청 ↗'
    $apply.Add_LinkClicked({try{Start-Process -FilePath 'https://open.law.go.kr/LSO/openApi/cuAskList.do' -ErrorAction Stop}catch{$settingsStatus.Text='공식 신청 페이지를 열 수 없습니다. 기본 브라우저를 확인하세요.'}})
    $guide=[Windows.Forms.LinkLabel]::new();$guide.Text='OPEN API 이용 안내 ↗';$guide.Name='ArtCraftLawGuide'
    $guide.Add_LinkClicked({try{Start-Process -FilePath 'https://open.law.go.kr/LSO/openApi/guideList.do' -ErrorAction Stop}catch{$settingsStatus.Text='기본 브라우저를 확인하세요.'}})
    $law=MAC-Card $surface 'ArtCraftLawApiCard' '법제처 API' @(
        (MAC-Row Text (MAC-Text '질문과 시방서 검토에 관련된 법령과 조문 원문을 조회합니다. 신청한 API 인증값(OC)을 입력하세요.'))
        (MAC-Row Field $Controls.LawOc)
        (MAC-ResultRow LawTest $Controls.LawTest)
        (MAC-Row Actions @($apply,$guide))
        (MAC-Row Text (MAC-Text '국가법령정보 공동활용 로그인 후 OPEN API → OPEN API 신청을 선택하세요.'))
    )
    $advanced=[Windows.Forms.Button]::new();$advanced.Text='고급 설정';$advanced.Name='ArtCraftApiAdvancedSettings'
    $advanced.AccessibleName='고급 설정 · API 모델 ID 수동 등록'
    $advanced.Add_Click({param($sender,$ev);MPU-EditManualModels ($sender.FindForm())})
    $surface.Controls.Add($advanced)
    $advancedResult=MAC-Text ''; $advancedResult.Name='ArtCraftSettingsResultAdvanced';$surface.Controls.Add($advancedResult)
    $script:mpUi.Results['Advanced']=$advancedResult
    $Stack.Tag=[pscustomobject]@{Surface=$surface;CostOverview=$costOverview;Account=$account;Api=$api;Gemini=$gem;Claude=$claude;Law=$law;Advanced=$advanced;AdvancedResult=$advancedResult;Busy=$false;Columns=0}
    $script:afxCostStack=$Stack
    foreach($ctl in @($Controls.Trace,$Controls.Connect)){
        $ctl.Add_TextChanged({MAC-Reflow $script:mpUi.Body;MPU-Refresh -CheckAccount})
    }
    $Stack.Add_ClientSizeChanged({param($sender,$ev);MAC-Reflow $sender})
    MAC-Header;MAC-Reflow $Stack;MPU-Refresh -CheckAccount
}
