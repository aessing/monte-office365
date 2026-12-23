# Die fachliche Abnahme bleibt von der technischen Prüfung getrennt.
function Get-NoticeKey([string]$Area,[string]$Object){
    Get-Fingerprint (ConvertTo-Data @($Area,$Object))
}
function Confirm-SourceNotice([string]$Area,[string]$Object,[string]$Evidence){
    Assert-Condition ($Mode -eq 'Verify' -and $Evidence) 'Fehlender Nachweis zur Auflösung eines Exporthinweises.'
    $job.resolved[(Get-NoticeKey $Area $Object)]=$Evidence
}
function Get-CurrentFindings($Data){
    $seen=@{}
    foreach($notice in $Data.issues){
        if($Mode -eq 'Verify' -and $notice.level -eq 'Hinweis'){
            $evidence=$job.resolved[(Get-NoticeKey $notice.area $notice.object)]
            if($evidence){
                [ordered]@{area=$notice.area;object=$notice.object;level='Belegt';message=$evidence;source=$notice.message}
                continue
            }
        }
        $notice
    }
    foreach($notice in $issues){
        $key=Get-Fingerprint (ConvertTo-Data $notice)
        if(!$seen[$key]){$notice;$seen[$key]=$true}
    }
}
function Get-NextAction($Notice){
    if($Notice.atFinalize){return 'Finalize'}
    if($Notice.message -match 'Registerkarte fehlt|App fehlt \('){return 'RepairPlan'}
    if($Notice.level -eq 'Fehler'){return 'Ursache prüfen, keine Freigabe. Danach Verify.'}
    switch -Regex ($Notice.area){
        '^Prüfumfang$' {return 'Vollständigen Export und Plan prüfen'}
        '^Kursmaterialien$' {return 'Ordner und Schreibschutz in Teams prüfen'}
        '^Privater Bewertungsstand$' {if($Notice.message -match 'PrivateDrafts'){return 'PrivateDrafts'};return 'Als Lehrkraft prüfen'}
        '^Effektive Rechte$' {return 'SharePoint-Zugriffe und Gruppen prüfen'}
        '^Metadaten$' {if($Notice.message -match 'nicht übernommen'){return 'RepairPlan'};return 'Autor oder Zeitstempel prüfen'}
        '^Registerkarte$' {if($Notice.message -match 'RepairPlan'){return 'RepairPlan'};return 'Native App und Verknüpfung prüfen'}
        '^Seitenfreigabe$' {return 'Pages'}
        '^Rückgabe$' {return 'Release'}
        '^Bewertung$' {return 'Grades'}
        '^Arbeitskopie$' {if($Notice.message -match 'WorkCopies'){return 'WorkCopies'};return 'Arbeitskopien manuell vergleichen'}
        '^Abgabe$' {if($Notice.message -match '\bWork\b'){return 'Work'};return 'In der Abgabe prüfen'}
        '^(Aufgaben|Kursmodul)$' {return 'Publish'}
        '^(Kanalarchiv|Archivstatus|Sichtbarkeit)$' {return 'Zielstatus manuell kontrollieren'}
        '^(Geteilter Kanal|Teamfreigabe|Eingehende Freigabe|Indirektes Mitglied)$' {return 'Freigaben in Teams prüfen'}
        '^Notizrechte$' {return 'Dateipfad und Zugriffe des Abschnitts in SharePoint prüfen'}
        '^OneNote-Original$' {return 'SharePoint-Pfad und Originalabschnitte prüfen'}
        '(OneNote|Notizbuch|Abschnitt)' {return 'NotebookPlan und Notebooks prüfen'}
        '^(Datei nur im Archiv|Bibliotheksrechte|Berechtigung|SharePoint)' {return 'Rechte in SharePoint prüfen'}
        '^(Kanalverlauf|System oder gelöscht|Antwort)$' {return 'Original im Archiv prüfen. Archivierte Beiträge bleiben offen.'}
        '^Reaktionen?$' {return 'Reaktionen im Archiv prüfen. Keine Person ersatzweise zuordnen.'}
        '^Erwähnung(en)?$' {return 'Zugeordnete Konten prüfen. Externe Erwähnungen bleiben Text.'}
        '^(Bearbeitungsverlauf|Zeitkollision)$' {return 'Originalzeiten und Verlauf im Archiv prüfen. Abweichung bleibt offen.'}
        default {return 'Quelle und Ziel vergleichen'}
    }
}
function Save-TeamAudit($Data,$Row){
    $found=@(Get-CurrentFindings $Data)
    $Row.tests=$ledger.Count
    $Row.passed=@($ledger|Where-Object {$_.result -eq 'Geprüft'}).Count
    $Row.differences=$job.errors
    $Row.open=@($found|Where-Object {$_.level -eq 'Hinweis' -and $_.area -ne 'Demo'}).Count
    $Row.resolved=@($found|Where-Object {$_.level -eq 'Belegt'}).Count
    $Row.green=(!$job.errors -and !$Row.open -and $Row.tests -gt 0 -and $Row.tests -eq $Row.passed)
    $report=[ordered]@{
        source=$Data.sourceTeam;target=$job.team;name=$Row.name
        effectiveChecks=$job.accessChecked;checked=$ledger.Count;passed=$Row.passed;differences=$job.errors;open=$Row.open;targetGaps=$job.gaps
        notes=@($Data.issues).Count;resolved=$Row.resolved;green=$Row.green
        areas=@(Get-VerificationAreas $ledger $found)
        tests=$ledger.ToArray();findings=$found;sourceFindings=@($Data.issues)
        journal=Get-Digest $job.stateFile
    }
    Save-Text (Join-Path $root 'Pruefung.json') (ConvertTo-Data $report)
    $batch.details.Add($report)
}
function Save-Verification {
    $teams=$batch.details.ToArray()
    $technical=(!$batch.failed -and $teams.Count -gt 0 -and $teams.Count -eq $batch.plan.teams.Count)
    $batch.green=($technical -and !@($teams|Where-Object {!$_.green}).Count)
    $todo=@(foreach($row in $batch.results){
        $auditRow=@($teams|Where-Object {$_.source -eq $row.id})[0]
        if(!$auditRow -or ($row.error -and !$auditRow.differences)){
            [ordered]@{source=$row.id;target=$row.target;team=$row.name;level='Fehler';area='Prüflauf';object='';message=$row.error;next='Verify komplett wiederholen'}
        }
        foreach($notice in $auditRow.findings){
            if($notice.level -in 'Fehler','Hinweis'){
                [ordered]@{source=$row.id;target=$row.target;team=$row.name;level=$notice.level;area=$notice.area;object=$notice.object;message=$notice.message;next=Get-NextAction $notice}
            }
        }
    })
    $batch.todo=$todo
    $batch.areas=@(Merge-VerificationAreas $teams)
    $batch.finalOnly=[bool]($technical -and $todo.Count -and !@($todo|Where-Object {$_.next -ne 'Finalize'}).Count)
    $audit=[ordered]@{time=$runClock;plan=$batch.planId;manifest=$batch.hash
        failed=$batch.failed;teams=$teams;actions=$todo;areas=$batch.areas
        technical=$technical;green=$batch.green;onlyFinalActions=$batch.finalOnly;manualReview=$true}
    Save-Text (Join-Path $batchRoot "Pruefung-$($batch.planId).json") (ConvertTo-Data $audit)
    Save-Text (Join-Path $batchRoot "Nacharbeit-$($batch.planId).json") (ConvertTo-Data ([ordered]@{plan=$batch.planId;time=$runClock;actions=$todo}))
}
function Test-VerificationScope($Data){
    Add-Check 'Prüfumfang' 'Prüfumfang' 'Websiterechte, effektive Zugriffe, Metadaten und verfügbare Notizbücher' {
        $scope=$batch.plan.options
        if(!$scope.sharePoint){
            Add-Gap 'Prüfumfang' $Data.sourceTeam 'SharePoint-Rollen und effektive Zugriffe wurden im Export nicht erfasst.'
        }elseif(!$scope.effective){
            Add-Gap 'Prüfumfang' $Data.sourceTeam 'Keine Prüfung der wirksamen SharePoint-Rechte pro Konto im Export.'
        }elseif(!$job.accessChecked){
            Add-Gap 'Prüfumfang' $Data.sourceTeam 'Keine auswertbaren Rechte an den Websites des Teams.'
        }
        if(!$scope.metadata -and @($Data.storage|Where-Object {$_.entries.Count}).Count){
            Add-Gap 'Prüfumfang' $Data.sourceTeam 'Die Metadaten der Dokumente wurden im Plan ausgelassen.'
        }
        if(!$scope.notes -and $Data.notes.Count){
            Add-Gap 'Prüfumfang' $Data.sourceTeam 'Notizbücher sind im Export vorhanden und im Importplan ausgelassen.'
        }
    }
}

