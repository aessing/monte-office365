# Von der Lehrkraft getrennt gestartete Vorgänge. Der Import erzeugt nur Entwürfe.
function Assert-SameList($Expected,$Actual,[string]$Message){
    $left=@($Expected|Where-Object {$null -ne $_}|Sort-Object -CaseSensitive)
    $right=@($Actual|Where-Object {$null -ne $_}|Sort-Object -CaseSensitive)
    Assert-Condition ($left.Count -eq $right.Count -and (ConvertTo-Data $left) -ceq (ConvertTo-Data $right)) $Message
}
function Assert-FieldsEqual($Expected,$Actual,[string]$Title){
    if($Expected -is [Collections.IDictionary]){
        Assert-Condition ($Actual -is [Collections.IDictionary]) "$Title fehlt."
        foreach($key in $Expected.psbase.Keys){
            if($key -eq '@odata.type'){continue}
            Assert-FieldsEqual $Expected[$key] $Actual[$key] "$Title/$key"
        }
    }elseif($Expected -is [array]){
        Assert-Condition ($Actual.Count -eq $Expected.Count) "$Title hat eine abweichende Anzahl."
        for($n=0;$n -lt $Expected.Count;$n++){Assert-FieldsEqual $Expected[$n] $Actual[$n] "$Title/$n"}
    }elseif($null -eq $Expected){
        Assert-Condition ($null -eq $Actual) "$Title abweichend."
    }elseif($Expected -is [string]){
        Assert-Condition ($null -ne $Actual -and $Expected -ceq [string]$Actual) "$Title abweichend."
    }else{
        Assert-Condition ($null -ne $Actual -and $Expected -eq $Actual) "$Title abweichend."
    }
}
function Assert-ClassMembers($Education,$Prefix){
    $expected=@($Education.teachers|ForEach-Object {(Get-TargetUser $_.id).id})
    $studentsAndTeachers=@($Education.members|ForEach-Object {(Get-TargetUser $_.id).id})
    Assert-SameList $expected @(Get-Collection "$Prefix/teachers"|ForEach-Object {$_.id}) 'Lehrkräfte im Kurs haben sich geändert.'
    Assert-SameList $studentsAndTeachers @(Get-Collection "$Prefix/members"|ForEach-Object {$_.id}) 'Kursmitglieder im Ziel weichen ab.'
    if($Mode -in $academicModes){
        $teachers=@($Education.teachers|ForEach-Object {(Get-TargetUser $_.id).userPrincipalName})
        Assert-Condition ($TeacherAccount -and $TeacherAccount -in $teachers) 'Das bestätigte Konto ist keine Lehrkraft in diesem Kurs.'
    }
}
function Get-EduChannelUrl([string]$ChannelUrl){
    if(!$ChannelUrl){return}
    if($ChannelUrl -match '/teams/([^/]+)/channels/([^/?]+)'){
        $sourceTeam=$Matches[1]
        $sourceChannel=[uri]::UnescapeDataString($Matches[2])
        $destination=$cache.channels[$sourceChannel]
        Assert-Condition ($sourceTeam -eq $snapshot.sourceTeam -and $destination.kind -eq 'standard') 'Benachrichtigung verweist auf einen nicht verfügbaren Kanal.'
        return "$base/teams/$($job.team)/channels/$($destination.id)"
    }
    throw 'Prüfung: Unbekannte Adresse des Benachrichtigungskanals.'
}
function Get-AssignmentRequest($Assignment){
    $original=$Assignment.info
    $payload=Select-Fields $original @('displayName','instructions','dueDateTime','closeDateTime','languageTag','grading','allowLateSubmissions','allowStudentsToAddResourcesToSubmission','addedStudentAction','addToCalendarAction')
    if($original.status -eq 'scheduled' -and $original.assignDateTime){$payload.assignDateTime=$original.assignDateTime}
    if($payload.instructions){
        $payload.instructions=Select-Fields $original.instructions @('content','contentType')
        $payload.instructions.content=Convert-Links $payload.instructions.content
    }
    if($original.assignTo.'@odata.type' -like '*educationAssignmentIndividualRecipient'){
        $students=@(foreach($id in $original.assignTo.recipients){(Get-TargetUser $id).id})
        Assert-Condition ($students.Count -gt 0) 'Leere Einzelzuweisung.'
        $payload.assignTo=@{'@odata.type'='#microsoft.graph.educationAssignmentIndividualRecipient';recipients=$students}
    }elseif($original.assignTo.'@odata.type' -like '*educationAssignmentClassRecipient'){
        $payload.assignTo=@{'@odata.type'='#microsoft.graph.educationAssignmentClassRecipient'}
        if($original.notificationChannelUrl){$payload.notificationChannelUrl=Get-EduChannelUrl $original.notificationChannelUrl}
    }else{throw 'Prüfung: Unbekannter Empfängertyp bei einer Schulaufgabe.'}
    $payload
}
function Assert-Assignment($Assignment,$Destination){
    $request=Get-AssignmentRequest $Assignment
    Assert-Condition ($Destination.id -and $Destination.displayName -ceq $request.displayName -and
        $Destination.assignTo.'@odata.type' -eq $request.assignTo.'@odata.type') 'Aufgabe oder Zuweisung stimmt nicht überein.'
    Assert-SameList $request.assignTo.recipients $Destination.assignTo.recipients 'Empfängerliste der Aufgabe weicht ab.'
    foreach($field in 'dueDateTime','closeDateTime','assignDateTime'){
        if($request.$field){
            Assert-Condition ($Destination.$field -and ([datetimeoffset]$Destination.$field) -eq ([datetimeoffset]$request.$field)) "Schulaufgabe mit abweichender Zeit ($field)."
        }
        $request.Remove($field)
    }
    $request.Remove('assignTo')
    Assert-FieldsEqual $request $Destination 'Aufgabe'
}
function Get-StudentPairs($Assignment,[string]$Route){
    $actual=@(Get-Collection "$Route/submissions")
    $matched=@{}
    $pairs=@(foreach($old in $Assignment.submissions){
        $student=(Get-TargetUser $old.info.recipient.userId).id
        $target=@($actual|Where-Object {$_.recipient.userId -eq $student})
        Assert-Condition ($student -and !$matched[$student] -and $target.Count -eq 1 -and $target[0].id) 'Keine eindeutige Abgabe für die zugeordnete Person.'
        $matched[$student]=$true
        @{source=$old;target=$target[0];route="$Route/submissions/$(ConvertTo-Segment $target[0].id)";key="$($Assignment.info.id)/$($old.info.id)"}
    })
    Assert-Condition ($pairs.Count -eq $actual.Count) 'Unerwartete zusätzliche Abgaben. Zielkurs vor dem Einspielen prüfen.'
    $pairs
}
function Get-EduAddress($Resource){
    $url=$Resource.fileUrl ?? $Resource.file.odataid ?? $Resource.file.'@odata.id'
    if(!$url){return}
    Assert-Condition ($url -match '^https://graph\.microsoft\.com/v1\.0/drives/([^/]+)/items/([^/?#]+)/?$') 'Unbekannte Adresse der Schuldatei.'
    $driveId=[uri]::UnescapeDataString($Matches[1])
    $fileId=[uri]::UnescapeDataString($Matches[2])
    if(!$cache.objects["class-drive/$driveId"]){
        $grading=$session.grading
        $session.grading=$false
        try{
            $all=@(Get-CourseDriveIds $job.team)
            Assert-Condition ($driveId -cin $all) 'Abgabeordner gehört nicht zu einer Bibliothek des Zielkurses.'
            $cache.objects["class-drive/$driveId"]=$true
        }finally{$session.grading=$grading}
    }
    @{drive=$driveId;id=$fileId}
}
function Test-AcademicFile($Resource,$Hash){
    $ref=Get-EduAddress $Resource
    Assert-Condition ($ref.id -and $Hash) 'Abgabedatei fehlt.'
    $grading=$session.grading
    $session.grading=$false
    try{Test-RemoteFile $ref.drive $ref.id $Hash}finally{$session.grading=$grading}
}
function Test-MaterialCopies($Original,$Target){
    Assert-Condition ($Original.Count -eq $Target.Count) 'Zahl der Kursdateien und Verweise stimmt nicht überein.'
    $seen=@{}
    foreach($entry in $Original){
        $r=$entry.info.resource
        $item=@($Target|Where-Object {$_.resource.displayName -ceq $r.displayName -and $_.resource.'@odata.type' -eq $r.'@odata.type'})
        Assert-Condition ($item.Count -eq 1 -and $item[0].id -and !$seen[$item[0].id]) 'Ressource nicht eindeutig identifizierbar.'
        $seen[$item[0].id]=$true
        $current=$item[0].resource
        if($entry.content.hash){Test-AcademicFile $current $entry.content.hash}
        elseif($r.link){Assert-Condition ((Convert-Links $r.link) -ceq $current.link) 'Abweichender Link.'}
        elseif($r.url -and $r.'@odata.type' -like '*educationChannelResource'){
            Assert-Condition ((Get-EduChannelUrl $r.url) -ceq $current.url) 'Kanalverweis weicht ab.'
        }elseif($r.url -and $r.'@odata.type' -like '*educationLinkedAssignmentResource' -and $r.url -match '/assignments/([^/?]+)'){
            $next=(Get-Step "assignment/$($Matches[1])").id
            Assert-Condition ($next -and $current.url -eq "$base/education/classes/$($job.team)/assignments/$next") 'Aufgabenverweis weicht ab.'
        }else{throw 'Prüfung: Unbekannter Materialtyp.'}
        if($null -ne $entry.info.distributeForStudentWork){
            Assert-Condition ($item[0].distributeForStudentWork -eq $entry.info.distributeForStudentWork) 'Verteilung des Aufgabenmaterials weicht ab.'
        }
    }
}
function Publish-LearningContent($Data,$Prefix){
    $work=[Collections.Generic.List[object]]::new()
    foreach($a in $Data.education.assignments){
        if($a.info.status -eq 'draft'){continue}
        if($a.info.status -notin 'assigned','published','scheduled'){
            Add-Gap 'Aufgabenstatus' $a.info.id 'Keine automatische Reaktivierung einer inaktiven oder unbekannten Aufgabe.'
            continue
        }
        $sourceId=$a.info.id
        if(Get-Step "publish/$sourceId"){continue}
        $route="$Prefix/assignments/$(ConvertTo-Segment (Get-Step "assignment/$sourceId").id)"
        $current=Invoke-Graph $route
        Assert-Condition ($current.status -eq 'draft') 'Eine Aufgabe ist kein unveröffentlichter Entwurf mehr.'
        Assert-Assignment $a $current
        if($a.info.status -eq 'scheduled'){
            Assert-Condition ([datetimeoffset]$current.assignDateTime -gt [datetimeoffset]::UtcNow) 'Geplanter Termin liegt in der Vergangenheit. Keine vorzeitige Veröffentlichung.'
        }else{
            $ids=if($a.info.assignTo.'@odata.type' -like '*IndividualRecipient'){@($a.info.assignTo.recipients)}else{
                @($Data.education.members|Where-Object {$_.id -notin $Data.education.teachers.id}|ForEach-Object {$_.id})
            }
            Assert-SameList $ids @($a.submissions|ForEach-Object {$_.info.recipient.userId}) 'Heutige Empfänger stimmen nicht mit den ursprünglichen Abgaben überein.'
        }
        Test-MaterialCopies $a.resources @(Get-Collection "$route/resources")
        if($a.rubric){$null=Get-CriteriaMap $a (Invoke-Graph "$route/rubric")}
        $work.Add(@{key="publish/$sourceId";uri=$route;scheduled=($a.info.status -eq 'scheduled')})
    }
    foreach($mod in $Data.education.modules){
        if($mod.info.status -ne 'published' -or (Get-Step "publish-module/$($mod.info.id)")){continue}
        $route="$Prefix/modules/$(ConvertTo-Segment (Get-Step "module/$($mod.info.id)").id)"
        $current=Invoke-Graph $route
        Assert-Condition ($current.status -eq 'draft' -and $current.displayName -ceq $mod.info.displayName) 'Kursmodul entspricht nicht dem übernommenen Entwurf.'
        Test-MaterialCopies $mod.resources @(Get-Collection "$route/resources")
        $work.Add(@{key="publish-module/$($mod.info.id)";uri=$route;scheduled=$false})
    }
    foreach($next in $work){
        $null=Invoke-Step $next.key {Invoke-Graph "$($next.uri)/publish" POST}
        $null=Wait-Graph {
            $s=(Invoke-Graph $next.uri).status
            if($next.scheduled){$s -eq 'scheduled'}else{$s -in 'assigned','published'}
        } 'Veröffentlichung im Kurs'
    }
}
function Send-SchoolFile($Address,$Name,$SourceHash,$Operation){
    $wasTeacher=$session.grading
    $session.grading=$false
    try{
        $file=Invoke-Step $Operation {
            Send-DriveFile $Address.drive $Address.id $Name (Get-BlobPath $SourceHash)
        }
        Test-RemoteFile $Address.drive $file.id $SourceHash
        "$base/drives/$($Address.drive)/items/$($file.id)"
    }finally{$session.grading=$wasTeacher}
}
function Get-WorkingFolder($Pair){
    $current=Invoke-Graph $Pair.route
    Assert-Condition ($current.recipient.userId -eq $Pair.target.recipient.userId -and $current.status -eq 'working') 'Empfänger oder Status der Arbeitskopie geändert.'
    if(!$current.resourcesFolderUrl){
        $null=Invoke-Step "work-folder/$($Pair.key)" {Invoke-Graph "$($Pair.route)/setUpResourcesFolder" POST}
    }
    $folderUrl=Wait-Graph {(Invoke-Graph $Pair.route).resourcesFolderUrl} 'Arbeitsordner für Abgabe'
    Get-EduAddress @{fileUrl=$folderUrl}
}
function Copy-StudentResource($Assignment,$Pair,$Material,$Existing){
    $item=$Material.info.resource
    $keyPart="$($Pair.key)/$($Material.info.id)"
    $name=$item.displayName
    Assert-Condition ($name -and $Material.info.id -and ($Material.content.hash -or $item.link)) 'Ungültiges oder nicht kopierbares Abgabematerial.'
    $present=@($Existing|Where-Object {$_.resource.displayName -ceq $name})
    if($present.Count){
        Assert-Condition ($present.Count -eq 1 -and $present[0].resource.'@odata.type' -eq $item.'@odata.type') 'Kollision beim Abgabematerial.'
        if(!$Material.content.hash){
            Assert-Condition ((Convert-Links $item.link) -ceq $present[0].resource.link) 'Abweichender Link der Zielabgabe.'
            return
        }
        # Bestehende Schülerarbeit nie überschreiben. Nur die unveränderte, für diese Aufgabe
        # verteilte Vorlage im gerade erzeugten persönlichen Arbeitsordner fortschreiben.
        $ref=Get-EduAddress $present[0].resource
        $expected=$Material.content.hash
        try{Test-AcademicFile $present[0].resource $expected;return}
        catch{if($_.Exception.Message -notlike 'Prüfung: SHA-256*'){throw}}
        $template=@($Assignment.resources|Where-Object {$_.info.distributeForStudentWork -and $_.info.resource.displayName -ceq $name -and $_.content.hash})
        Assert-Condition ($template.Count -eq 1 -and !(Get-Step "work-template/$keyPart")) 'Vorhandene Zielbearbeitung ist keine unveränderte Vorlage.'
        $folder=Get-WorkingFolder $Pair
        Assert-Condition ($ref.drive -ceq $folder.drive) 'Arbeitskopie liegt in einer anderen Bibliothek.'
        $session.grading=$false
        try{
            $state=Get-FileRevision $ref.drive $ref.id $folder.id $name $template[0].content.hash
            $null=Invoke-Step "work-template/$keyPart" {
                Send-DriveFile $ref.drive $folder.id $name (Get-BlobPath $expected) $ref.id $state.eTag
            }
            Test-RemoteFile $ref.drive $ref.id $expected
        }finally{$session.grading=$true}
        return
    }
    Assert-Condition ($Assignment.info.allowStudentsToAddResourcesToSubmission -eq $true) 'Diese Aufgabe erlaubt keine zusätzlichen Abgabedateien.'
    $resource=Select-Fields $item @('@odata.type','displayName')
    if($Material.content.hash){
        $folder=Get-WorkingFolder $Pair
        $resource.fileUrl=Send-SchoolFile $folder $name $Material.content.hash "work-file/$keyPart"
    }else{
        Assert-Condition ($item.'@odata.type' -like '*educationLinkResource') 'Unbekannter Linktyp.'
        $resource.link=Convert-Links $item.link
    }
    $null=Invoke-Step "work-add/$keyPart" {Invoke-Graph "$($Pair.route)/resources" POST @{resource=$resource}}
}
function Copy-StudentWork($Assignment,$Pair){
    $src=$Pair.source
    $state=$src.info.status
    Assert-Condition ($state -in 'working','submitted','returned','reassigned','excused') 'Unklarer Abgabestatus.'
    if(Get-Step "work-checked/$($Pair.key)"){return}
    $submit=($state -eq 'submitted' -or ($state -in 'returned','reassigned' -and ($src.info.submittedDateTime -or $src.submitted.Count)))
    $materials=@(if($submit){$src.submitted}else{$src.work}) | Where-Object {$_}
    $materials=@($materials|Where-Object {$_})
    if(!(Get-Step "submit/$($Pair.key)")){
        Assert-Condition ($Pair.target.status -eq 'working') 'Vorhandener Zielstatus ist nicht mehr in Bearbeitung.'
        $existing=@(Get-Collection "$($Pair.route)/resources")
        foreach($m in $materials){Copy-StudentResource $Assignment $Pair $m $existing}
        $targetWork=@(Get-Collection "$($Pair.route)/resources")
        Test-MaterialCopies $materials $targetWork
        if($submit){
            Save-WorkIdentities $Pair $targetWork
            $fresh=Invoke-Graph $Pair.route
            Assert-Condition ($fresh.recipient.userId -eq $Pair.target.recipient.userId -and $fresh.status -eq 'working') 'Zielabgabe hat sich verändert.'
            $null=Invoke-Step "submit/$($Pair.key)" {Invoke-Graph "$($Pair.route)/submit" POST}
        }
    }
    if($submit){
        $null=Wait-Graph {(Invoke-Graph $Pair.route).status -eq 'submitted'} 'Neue Einreichung'
        Test-MaterialCopies $src.submitted @(Get-Collection "$($Pair.route)/submittedResources")
        if($src.work.Count){
            $oldWork=@($src.work|ForEach-Object {"$($_.info.resource.displayName)|$($_.content.hash)|$($_.info.resource.link)"})
            $oldSubmitted=@($src.submitted|ForEach-Object {"$($_.info.resource.displayName)|$($_.content.hash)|$($_.info.resource.link)"})
            if(($oldWork -join '/') -cne ($oldSubmitted -join '/')){
                Add-Gap 'Abgabe' $Pair.key 'Bearbeitung und abgegebener Stand unterscheiden sich. Eingereichte Fassung übertragen. WorkCopies und den späteren Arbeitsstand im Archiv prüfen.'
            }
        }
    }
    $null=Invoke-Step "work-checked/$($Pair.key)" {@{id=$Pair.target.id;ok=$true;meta=@{submitted=$submit}}}
}
function Get-CriteriaMap($Assignment,$NewRubric){
    $source=$Assignment.rubric
    Assert-Condition ($source -and $NewRubric -and $source.displayName -ceq $NewRubric.displayName -and
        $source.qualities.Count -eq $NewRubric.qualities.Count -and $source.levels.Count -eq $NewRubric.levels.Count) 'Bewertungsraster fehlt oder weicht ab.'
    $map=@{levels=@{};qualities=@{}}
    foreach($kind in 'levels','qualities'){
        $field=if($kind -eq 'levels'){'levelId'}else{'qualityId'}
        for($i=0;$i -lt $source.$kind.Count;$i++){
            $src=$source.$kind[$i]
            $dst=$NewRubric.$kind[$i]
            Assert-Condition ($src.$field -and $dst.$field -and !$map[$kind][$src.$field]) 'Raster hat keine eindeutigen IDs.'
            Assert-FieldsEqual (Select-Fields $src @('displayName','description','weight','grading')) $dst 'Bewertungsraster'
            if($kind -eq 'qualities'){
                Assert-Condition ($src.criteria.Count -eq $dst.criteria.Count) 'Unterschiedliche Kriterienanzahl.'
                for($p=0;$p -lt $src.criteria.Count;$p++){Assert-FieldsEqual $src.criteria[$p].description $dst.criteria[$p].description 'Bewertungskriterium'}
            }
            $map[$kind][$src.$field]=$dst.$field
        }
    }
    $map
}
function Get-OutcomeKind($O){
    if($O.'@odata.type' -match 'education(FeedbackResource|Points|Feedback|Rubric)Outcome$'){return $Matches[1]}
    if($O.Contains('points') -or $O.Contains('publishedPoints')){return 'Points'}
    if($O.Contains('feedbackResource')){return 'FeedbackResource'}
    if($O.Contains('feedback') -or $O.Contains('publishedFeedback')){return 'Feedback'}
    if($O.Contains('rubricQualitySelectedLevels') -or $O.Contains('rubricQualityFeedback')){return 'Rubric'}
    'Unknown'
}
function Get-GradeBody($O,$Criteria,[switch]$Published){
    $kind=Get-OutcomeKind $O
    $body=[ordered]@{'@odata.type'="#microsoft.graph.education$($kind)Outcome"}
    # Graph liefert Groß-/Kleinschreibung für die veröffentlichten Felder abweichend.
    switch($kind){
        'Points' {
            $score=if($Published){$O.publishedPoints}else{$O.points}
            if($null -eq $score.points){return}
            Assert-Condition ($score.points -ge 0 -and [double]::IsFinite([double]$score.points)) 'Ungültige Punktezahl.'
            $body.points=[ordered]@{'@odata.type'='#microsoft.graph.educationAssignmentPointsGrade';points=$score.points}
        }
        'Feedback' {
            $text=if($Published){$O.publishedFeedback.text}else{$O.feedback.text}
            if(!$text -or $null -eq $text.content){return}
            $body.feedback=@{text=[ordered]@{content=[string]$text.content;contentType=($text.contentType ?? 'text')}}
        }
        'Rubric' {
            $feedback=@(if($Published){$O.publishedRubricQualityFeedback}else{$O.rubricQualityFeedback})
            $selections=@(if($Published){$O.publishedRubricQualitySelectedLevels}else{$O.rubricQualitySelectedLevels})
            $feedback=@($feedback | Where-Object {$_})
            $selections=@($selections | Where-Object {$_})
            if(!$feedback.Count -and !$selections.Count){return}
            if($feedback.Count){
                $body.rubricQualityFeedback=@(foreach($row in $feedback|Sort-Object qualityId){
                    $qid=if($Criteria){$Criteria.qualities[$row.qualityId]}else{$row.qualityId}
                    Assert-Condition $qid 'Kriterium der Rückmeldung fehlt.'
                    [ordered]@{qualityId=$qid;feedback=(Select-Fields $row.feedback @('content','contentType'))}
                })
                $body.rubricQualityFeedback=@($body.rubricQualityFeedback|Sort-Object qualityId)
            }
            if($selections.Count){
                $body.rubricQualitySelectedLevels=@(foreach($row in $selections|Sort-Object qualityId){
                    $qid=if($Criteria){$Criteria.qualities[$row.qualityId]}else{$row.qualityId}
                    $lid=if($Criteria){$Criteria.levels[$row.columnId]}else{$row.columnId}
                    Assert-Condition ($qid -and $lid) 'Stufe oder Rubrik fehlt im Ziel.'
                    [ordered]@{qualityId=$qid;columnId=$lid}
                })
                $body.rubricQualitySelectedLevels=@($body.rubricQualitySelectedLevels|Sort-Object qualityId)
            }
        }
        default {return}
    }
    $body
}
function Get-SchoolOutcome($All,[string]$Type){
    $matchesForType=@($All|Where-Object {(Get-OutcomeKind $_) -eq $Type})
    Assert-Condition ($matchesForType.Count -eq 1 -and $matchesForType[0].id) "Kein eindeutiges Zielfeld für $Type."
    $matchesForType[0]
}
function Add-TeacherResource($AssignmentUri,$Pair,$Outcome){
    $source=$Outcome.info.feedbackResource
    $keyPart="$($Pair.key)/$($Outcome.info.id)"
    $result=Get-Step "feedback/$keyPart"
    if($result){return}
    $name=$source.displayName
    Assert-Condition ($name -and $source.'@odata.type') 'Fehlende Feedbackressource.'
    $resource=Select-Fields $source @('@odata.type','displayName')
    if($Outcome.content.hash){
        $folder=Invoke-Step "feedback-folder/$AssignmentUri" {
            $a=Invoke-Graph $AssignmentUri
            if(!$a.feedbackResourcesFolderUrl){$a=Invoke-Graph "$AssignmentUri/setUpFeedbackResourcesFolder" POST @{}}
            Assert-Condition $a.feedbackResourcesFolderUrl 'Feedbackordner fehlt.'
            @{uri=$a.feedbackResourcesFolderUrl}
        }
        $dest=Get-EduAddress @{fileUrl=$folder.uri}
        $resource.fileUrl=Send-SchoolFile $dest $name $Outcome.content.hash "feedback-file/$keyPart"
    }elseif($source.link){$resource.link=Convert-Links $source.link}
    else{throw 'Prüfung: Originaldatei zum Feedback nicht verfügbar.'}
    $null=Invoke-Step "feedback/$keyPart" {
        Invoke-Graph "$($Pair.route)/outcomes" POST @{'@odata.type'='#microsoft.graph.educationFeedbackResourceOutcome';feedbackResource=$resource}
    }
}
function Assert-StudentWork($Pair){
    $proof=Get-Step "work-checked/$($Pair.key)"
    Assert-Condition ($proof.id -ceq $Pair.target.id) 'Abgabe muss vor Bewertung oder Rückgabe überprüft werden.'
    if($proof.meta.submitted){
        Assert-Condition ($Pair.target.status -in 'submitted','returned','reassigned') 'Erwartete Abgabe wurde zurückgezogen.'
        Test-MaterialCopies $Pair.source.submitted @(Get-Collection "$($Pair.route)/submittedResources")
    }else{
        Assert-Condition ($Pair.target.status -in 'working','excused') 'Status der Arbeitskopie hat sich geändert.'
        Test-MaterialCopies $Pair.source.work @(Get-Collection "$($Pair.route)/resources")
    }
}
function Get-GradePlan($Pair,$Criteria){
    # Sichtbarer Stand und spätere Korrektur bleiben strikt getrennt.
    $restorePublished=$Pair.source.info.status -in 'returned','reassigned'
    $seen=@{}
    foreach($outcome in $Pair.source.outcomes){
        $o=$outcome.info
        $kind=Get-OutcomeKind $o
        Assert-Condition ($kind -ne 'Unknown') 'Unbekannte Bewertungsart. Keine automatische Rückgabe.'
        if($kind -eq 'FeedbackResource'){
            Assert-Condition ($o.id -and !$seen[$o.id]) 'Fehlende oder doppelte Feedback-ID.'
            $seen[$o.id]=$true
            $later=$restorePublished -and $o.resourceStatus -ne 'published'
            @{kind=$kind;entry=$outcome;later=$later;unsupported=($o.resourceStatus -notin 'notPublished','published')}
            continue
        }
        Assert-Condition (!$seen[$kind]) 'Bewertungsart in der Quelle doppelt vorhanden.'
        $seen[$kind]=$true
        $current=Get-GradeBody $o $Criteria
        $visible=Get-GradeBody $o $Criteria -Published
        $initial=if($restorePublished){$visible}else{$current}
        $later=$restorePublished -and $current -and ((ConvertTo-Data $current) -cne (ConvertTo-Data $visible))
        @{kind=$kind;entry=$outcome;body=$initial;later=$later;current=$current;visible=$visible
            unsupported=([bool]($restorePublished -and $visible -and !$current))}
    }
}
function Get-GradeSelection($Pair,$Criteria){
    foreach($one in Get-GradePlan $Pair $Criteria){
        if($one.kind -eq 'FeedbackResource'){
            if(!$one.later){
                Assert-Condition (!$one.unsupported) 'Uneindeutiger Freigabestatus der Feedbackanlage.'
                $one
            }
        }elseif($one.body){$one}
    }
}
function Assert-GradeValue($Expected,$Received,[string]$Title){
    Assert-FieldsEqual $Expected $Received $Title
    Assert-FieldsEqual $Received $Expected $Title
}
function Test-Grades($Pair,$Criteria,[switch]$Published,[switch]$Report){
    $all=@(Get-Collection "$($Pair.route)/outcomes")
    $matched=@{}
    $proof=Get-Step "private-checked/$($Pair.key)"
    if($proof){Assert-Condition ($Published -and $proof.id -ceq $Pair.target.id) 'Privater Stand gehört zu einer anderen Abgabe.'}
    foreach($one in Get-GradePlan $Pair $Criteria){
        $info=$one.entry.info
        if($Report -and $one.unsupported){
            Add-Gap 'Privater Bewertungsstand' $Pair.key 'Leerer/geänderter Entwurf oder ungeklärter Anlagenstatus. Beide Ansichten in Teams prüfen.'
        }
        if($Report -and $one.later -and !$proof -and !$one.unsupported){
            Add-Gap 'Privater Bewertungsstand' $Pair.key 'Nach der geprüften Rückgabe PrivateDrafts ausführen. Bis dahin bleibt die Korrektur im geschützten Export.'
        }
        if($Report -and $Pair.source.info.status -notin 'returned','reassigned' -and ($one.visible -or $info.resourceStatus -eq 'published')){
            Add-Gap 'Frühere Rückgabe' $Pair.key 'Die erneut eingereichte Arbeit hat eine ältere veröffentlichte Bewertung. Freigabeverlauf in der Quelle prüfen.'
        }
        if($one.kind -eq 'FeedbackResource'){
            $id=(Get-Step "feedback/$($Pair.key)/$($info.id)").id
            if($one.later -and !$id){
                Assert-Condition (!$proof -or $one.unsupported) 'Geschützte Feedbackanlage fehlt.'
                continue
            }
            $found=@($all|Where-Object {$_.id -ceq $id})
            Assert-Condition ($id -and $found.Count -eq 1 -and $found[0].feedbackResource.displayName -ceq $info.feedbackResource.displayName) 'Anlage zur Rückmeldung fehlt.'
            $feedback=$found[0]
            $expectedStatus=if($Published -and !$one.later){'published'}else{'notPublished'}
            Assert-Condition ($feedback.resourceStatus -eq $expectedStatus) 'Sichtbarkeit der Feedback-Anlage stimmt nicht.'
            if($one.entry.content.hash){Test-AcademicFile $feedback.feedbackResource $one.entry.content.hash}
            else{Assert-Condition ($info.feedbackResource.link -and (Convert-Links $info.feedbackResource.link) -ceq $feedback.feedbackResource.link) 'Abweichender Feedback-Link.'}
            $matched[$id]=$true
        }else{
            $draft=Get-Step "private/$($Pair.key)/$($one.kind)"
            if(!$one.body -and !$draft -and !$one.later){continue}
            $result=Get-SchoolOutcome $all $one.kind
            $expectedPublished=if($Published){$one.visible}
            $expectedCurrent=$one.body
            if($draft){
                Assert-Condition ($Published -and $one.later -and $draft.id -ceq $result.id) 'Entwurf gehört nicht zu diesem Bewertungsfeld.'
                $expectedCurrent=$one.current
            }elseif($proof -and $one.later){throw 'Prüfung: Nachweis für den privaten Bewertungsstand fehlt.'}
            Assert-GradeValue $expectedPublished (Get-GradeBody $result $null -Published) 'Veröffentlichte Bewertung'
            Assert-GradeValue $expectedCurrent (Get-GradeBody $result $null) 'Aktuelle Bewertung'
            $matched[$result.id]=$true
        }
    }
    foreach($r in $all){
        if(!$matched[$r.id]){
            Assert-Condition ((Get-OutcomeKind $r) -notin 'Unknown','FeedbackResource' -and !(Get-GradeBody $r $null) -and !(Get-GradeBody $r $null -Published)) 'Weitere Bewertung oder unveröffentlichte Rückmeldung im Ziel.'
        }
    }
}
function Copy-PrivateDrafts($AssignmentUri,$Pair,$Criteria){
    if($Pair.source.info.status -notin 'returned','reassigned'){return}
    $later=@(Get-GradePlan $Pair $Criteria|Where-Object {$_.later -and !$_.unsupported})
    if(!$later.Count){return}
    Assert-Condition ($Mode -eq 'PrivateDrafts' -and $session.grading -and $ConfirmAcademicActions) 'Keine Berechtigung für Entwürfe.'
    Assert-Condition ((Get-Step "release/$($Pair.key)") -and $Pair.source.info.status -eq $Pair.target.status) 'Vor den privaten Änderungen zuerst Release abschließen.'
    Assert-StudentWork $Pair
    Test-Grades $Pair $Criteria -Published
    foreach($one in $later){
        $live=Invoke-Graph $Pair.route
        Assert-Condition ($live.id -ceq $Pair.target.id -and $live.status -eq $Pair.source.info.status -and $live.recipient.userId -eq $Pair.target.recipient.userId) 'Status oder Empfänger vor der Korrektur geändert.'
        if($one.kind -eq 'FeedbackResource'){
            Add-TeacherResource $AssignmentUri $Pair $one.entry
        }else{
            $keyName="private/$($Pair.key)/$($one.kind)"
            if(Get-Step $keyName){continue}
            $dest=Get-SchoolOutcome @(Get-Collection "$($Pair.route)/outcomes") $one.kind
            Assert-GradeValue $one.visible (Get-GradeBody $dest $null -Published) 'Veröffentlichte Bewertung'
            Assert-GradeValue $one.visible (Get-GradeBody $dest $null) 'Bewertung vor der Korrektur'
            $path="$($Pair.route)/outcomes/$(ConvertTo-Segment $dest.id)"
            $null=Invoke-Step $keyName {
                $headers=@{}
                if($dest.'@odata.etag'){$headers['If-Match']=$dest.'@odata.etag'}
                $reply=Invoke-Graph $path PATCH $one.current -Headers $headers
                Assert-Condition ($reply.id -ceq $dest.id) 'Unerwartete Antwort auf private Korrektur.'
                @{id=$reply.id}
            }
        }
        Test-Grades $Pair $Criteria -Published
    }
    $after=Invoke-Graph $Pair.route
    Assert-Condition ($after.status -eq $Pair.source.info.status -and $after.recipient.userId -eq $Pair.target.recipient.userId) 'Rückgabestatus nach Korrektur geändert.'
    $null=Invoke-Step "private-checked/$($Pair.key)" {@{id=$Pair.target.id}}
    Test-Grades $Pair $Criteria -Published
}
function Copy-Grades($AssignmentUri,$Pair,$Criteria){
    Assert-StudentWork $Pair
    if(Get-Step "grades/$($Pair.key)"){return}
    $all=@(Get-Collection "$($Pair.route)/outcomes")
    $selection=@(Get-GradeSelection $Pair $Criteria)
    foreach($one in $selection){
        if($one.kind -eq 'FeedbackResource'){
            Add-TeacherResource $AssignmentUri $Pair $one.entry
            continue
        }
        $dest=Get-SchoolOutcome $all $one.kind
        $path="$($Pair.route)/outcomes/$(ConvertTo-Segment $dest.id)"
        $prior=Get-GradeBody $dest $null
        if($prior){
            Assert-FieldsEqual $one.body $prior 'Vorhandene Zielbewertung'
            Assert-FieldsEqual $prior $one.body 'Vorhandene Zielbewertung'
            continue
        }
        Assert-Condition (!(Get-GradeBody $dest $null -Published)) 'Zielbewertung wurde bereits veröffentlicht.'
        $null=Invoke-Step "grade/$($Pair.key)/$($one.kind)" {Invoke-Graph $path PATCH $one.body}
    }
    Test-Grades $Pair $Criteria
    $null=Invoke-Step "grades/$($Pair.key)" {@{id=$Pair.target.id}}
}
function Publish-Grade($Pair,$Criteria){
    $before=$Pair.source.info.status
    if($before -notin 'returned','reassigned','excused'){return}
    if(Get-Step "release/$($Pair.key)"){return}
    Assert-Condition ((Get-Step "grades/$($Pair.key)").id -ceq $Pair.target.id) 'Bewertung vor der Rückgabe bestätigen.'
    Assert-StudentWork $Pair
    Test-Grades $Pair $Criteria
    if($before -eq 'excused'){
        Assert-Condition ($Pair.target.status -eq 'working' -and !@(Get-GradeSelection $Pair $Criteria).Count) 'Keine Befreiung bei vorhandenen Bewertungen.'
        $actionName='excuse'
    }else{
        Assert-Condition ($Pair.target.status -eq 'submitted') 'Keine historische Einreichung nachgewiesen. Keine automatische Rückgabe.'
        $actionName=if($before -eq 'returned'){'return'}else{'reassign'}
    }
    $null=Invoke-Step "release/$($Pair.key)" {Invoke-Graph "$($Pair.route)/$actionName" POST}
    $null=Wait-Graph {(Invoke-Graph $Pair.route).status -eq $before} 'Rückgabestatus'
    if($before -ne 'excused'){Test-Grades $Pair $Criteria -Published}
}
function Invoke-AcademicAction($Data){
    if(!$Data.education){return}
    Assert-Condition ($session.teacher -and $ConfirmAcademicActions -and $Mode -in $academicModes) 'Ungültige Freigabe für Kursänderungen.'
    $prefix="/education/classes/$($job.team)"
    Assert-ClassMembers $Data.education $prefix
    $session.grading=$true
    try{
        $null=Get-GraphToken
        if($Mode -eq 'Publish'){Publish-LearningContent $Data $prefix;return}
        foreach($a in $Data.education.assignments){
            if(!$a.submissions.Count){continue}
            Assert-Condition (Get-Step "publish/$($a.info.id)") 'Zuerst die geprüften Entwürfe im Ziel veröffentlichen.'
            $uri="$prefix/assignments/$(ConvertTo-Segment (Get-Step "assignment/$($a.info.id)").id)"
            $current=Invoke-Graph $uri
            Assert-Condition ($current.status -in 'assigned','published') 'Zielaufgabe ist nicht aktiv.'
            Assert-Assignment $a $current
            $criteria=if($a.rubric){Get-CriteriaMap $a (Invoke-Graph "$uri/rubric")}
            $pairs=@(Get-StudentPairs $a $uri)
            foreach($pair in $pairs){
                Show-Activity 'Abgaben und Bewertungen'
                switch($Mode){
                    'Work' {Copy-StudentWork $a $pair}
                    'Grades' {Copy-Grades $uri $pair $criteria}
                    'Release' {Publish-Grade $pair $criteria}
                    'WorkCopies' {Test-WorkingCopies $pair -Write}
                    'PrivateDrafts' {Copy-PrivateDrafts $uri $pair $criteria}
                }
            }
        }
    }finally{$session.grading=$false}
}
function Test-AcademicImport($Data){
    $prefix="/education/classes/$($job.team)"
    Test-GradingConfiguration $Data.education $prefix
    Add-Check 'Kurse und Aufgaben' 'Kurs' 'Lehrkräfte und Kursteilnehmer' {Assert-ClassMembers $Data.education $prefix}
    Add-Check 'Kurse und Aufgaben' 'Schulaufgaben' 'Anzahl der Aufgaben einschließlich Entwürfen' {
        $all=@(Get-Collection "$prefix/assignments")
        Assert-Condition ($all.Count -eq $Data.education.assignments.Count) 'Anzahl der Schulaufgaben weicht ab.'
    }
    foreach($a in $Data.education.assignments){
        $old=$a.info.id
        $id=(Get-Step "assignment/$old").id
        if(!$id){Add-Check 'Kurse und Aufgaben' $old 'Aufgabe' {throw 'Prüfung: Keine übertragene Aufgabe.'};continue}
        $target="$prefix/assignments/$(ConvertTo-Segment $id)"
        $isPublished=Get-Step "publish/$old"
        if(!$isPublished -and $a.info.status -ne 'draft'){Add-Gap 'Aufgaben' $old 'Noch Entwurf. Empfänger und Fälligkeit prüfen, dann Publish.'}
        Add-Check 'Kurse und Aufgaben' $a.info.displayName 'Status, Empfänger, Aufgabeninhalt, Fristen, Materialien, Kategorien und Raster' {
            $current=Invoke-Graph $target
            Assert-Assignment $a $current
            Test-SourceReferences $current.instructions.content $old
            $expected=if(!$isPublished){'draft'}elseif($a.info.status -eq 'scheduled' -and [datetimeoffset]$a.info.assignDateTime -gt [datetimeoffset]::UtcNow){'scheduled'}else{'assigned','published'}
            Assert-Condition ($current.status -in $expected) 'Aufgabenstatus abweichend.'
            Test-MaterialCopies $a.resources @(Get-Collection "$target/resources")
            if($job.teacher){
                if($a.rubric){$null=Get-CriteriaMap $a (Invoke-Graph "$target/rubric")}
                $cats=@(Get-Collection "$target/categories")
                Assert-SameList @($a.categories|ForEach-Object {$_.displayName}) @($cats|ForEach-Object {$_.displayName}) 'Aufgabenkategorien abweichend.'
            }elseif($a.rubric -or $a.categories.Count){Add-Gap 'Bewertungen' $old 'Lehrkraft nicht im Plan. Raster und Kategorien manuell überprüfen.'}
        }
        if(!$isPublished -or !$a.submissions.Count){continue}
        Add-Check 'Abgaben und Noten' $a.info.displayName 'Abgaben je Person, eingereichte Dateien, Bewertungen und Freigabe' {
            $criteria=if($a.rubric){Get-CriteriaMap $a (Invoke-Graph "$target/rubric")}
            foreach($pair in Get-StudentPairs $a $target){
                if(!(Get-Step "work-checked/$($pair.key)")){Add-Gap 'Abgabe' $pair.key 'Noch keine geprüfte Übernahme. Work ausführen.';continue}
                Assert-StudentWork $pair
                Test-WorkingCopies $pair
                if(!(Get-Step "grades/$($pair.key)")){Add-Gap 'Bewertung' $pair.key 'Noten und Feedback mit Grades übernehmen.';continue}
                $released=Get-Step "release/$($pair.key)"
                if($pair.source.info.status -in 'returned','reassigned','excused' -and !$released){Add-Gap 'Rückgabe' $pair.key 'Rückgabe noch offen. Freigabestand vor Release prüfen.'}
                if($released){Assert-Condition ($pair.target.status -eq $pair.source.info.status) 'Rückgabestatus weicht ab.'}
                if($pair.target.status -ne 'excused'){Test-Grades $pair $criteria -Published:([bool]$released) -Report}
            }
        }
    }
    Add-Check 'Kurse und Aufgaben' 'Kursmodule' 'Anzahl, Status, Titel und Materialien' {
        $mods=@(Get-Collection "$prefix/modules")
        Assert-Condition ($mods.Count -eq $Data.education.modules.Count) 'Kursmodule fehlen.'
        foreach($m in $Data.education.modules){
            $destId=(Get-Step "module/$($m.info.id)").id
            $status=if(Get-Step "publish-module/$($m.info.id)"){'published'}else{'draft'}
            Assert-Condition (@($mods|Where-Object {$_.id -eq $destId -and $_.displayName -ceq $m.info.displayName -and $_.status -eq $status}).Count -eq 1) 'Modul fehlt oder ist im falschen Zustand.'
            if($status -ne $m.info.status){Add-Gap 'Kursmodul' $m.info.id 'Modul noch nicht veröffentlicht.'}
            Test-MaterialCopies $m.resources @(Get-Collection "$prefix/modules/$destId/resources")
        }
    }
}
