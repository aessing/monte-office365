# Die API kennt die Rollen in einem Kursnotizbuch nicht. Die Anwendung setzt das
# Zielnotizbuch voraus und bindet eine vom Verantwortlichen kontrollierte Abschnittsliste.
function Test-ProtectedBooks($Data){
    $Data.team.specialization -in 'educationClass','educationStaff','educationProfessionalLearningCommunity'
}
function Get-BookKey($Book){
    "notebook/$($Book.siteId)/$($Book.info.id)"
}
function Get-NotePrefix($Book){
    $site=$cache.siteMap[$Book.siteId]
    Assert-Condition $site.id 'Zielwebsite des Notizbuchs konnte nicht zweifelsfrei ermittelt werden.'
    "/sites/$(ConvertTo-Segment $site.id)/onenote"
}
function Get-SourceSections($Tree,[string]$ParentKey,[string[]]$Names=@()){
    foreach($section in $Tree.sections){
        @{key="$ParentKey/section/$($section.info.id)";part=$section;names=@($Names)+@($section.info.displayName)}
    }
    foreach($group in $Tree.groups){
        Get-SourceSections $group.tree "$ParentKey/group/$($group.info.id)" (@($Names)+@($group.info.displayName))
    }
}
function Get-TargetSections($Prefix,$Node,$Book,$Names,[int]$Depth=0,$Groups,[string]$ParentId){
    Assert-Condition ($Depth -lt 24) 'Zu tiefe Abschnittsgruppenstruktur.'
    foreach($s in Get-Collection "$Node/sections"){
        $pages=@(Get-Collection "$Prefix/sections/$(ConvertTo-Segment $s.id)/pages?pagelevel=true"|ForEach-Object {$_.id})
        [ordered]@{book=$Book.id;bookTitle=$Book.displayName;id=$s.id;parent=$ParentId;names=@($Names)+@($s.displayName);pages=$pages;url=$Book.links.oneNoteWebUrl.href}
    }
    foreach($g in Get-Collection "$Node/sectionGroups"){
        $subPath=@($Names)+@($g.displayName)
        if($null -ne $Groups){$Groups.Add([ordered]@{book=$Book.id;bookTitle=$Book.displayName;id=$g.id;names=$subPath;url=$Book.links.oneNoteWebUrl.href})}
        Get-TargetSections $Prefix "$Prefix/sectionGroups/$(ConvertTo-Segment $g.id)" $Book $subPath ($Depth+1) $Groups $g.id
    }
}
function Get-VisibleSections($Prefix,$Groups){
    foreach($book in Get-Collection "$Prefix/notebooks"){
        if($book.userRole -in 'None','Reader'){continue}
        Get-TargetSections $Prefix "$Prefix/notebooks/$(ConvertTo-Segment $book.id)" $book @() 0 $Groups $book.id
    }
}
function Import-StandardNotes($Data){
    if(Test-ProtectedBooks $Data){
        Add-Gap 'Geschützte Notizbücher' $Data.sourceTeam 'Zielnotizbuch im Kurs bzw. Personalteam einrichten. Danach NotebookPlan und Notebooks ausführen.'
        return
    }
    Assert-Condition $ConfirmNotebookAccess 'Die Sichtbarkeit aller normalen Notizbücher pro Zielwebsite muss geprüft sein.'
    $session.delegated=$true
    try{
        $null=Get-GraphToken
        foreach($book in $Data.notes){
            $prefix=Get-NotePrefix $book
            $key=Get-BookKey $book
            $title=$book.info.displayName
            if(!(Get-Step $key)){
                $match=@(Get-Collection "$prefix/notebooks"|Where-Object {$_.displayName -eq $title})
                if($match.Count){
                    Add-Gap 'Vorhandenes Notizbuch' $title 'Zielabschnitte über NotebookPlan prüfen und mit Notebooks füllen.'
                    continue
                }
            }
            $new=Invoke-Step $key {
                $obj=Invoke-Graph "$prefix/notebooks" POST @{displayName=$title}
                Assert-Condition $obj.id 'Notizbuch ohne ID.'
                @{id=$obj.id;webUrl=$obj.links.oneNoteWebUrl.href;displayName=$obj.displayName}
            }
            Register-Link $book.info.links.oneNoteWebUrl.href $new.webUrl
            Import-NoteTree $book.tree $prefix "$prefix/notebooks/$(ConvertTo-Segment $new.id)" $key $book $new.id
        }
    }finally{$session.delegated=$false}
}
function Get-NotebookMapping($Data){
    Assert-Condition $batch.plan.options.notes 'Notizbücher bereits im Plan mit -CopyNotes aktivieren.'
    $sites=@{}
    $session.delegated=$true
    try{
        foreach($book in $Data.notes){
            if(Get-Step (Get-BookKey $book)){continue}
            $prefix=Get-NotePrefix $book
            $site=$cache.siteMap[$book.siteId].id
            if(!$sites[$site]){
                $groups=[Collections.Generic.List[object]]::new()
                $visible=@(Get-VisibleSections $prefix $groups)
                $sites[$site]=[ordered]@{team=$Data.sourceTeam;targetTeam=$job.team;site=$site;teamName=$Data.team.displayName
                    targets=$visible;groups=$groups.ToArray();sections=[Collections.Generic.List[object]]::new()}
            }
            $region=$sites[$site]
            foreach($s in Get-SourceSections $book.tree (Get-BookKey $book)){
                $region.sections.Add((New-SectionProposal $book $s $region))
            }
        }
        foreach($site in $sites.Values){$batch.details.Add($site)}
    }finally{$session.delegated=$false}
}
function Save-NotebookPlan {
    $out=Join-Path $batchRoot "Notizbuchplan-$($batch.planId).json"
    Assert-Condition (![IO.File]::Exists($out)) 'Notizbuchplan schon vorhanden. Bestehende Datei vor dem Erneuern unter anderem Namen sichern.'
    $spec=[ordered]@{plan=$batch.planId;manifest=$batch.hash;sites=$batch.details.ToArray()}
    Save-Text $out (ConvertTo-Json $spec -Depth 50 -WarningAction Stop)
    $batch.notebookHash=Get-Digest $out
    $missing=0
    foreach($s in $spec.sites){foreach($row in $s.sections){if(!$row.target){$missing++}}}
    $batch.next="Notizbuchplan enthält $missing offene Zuordnungen. Alle Zielabschnitte und Rechte vorab prüfen. Nach Änderungen den Hash neu berechnen."
}
function Read-NotebookApproval {
    Assert-Condition ($ConfirmNotebookAccess -and $batch.plan.options.notes -and $NotebookHash -match '^[a-f0-9]{64}$') 'Geprüfter Notizbuchplan und -ConfirmNotebookAccess erforderlich.'
    $out=Join-Path $batchRoot "Notizbuchplan-$($batch.planId).json"
    Assert-Condition ([IO.File]::Exists($out) -and !([IO.FileInfo]$out).LinkTarget -and (Get-Digest $out) -eq $NotebookHash) 'Geprüfter Notizbuchplan fehlt oder hat sich geändert.'
    $spec=Read-Data $out
    Assert-Condition ($spec.plan -eq $batch.planId -and $spec.manifest -eq $batch.hash) 'Notizbuchplan für eine andere Serie.'
    $batch.notebookHash=$NotebookHash.ToUpperInvariant()
    $batch.notebookMap=$spec.sites
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($site in $spec.sites){
        Assert-Condition ($site.team -in $batch.plan.teams.source -and $site.targetTeam -eq $batch.refs[$site.team]) 'Team im Notizbuchplan passt nicht zum genehmigten Ziel.'
        foreach($s in $site.sections){
            if($s.target -clike 'new:*'){
                $groupId=$s.target.Substring(4)
                Assert-Condition ($groupId -and $groupId -cin $site.groups.id -and $s.names[-1] -and $seen.Add("$($site.site)/$($s.target)/$($s.names[-1].ToLowerInvariant())")) 'Geplante Abschnittsgruppe fehlt oder doppelter neuer Abschnitt.'
            }else{
                Assert-Condition ($s.target -and $s.target -cin $site.targets.id -and $seen.Add("$($site.site)/$($s.target)")) 'Abschnitt fehlt, wurde doppelt zugeordnet oder ist unbekannt.'
            }
        }
    }
}
function Copy-CourseSections($Data){
    if(!$Data.notes.Count){return}
    $verified=[Collections.Generic.List[object]]::new()
    $session.delegated=$true
    try{
        $visible=@{};$groups=@{}
        $teamRows=@($batch.notebookMap|Where-Object {$_.team -eq $Data.sourceTeam -and $_.targetTeam -eq $job.team})
        foreach($book in $Data.notes){
            if(Get-Step (Get-BookKey $book)){continue}
            $prefix=Get-NotePrefix $book
            $site=$cache.siteMap[$book.siteId].id
            $mapping=@($teamRows|Where-Object {$_.site -eq $site})
            Assert-Condition ($mapping.Count -eq 1) 'Website im Notizbuchplan fehlt oder ist doppelt.'
            if(!$visible.ContainsKey($site)){
                $groups[$site]=[Collections.Generic.List[object]]::new()
                $visible[$site]=@(Get-VisibleSections $prefix $groups[$site])
            }
            foreach($src in Get-SourceSections $book.tree (Get-BookKey $book)){
                $row=@($mapping[0].sections|Where-Object {$_.source -ceq $src.key})
                Assert-Condition ($row.Count -eq 1 -and $row[0].bookTitle -ceq $book.info.displayName -and
                    (ConvertTo-Data $row[0].names) -ceq (ConvertTo-Data $src.names)) 'Quelleintrag im Notizbuchplan abweichend.'
                if($batch.plan.options.effective -and !$src.part.access.effective){
                    Add-Gap 'Notizrechte' $src.key 'Ohne bestätigte Abschnittsrechte werden keine Seiten übertragen.'
                    continue
                }
                $id=$row[0].target
                $prior=Get-Step $src.key
                if($id -clike 'new:*'){
                    $dest=Get-NewSectionSpec $mapping[0] $visible[$site] $groups[$site] $src $prefix $id
                    $initial=@()
                }else{
                    $approved=@($mapping[0].targets|Where-Object {$_.id -ceq $id})
                    $current=@($visible[$site]|Where-Object {$_.id -ceq $id})
                    Assert-Condition ($approved.Count -eq 1 -and $current.Count -eq 1 -and $current[0].book -ceq $approved[0].book -and
                        $current[0].parent -ceq $approved[0].parent -and
                        (ConvertTo-Data $current[0].names) -ceq (ConvertTo-Data $approved[0].names)) 'Der bestätigte Zielabschnitt wurde verschoben oder fehlt.'
                    $dest=$current[0]
                    $initial=@($approved[0].pages)
                }
                Assert-SectionIdentity $src.names $dest.names
                Assert-Condition (!$prior -or ($prior.id -ceq $dest.id -and $prior.hash -eq $batch.notebookHash)) 'Geänderte Abschnittsfreigabe beim Fortsetzen.'
                $expected=@($initial)
                foreach($pg in $src.part.pages){
                    $done=Get-Step "$($src.key)/page/$($pg.info.id)"
                    if($done){$expected+=@($done.id)}
                }
                Assert-SameList $expected $dest.pages 'Seitenbestand im Ziel seit der Freigabe verändert.'
                $verified.Add(@{section=$src;dest=$dest;initial=$initial;prefix=$prefix;book=$book})
            }
        }
        foreach($transfer in $verified){
            if($transfer.dest.create){$transfer.dest=New-ConfirmedSection $transfer.dest $transfer.prefix}
        }
        # Erst alle leeren Zielabschnitte prüfen, bevor eine Seite mit Inhalt folgt.
        foreach($transfer in $verified){
            Test-SectionAccess $Data $transfer.book $transfer.section.part $transfer.dest.id $transfer.dest.book $transfer.section.names
        }
        # Erst alle eindeutigen Buchverweise und dann die enthaltenen Seiten bearbeiten.
        foreach($grouping in $verified|Group-Object {$_.book.info.id} -CaseSensitive){
            $sourceUrl=$grouping.Group[0].book.info.links.oneNoteWebUrl.href
            $targetUrls=@($grouping.Group.dest.url|Where-Object {$_}|Sort-Object -Unique -CaseSensitive)
            if($sourceUrl -and $targetUrls.Count -eq 1){Register-Link $sourceUrl $targetUrls[0];$cache.notes[$sourceUrl]=$targetUrls[0]}
        }
        foreach($transfer in $verified){
            $source=$transfer.section
            $to=$transfer.dest
            $url="$($transfer.prefix)/sections/$(ConvertTo-Segment $to.id)/pages"
            $null=Invoke-Step $source.key {@{id=$to.id;hash=$batch.notebookHash;ref=$to.book;collection=$transfer.initial;webUrl=$to.url;meta=@{names=$to.names;parent=$to.parent}}}
            foreach($page in $source.part.pages|Sort-Object {$_.info.order}){
                $result=Invoke-Step "$($source.key)/page/$($page.info.id)" {New-NotePage $page $url}
                Register-Link $page.info.links.oneNoteWebUrl.href $result.webUrl
                if($page.info.links.oneNoteWebUrl.href -and $result.webUrl){$cache.notes[$page.info.links.oneNoteWebUrl.href]=$result.webUrl}
            }
            $null=Wait-Graph {@(Get-Collection $url).Count -eq ($source.part.pages.Count+$transfer.initial.Count)} 'Seiten im zugeordneten Abschnitt'
        }
    }finally{$session.delegated=$false}
    if($verified.Count){Import-Tabs $Data -OnlyMappedNotes}
}
function Get-NoteText([string]$Html){
    $plain=$Html -replace '(?is)<head\b[^>]*>.*?</head>','' -replace '(?s)<[^>]+>',' '
    ([Net.WebUtility]::HtmlDecode($plain) -replace '\s+',' ').Trim()
}
function Test-NoteContent($Page,$Current,[string]$Prefix){
    Assert-Condition ($Page.info.title -ceq $Current.title) 'Seitentitel abweichend.'
    if($null -ne $Page.info.level -and $Page.info.level -ne $Current.level){Add-Gap 'OneNote' $Page.info.id 'Unterseitenebene manuell anpassen.'}
    $temp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
    try{
        $null=Invoke-Graph "$Prefix/pages/$(ConvertTo-Segment $Current.id)/content?includeIDs=true" -OutFile $temp
        $text=[IO.File]::ReadAllText($temp)
        $before=[IO.File]::ReadAllText((Get-BlobPath $Page.html.hash))
        $linked=Convert-Links $before
        Assert-Condition ((Get-NoteText $linked) -ceq (Get-NoteText $text)) 'Text der Notizseite verändert.'
        Assert-SameList @(Get-NoteLinks $linked) @(Get-NoteLinks $text) 'Verweise auf der Notizseite weichen ab.'
        Test-SourceReferences $text $Page.info.id
        foreach($tag in 'table','tr','td','th','object','img','math','li'){
            $pattern="(?i)<$tag\b"
            if([regex]::Matches($linked,$pattern).Count -ne [regex]::Matches($text,$pattern).Count){
                Add-Gap 'OneNote' $Page.info.id "Anzahl der Elemente $tag abweichend. Darstellung der Seite prüfen."
            }
        }
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $actual=@(foreach($m in [regex]::Matches($text,'(?i)(?:src|data|data-fullres-src)\s*=\s*["'']([^"'']+)["'']')){
            $src=[Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
            if($src -match '(?i)/onenote/resources/([^/?#]+)/\$value' -and $seen.Add($src)){
                $resource=[uri]::UnescapeDataString($Matches[1])
                $null=Invoke-Graph "$Prefix/resources/$(ConvertTo-Segment $resource)/`$value" -OutFile $temp
                Get-Digest $temp
            }
        })
        Assert-SameList @($Page.assets|ForEach-Object {$_.content.hash}) $actual 'Eingebettete OneNote-Datei fehlt oder wurde umgewandelt.'
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Test-NotebookContent($Data){
    if(!$Data.notes.Count){return}
    if(!$batch.plan.options.notes){Add-Gap 'OneNote' $Data.sourceTeam 'Notizbücher nur lokal. Kopie nicht im Plan.';return}
    $session.delegated=$true
    $outlines=@{}
    try{
        foreach($book in $Data.notes){
            $prefix=Get-NotePrefix $book
            $bookKey=Get-BookKey $book
            $protected=!(Get-Step $bookKey)
            if($book.original.content.hash){
                Add-Check 'OneNote' $book.info.displayName 'Lokales OneNote-Original im ZIP, jede Abschnittsdatei mit SHA-256' {
                    Test-NotebookZip (Get-BlobPath $book.original.content.hash) $book.original.files
                }
            }
            if(!$outlines[$prefix]){$outlines[$prefix]=@(Get-VisibleSections $prefix)}
            if(!$protected){
                Add-Check 'OneNote' $book.info.displayName 'Notizbuch-ID und Name auf der richtigen Website' {
                    $stored=Get-Step $bookKey
                    $matching=@(Get-Collection "$prefix/notebooks"|Where-Object {$_.id -ceq $stored.id -and $_.displayName -ceq $book.info.displayName})
                    Assert-Condition ($matching.Count -eq 1) 'Notizbuch im Ziel nicht eindeutig gefunden.'
                }
            }
            foreach($section in Get-SourceSections $book.tree $bookKey){
                $evidence=Get-Step $section.key
                if(!$evidence.id){Add-Gap 'Notizabschnitt' $section.key 'Zuordnung und Seitenübernahme stehen aus.';continue}
                Add-Check 'OneNote' ($section.names -join ' / ') 'Notizbuch, Abschnitt, konfigurierte Zugriffe, Seitentitel, Text und eingebettete Dateien' {
                    $found=@($outlines[$prefix]|Where-Object {$_.id -ceq $evidence.id})
                    Assert-Condition ($found.Count -eq 1) 'Zielabschnitt ist verschwunden.'
                    $targetBook=if($protected){$evidence.ref}else{(Get-Step $bookKey).id}
                    Test-SectionAccess $Data $book $section.part $evidence.id $targetBook $section.names
                    $targetPath=if($protected){$evidence.meta.names -join '/'}else{$section.names -join '/'}
                    Assert-Condition ($found[0].book -ceq $targetBook -and ($found[0].names -join '/') -ceq $targetPath) 'Abschnitt wurde verschoben.'
                    if($protected -and $evidence.meta.parent){Assert-Condition ($found[0].parent -ceq $evidence.meta.parent) 'Abschnitt befindet sich in einer anderen Gruppe.'}
                    $pages=@(Get-Collection "$prefix/sections/$(ConvertTo-Segment $evidence.id)/pages?pagelevel=true")
                    $expected=[Collections.Generic.List[string]]::new()
                    foreach($id in $evidence.collection){$expected.Add($id)}
                    $sequence=[Collections.Generic.List[string]]::new()
                    foreach($page in $section.part.pages|Sort-Object {$_.info.order}){
                        $written=Get-Step "$($section.key)/page/$($page.info.id)"
                        $match=@($pages|Where-Object {$_.id -ceq $written.id})
                        Assert-Condition ($written.id -and $match.Count -eq 1) 'Notizseite fehlt.'
                        $expected.Add($written.id)
                        $sequence.Add($written.id)
                        Test-NoteContent $page $match[0] $prefix
                    }
                    Test-NoteSequence $pages $sequence.ToArray() $section.key
                    Assert-SameList $expected.ToArray() @($pages|ForEach-Object {$_.id}) 'Seitenanzahl oder Seitenbestand abweichend.'
                }
            }
        }
    }finally{$session.delegated=$false}
}
