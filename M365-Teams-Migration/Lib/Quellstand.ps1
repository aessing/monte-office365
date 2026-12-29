# Zweite, rein lesende Bestandsaufnahme pro Team. Der Vergleich begrenzt das
# Zeitfenster für Inkonsistenzen, ersetzt aber keine dienstübergreifende Sperre.
function Get-SourceRowHashes($Rows,[string[]]$Fields){
    foreach($row in $Rows){
        if($null -eq $row){continue}
        if($Fields.Count){Get-RecordHash (Select-Fields $row $Fields)}
        else{Get-RecordHash $row}
    }
}
function Assert-SourceSet([string]$Label,$Expected,[string]$Route,[string[]]$Fields){
    $actual=@(Get-Collection $Route)
    $first=@(Get-SourceRowHashes $Expected $Fields|Sort-Object)
    $second=@(Get-SourceRowHashes $actual $Fields|Sort-Object)
    Assert-Condition ($first.Count -eq $second.Count -and ($first -join ',') -ceq ($second -join ',')) "Während des Exports verändert ($Label). Übernahme gesperrt. Quelle beruhigen und den Export fortsetzen."
}
function Test-SourcePosts($Data){
    $state=@('id','replyToId','etag','messageType','from','subject','importance','body','summary','createdDateTime','lastModifiedDateTime','deletedDateTime','lastEditedDateTime','mentions','attachments','reactions')
    foreach($ch in $Data.channels){
        $route="/teams/$($Data.sourceTeam)/channels/$(ConvertTo-Segment $ch.info.id)"
        $label=$ch.info.displayName
        Assert-SourceSet "Beiträge · $label" @($ch.history|ForEach-Object {$_.info}) "$route/messages?`$top=50" $state
        foreach($thread in $ch.history){
            Assert-SourceSet "Antworten · $label · $($thread.info.id)" @($thread.replies|ForEach-Object {$_.info}) "$route/messages/$(ConvertTo-Segment $thread.info.id)/replies?`$top=50" $state
        }
        Assert-SourceSet "Registerkarten · $label" $ch.tabs "$route/tabs?`$expand=teamsApp" @('id','displayName','teamsApp','configuration')
        if($ch.info.membershipType -eq 'shared'){
            Assert-SourceSet "Partnerteams · $label" $ch.sharedWith "$route/sharedWithTeams" @('id','tenantId','isHostTeam')
            Assert-SourceSet "Geteilte Mitglieder · $label" $ch.allMembers "$route/allMembers" @('userId','roles','tenantId')
            foreach($peer in $ch.allowedTeams){
                Assert-SourceSet "Indirekte Mitglieder · $label" $peer.users "$route/sharedWithTeams/$(ConvertTo-Segment $peer.id)/allowedMembers" @('userId','roles','tenantId')
            }
        }
    }
}
function Test-SourceFolders($Drives){
    $fields=@('id','name','size','eTag','cTag','lastModifiedDateTime')
    foreach($library in $Drives){
        $byParent=[hashtable]::new([StringComparer]::Ordinal)
        $byParent[$library.root.id]=[Collections.Generic.List[object]]::new()
        foreach($item in $library.entries){
            Assert-Condition ($byParent.ContainsKey($item.parent)) 'Ordnerkette im Export nicht eindeutig.'
            $byParent[$item.parent].Add($item.info)
            if($item.info.folder -and !$item.info.remoteItem -and !$item.info.package -and !$item.info.deleted){
                $byParent[$item.info.id]=[Collections.Generic.List[object]]::new()
            }
        }
        foreach($id in $byParent.Keys){
            $fileRoute=Get-FileRoute $library.info.id $id
            Assert-SourceSet "Dateibestand · $($library.label) · $id" $byParent[$id].ToArray() "$fileRoute/children?`$select=$($fields -join ',')" $fields
        }
    }
}
function Test-SourceCourse($Data){
    $edu=$Data.education
    if(!$edu){return}
    $prefix="/education/classes/$($Data.sourceTeam)"
    Assert-SourceSet 'Kursmitglieder' $edu.members "$prefix/members" @('id')
    Assert-SourceSet 'Lehrkräfte' $edu.teachers "$prefix/teachers" @('id')
    Assert-SourceSet 'Kursmodule' @($edu.modules|ForEach-Object {$_.info}) "$prefix/modules"
    foreach($module in $edu.modules){
        Assert-SourceSet 'Modulmaterialien' @($module.resources|ForEach-Object {$_.info}) "$prefix/modules/$(ConvertTo-Segment $module.info.id)/resources"
    }
    Assert-SourceSet 'Schulaufgaben' @($edu.assignments|ForEach-Object {$_.info}) "$prefix/assignments"
    foreach($a in $edu.assignments){
        $path="$prefix/assignments/$(ConvertTo-Segment $a.info.id)"
        Assert-SourceSet 'Aufgabenmaterial' @($a.resources|ForEach-Object {$_.info}) "$path/resources"
        Assert-SourceSet 'Kategorien der Aufgabe' $a.categories "$path/categories"
        $rubric=Invoke-Graph "$path/rubric" -Allow404
        Assert-Condition ((Get-RecordHash $rubric) -ceq (Get-RecordHash $a.rubric)) 'Bewertungsraster während des Exports geändert.'
        if($a.info.status -in 'draft','scheduled'){continue}
        Assert-SourceSet "Abgaben · $($a.info.id)" @($a.submissions|ForEach-Object {$_.info}) "$path/submissions"
        foreach($s in $a.submissions){
            $sub="$path/submissions/$(ConvertTo-Segment $s.info.id)"
            Assert-SourceSet "Arbeitskopien · $($s.info.id)" @($s.work|ForEach-Object {$_.info}) "$sub/resources"
            Assert-SourceSet "Einreichungen · $($s.info.id)" @($s.submitted|ForEach-Object {$_.info}) "$sub/submittedResources"
            Assert-SourceSet "Bewertungen · $($s.info.id)" @($s.outcomes|ForEach-Object {$_.info}) "$sub/outcomes"
        }
    }
    foreach($hidden in $cache.courseFiles.Values){
        Test-RemoteFile $hidden.drive $hidden.id $hidden.hash
    }
}
function Test-SourceNotes($Data){
    if($SkipNotes){return}
    $session.delegated=$true
    try{
        foreach($site in $Data.sites){
            $prefix="/sites/$(ConvertTo-Segment $site.info.id)/onenote"
            $books=@($Data.notes|Where-Object {$_.siteId -eq $site.info.id})
            Assert-SourceSet 'Notizbücher' @($books|ForEach-Object {$_.info}) "$prefix/notebooks" @('id','displayName','lastModifiedDateTime')
            foreach($book in $books){
                foreach($section in Get-SourceSections $book.tree (Get-BookKey $book)){
                    $id=ConvertTo-Segment $section.part.info.id
                    Assert-SourceSet "Notizseiten · $id" @($section.part.pages|ForEach-Object {$_.info}) "$prefix/sections/$id/pages?pagelevel=true" @('id','title','lastModifiedDateTime','level','order')
                }
            }
        }
    }finally{$session.delegated=$false}
}
function Test-SourceChanges($Data){
    Assert-Condition ($Mode -eq 'Export' -and !$Apply) 'Quellvergleich nur beim Lesen des Exports.'
    Show-Activity 'Quellstand erneut lesen' -Now
    Test-SourcePosts $Data
    Test-SourceFolders $Data.storage
    Test-SourceCourse $Data
    Test-SourceNotes $Data
    Assert-SourceSet 'Planner-Pläne' @($Data.plans|ForEach-Object {$_.info}) "/groups/$($Data.sourceTeam)/planner/plans"
    foreach($plan in $Data.plans){
        $prefix="/planner/plans/$(ConvertTo-Segment $plan.info.id)"
        Assert-SourceSet 'Planner-Buckets' $plan.buckets "$prefix/buckets"
        Assert-SourceSet 'Planner-Aufgaben' @($plan.tasks|ForEach-Object {$_.info}) "$prefix/tasks"
        foreach($task in $plan.tasks){
            $details=Invoke-Graph "/planner/tasks/$(ConvertTo-Segment $task.info.id)/details"
            Assert-Condition ((Get-RecordHash $details) -ceq (Get-RecordHash $task.details)) 'Planner-Aufgabendetails während des Exports geändert.'
        }
    }
    $Data.sourceCheck=[datetime]::UtcNow.ToString('o')
    Add-Issue 'Quellvergleich' $Data.sourceTeam 'Zweite Abfrage der Kanalverläufe, Ordner, Planner-Aufgaben sowie vorhandener Kursdaten und Notizseiten ohne festgestellte Änderung.' Info
}
