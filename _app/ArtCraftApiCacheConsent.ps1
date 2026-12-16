#Requires -Version 5.1
# One-question consent for paid OpenAI API cache writes. Nothing is sent from this UI.
function ACC-Notice([string]$Model){
    if(!(Test-ArtCraftCacheModel $Model)){return ''}
    $r=Get-ArtCraftApiRates $Model
    if(!$r -or !$r.Input -or !$r.Write30 -or !$r.Write12 -or !$r.Read){return ''}
    $money={
        param([decimal]$Value)
        '$'+$Value.ToString('0.00##',[Globalization.CultureInfo]::InvariantCulture)
    }
    $price=('{0}  ·  표준 단문 요금, 100만 토큰당' -f $Model)
    $row=('일반 입력 {0} · 캐시 쓰기 30분 {1} → 12시간 {2}' -f (& $money $r.Input),(& $money $r.Write30),(& $money $r.Write12))
    $flat=('캐시 읽기 {0} · 출력 {1} (유지 시간에 따라 바뀌지 않음)' -f (& $money $r.Read),(& $money $r.Output))
    @(
        $price
        $row
        $flat
        ''
        '12시간 요금은 새로 저장되는 토큰에 적용돼요. 살아 있는 30분 캐시를 12시간으로 올릴 때도 해당 부분의 12시간 쓰기 요금이 다시 들고, 앞서 낸 쓰기 비용은 차감되지 않아요.'
        ''
        '유리할 때: 같은 모델과 앞부분이 그대로인 큰 자료를, 30분 캐시가 끊길 간격으로 하루에 여러 번 다시 볼 때예요.'
        '이득이 작을 때: 한두 번만 쓰거나, 30분 안에 계속 이어 묻거나, 모델·자료 개정·순서가 바뀌거나, 공통 부분이 짧을 때예요. 새 질문·검색 결과는 이 앱에서 별도로 캐시하지 않아요.'
        ''
        '일치한 앞부분만 할인되며 캐시 적중은 보장되지 않아요. 긴 문맥 등에서는 단가가 달라질 수 있어요. 이번 API 질문에만 12시간을 적용할까요?'
    ) -join [Environment]::NewLine
}
function ACC-SetChoice($Choice,[int]$Index,[string]$Model=''){
    if(!$Choice.Tag){$Choice.Tag=[pscustomobject]@{Handling=$false;ApprovedModel=''}}
    $state=$Choice.Tag
    $state.Handling=$true
    try{
        $state.ApprovedModel=if($Index -eq 1){$Model}else{''}
        $Choice.SelectedIndex=$Index
    }finally{$state.Handling=$false}
}
function ACC-Register($Choice,$ModelInput){
    ACC-SetChoice $Choice 0
    $Choice.Add_SelectedIndexChanged({param($sender,$ev)
        if(!$sender.Tag.Handling){$sender.Tag.ApprovedModel=''}
    })
}
function ACC-AuthorizedTtl($Choice,$Owner,[string]$Model){
    if($Choice.SelectedIndex -ne 1 -or !(Test-ArtCraftCacheModel $Model)){return '30m'}
    $approved=($Choice.Tag.ApprovedModel -ceq $Model)
    ACC-SetChoice $Choice 0
    if($approved){return '12h'}
    return ''
}
