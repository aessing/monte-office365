# Die Veröffentlichung ist eine eigene Entscheidung nach dem Entwurfsimport.
function Get-PageFields($Page){
    Select-Fields $Page @('name','title','pageLayout','showComments','showRecommendedPages','titleArea','canvasLayout')
}
function Get-PageComparison($Value,[switch]$StoredData){
    if($Value -is [Collections.IDictionary]){
        $out=[ordered]@{}
        foreach($k in $Value.psbase.Keys){
            if($k -match '^@(odata|microsoft)\.' -and $k -ne '@odata.type'){continue}
            # Nur die von SharePoint erzeugten Layout-IDs sind nicht übertragbar.
            if(!$StoredData -and $k -eq 'id'){continue}
            $sub=$StoredData -or $k -in 'data','properties','links','serverProcessedContent'
            $out[$k]=Get-PageComparison $Value[$k] -StoredData:$sub
        }
        return $out
    }
    if($Value -is [array]){return ,@(foreach($part in $Value){Get-PageComparison $part -StoredData:$StoredData})}
    $Value
}
function Test-ContentReferences($Value,[string]$Scope){
    if($Value -is [Collections.IDictionary]){
        foreach($key in $Value.psbase.Keys){Test-ContentReferences $Value[$key] $Scope}
    }elseif($Value -is [array]){
        foreach($part in $Value){Test-ContentReferences $part $Scope}
    }elseif($Value -is [string]){Test-SourceReferences $Value $Scope}
}
function Get-CheckedPage($Page,$Target,$Saved){
    Assert-Condition ($Page.restricted -eq $false -and ($Saved.id -as [guid])) 'Seitenfreigabe ohne sicheren Beleg.'
    $sitePath="/sites/$(ConvertTo-Segment $Target.id)"
    $route="$sitePath/pages/$(ConvertTo-Segment $Saved.id)/microsoft.graph.sitePage"
    $current=Invoke-Graph "$route`?`$expand=canvasLayout"
    Assert-Condition ($current.id -ceq $Saved.id -and $current.name -ceq $Page.name -and $current.canvasLayout) 'Abweichende SharePoint-Seite.'
    $libraries=@(Get-Collection "$sitePath/lists")
    $info=Get-SitePageData $Target $current $libraries
    Assert-Condition ($info.restricted -eq $false) 'Seite oder Seitenbibliothek hat abweichende Rechte.'
    $want=Get-PageComparison (Convert-Canvas (Get-PageFields $Page))
    $got=Get-PageComparison (Get-PageFields $current)
    Assert-FieldsEqual $want $got 'Inhalt der SharePoint-Seite'
    # Auch unerwartete Webparts, zusätzliche Spalten oder fremde Bilder erkennen.
    Assert-FieldsEqual $got.canvasLayout $want.canvasLayout 'Zusätzlicher Seiteninhalt'
    $before=$job.gaps
    Test-ContentReferences $got $Page.name
    if($Mode -eq 'Pages'){Assert-Condition ($job.gaps -eq $before) 'Offener Quellverweis. Seite wird nicht veröffentlicht.'}
    @{current=$current;route=$route}
}
function Publish-TeamPages($Data){
    Assert-Condition ($Mode -eq 'Pages' -and $ConfirmPagePublication -and $batch.plan.options.site -and $batch.plan.options.sharePoint) 'Seiten und SharePoint müssen im Plan aktiviert sein.'
    $queue=[Collections.Generic.List[object]]::new()
    foreach($source in $Data.sites){
        $target=$cache.siteMap[$source.info.id]
        foreach($page in $source.pages){
            if($page.publishingState.level -ne 'published'){continue}
            $saved=Get-Step "site-page/$($page.id)"
            if(!$saved){Add-Gap 'Seite' $page.name 'Ohne übernommenen Entwurf keine Veröffentlichung.';continue}
            $checked=Get-CheckedPage $page $target $saved
            if($checked.current.publishingState.level -eq 'published'){continue}
            $queue.Add(@{original=$page;target=$target;saved=$saved})
        }
    }
    foreach($work in $queue){
        $page=$work.original
        $ready=Get-CheckedPage $page $work.target $work.saved
        if($ready.current.publishingState.level -eq 'published'){continue}
        Assert-Condition ($ready.current.publishingState.level -in 'draft','checkout') 'Unklarer Veröffentlichungszustand.'
        $null=Invoke-Step "page-published/$($page.id)" {
            $headers=@{}
            if($ready.current.eTag){$headers['If-Match']=$ready.current.eTag}
            $null=Invoke-Graph "$($ready.route)/publish" POST -Headers $headers
            @{id=$work.saved.id}
        }
        $result=Get-CheckedPage $page $work.target $work.saved
        if($result.current.publishingState.level -ne 'published'){
            Add-Gap 'Seitenfreigabe' $page.name 'Veröffentlichung beantragt. Freigabeverfahren in SharePoint prüfen und anschließend Verify ausführen.'
        }
    }
}