function Test-FinalReadback($Items,[switch]$After){
    # Lokaler Gültigkeitsbereich für den reinen Lesevorgang. Kein Schreibrecht
    # über den umgebenden Finalize-Aufruf und kein Weiterverwenden alter Ergebnisse.
    $Mode='Verify'
    $Apply=$false
    $phase=if($After){'Nachkontrolle'}else{'Vor Freigabe'}
    $runClock=if($After){"$runClock-2"}else{"$runClock-1"}
    $batch.results.Clear()
    $batch.details.Clear()
    $batch.notices=0
    $batch.failed=0
    $ui.checks=0
    Write-Value 'Zielvergleich' $phase brand
    foreach($entry in $Items){
        $testRow=New-SummaryRow $entry
        Set-ProgressStage $phase ($batch.results.Count+1) $Items.Count
        try{
            Invoke-TeamAction $entry $testRow
        }catch{
            $testRow.error=Get-Failure $_
            if($VerbosePreference -eq 'Continue'){Clear-Activity;Write-Verbose $_.ScriptStackTrace}
        }
        Add-BatchResult $testRow
    }
    Save-Verification
    if($After){
        $batch.verifiedFinal=$true
        Assert-Condition (!$batch.failed) 'Ziel bereits geändert. Nachkontrolle fehlgeschlagen. Quelle beibehalten, Einzelberichte auswerten und Verify wiederholen.'
        if(!$batch.green){
            $batch.pendingStrict=$true
            $batch.next='Ziel bereits geändert. Nacharbeit prüfen und nach der Synchronisierung Verify wiederholen.'
            throw 'Prüfung: Nachkontrolle nach Abschluss noch offen.'
        }
    }else{
        Assert-Condition (!$batch.failed) 'Abschluss gesperrt. Beim erneuten Vergleich gab es Abweichungen. Verify nach Klärung wiederholen.'
        Read-FinalApproval $Items
        $batch.notices=0
        $batch.details.Clear()
        $batch.results.Clear()
        $batch.todo=@()
    }
}

