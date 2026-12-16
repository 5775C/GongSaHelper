#Requires -Version 5.1
# The model can provide text, never a DB path, SQL statement, or source scope.
function ACI-Search($State,[string]$Term,[int]$DocOffset=0,[int]$CadOffset=0){
    if($DocOffset -lt -1 -or $DocOffset -gt 1000000 -or $CadOffset -lt -1 -or $CadOffset -gt 1000000 -or ($DocOffset -eq -1 -and $CadOffset -eq -1)){throw 'BAD_SEARCH_OFFSET'}
    $Term=$Term.Trim()
    if($Term.Length -lt 2 -or $Term.Length -gt 120 -or $Term -match '[\x00-\x1f]'){throw 'BAD_SEARCH_TERM'}
    $project=$State.IndexProject
    if(!$project -or $project.Case -cne $State.Case -or [IO.Path]::GetFullPath($project.Path) -ine [IO.Path]::GetFullPath($State.Root)){throw 'PROJECT_INDEX_SCOPE_MISMATCH'}
    $map=@{};$cadMap=@{}
    $docs=@(foreach($id in $State.Map.Keys){
        $d=$State.Map[$id]
        if($d.Case -cne $State.Case -or $d.Id -cnotmatch '^[a-f0-9]{24}$' -or $d.Sha -cnotmatch '^[a-f0-9]{64}$' -or $d.VerifiedLaw){continue}
        $map[$d.Id]=[pscustomobject]@{Ref=[string]$id;Doc=$d}
        $type=if($d.Ext -ceq '.pdf' -and (Get-ArtCraftActionSourceRole $State $id $d) -ceq '도면 PDF'){'@drawing'}else{[string]$d.Ext}
        @{i=[string]$d.Id;s=[string]$d.Sha;n=[string]$d.Name;e=$type}
    })
    $drawings=@(foreach($d in $State.Drawings){
        if($d.Id -cnotmatch '^G[a-f0-9]{32}$' -or $d.Sha -cnotmatch '^[a-f0-9]{64}$'){continue}
        $cadMap[$d.Id]=$d
        @{i=[string]$d.Id;s=[string]$d.Sha;n=[string]$d.Name}
    })
    if(!$docs.Count -and !$drawings.Count){return @{status='no_selected_sources';hits=@()}}
    $scope=@{Documents=(AD-Literal (ConvertTo-Json -InputObject $docs -Compress));Drawings=(AD-Literal (ConvertTo-Json -InputObject $drawings -Compress))}
    try{$result=AUS-Search $project $null $Term -DocOffset ([Math]::Max(0,$DocOffset)) -CadOffset ([Math]::Max(0,$CadOffset)) -ChatSources $scope}catch{
        return @{status='index_unavailable';hits=@();note='Project index not readable. List selected sources and inspect a specific original only if relevant.'}
    }
    if(!$result -or $result.NoIndex){return @{status='index_not_ready';hits=@();note='Index not built. List selected sources and read a specific relevant original. A missing index is not a search miss.'}}
    $hits=@(foreach($hit in @(if($DocOffset -ge 0){$result.Docs})+@(if($CadOffset -ge 0){$result.Cad})){
        $reason=if($hit.phrase_hit -eq 1){'literal_phrase'}elseif($hit.terms_hit -gt $hit.literal_hits){'includes_similar_notation'}else{'matching_terms'}
        $key=[string]$hit.i
        $row=$map[$key]
        if($row -and $row.Doc.Sha -ceq [string]$hit.s){
            $page=0
            if($row.Doc.Ext -ceq '.pdf' -or (HPAR-IsHancom $row.Doc)){
                $page=[int]$hit.pg
                if(!$page -and $row.Doc.Ext -ceq '.pdf' -and [string]$hit.loc -cmatch '^PDF ([1-9][0-9]{0,4})쪽(?:\D|$)'){$page=[int]$Matches[1]}
            }
            $location=ConvertTo-QfSafeLabel ([string]$hit.loc) 110
            $sheet=if($hit.kind -ceq 'excel'){[string]$hit.sheet}else{''}
            $cell=if($hit.kind -ceq 'excel' -and [string]$hit.cell -cmatch '^[A-Z]{1,3}[1-9]\d{0,6}$'){[string]$hit.cell}else{''}
            @{id=$row.Ref;kind=[string]$hit.kind;file=(ConvertTo-QfSafeLabel $row.Doc.Name 140);physical_page=$page;sheet=$sheet;cell=$cell;provenance=$(if($hit.kind -cin 'pdf-visual','drawing-pdf-visual'){'ai_visual_candidate'}else{'local_index'});matched_by=$reason;matched_terms=[int]$hit.terms_hit;location=$location;excerpt=(ConvertTo-QfSafeLabel ([string]$hit.excerpt) 360)}
        }elseif($cadMap[$key] -and $cadMap[$key].Sha -ceq [string]$hit.s){
            $draw=$cadMap[$key]
            # Candidate only: verify geometry and links using the drawing tool.
            @{id=$key;kind='drawing_candidate';file=(ConvertTo-QfSafeLabel $draw.Name 140);matched_by=$reason;matched_terms=[int]$hit.terms_hit;location=(ConvertTo-QfSafeLabel ([string]$hit.loc) 110);excerpt=(ConvertTo-QfSafeLabel ([string]$hit.excerpt) 360)}
        }
    })
    $semantic=@(if($DocOffset -eq 0 -and $CadOffset -eq 0 -and $State.SemReady){SE-ReadCandidates $State $project $Term $map $cadMap $hits})
    $status=if($hits.Count -or $semantic.Count){'candidates'}else{'no_match_in_index'}
    $nextDoc=if($DocOffset -ge 0 -and $result.DocMore){$DocOffset+$result.Size}else{-1}
    $nextCad=if($CadOffset -ge 0 -and $result.CadMore){$CadOffset+$result.Size}else{-1}
    $missing=@(if(!$DocOffset -and !$CadOffset){foreach($item in $result.UnindexedPdf){
        if($map[[string]$item.i]){@{id=$map[[string]$item.i].Ref;file=(ConvertTo-QfSafeLabel ([string]$item.n) 140)}}
    }})
    $reply=@{status=$status;hits=$hits;more=[bool]($nextDoc -ge 0 -or $nextCad -ge 0);next_document_offset=$nextDoc;next_drawing_offset=$nextCad;
        pdf_without_page_index=$missing;additional_unindexed_pdf=[bool](!$DocOffset -and !$CadOffset -and $result.MoreUnindexedPdf);
        note='Search candidates only. Index coverage can be partial. The indexed revision is matched to the catalog, but original bytes were not opened by this search. Confirm the exact target and source text/image before concluding.'}
    if($semantic.Count){$reply.semantic_hits=$semantic;$State.SemUsedCount=[int]$State.SemUsedCount+$semantic.Count}
    return $reply
}
