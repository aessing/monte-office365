# Die fachliche Abnahme bleibt getrennt vom technischen Abschluss.
function Add-Gap([string]$Area,[string]$Object,[string]$Message,[switch]$AtFinalize){
    $job.gaps++
    Add-Issue $Area $Object $Message
    if($AtFinalize){$issues[-1]['atFinalize']=$true}
}
function Test-ExtraContent($Data){
    Assert-Condition (Get-Step 'content-complete') 'Inhaltsimport noch nicht bestätigt.'
    Test-TeamConfiguration $Data
    Test-FileInventory $Data
    Test-PlanDetails $Data
    Test-AppContent $Data
    Test-NotebookContent $Data
    Test-SiteContent $Data
}
function Get-PostRelations($Message){
    $reactions=@(foreach($r in $Message.reactions){
        $at=if($r.createdDateTime){([datetimeoffset]$r.createdDateTime).ToUnixTimeMilliseconds()}
        "$($r.user.user.id)|$($r.reactionType)|$at"
    })
    $mentions=@(foreach($m in $Message.mentions){
        $id=$m.mentioned.user.id ?? $m.mentioned.tag.id ?? $m.mentioned.conversation.id
        "$id|$($m.mentionText)"
    })
    $links=@(foreach($m in [regex]::Matches($Message.body.content,'(?i)<a\s+[^>]*?href=["'']([^"'']+)["'']')){
        [Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
    })
    $references=@(foreach($a in $Message.attachments|Where-Object {$_.contentType -eq 'reference'}){
        "$(([string]$a.id).ToLowerInvariant())|$($a.contentUrl)|$($a.name)"
    })
    $cards=@(foreach($a in $Message.attachments|Where-Object {Test-PostCard $_}){Get-CardSignature $a})
    [ordered]@{cards=Get-RecordHash @($cards|Sort-Object);references=Get-RecordHash @($references|Sort-Object);reactions=Get-RecordHash @($reactions|Sort-Object);mentions=Get-RecordHash @($mentions|Sort-Object);links=Get-RecordHash @($links|Sort-Object)}
}
function Test-ChannelInventory($Data,$Channel){
    $ref=$cache.channels[$Channel.info.id]
    $current=Invoke-Graph $ref.route
    foreach($field in 'description','layoutType'){
        if($Channel.info.$field){Assert-Condition ($current.$field -ceq $Channel.info.$field) "Kanaleigenschaft $field weicht ab."}
    }
    if([bool]$Channel.info.isFavoriteByDefault -ne [bool]$current.isFavoriteByDefault){Add-Gap 'Kanalempfehlung' $Channel.info.displayName 'Anzeigeempfehlung abweichend.'}
    if([bool]$Channel.info.isArchived -ne [bool]$current.isArchived){Add-Gap 'Kanalarchiv' $Channel.info.displayName 'Archivstatus abweichend. Finalize nach der Abnahme prüfen.' -AtFinalize:($Channel.info.isArchived -and $Channel.info.id -cne $Data.primaryId)}
    if($Channel.info.moderationSettings){
        if((Get-RecordHash $Channel.info.moderationSettings) -cne (Get-RecordHash $current.moderationSettings)){Add-Gap 'Kanalmoderation' $Channel.info.displayName 'Moderationsregeln und Moderatoren abgleichen.'}
    }
    $expected=@{}
    foreach($p in $Channel.history){
        if($p.archiveOnly){Add-Gap 'Kanalverlauf' $p.info.id 'Beitrag und zugehörige Antworten sind nur im Export.';continue}
        $m=Get-Step "message/$($Channel.info.id)/$($p.info.id)"
        Assert-Condition $m.id 'Beitrag fehlt im Journal.'
        $expected[$m.id]=$p
        $ids=@(foreach($r in $p.replies){
            if($r.archiveOnly){Add-Gap 'Antwort' $r.info.id 'Nur archiviert.';continue}
            (Get-Step "message/$($Channel.info.id)/$($p.info.id)/$($r.info.id)").id
        })
        $actual=@(Get-Collection "$($ref.route)/messages/$(ConvertTo-Segment $m.id)/replies?`$top=50"|Where-Object {$_.messageType -eq 'message' -and !$_.deletedDateTime}|ForEach-Object {$_.id})
        foreach($reply in $ids){Assert-Condition ($reply -cin $actual) 'Antwort steht nicht im erwarteten Thread.'}
        if($actual.Count -ne $ids.Count){Add-Gap 'Antworten' $m.id 'Zusätzliche Antworten im Ziel.'}
    }
    $all=@(Get-Collection "$($ref.route)/messages?`$top=50"|Where-Object {$_.messageType -eq 'message' -and !$_.deletedDateTime})
    foreach($id in $expected.Keys){Assert-Condition ($id -cin $all.id) 'Ein Beitrag fehlt in der Kanalliste.'}
    if($expected.Count -ne $all.Count){Add-Gap 'Beiträge' $Channel.info.displayName 'Zusätzliche Zielbeiträge. Beispielsweise neue Kursbenachrichtigungen.'}
}
function Test-TeamConfiguration($Data){
    Add-Check 'Team und Kanäle' 'Teameinstellungen' 'Teamtyp, Name, Beschreibung, Rechte, Nachrichten und Funktionen' {
        $team=Invoke-Graph "/teams/$($job.team)"
        Assert-Condition ($team.displayName -ceq $batch.targets[$Data.sourceTeam].name) 'Name des Teams weicht vom Plan ab.'
        Assert-FieldsEqual (Get-TeamSettings $Data.team) $team 'Teameinstellungen'
        if($team.specialization -ne $Data.team.specialization){Add-Gap 'Vorlage' $Data.sourceTeam 'Teamvorlage weicht ab.'}
        if($team.visibility -ne $Data.team.visibility){
            if($Data.team.visibility -eq 'public' -and !$Data.education -and $team.visibility -eq 'private'){
                Add-Gap 'Sichtbarkeit' $Data.sourceTeam 'Öffentliches Team erst nach fachlicher Freigabe mit Finalize öffnen.' -AtFinalize
            }else{Add-Gap 'Teamzugriff' $Data.sourceTeam 'Ziel und Quelle haben unterschiedliche Sichtbarkeit. Keine automatische Änderung.'}
        }
        if([bool]$team.isArchived -ne [bool]$Data.team.isArchived){Add-Gap 'Archivstatus' $Data.sourceTeam 'Archivierung mit Finalize steht aus.' -AtFinalize:([bool]$Data.team.isArchived)}
        if($Data.group.assignedLabels -or $Data.group.groupTypes -contains 'DynamicMembership'){
            Add-Gap 'Richtlinie' $Data.sourceTeam 'Schutzbezeichnungen und dynamische Mitgliedschaft in beiden Organisationen fachlich abgleichen.'
        }
    }
    if($Data.photo.hash){
        Add-Check 'Team und Kanäle' 'Teamfoto' 'Bild im Ziel vorhanden und Dateiprüfsumme' {
            $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
            try{
                $null=Invoke-Graph "/teams/$($job.team)/photo/`$value" -OutFile $tmp
                if((Get-Digest $tmp) -cne $Data.photo.hash){Add-Gap 'Teamfoto' $job.team 'Bild neu kodiert oder abweichend. Sichtprüfung nötig.'}
            }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
        }
    }
    Add-Check 'Team und Kanäle' 'Eingehende Freigaben' 'Hostteams, Kanal-IDs und Freigaben in beiden Richtungen' {Test-IncomingShares $Data}
    foreach($channel in $Data.channels){
        Add-Check 'Kanalbeiträge' $channel.info.displayName 'Kanaloptionen und Vollständigkeit des Verlaufs' {Test-ChannelInventory $Data $channel}
        if($channel.info.membershipType -eq 'shared'){
            Add-Check 'Team und Kanäle' $channel.info.displayName 'Zielteams, indirekte Zugriffe und Personen je Freigabe' {Test-SharedAccess $Data $channel $cache.channels[$channel.info.id].route}
        }
    }
    Add-Check 'Team und Kanäle' 'Tags' 'Bezeichnungen und zugeordnete Personen' {
        $route="/teams/$($job.team)/tags"
        $arr=@(Get-Collection $route)
        foreach($tag in $Data.tags){
            $id=(Get-Step "tag/$($tag.info.id)").id
            if(!$id){Add-Gap 'Tag' $tag.info.displayName 'Kein übertragener Standardtag.';continue}
            Assert-Condition (@($arr|Where-Object {$_.id -ceq $id -and $_.displayName -ceq $tag.info.displayName}).Count -eq 1) 'Tag fehlt im Ziel.'
            $actual=@(Get-Collection "$route/$(ConvertTo-Segment $id)/members"|ForEach-Object {$_.userId})
            Assert-SameList @($tag.members|ForEach-Object {(Get-TargetUser $_.userId).id}) $actual 'Tag-Mitglieder weichen ab.'
        }
        if($arr.Count -ne $Data.tags.Count){Add-Gap 'Tags' $job.team 'Abweichende Zahl der Teamtags.'}
    }
}
function Test-FileInventory($Data){
    foreach($drive in $Data.storage){
        $did=$drive.info.id
        # Graph-IDs sind groß-/kleinschreibungsabhängig. Keine Pfadvergleiche
        # über Anzeigenamen, auch nicht bei lokalisierten Standardordnern.
        $dirs=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        $mappedRoot=Get-Step "drive/$did"
        $targetDrive=$mappedRoot.driveId
        foreach($c in $Data.channels){
            if($c.files.parentReference.driveId -cne $did){continue}
            $folder=$cache.channels[$c.info.id].folder
            if(!$targetDrive){$targetDrive=$folder.parentReference.driveId}
            Assert-Condition ($folder.id -and $folder.parentReference.driveId -ceq $targetDrive) 'Kanalordner und Bibliothek passen nicht zusammen.'
            $dirs[$c.files.id]=@{name=$c.info.displayName;id=$folder.id}
            if($batch.plan.options.sharePoint){
                $parent=$cache.byFile["$did/$($c.files.id)"]
                if($parent){
                    Add-Check 'Dateien und Rechte' $c.info.displayName 'Eigene oder geerbte Berechtigungen des Kanalordners' {
                        Test-SavedAccess $parent $targetDrive $folder.id
                        if($parent.sp.unique){Confirm-SourceNotice 'Kanalordnerrechte' "$did/$($c.files.id)" 'Kanalordner, Rollen und Berechtigte bestätigt.'}
                    }
                }
            }
        }
        if($targetDrive){
            Add-Check 'Dateien und Rechte' $drive.label 'Bibliothekswurzel, Website, Vererbung und gegebenenfalls eigene Rechte' {
                $live=Invoke-Graph "/drives/$(ConvertTo-Segment $targetDrive)/root?`$select=id"
                Assert-Condition ($live.id -and (!$mappedRoot -or $mappedRoot.id -ceq $live.id)) 'Bibliothekswurzel hat sich geändert.'
                if($dirs.ContainsKey($drive.root.id)){
                    Assert-Condition ($dirs[$drive.root.id].id -ceq $live.id) 'Kanalordner ist nicht mehr die Bibliothekswurzel.'
                }else{
                    $dirs[$drive.root.id]=@{name=$drive.label;id=$live.id}
                }
                if($batch.plan.options.sharePoint){
                    Assert-Condition ((Get-DriveSite $targetDrive).id -eq $cache.siteMap[$drive.siteId].id) 'Dokumentbibliothek auf falscher Website.'
                    Test-LibraryAccess $drive $targetDrive
                }
            }
        }
        foreach($entry in $drive.entries){
            $op="$did/$($entry.info.id)"
            $mapped=if($entry.isChannelRoot){$dirs[$entry.info.id]}else{Get-Step "file/$op"}
            if(!$mapped){
                if($entry.archiveOnly -or !$entry.channel){Add-Gap 'Datei oder Ordner' $entry.path 'Im Export, noch nicht im aktiven Ziel.'}
                continue
            }
            $directory=$dirs[$entry.parent]
            if(!$directory){
                Add-Gap 'Ordnerzuordnung' $entry.path 'Übergeordneter Zielordner wurde nicht bestätigt.'
                continue
            }
            if(!$directory.children){$directory.children=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)}
            Assert-Condition ($mapped.id -and $directory.children.Add($mapped.id)) 'Doppelte Zielzuordnung im selben Verzeichnis.'
            if($entry.info.folder -and !$entry.isChannelRoot){$dirs[$entry.info.id]=@{name=$entry.path;id=$mapped.id}}
        }
        foreach($f in $dirs.Values){
            Add-Check 'Dateien und Rechte' $f.name 'Vollständiger Ordnerinhalt einschließlich zusätzlicher Dateien und Verzeichnisse' {
                foreach($dest in Get-Collection "$(Get-FileRoute $targetDrive $f.id)/children"){
                    if(!$f.children -or !$f.children.Remove($dest.id)){Add-Gap 'Zusätzliches Objekt' $dest.name 'Neues oder automatisch bereitgestelltes Objekt im Ziel.'}
                }
                Assert-Condition (!$f.children.Count) 'Mindestens eine Datei oder ein Ordner fehlt im Zielverzeichnis.'
            }
        }
    }
}
function Test-PlanDetails($Data){
    Add-Check 'Planner' 'Planner' 'Genau die vorgesehenen Pläne der Gruppe' {
        $expected=@(foreach($p in $Data.plans){(Get-Step "plan/$($p.info.id)").id})
        $current=@(Get-Collection "/groups/$($job.team)/planner/plans"|ForEach-Object {$_.id})
        Assert-SameList $expected $current 'Zusätzlicher oder fehlender Plan im Ziel.'
    }
    foreach($p in $Data.plans){
        Add-Check 'Planner' $p.info.title 'Bezeichnungen, Kategorien, Termine, Checklisten, Verweise und Reihenfolge der Boards' {
            $id=(Get-Step "plan/$($p.info.id)").id
            $route="/planner/plans/$(ConvertTo-Segment $id)"
            Sync-PlannerLayout $p
            $detail=Invoke-Graph "$route/details"
            if($p.details.categoryDescriptions){Assert-FieldsEqual $p.details.categoryDescriptions $detail.categoryDescriptions 'Kategorienamen'}
            $buckets=@(Get-Collection "$route/buckets")
            foreach($b in $p.buckets){
                $bucketId=(Get-Step "bucket/$($p.info.id)/$($b.id)").id
                Assert-Condition (@($buckets|Where-Object {$_.id -ceq $bucketId -and $_.name -ceq $b.name}).Count -eq 1) 'Bucket fehlt oder wurde umbenannt.'
            }
            $tasks=@(Get-Collection "$route/tasks")
            foreach($t in $p.tasks){
                $tid=(Get-Step "task/$($p.info.id)/$($t.info.id)").id
                $dst=@($tasks|Where-Object {$_.id -ceq $tid})[0]
                $expectedBucket=if($t.info.bucketId){(Get-Step "bucket/$($p.info.id)/$($t.info.bucketId)").id}
                Assert-Condition ($dst.id -and $dst.bucketId -ceq $expectedBucket) 'Zuordnung der Aufgabe zum Bucket abweichend.'
                Assert-FieldsEqual (Select-Fields $t.info @('priority','appliedCategories')) $dst 'Priorität oder Labels'
                foreach($field in 'startDateTime','dueDateTime'){
                    if($t.info.$field){Assert-Condition ([datetimeoffset]$dst.$field -eq [datetimeoffset]$t.info.$field) 'Planner-Termin abweichend.'}
                }
                $td=Invoke-Graph "/planner/tasks/$(ConvertTo-Segment $tid)/details"
                Test-SourceReferences $td.description $t.info.id
                foreach($reference in $td.references.psbase.Keys){Test-SourceReferences ([uri]::UnescapeDataString($reference)) $t.info.id}
                $patch=Convert-TaskDetails $t.details -Current $td -Name $t.info.title
                Assert-FieldsEqual $patch $td 'Planner-Details'
                if($td.references.psbase.Count -ne $patch.references.psbase.Count){Add-Gap 'Planner' $tid 'Zusätzliche Anlagen oder Verweise prüfen.'}
            }
        }
    }
}
function Read-FinalApproval($Items){
    $path=Join-Path $batchRoot "Pruefung-$($batch.planId).json"
    Assert-Condition ([IO.File]::Exists($path) -and !([IO.FileInfo]$path).LinkTarget) 'Vor dem Abschluss müssen alle Teams mit Verify verglichen werden.'
    $last=Read-Data $path
    Assert-Condition ($last.technical -and $last.plan -eq $batch.planId -and $last.manifest -eq $batch.hash) 'Keine fehlerfreie Zielprüfung für diesen Plan.'
    Assert-Condition ($last.teams.Count -eq $Items.Count) 'Unvollständige Zielprüfung für diesen Plan.'
    foreach($entry in $Items){
        $root=Get-TeamDirectory $entry.id
        $job=New-Job
        Open-Journal 'Import' (Get-TeamBinding $entry)
        $result=@($last.teams|Where-Object {$_.source -eq $entry.id -and $_.target -eq $batch.refs[$entry.id]})
        Assert-Condition ($result.Count -eq 1 -and $result[0].checked -gt 0 -and !$result[0].differences) 'Keine erfolgreiche Einzelprüfung im Abschlussbericht.'
        $teamProof=$result[0]
        $teamAudit=Join-Path $root 'Pruefung.json'
        Assert-Condition ([IO.File]::Exists($teamAudit) -and !([IO.FileInfo]$teamAudit).LinkTarget -and
            (Get-RecordHash (Read-Data $teamAudit)) -ceq (Get-RecordHash $teamProof)) 'Einzelprüfung und Serienprüfung stimmen nicht überein. Verify wiederholen.'
        if($RequireGreen){
            $allOpen=@($teamProof.findings|Where-Object {$_.level -in 'Fehler','Hinweis'})
            $unsafe=@($allOpen|Where-Object {$_.level -ne 'Hinweis' -or !$_.atFinalize -or $_.area -notin 'Archivstatus','Kanalarchiv','Sichtbarkeit'})
            $passed=@($teamProof.tests|Where-Object {$_.result -eq 'Geprüft'}).Count
            $consistent=$teamProof.tests.Count -eq $teamProof.checked -and $teamProof.passed -eq $passed -and $teamProof.open -eq $allOpen.Count
            Assert-Condition ($consistent -and !$unsafe.Count -and ($allOpen.Count -or ($teamProof.green -and $passed -eq $teamProof.checked))) 'Abschluss gesperrt. Offene Nacharbeit erledigen und Verify wiederholen.'
        }
        $original=Get-Step 'approval'
        $digest=Get-Digest $job.stateFile
        Assert-Condition ($result[0].journal -ceq $digest -or ($Resume -and $original.hash -ceq $result[0].journal)) 'Nach der letzten Prüfung wurde geschrieben. Verify erneut ausführen.'
        $batch.claims[$entry.id]=$result[0]
    }
}
function Set-FinalState($Data){
    $proof=$batch.claims[$Data.sourceTeam]
    Assert-Condition ($proof.target -eq $job.team -and $ConfirmVisibility) 'Keine Freigabe für diese Zielgruppe.'
    Assert-Audience $Data
    if($Data.education){
        Assert-ClassMembers $Data.education "/education/classes/$($job.team)"
        Assert-Condition ($Data.team.visibility -ne 'public') 'Ein Kurs wird niemals automatisch öffentlich.'
    }
    $null=Invoke-Step 'approval' {@{hash=$proof.journal}}
    $uri="/teams/$($job.team)"
    if($Data.team.visibility -eq 'public'){
        Assert-Condition (!$Data.group.assignedLabels -and $Data.group.groupTypes -notcontains 'DynamicMembership') 'Schutzbezeichnung oder dynamische Mitgliedschaft erfordert manuelle Freigabe.'
        $null=Invoke-Step 'visibility' {Invoke-Graph "/groups/$($job.team)" PATCH @{visibility='Public'}}
        $null=Wait-Graph {(Invoke-Graph $uri).visibility -eq 'public'} 'Teamsichtbarkeit'
    }
    foreach($channel in $Data.channels){
        if(!$channel.info.isArchived -or $channel.info.id -ceq $Data.primaryId){continue}
        $path=$cache.channels[$channel.info.id].route
        $null=Invoke-Step "archive-channel/$($channel.info.id)" {Invoke-Graph "$path/archive" POST}
        $null=Wait-Graph {(Invoke-Graph $path).isArchived} 'Kanalarchivierung'
    }
    if($Data.team.isArchived){
        $null=Invoke-Step 'archive-team' {Invoke-Graph "$uri/archive" POST}
        $null=Wait-Graph {(Invoke-Graph $uri).isArchived} 'Teamarchivierung'
        Add-Gap 'SharePoint' $job.team 'Schreibschutz der Website separat prüfen. Archivstatus allein reicht dafür nicht aus.'
    }
    Assert-Audience $Data
    $null=Invoke-Step 'finalized' {@{ok=$true}}
}