# Bereichsweise bilanzieren. Ein Archivhinweis zählt auch dann, wenn der
# einzelne Test dieses Objekts nicht ausgeführt werden konnte.
function Get-NoticeSection($Notice){
    if($Notice.section){return $Notice.section}
    switch -Regex ($Notice.area){
        'Kanalverlauf|Anlagen|Reaktion|Beitrag|Bildverweis|Erwähnung|Bearbeitungsverlauf|Zeitkollision|Antwort' {return 'Kanalbeiträge'}
        'Kanalordner|Datei|Versions|Kursmaterial|Bibliothek|Ordner|Zugriff|Metadaten|Sonderobjekt|Rechte|Berechtigung|SharePoint' {return 'Dateien und Rechte'}
        'Notiz|OneNote|Abschnitt' {return 'OneNote'}
        'Registerkarte|^App|Katalog' {return 'Apps und Registerkarten'}
        'Planner|Bucket' {return 'Planner'}
        'Note|Abgabe|Bewertung|Feedback|Arbeitskopie|Raster|Rückgabe' {return 'Abgaben und Noten'}
        'Kurs|Aufgabe|Modul|Schule' {return 'Kurse und Aufgaben'}
        'Liste|Seite|Webpart' {return 'Listen und Seiten'}
        'Mitglied|Team|Kanal|Freigabe|Sichtbarkeit|Richtlinie|Identität|Tag|Archivstatus' {return 'Team und Kanäle'}
        default {return 'Prüfumfang'}
    }
}
function Get-AreaRecord($Map,[string]$Name){
    if(!$Map.Contains($Name)){
        $Map[$Name]=[ordered]@{name=$Name;checked=0;passed=0;open=0;errors=0;teams=0;green=$false}
    }
    $Map[$Name]
}
function Get-VerificationAreas($Checks,$Findings){
    $map=[ordered]@{}
    foreach($check in $Checks){
        $counter=Get-AreaRecord $map $check.section
        $counter.checked++
        if($check.result -eq 'Geprüft'){$counter.passed++}
    }
    foreach($notice in $Findings){
        if($notice.level -notin 'Fehler','Hinweis'){continue}
        $counter=Get-AreaRecord $map (Get-NoticeSection $notice)
        if($notice.level -eq 'Fehler'){$counter.errors++}else{$counter.open++}
    }
    foreach($row in $map.psbase.Values){
        $row.teams=1
        $row.green=[bool]($row.checked -and $row.checked -eq $row.passed -and !$row.open -and !$row.errors)
        $row
    }
}
function Merge-VerificationAreas($Teams){
    $map=[ordered]@{}
    foreach($team in $Teams){
        foreach($row in $team.areas){
            $counter=Get-AreaRecord $map $row.name
            foreach($key in 'checked','passed','open','errors','teams'){$counter[$key]+=[int]$row[$key]}
        }
    }
    foreach($row in $map.psbase.Values){
        $row.green=[bool]($row.checked -and $row.checked -eq $row.passed -and !$row.open -and !$row.errors)
        $row
    }
}
