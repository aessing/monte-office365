
# Die Rubrikbibliothek gehört der Lehrkraft. Separate delegierte Zustimmung erforderlich.
function Import-TeachingDetails($Data){
    if(!$Data.education){return}
    $hasRubrics=@($Data.education.assignments|Where-Object {$_.rubric}).Count
    if(!$hasRubrics -and !$Data.education.categories.Count -and !$Data.education.grades.schemes.Count -and !$Data.education.grades.categories.Count){return}
    if(!$session.teacher){
        Add-Issue 'Kurs' $job.team 'Bewertungsraster und Kategorien nur im Archiv. Optional TeacherClientId und TeacherAccount schon beim Plan angeben.'
        return
    }
    $prefix="/education/classes/$($job.team)"
    $categories=@{}
    $rubrics=@{}
    $session.grading=$true
    try {
        $null=Get-GraphToken
        foreach($category in $Data.education.categories){
            $dest=Invoke-Step "category/$($category.id)" {Invoke-Graph "$prefix/assignmentCategories" POST @{displayName=$category.displayName}}
            $categories[$category.id]=$dest.id
        }
        foreach($a in $Data.education.assignments){
            $id=$cache.ids[$a.info.id]
            if(!$id){continue}
            Set-GradingReferences $Data $a $prefix $id
            foreach($category in $a.categories){
                $categoryId=$categories[$category.id]
                Assert-Condition $categoryId 'Kurskategorie fehlt.'
                $null=Invoke-Step "category-ref/$id/$categoryId" {
                    Invoke-Graph "$prefix/assignments/$id/categories/`$ref" POST @{'@odata.id'="$base$prefix/assignmentCategories/$categoryId"}
                }
            }
            if(!$a.rubric){continue}
            $rubric=$a.rubric
            $sourceId=$rubric.id ?? $a.info.id
            if(!$rubrics[$sourceId]){
                $newBody=Select-Fields $rubric @('displayName','description','grading')
                $newBody.levels=@(foreach($level in $rubric.levels){Select-Fields $level @('displayName','description','grading')})
                $newBody.qualities=@(foreach($quality in $rubric.qualities){
                    $item=Select-Fields $quality @('description','weight')
                    $item.criteria=@(foreach($criterion in $quality.criteria){Select-Fields $criterion @('description')})
                    $item
                })
                $saved=Invoke-Step "rubric/$sourceId" {Invoke-Graph '/education/me/rubrics' POST $newBody}
                $rubrics[$sourceId]=$saved.id
            }
            $null=Invoke-Step "rubric-ref/$id" {
                Invoke-Graph "$prefix/assignments/$id/rubric/`$ref" PUT @{'@odata.id'="$base/education/me/rubrics/$($rubrics[$sourceId])"}
            }
        }
    }finally{$session.grading=$false}
}
function Get-GradeCatalog($Prefix,$Assignments,$Teachers){
    $result=[ordered]@{complete=$false;categories=@();schemes=@();default=$null;links=@{}}
    $session.grading=[bool]($session.teacher -and $TeacherAccount -and $TeacherAccount -in $Teachers.userPrincipalName)
    try{
        $result.categories=@(Get-Collection "$Prefix/assignmentSettings/gradingCategories")
        $result.schemes=@(Get-Collection "$Prefix/assignmentSettings/gradingSchemes")
        if($result.schemes.Count){
            $result.default=(Invoke-Graph "$Prefix/assignmentSettings/defaultGradingScheme" -Allow404).id
        }
        foreach($a in $Assignments){
            $route="$Prefix/assignments/$(ConvertTo-Segment $a.info.id)"
            $links=@{}
            if($result.categories.Count){$links.gradingCategory=(Invoke-Graph "$route/gradingCategory" -Allow404).id}
            if($result.schemes.Count){$links.gradingScheme=(Invoke-Graph "$route/gradingScheme" -Allow404).id}
            $result.links[$a.info.id]=$links
        }
        $result.complete=$true
    }catch{
        if($_.Exception.Data['Status'] -notin 400,403,404,405,501){throw}
        Add-Issue 'Notenschlüssel' $TeamId 'Schemata und Gewichtungen sind nicht vollständig über das verwendete Konto abrufbar. Mit einer zugeordneten Quelllehrkraft exportieren oder fachlich abgleichen.'
    }finally{$session.grading=$false}
    $result
}
function Get-CourseDefaults($Education){
    $preset=Select-Fields $Education.defaults @('addedStudentAction','addToCalendarAction','dueTime')
    if($Education.defaults.notificationChannelUrl){$preset.notificationChannelUrl=Get-EduChannelUrl $Education.defaults.notificationChannelUrl}
    $preset
}
function Get-CatalogPayload($Value,$Group){
    $payload=Select-Fields $Value @('displayName','percentageWeight')
    if($Group -eq 'gradingSchemes'){
        $payload.grades=@(foreach($g in $Value.grades){Select-Fields $g @('displayName','minPercentage','defaultPercentage')})
        Assert-Condition $payload.grades.Count 'Notenschlüssel ohne Stufen.'
    }
    $payload
}
function Set-CourseConfiguration($Data){
    if(!$Data.education){return}
    if(!$session.teacher){
        Add-Gap 'Kursvorgaben' $Data.sourceTeam 'Für Vorgaben, Gewichtungen und Notenschlüssel muss die Lehrkraft zum genehmigten Plan gehören.'
        return
    }
    $prefix="/education/classes/$($job.team)"
    $session.grading=$true
    try{
        $settings=Select-Fields $Data.education.settings @('submissionAnimationDisabled')
        if($settings.Count){$null=Invoke-Step 'class-settings' {Invoke-Graph "$prefix/assignmentSettings" PATCH $settings}}
        $defaults=Get-CourseDefaults $Data.education
        if($defaults.Count){$null=Invoke-Step 'class-defaults' {Invoke-Graph "$prefix/assignmentDefaults" PATCH $defaults}}
        $catalog=$Data.education.grades
        if(!$catalog.complete){return}
        foreach($group in 'gradingCategories','gradingSchemes'){
            $dataRows=if($group -eq 'gradingCategories'){$catalog.categories}else{$catalog.schemes}
            if(!$dataRows){continue}
            $path="$prefix/assignmentSettings/$group"
            $current=@(Get-Collection $path)
            foreach($old in $dataRows){
                $payload=Get-CatalogPayload $old $group
                $same=@($current|Where-Object {$_.displayName -ceq $old.displayName})
                $saved=Invoke-Step "$group/$($old.id)" {
                    if($same.Count){
                        Assert-Condition ($same.Count -eq 1) 'Gleichnamige Notenschlüssel im Ziel.'
                        Assert-FieldsEqual $payload $same[0] 'Vorhandene Kursvorgabe'
                        $same[0]
                    }else{Invoke-Graph $path POST $payload}
                }
                Assert-Condition $saved.id 'Neue Bewertungsvorgabe ohne Ziel-ID.'
            }
        }
        if($catalog.default){
            $id=(Get-Step "gradingSchemes/$($catalog.default)").id
            Assert-Condition $id 'Standardnotenschlüssel fehlt.'
            $null=Invoke-Step 'default-scheme' {
                Invoke-Graph "$prefix/assignmentSettings/defaultGradingScheme/`$ref" PUT @{'@odata.id'="$base$prefix/assignmentSettings/gradingSchemes/$id"}
            }
        }
    }finally{$session.grading=$false}
}
function Set-GradingReferences($Data,$Assignment,$Prefix,$Id){
    $catalog=$Data.education.grades
    if(!$catalog.complete){return}
    $link=$catalog.links[$Assignment.info.id]
    foreach($kind in 'gradingCategory','gradingScheme'){
        $old=$link.$kind
        if(!$old){continue}
        $group=if($kind -eq 'gradingCategory'){'gradingCategories'}else{'gradingSchemes'}
        $target=(Get-Step "$group/$old").id
        Assert-Condition $target 'Fehlende Zuordnung einer Gewichtung oder eines Notenschlüssels.'
        $null=Invoke-Step "grading-link/$Id/$kind" {
            Invoke-Graph "$Prefix/assignments/$Id/$kind/`$ref" PUT @{'@odata.id'="$base$Prefix/assignmentSettings/$group/$target"}
        }
    }
}
function Test-GradingConfiguration($Education,$Prefix){
    if(!$job.teacher){
        Add-Gap 'Notenschlüssel' $job.team 'Kein bestätigtes Lehrkraftkonto für den Abgleich der Kursvorgaben.'
        return
    }
    if(!$Education.grades.complete){Add-Gap 'Notenschlüssel' $job.team 'Kein vollständiger Ausgangsbestand. Vor der Abnahme mit der Lehrkraft prüfen.';return}
    Add-Check 'Abgaben und Noten' 'Kursvorgaben' 'Aufgabenvorgaben, Bewertungsgewichtungen und Notenschlüssel' {
        $settings=Select-Fields $Education.settings @('submissionAnimationDisabled')
        if($settings.Count){Assert-FieldsEqual $settings (Invoke-Graph "$Prefix/assignmentSettings") 'Kurseinstellungen'}
        $defaults=Get-CourseDefaults $Education
        if($defaults.Count){Assert-FieldsEqual $defaults (Invoke-Graph "$Prefix/assignmentDefaults") 'Aufgabenvoreinstellungen'}
        $cg=$Education.grades
        if(!$cg.schemes.Count -and !$cg.categories.Count){return}
        if(!$session.teacher -or $TeacherAccount -ne $job.teacher -or "$TeacherClientId" -ne $batch.plan.options.teacherClient){
            Add-Gap 'Notenschlüssel' $job.team 'Verify mit dem im Plan zugeordneten Lehrkraftkonto ausführen.'
            return
        }
        $session.grading=$true
        try{
            foreach($group in 'gradingCategories','gradingSchemes'){
                $items=if($group -eq 'gradingCategories'){$cg.categories}else{$cg.schemes}
                foreach($src in $items){
                    $id=(Get-Step "$group/$($src.id)").id
                    $now=Invoke-Graph "$Prefix/assignmentSettings/$group/$(ConvertTo-Segment $id)"
                    Assert-FieldsEqual (Get-CatalogPayload $src $group) $now 'Bewertungsvorgabe'
                }
            }
            if($cg.default){
                Assert-Condition ((Invoke-Graph "$Prefix/assignmentSettings/defaultGradingScheme").id -ceq (Get-Step "gradingSchemes/$($cg.default)").id) 'Standardnotenschlüssel weicht ab.'
            }
            foreach($key in $cg.links.psbase.Keys){
                $id=(Get-Step "assignment/$key").id
                foreach($kind in 'gradingCategory','gradingScheme'){
                    if(!$cg.links[$key][$kind]){continue}
                    $group=if($kind -eq 'gradingCategory'){'gradingCategories'}else{'gradingSchemes'}
                    $expected=(Get-Step "$group/$($cg.links[$key][$kind])").id
                    Assert-Condition ((Invoke-Graph "$Prefix/assignments/$id/$kind").id -ceq $expected) 'Aufgabenbezogener Notenschlüssel oder Gewichtung weicht ab.'
                }
            }
        }finally{$session.grading=$false}
    }
}
