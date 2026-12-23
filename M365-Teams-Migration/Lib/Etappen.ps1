# Die Vorschläge werden nur lokal aus dem geprüften Export und der Excel-Zuordnung
# abgeleitet. Sie installieren nichts und erteilen weder Rollen noch Freigaben.
function Get-StageTeam($Data){
    $partners=@(foreach($c in $Data.channels){
        foreach($partner in $c.sharedWith){
            if($partner.id -and !$partner.isHostTeam -and $partner.id -ne $Data.sourceTeam){$partner.id}
        }
    })
    $teachers=@(foreach($person in $Data.education.teachers){
        if($batch.mapping[$person.id]){$batch.mapping[$person.id]}
    })
    [ordered]@{
        id=$Data.sourceTeam;name=$Data.team.displayName;course=[bool]$Data.education
        teachers=@($teachers|Sort-Object -Unique);partners=@($partners|Sort-Object -Unique)
        incoming=@($Data.incoming|ForEach-Object {$_.id})
        shared=@($Data.channels|Where-Object {$_.info.membershipType -eq 'shared'}|ForEach-Object {$_.info.id})
    }
}
function Get-StageGroups($Rows){
    $neighbors=@{};$lookup=@{}
    foreach($r in $Rows){
        $lookup[$r.id]=$r
        $neighbors[$r.id]=@()
    }
    foreach($r in $Rows){
        foreach($id in $r.partners){
            if(!$lookup[$id]){continue}
            $neighbors[$r.id]+=$id
            $neighbors[$id]+=$r.id
        }
    }
    $seen=@{}
    foreach($seed in $Rows|Sort-Object id){
        if($seen[$seed.id]){continue}
        $pending=[Collections.Generic.Queue[string]]::new()
        $pending.Enqueue($seed.id)
        $group=@(while($pending.Count){
            $id=$pending.Dequeue()
            if($seen[$id]){continue}
            $seen[$id]=$true
            $lookup[$id]
            foreach($next in $neighbors[$id]){if(!$seen[$next]){$pending.Enqueue($next)}}
        })
        $courses=@($group|Where-Object {$_.course})
        $sharedTeacher=@($courses[0].teachers|Where-Object {$_})
        foreach($course in $courses){$sharedTeacher=@($sharedTeacher|Where-Object {$_ -in $course.teachers})}
        $external=@(foreach($member in $group){
            foreach($peer in $member.partners){if(!$lookup[$peer]){$peer}}
            foreach($incoming in $member.incoming){
                if(!@($group|Where-Object {$member.id -in $_.partners -and $incoming -cin $_.shared}).Count){$incoming}
            }
        })
        [ordered]@{selection=@($group.id);teams=$group;commonTeachers=$sharedTeacher;courses=$courses.Count
            outside=@($external|Sort-Object -Unique);ambiguous=@($courses|Where-Object {$_.teachers.Count -ne 1}).Count}
    }
}
function Save-StageGroups($Teams){
    $batch.stages=@(Get-StageGroups $Teams)
    $info=[ordered]@{export=$batch.hash;time=$runClock;groups=$batch.stages}
    $batch.stageFile="Etappen-$runClock.json"
    Save-Text (Join-Path $batchRoot $batch.stageFile) (ConvertTo-Data $info)
}
function Add-StageTable($Html){
    $null=$Html.Append('<h2>Welche Teams gehören zusammen?</h2><p>Jede Zeile fasst Teams zusammen, die durch mindestens eine im Export erkennbare Kanalteilung verbunden sind. Die Vorschläge kannst du kombinieren. Prüfe Abhängigkeiten über weitere Links und Notizbücher separat. Die Konten stammen aus Excel. Es wurde noch kein Zielkonto angemeldet.</p>')
    $null=$Html.Append("<p>Gruppen und Quell-IDs für <code>Auswahl</code> stehen auch in <code>$(ConvertTo-SafeText $batch.stageFile)</code>.</p>")
    $null=$Html.Append('<table><tr><th>Gemeinsam planen</th><th>Mögliche Lehrkräfte im Ziel</th><th>Worauf du achten solltest</th></tr>')
    foreach($group in $batch.stages){
        $names=@($group.teams|ForEach-Object {ConvertTo-SafeText $_.name}) -join '<br>'
        $teachers=if(!$group.courses){'Kein Kurs'}
            elseif($group.commonTeachers.Count){@($group.commonTeachers|ForEach-Object {ConvertTo-SafeText $_}) -join '<br>'}
            else{@($group.teams|Where-Object {$_.course}|ForEach-Object {
                "$(ConvertTo-SafeText $_.name) · $(ConvertTo-SafeText ($_.teachers -join ', '))"
            }) -join '<br>'}
        $advice=@(
            if($group.teams.Count -gt 1){'Kanalfreigaben beidseitig prüfen.'}
            if($group.courses -and !$group.commonTeachers.Count){'Lehrkraft je Kurs einplanen.'}
            if($group.ambiguous){'Lehrkraft bewusst auswählen.'}
            if($group.outside.Count){'Partner oder Host außerhalb der Auswahl.'}
        )
        $tip=if($advice){$advice -join ' '}else{'Einzeln planbar'}
        $null=$Html.Append("<tr><td><b>$names</b></td><td>$teachers</td><td>$tip</td></tr>")
    }
    $null=$Html.Append('</table>')
}
function Get-CourseTeacher([string]$Source,$Candidates){
    $available=@($Candidates|Where-Object {$_}|Sort-Object -Unique)
    $choice=$CourseTeachers[$Source]
    if($choice){
        Assert-Condition ($choice -is [string] -and $choice -in $available) "Angegebenes Lehrkraftkonto gehört nicht zu diesem Kurs ($Source)."
        return $choice
    }
    if($TeacherAccount -and $TeacherAccount -in $available){return $TeacherAccount}
    Assert-Condition ($available.Count -eq 1) "Kein eindeutiges Lehrkraftkonto für $Source. CourseTeachers im Auftrag ergänzen."
    $available[0]
}
