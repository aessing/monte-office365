# Die Zuordnung über Namen bestimmt nur den vorgeschlagenen Abschnitt.
# Die zugehörige .one-Datei und ihre Zugriffe werden unabhängig nachgewiesen.
function Get-SectionFileRef([string]$Site,$Notebook,$Section){
    $folder=Get-BookFolderPath @{info=$Notebook} $Site
    $link=[string]$Section.links.oneNoteClientUrl.href
    Assert-Condition ($folder -and $link -match '^onenote:https://') 'Kein überprüfbarer OneNote-Dateipfad.'
    $uri=Get-WebUri $link.Substring(8)
    Assert-Condition ($uri -and $uri.Host -eq ([uri]$Site).Host -and !$uri.Query -and
        $uri.AbsolutePath -notmatch '%2f|%5c|%25(?:2e|2f|5c)') 'Andere Website oder unklarer Abschnittslink.'
    $path=[uri]::UnescapeDataString($uri.AbsolutePath)
    Assert-Condition ($path.StartsWith("$folder/",[StringComparison]::OrdinalIgnoreCase) -and $path -match '\.one$' -and
        $path -notmatch '(^|/)\.\.?(/|$)|[\\\x00-\x1f]') 'Abschnitt liegt außerhalb des zugehörigen Notizbuchs.'
    $safe=[uri]::EscapeDataString($path.Replace("'","''"))
    $route="/web/GetFileByServerRelativePath(decodedUrl='$safe')"
    $file=Invoke-SP $Site "$route`?`$select=UniqueId,ServerRelativeUrl,Exists"
    Assert-Condition ($file.Exists -eq $true -and $file.ServerRelativeUrl -eq $path -and ($file.UniqueId -as [guid])) 'Abschnittsdatei fehlt oder wurde umgeleitet.'
    $guid=([guid]$file.UniqueId).ToString()
    $itemRef=Invoke-SP $Site "/web/GetFileById('$guid')/ListItemAllFields?`$select=Id,ParentList/Id&`$expand=ParentList"
    Assert-Condition (($itemRef.ParentList.Id -as [guid]) -and $itemRef.Id -match '^[1-9]\d*$') 'Listeneintrag der Abschnittsdatei nicht auflösbar.'
    $list=([guid]$itemRef.ParentList.Id).ToString()
    @{site=$Site;route="/web/lists(guid'$list')/items($($itemRef.Id))";id=$guid;relative=$path.Substring($folder.Length+1)}
}
function Save-SectionAccess($Data){
    foreach($book in $Data.notes){
        $web=@($Data.sites|Where-Object {$_.info.id -eq $book.siteId})[0]
        $siteUrl=Register-SPSite $web.info
        $seen=@{}
        foreach($section in Get-SourceSections $book.tree (Get-BookKey $book)){
            $label="$($book.info.displayName) / $($section.names -join ' / ')"
            try{
                $ref=Get-SectionFileRef $siteUrl $book.info $section.part.info
                Assert-Condition (!$seen[$ref.id]) 'Eine Datei ist mehreren Abschnitten zugeordnet.'
                if($book.original){
                    $entry=@($book.original.files|Where-Object {$_.path -eq $ref.relative -and $_.id -eq $ref.id})
                    Assert-Condition ($entry.Count -eq 1) 'Abschnitt ist im Originalordner nicht eindeutig.'
                }
                $rights=Read-EffectiveScope $ref @($web.effective.psbase.Keys)
                $section.part.access=[ordered]@{file=$ref.id;path=$ref.relative;effective=$rights}
                $seen[$ref.id]=$true
            }catch{
                Add-Issue 'Notizrechte' $label "Abschnitt bleibt im Export. $(Get-Failure $_)"
            }
        }
        foreach($original in $book.original.files){
            if($original.path -match '\.one$' -and !$seen[$original.id]){
                Add-Issue 'Notizabschnitt' $original.path 'Originaldatei gefunden, aber kein über Graph sichtbarer und bestätigter Abschnitt. Quellkonto, Freigaben und Sicherung prüfen.'
            }
        }
    }
}
function Test-SectionAccess($Data,$Book,$Source,[string]$SectionId,[string]$NotebookId,$Names){
    if(!$batch.plan.options.effective){return}
    $label="$($Book.info.displayName) / $($Names -join ' / ')"
    $expected=$Source.access.effective
    Assert-Condition ($expected -and $SectionId -and $NotebookId) "Fehlender Zugriffsnachweis für Notizabschnitt $label."
    $prefix=Get-NotePrefix $Book
    $notebook=Invoke-Graph "$prefix/notebooks/$(ConvertTo-Segment $NotebookId)"
    $target=Invoke-Graph "$prefix/sections/$(ConvertTo-Segment $SectionId)"
    Assert-Condition ($target.id -ceq $SectionId -and $target.parentNotebook.id -ceq $NotebookId -and
        $notebook.id -ceq $NotebookId) "Der Zielabschnitt gehört zu einem anderen Notizbuch ($label)."
    $siteUrl=Register-SPSite $cache.siteMap[$Book.siteId]
    $ref=Get-SectionFileRef $siteUrl $notebook $target
    $key="section-file/$siteUrl/$($ref.id)"
    Assert-Condition (!$cache.objects[$key] -or $cache.objects[$key] -ceq $SectionId) 'Zwei Zielabschnitte nutzen dieselbe Datei.'
    $cache.objects[$key]=$SectionId
    $audience=$null
    if($Data.education -and $Names.Count -gt 1){
        $identity=Get-NotebookPerson @(Get-GroupPath $Names)
        Assert-Condition (!$identity.ambiguous) 'Mehrdeutige Person im Pfad der Quellnotizen.'
        $student=$identity.person.source
        if($student -and $student -in $Data.education.members.id -and $student -notin $Data.education.teachers.id){
            $audience=@($student)+@($Data.education.teachers.id)
            Assert-Condition (($expected[$student].low -band 1L) -and
                !@($Data.education.members.id|Where-Object {$_ -notin $audience -and ($expected[$_].low -band 1L)}).Count) 'Schülerbereich in der Quelle ist nicht eindeutig geschützt.'
        }
    }
    Test-EffectiveScope $ref $expected $label $audience -Exact
}
