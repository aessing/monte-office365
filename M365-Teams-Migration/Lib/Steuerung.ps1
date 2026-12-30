function Invoke-Batch {
    if($ExcludedSourceAccounts.Count){
        Assert-Condition ($Mode -in 'Check','Plan','Prepare','Import','Verify','NotebookPlan','Notebooks','Pages','RepairPlan','Repair','Finalize' -and !$PreviousPath) 'Kontenausschlüsse sind für diesen Schritt nicht verfügbar.'
        $batch.excluded=@($ExcludedSourceAccounts | ForEach-Object ToString | Sort-Object -Unique)
        Assert-Condition ($batch.excluded.Count -eq $ExcludedSourceAccounts.Count) 'Doppelte ausgeschlossene Quell-ID.'
    }
    Assert-Condition (!$CheckSourceChanges -or $Mode -eq 'Export') 'Der Quellvergleich läuft ausschließlich im Export.'
    Assert-Condition (!$CheckEffectiveAccess -or $Mode -eq 'Export') 'Die Prüfung wirksamer Rechte wird beim Export festgelegt.'
    Assert-Condition (!$RequireGreen -or $Mode -in 'Verify','Finalize') 'Der strikte Vergleich ist nur in Verify und Finalize möglich.'
    if($CourseTeachers.Count -or $TeacherByCourse){
        Assert-Condition ($TeacherByCourse -and $TeacherClientId -and $TeacherClientId -ne $empty) 'TeacherByCourse benötigt die Desktop-App der Lehrkräfte.'
        foreach($key in $CourseTeachers.psbase.Keys){Assert-Condition (($key -as [guid]) -and $CourseTeachers[$key] -is [string] -and $CourseTeachers[$key] -match '^[^@\s]+@[^@\s]+$') 'Lehrkraft pro Kurs mit Quell-Team-ID und gültigem UPN angeben.'}
    }
    $willWrite=$Mode -in $writeModes
    Assert-Condition (!$Apply -or $willWrite) 'Apply ist nur für Schreibmodi zulässig.'
    Assert-Condition (!($AllTeams -and $TeamIds.Count)) 'Entweder AllTeams oder TeamIds verwenden.'
    Assert-Condition (!$TeamIds.Count -or @($TeamIds|Sort-Object -Unique).Count -eq $TeamIds.Count) 'Doppelte Team-ID.'
    Assert-Condition (!$Resume -or $Mode -eq 'Export' -or $willWrite) 'Resume nur für einen Export oder einen freigegebenen Schreibvorgang verwenden.'
    if($willWrite){
        Assert-Condition ($Apply -and $AcceptLimitations) 'Zum Schreiben -Apply und -AcceptLimitations angeben.'
        Assert-Condition ($ExpectedHash -match '^[a-f0-9]{64}$') 'Die getrennt gesicherte Export-ID ist erforderlich.'
    }
    if($Mode -eq 'Prepare'){Assert-Condition $ConfirmRoster 'Zum Anlegen der Teamstruktur -ConfirmRoster angeben.'}
    if($Mode -in 'Import','Delta'){Assert-Condition $ConfirmFileAccess 'Zielrechte prüfen und mit -ConfirmFileAccess bestätigen.'}
    if($Mode -in $academicModes){Assert-Condition ($TeacherClientId -and ($TeacherAccount -or $TeacherByCourse) -and $ConfirmAcademicActions) 'Erfordert Lehrkraft und ausdrückliche Bestätigung der schulischen Aktionen.'}
    if($Mode -eq 'WorkCopies'){Assert-Condition $ConfirmWorkingCopies 'Für spätere Arbeitskopien -ConfirmWorkingCopies angeben.'}
    if($Mode -eq 'Pages'){Assert-Condition $ConfirmPagePublication 'Für Pages ist -ConfirmPagePublication erforderlich.'}
    if($Mode -eq 'Repair'){Assert-Condition $ConfirmRepair 'Für Repair ist -ConfirmRepair erforderlich.'}
    if($Mode -eq 'Finalize'){Assert-Condition $ConfirmVisibility 'Archivierstatus und ggf. Sichtbarkeit mit -ConfirmVisibility bestätigen.'}
    if($Mode -eq 'Status'){Show-BatchStatus;return}
    if($Mode -eq 'Inventory'){Start-Inventory;Assert-Condition (!$batch.failed) 'Teile des Inventars sind unvollständig.';return}
    if($Mode -in 'Demo','Export'){Start-ExportSeries;return}
    $set=Read-Batch $batchRoot $ExpectedHash
    $batch.hash=Get-Digest $batchFile
    $batch.demo=$set.demo
    $batch.prefill=@{}
    if($Mode -eq 'Compare'){Compare-Series $set;return}
    $items=@(Get-SelectedTeams $set.teams)
    if($batch.excluded.Count){
        Assert-Condition ($items.Count -eq 1 -and !@($batch.excluded|Where-Object {$_ -notin $items[0].ids}).Count) 'Kontenausschlüsse müssen zum ausgewählten Team gehören.'
    }
    $ui.full=$items.Count
    if($Mode -ne 'Check'){
        Assert-Condition (!$set.demo) 'Beispieldaten sind für alle Online-Aktionen gesperrt.'
        Assert-Condition ($TenantId -and $TenantId -ne $empty -and "$TenantId" -ne $set.sourceTenant) 'Eine abweichende Zieltenant-ID angeben.'
    }
    if($Mode -ne 'Archive'){
        Assert-Condition ([IO.File]::Exists($mappingFile) -and !([IO.FileInfo]$mappingFile).LinkTarget) 'Berechtigungen.xlsx fehlt oder ist verknüpft.'
        $batch.mapping=Read-Workbook $set $mappingFile -Partial:($items.Count -lt $set.teams.Count) -Excluded $batch.excluded
        $selected=@{}
        foreach($it in $items){foreach($id in $it.ids){
            if($id -in $batch.excluded){continue}
            $selected[$id]=$true
            Assert-Condition $batch.mapping[$id] 'Ziel-UPN in der ausgewählten Gruppe fehlt.'
        }}
        $batch.selected=@($set.people|Where-Object {$selected[$_.id]})
        $batch.people=$batch.selected.Count
        Assert-Condition ($batch.people -eq $selected.Count) 'Kontenbestand stimmt nicht überein.'
    }
    $stageTeams=[Collections.Generic.List[object]]::new()
    # Erst alle lokalen Dateien und Rollen prüfen. Kein Remote-Schreiben während des Vorlaufs.
    $i=0
    foreach($item in $items){
        Set-ProgressStage 'Lokale Prüfung' (++$i) $items.Count
        $root=Get-TeamDirectory $item.id
        $cache=New-Cache
        $snapshot=Read-TeamData $item
        Assert-Condition ($snapshot.demo -eq $set.demo -and $snapshot.series -eq $set.exportId) 'Falsche Serie.'
        Test-Export $snapshot
        if($Mode -eq 'Check'){
            $row=New-SummaryRow $item
            $stageTeams.Add((Get-StageTeam $snapshot))
            $row.report="Teams/$($item.id)/Export.html"
            $row.notes=@($snapshot.issues|Where-Object {$_.level -eq 'Hinweis' -and $_.area -ne 'Demo'}).Count
            Add-BatchResult $row
        }
        $snapshot=$null
    }
    if($Mode -eq 'Check'){
        Save-StageGroups $stageTeams.ToArray()
        $batch.next=if($set.demo){'Demo abgeschlossen. Für Quelldaten einen neuen Pfad verwenden.'}else{'Lokale Prüfung bestanden. Jetzt -Mode Plan im Zieltenant ausführen.'}
        return
    }
    Clear-Activity
    Start-Authentication
    if($Mode -eq 'Archive'){
        Assert-Condition ($ConfirmArchiveAccess -and $ArchiveDriveId) 'Separates Archiv und -ConfirmArchiveAccess erforderlich.'
        Test-ArchiveTarget $set
    }else{
        $cache=New-Cache
        Resolve-TargetUsers @{people=$batch.selected} $batch.mapping
        if($Mode -eq 'Plan'){New-BatchPlan $set $items;return}
        Read-ApprovedPlan $set $items
        if($Mode -eq 'Delta'){Initialize-Delta $set $items}
        if($Mode -eq 'Notebooks'){Read-NotebookApproval}
        if($Mode -eq 'Repair'){Read-RepairOutline}
        if($Mode -eq 'Finalize'){
            Read-FinalApproval $items
            if($RequireGreen){Test-FinalReadback $items}
        }
        if($Mode -in 'Prepare','Import'){Initialize-Structures $items}
        if($Mode -eq 'Prepare'){
            $batch.next='Prüfe Konten, Kanalzugriffe und SharePoint-Websites. Danach Import mit -Fortsetzen aufrufen.'
            return
        }
        if($Mode -in 'Import','Delta' -and $items.Count -gt 1){Initialize-AllFiles $items}
    }
    $batch.results.Clear()
    foreach($item in $items){
        $row=New-SummaryRow $item
        Set-ProgressStage "$Mode · Team" ($batch.results.Count+1) $items.Count
        try{
            Invoke-TeamAction $item $row
        }catch{
            $row.error=Get-Failure $_
            if($VerbosePreference -eq 'Continue'){Clear-Activity;Write-Verbose $_.ScriptStackTrace}
        }
        Add-BatchResult $row
        if($row.error -and !$ContinueOnTeamError -and $Mode -ne 'Verify'){break}
    }
    if($Mode -eq 'NotebookPlan' -and !$batch.failed){Save-NotebookPlan}
    if($Mode -eq 'RepairPlan' -and !$batch.failed){Save-RepairOutline}
    if($Mode -eq 'Verify'){Save-Verification}
    Assert-Condition (!$batch.failed) 'Mindestens ein Team ist unvollständig. Prüfe den Einzelbericht und das Journal.'
    if($Mode -eq 'Finalize' -and $RequireGreen){
        Test-FinalReadback $items -After
        $batch.next='Automatische Nachkontrolle bestanden. Sichtbarkeit und Zugriffe mit getrennten Konten abnehmen.'
        return
    }
    if($Mode -eq 'Verify' -and $RequireGreen -and !$batch.green){
        $batch.pendingStrict=$true
        $batch.next=if($batch.finalOnly){'Nur geplante Abschlussaktionen sind offen. Nach fachlicher Freigabe Finalize starten.'}else{'Bearbeite die Nacharbeit und wiederhole Verify vor dem Abschluss.'}
        throw 'Prüfung: Es gibt noch offene Punkte im Zielvergleich.'
    }
    if($Mode -eq 'Import' -or $Mode -eq 'Delta'){$batch.next='Starte nach der Synchronisierung -Mode Verify. Das ist noch keine Freigabe zur Abschaltung.'}
    if($Mode -eq 'Verify'){
        $batch.next=if($batch.green){'Alle automatischen Prüfungen bestanden. Prüfe nun die Ansicht und Zugriffe mit getrennten Konten.'}
            else{'Vergleiche verbleibende Punkte mit der Quelle und teste die effektiven Rechte mit getrennten Konten.'}
    }
    if($Mode -eq 'Pages'){$batch.next='Seiten und Freigabeprozesse in SharePoint prüfen. Danach Verify ausführen.'}
    if($Mode -eq 'Repair'){$batch.next='Nach Korrekturen Verify für die ganze Serie wiederholen.'}
    if($Mode -in 'Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Notebooks','Finalize'){
        $batch.next=@{Publish='Kontrolliere den Kurs und prüfe dann die Abgaben mit Work.';Work='Prüfe die Arbeitsstände. Nutze Grades für die Bewertungen.';Grades='Prüfe die sichtbaren und privaten Werte vor Release.';Release='Prüfe die Rückgaben mit Verify. Für spätere Korrekturen danach PrivateDrafts starten.';PrivateDrafts='Prüfe beide Bewertungsstände mit Verify und die Sichtbarkeit im Kurs.';WorkCopies='Vergleiche Arbeitskopie und abgegebene Fassung mit Verify.';Notebooks='Prüfe mit Verify die Seiten, danach manuell die Zugriffsrechte.';Finalize='Prüfe die Zielsichtbarkeit und den Archivstatus mit Verify.'}[$Mode]
    }
}

function Get-PlanUsers {
    foreach($person in $batch.selected|Sort-Object {$_.id}){
        $dst=Get-TargetUser $person.id
        [ordered]@{source=$person.id;oldName=$person.name;oldUpn=$person.upn;name=$dst.displayName;upn=$dst.userPrincipalName;id=$dst.id;type=$dst.userType}
    }
}
function Test-TargetPreconditions($Task,$Data){
    Assert-Condition ($Data.team.specialization -in 'none','educationStandard','educationClass','educationStaff','educationProfessionalLearningCommunity') 'Kein bekannter Teamtyp. Vorbereitetes Ziel und Vorlage prüfen.'
    if($Task.target){
        Test-EmptyTeam $Task.target $Data
        $g=Invoke-Graph "/groups/$($Task.target)?`$select=id,displayName,assignedLabels,groupTypes"
        Assert-Condition ($g.id -eq $Task.target -and $g.groupTypes -notcontains 'DynamicMembership') 'Zielgruppe fehlt oder ist dynamisch.'
        Assert-Condition ($g.displayName -ceq $Task.name) 'Der Name des vorbereiteten Teams passt nicht zum Plan.'
        if($Data.group.assignedLabels){Assert-Condition $g.assignedLabels 'Schutzbezeichnung im Ziel fehlt.'}
    }else{
        Assert-Condition (!$Data.group.assignedLabels -and $Data.group.groupTypes -notcontains 'DynamicMembership') 'Für Schutzbezeichnung oder dynamische Quelle erst ein passendes geschlossenes Ziel mit festen Mitgliedern vorbereiten.'
        Assert-Condition (!$batch.existingNames.ContainsKey($Task.name)) 'Zielname schon vorhanden. Ein leeres Team explizit per Ziel-ID zuordnen oder eigenen Zielnamen festlegen.'
    }
}
function New-BatchPlan($Set,$Items){
    Assert-Condition ([bool]$SharePoint -eq $Set.sharePoint) 'Schalter -SharePoint in Export und Plan gleich setzen.'
    Assert-Condition (!$UseMigrationApi -or ($Set.versions -and $SharePoint -and $KeepMetadata)) 'Versionspakete erfordern Export mit Versionen, -SharePoint und -KeepMetadata.'
    Assert-Condition (!$RestoreSiteAccess -or $SharePoint) 'Zum Erstellen von Gruppen und Websiterollen -SharePoint einsetzen.'
    Assert-Condition (!$KeepMetadata -or $SharePoint) 'Metadatenübernahme erfordert -SharePoint.'
    Assert-Condition (!$CopySiteContent -or $SharePoint) 'Listen und Seiten erfordern die SharePoint-Rechteprüfung.'
    Assert-Condition (!$CopyNotes -or ($Set.notes -and $NotesClientId -and $NotesAccount)) 'Für Notizbuchkopien müssen Quelle und Zielanmeldung verfügbar sein.'
    Assert-Condition (!(($TeacherAccount -and !$TeacherClientId) -or ($TeacherClientId -and !$TeacherAccount -and !$TeacherByCourse))) 'Lehrkraft und Desktop-App gemeinsam angeben.'
    if($SharePoint){Assert-Condition (!$PromptForSecret) 'Für SharePoint REST ist die Zertifikatsanmeldung erforderlich.'}
    $opts=[ordered]@{sharePoint=[bool]$SharePoint;effective=[bool]$Set.effective;siteAccess=[bool]$RestoreSiteAccess;nativeVersions=[bool]$UseMigrationApi;metadata=[bool]$KeepMetadata;site=[bool]$CopySiteContent;notes=[bool]$CopyNotes;notesClient="$NotesClientId";notesAccount=$NotesAccount;teacherClient="$TeacherClientId";teacher=$TeacherAccount;apps=@($AllowedAppIds|Where-Object {$_}|Sort-Object -Unique)}
    if($TeacherByCourse){$opts.byCourse=$true;$opts.courseMap=Get-RecordHash $CourseTeachers}
    $delta=$null
    if($PreviousPath -or $PreviousHash -or $PreviousPlan -or $DeltaHash){$delta=Read-DeltaArtifacts $Set $Items $opts}
    $destMap=if($delta){$batch.previousTargets}elseif($Destinations){Read-Data ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destinations))}else{@{}}
    Assert-Condition ($destMap -is [Collections.IDictionary]) 'Zielzuordnung muss ein JSON-Objekt sein.'
    foreach($k in $destMap.psbase.Keys){Assert-Condition ($k -in $Items.id) "Unbekannte Quelle im Zielplan ($k)."}
    $seenNames=@{};$seenIds=@{}
    $batch.existingNames=@{}
    foreach($team in Get-Collection '/teams'){if($team.displayName){$batch.existingNames[$team.displayName]=$true}}
    $planItems=[Collections.Generic.List[object]]::new()
    foreach($item in $Items){
        Set-ProgressStage 'Import planen' ($batch.results.Count+1) $Items.Count
        $row=New-SummaryRow $item
        try{
            $d=Read-TeamData $item
            $dest=$destMap[$item.id]
            $name=($dest.name ?? $item.name).Trim()
            $id=[string]$dest.id
            Assert-Condition ($name -and $name.Length -le 256 -and $name -notmatch '[\x00-\x1f]' -and !$seenNames[$name]) 'Kein eindeutiger Zielname. Bei gleichnamigen Teams -Destinations verwenden.'
            $seenNames[$name]=$true
            if($id){
                Assert-Condition (($id -as [guid]) -and $id -notin $set.teams.id -and !$seenIds[$id]) 'Ungültige oder doppelte Ziel-ID.'
                $seenIds[$id]=$true
            }
            $task=[ordered]@{source=$item.id;target=$id;name=$name;hash=$item.hash}
            if($delta){
                $team=Invoke-Graph "/teams/$id"
                Assert-Condition ($team.id -eq $id -and $team.displayName -ceq $name -and !$team.isArchived -and $team.visibility -in 'private','hiddenMembership') 'Nachtragsziel fehlt oder wurde verändert.'
            }else{Test-TargetPreconditions $task $d}
            if($TeacherByCourse -and $d.education){
                $candidates=@($d.education.teachers|ForEach-Object {(Get-TargetUser $_.id).userPrincipalName})
                $task.teacher=Get-CourseTeacher $item.id $candidates
                if($delta){Assert-Condition ($task.teacher -eq $dest.teacher) 'Lehrkraft bei Nachtrag verändert.'}
                $row.teacher=$task.teacher
            }elseif($TeacherAccount -and $d.education){
                Assert-Condition ($TeacherAccount -in @($d.education.teachers|ForEach-Object {(Get-TargetUser $_.id).userPrincipalName})) 'Lehrkraft gehört nicht zum Zielkurs. Kurse mit verschiedenen Lehrkräften getrennt planen.'
            }
            if($d.notes.Count -and !$CopyNotes){$row.notes++}
            $row.notes+=@($d.issues|Where-Object {$_.level -eq 'Hinweis'}).Count
            $row.target=if($id){"$name · $id"}else{"$name · neu"}
            $row.report="Teams/$($item.id)/Export.html"
            $planItems.Add($task)
        }catch{$row.error=Get-Failure $_;if($VerbosePreference -eq 'Continue'){Write-Verbose $_.ScriptStackTrace}}
        Add-BatchResult $row
    }
    Assert-Condition (!$batch.failed) 'Kein freigabefähiger Plan. Korrigiere zuerst alle Fehler.'
    $plan=[ordered]@{version=2;source=$set.sourceTenant;tenant="$TenantId";client="$ClientId";manifest=$batch.hash;options=$opts;teams=$planItems.ToArray();users=@(Get-PlanUsers)}
    if($batch.excluded.Count){$plan.excludedAccounts=$batch.excluded}
    if($delta){$plan.delta=$delta}
    $payload=ConvertTo-Data $plan
    $batch.planId=Get-Fingerprint $payload
    $batch.plan=$plan
    Save-Text (Join-Path $batchRoot "Plan-$($batch.planId).json") $payload
    $batch.next='Prüfe Namen, Identitäten, Ziel-IDs und Optionen. Sichere die Plan-ID separat.'
}
function Read-ApprovedPlan($Set,$Items){
    Assert-Condition ($ApprovedPlan -match '^[A-Fa-f0-9]{64}$') 'Die geprüfte Plan-ID angeben.'
    $file=Join-Path $batchRoot "Plan-$($ApprovedPlan.ToUpperInvariant()).json"
    Assert-Condition ([IO.File]::Exists($file) -and !([IO.FileInfo]$file).LinkTarget -and (Get-Digest $file) -eq $ApprovedPlan) 'Plan fehlt oder ist verändert.'
    $pl=Read-Data $file
    Assert-Condition ((($pl.excludedAccounts|Sort-Object)-join '|') -ceq ($batch.excluded -join '|')) 'Kontenausschlüsse weichen vom geprüften Plan ab.'
    Assert-Condition ($pl.tenant -eq "$TenantId" -and $pl.client -eq "$ClientId" -and $pl.source -eq $Set.sourceTenant -and $pl.manifest -eq $batch.hash) 'Zieltenant, Quelltenant, App oder Export-ID stimmen nicht.'
    Assert-Condition ((($pl.teams.source|Sort-Object)-join '|') -ceq (($Items.id|Sort-Object)-join '|')) 'Teamauswahl weicht vom geprüften Plan ab.'
    Assert-Condition ($pl.users.Count -eq $batch.selected.Count) 'Kontenzahl weicht ab.'
    foreach($u in $pl.users){
        $now=Get-TargetUser $u.source
        Assert-Condition ($now.id -eq $u.id -and $now.userPrincipalName -eq $u.upn -and $now.userType -eq $u.type) 'Zielidentität oder Kontotyp hat sich seit der Planung geändert.'
    }
    foreach($t in $pl.teams){$batch.targets[$t.source]=$t}
    Assert-Condition ([bool]$pl.options.effective -eq [bool]$Set.effective) 'Prüfumfang der effektiven Rechte weicht vom Export ab.'
    $batch.plan=$pl
    $batch.planId=$ApprovedPlan.ToUpperInvariant()
    $o=$pl.options
    if($Mode -in 'Prepare','Import'){Assert-Condition (!$pl.delta) 'Nachtragsplan nur mit Delta verwenden.'}
    if($Mode -eq 'Delta'){Assert-Condition $pl.delta 'Nachmigration erfordert einen neuen Nachtragsplan.'}
    if($Mode -in 'Prepare','Import','Delta'){
        Assert-Condition ($o.sharePoint -eq [bool]$SharePoint -and [bool]$o.siteAccess -eq [bool]$RestoreSiteAccess -and [bool]$o.nativeVersions -eq [bool]$UseMigrationApi -and $o.site -eq [bool]$CopySiteContent -and $o.metadata -eq [bool]$KeepMetadata -and $o.notes -eq [bool]$CopyNotes) 'Andere Optionen. Dieselben Schalter wie bei Plan verwenden.'
        Assert-Condition ((($o.apps|Sort-Object)-join '|') -ceq (($AllowedAppIds|Where-Object {$_}|Sort-Object -Unique)-join '|')) 'App-Freigaben stimmen nicht mit dem Plan überein.'
    }
    if($o.notes -and $Mode -in 'Import','Delta'){
        foreach($task in $Items){
            if($task.type -notin 'educationClass','educationStaff','educationProfessionalLearningCommunity' -and !$ConfirmNotebookAccess){
                $d=Read-TeamData $task
                Assert-Condition (!$d.notes.Count) 'Die Sichtbarkeit der Standardnotizbücher mit -ConfirmNotebookAccess bestätigen.'
            }
        }
    }
    if($o.notes -and ($Mode -in 'Import','Verify','Delta','NotebookPlan','Notebooks' -or ($Mode -eq 'Finalize' -and $RequireGreen))){
        Assert-Condition ($o.notesClient -eq "$NotesClientId" -and $o.notesAccount -eq $NotesAccount) 'Geprüftes OneNote-Konto und Client-ID erforderlich.'
    }
    if($Mode -in $academicModes -or $Mode -in 'Import','Delta' -or (($Mode -eq 'Verify' -or ($Mode -eq 'Finalize' -and $RequireGreen)) -and $o.byCourse)){
        Assert-Condition ([bool]$o.byCourse -eq [bool]$TeacherByCourse -and (!$o.byCourse -or $o.courseMap -ceq (Get-RecordHash $CourseTeachers))) 'Kurszuordnung der Lehrkräfte stimmt nicht mit dem Plan überein.'
        Assert-Condition ($o.teacherClient -eq "$TeacherClientId" -and $o.teacher -eq $TeacherAccount) 'Lehrkraft und App müssen zum Plan passen.'
    }
    if($Mode -notin 'Prepare','Import','Delta'){
        foreach($item in $Items){
            $root=Get-TeamDirectory $item.id
            $job=New-Job
            Open-Journal 'Import' (Get-TeamBinding $item)
            $batch.refs[$item.id]=(Get-Step 'team-id').id
            $cache=New-Cache
            Restore-TransferLinks (Read-TeamData $item)
        }
    }
    if($o.sharePoint){Assert-Condition (!$PromptForSecret) 'Die SharePoint-Rechte benötigen das geprüfte Zertifikat.'}
    if($Mode -in 'Prepare','Import','Delta'){
        $batch.existingNames=@{}
        foreach($team in Get-Collection '/teams'){if($team.displayName){$batch.existingNames[$team.displayName]=$true}}
        foreach($item in $Items){
            $root=Get-TeamDirectory $item.id
            if([IO.File]::Exists((Join-Path $root 'Import.jsonl'))){
                Assert-Condition $Resume 'Mindestens ein Importjournal existiert schon. -Resume ist zum Fortsetzen erforderlich.'
                $job=New-Job
                Open-Journal 'Import' (Get-TeamBinding $item)
                if(!(Get-Step 'new-team') -and !(Get-Step 'team-id') -and !$job.done.Count){Test-TargetPreconditions $batch.targets[$item.id] (Read-TeamData $item)}
            }elseif($Mode -in 'Prepare','Import'){Test-TargetPreconditions $batch.targets[$item.id] (Read-TeamData $item)}
        }
    }
}
function Get-TeamBinding($Item){Get-Fingerprint "$($batch.planId)|$($Item.id)|$($Item.hash)"}
function Initialize-Structures($Items){
    # Vor den Dateien, Apps und Nachrichten sämtliche Team- und Kanal-IDs auflösen.
    Clear-Activity
    Write-Value 'Phase 1' 'Teams, Kanalordner und Rechte' brand
    foreach($item in $Items){
        $row=New-SummaryRow $item
        Set-ProgressStage 'Struktur aufbauen' ($batch.results.Count+1) $Items.Count
        try{Invoke-TeamAction $item $row -Structure}
        catch{
            $row.error=Get-Failure $_
            if($VerbosePreference -eq 'Continue'){Write-Verbose $_.ScriptStackTrace}
        }
        Add-BatchResult $row
        if($row.error -and !$ContinueOnTeamError){break}
    }
    Assert-Condition (!$batch.failed) 'Struktur unvollständig. Vor dem Inhaltsimport alle Rechte und Zielteams klären.'
    if($Mode -eq 'Prepare'){return}
    $batch.results.Clear();$batch.notices=0
    Write-Host ''
    if($Items.Count -eq 1){Write-Value 'Phase 2' 'Inhalte und Abgleich' brand}
}
function Connect-TeamStructure($Data){
    $job.team=(Get-Step 'team-id').id
    Assert-Condition (($job.team -as [guid]) -and $job.team -ne $Data.sourceTeam) 'Keine bestätigte Ziel-ID im Journal.'
    $primary=Invoke-Graph "/teams/$($job.team)/primaryChannel"
    foreach($c in $Data.channels){
        $old=$c.info.id
        $new=(Get-Step "route/$old").id
        Assert-Condition $new 'Kanal ist im Ziel noch nicht bestätigt.'
        if($old -ceq $Data.primaryId){Assert-Condition ($new -ceq $primary.id) 'Hauptkanal hat eine andere ID.'}
        $uri="/teams/$($job.team)/channels/$(ConvertTo-Segment $new)"
        $folder=Invoke-Graph "$uri/filesFolder"
        $record=Get-Step "folder/$old"
        Assert-Condition ($record.id -ceq $folder.id -and $record.driveId -ceq $folder.parentReference.driveId) 'Zielordner geändert. Zuordnung erneut prüfen.'
        $cache.channels[$old]=@{id=$new;route=$uri;kind=$c.info.membershipType;folder=$folder}
        Register-Link $c.files.webUrl $folder.webUrl
        Register-Link $c.info.webUrl (Get-Step "route/$old").webUrl
    }
    if($Mode -ne 'Verify'){Assert-Audience $Data}
}
function Import-TeamContents($Data){
    if(!$batch.staged){
        Show-Activity 'Dateien und Versionsgeschichte' -Now
        Import-Files $Data
    }
    Assert-Audience $Data
    if($batch.plan.options.site){Import-SiteContent $Data}
    Import-Tags $Data
    Show-Activity 'Planner und Kursinhalte' -Now
    Import-Plans $Data
    Set-CourseConfiguration $Data
    Import-Education $Data
    Import-TeachingDetails $Data
    if($batch.plan.options.notes -and $Data.notes.Count){Import-StandardNotes $Data}
    Assert-Audience $Data
    Show-Activity 'Beiträge und Antworten' -Now
    Import-History $Data
    Show-Activity 'Apps und Registerkarten' -Now
    Import-Apps $Data
    Import-Tabs $Data
    $null=Invoke-Step 'content-complete' {@{ok=$true}}
}
function Invoke-TeamAction($Item,$Row,[switch]$Structure,[switch]$FilesOnly){
    $root=Get-TeamDirectory $Item.id
    $manifest=Join-Path $root 'snapshot.json'
    $snapshot=Read-TeamData $Item
    $cache=New-Cache
    $job=New-Job
    $issues=[Collections.Generic.List[object]]::new()
    $ledger=[Collections.Generic.List[object]]::new()
    $task=$batch.targets[$Item.id]
    if($task.teacher -and $batch.plan.options.byCourse){
        $TeacherAccount=$task.teacher
        $job.teacher=$task.teacher
    }else{$job.teacher=$batch.plan.options.teacher}
    $TeamId=$task.target
    $NewTeamName=if(!$TeamId){$task.name}
    foreach($p in $snapshot.people){$cache.persons[$p.id]=$p}
    foreach($d in $snapshot.storage){$cache.libraries[$d.info.id]=$d;foreach($f in $d.entries){$cache.byFile["$($d.info.id)/$($f.info.id)"]=$f}}
    try{
        if($Mode -eq 'Archive'){
            Open-Journal 'Archive' (Get-Fingerprint "$($item.hash)|$TenantId|$ClientId|$ArchiveDriveId")
            Publish-Archive $snapshot $Item.hash
            $Row.target=$ui.result.archive
            return
        }
        if($Mode -in 'Import','Delta' -and !$Structure){$Resume=$true}
        Open-Journal 'Import' (Get-TeamBinding $Item)
        if($Structure){
            Assert-Condition (!(Get-Step 'finalized')) 'Team wurde schon abgeschlossen.'
            if($Mode -eq 'Prepare'){Assert-Condition (!(Get-Step 'content-complete')) 'Inhalte wurden bereits übertragen.'}
            Initialize-Team $snapshot
            Assert-Audience $snapshot
            $batch.refs[$Item.id]=$job.team
            if($Mode -eq 'Prepare'){
                Connect-SiteMapping $snapshot
                $Row.provisioned=@(foreach($c in $snapshot.channels){
                    $mapped=$cache.channels[$c.info.id]
                    $site=Get-DriveSite $mapped.folder.parentReference.driveId
                    [ordered]@{
                        name=$c.info.displayName;kind=$c.info.membershipType;source=$c.info.id;target=$mapped.id
                        site=$site.id;url=$site.webUrl;folder=$mapped.folder.webUrl;team=$job.team
                        driveId=$mapped.folder.parentReference.driveId;folderId=$mapped.folder.id
                        members=$c.members.Count;owners=@(Get-TargetRoster $c.members|Where-Object {$_.roles -contains 'owner'}|ForEach-Object {$_.userId})
                    }
                })
                $Row.report="Teams/$($Item.id)/Export.html"
            }
            Register-Link $snapshot.team.webUrl (Invoke-Graph "/teams/$($job.team)").webUrl
            return
        }
        if($Mode -notin 'Verify','Finalize'){Assert-Condition (!(Get-Step 'finalized')) 'Team wurde abgeschlossen. Keine weiteren automatischen Änderungen.'}
        Connect-TeamStructure $snapshot
        if($batch.plan.options.sharePoint -or $batch.plan.options.notes){Connect-SiteMapping $snapshot}
        Restore-TransferLinks $snapshot
        if($batch.plan.options.sharePoint -and $Mode -ne 'NotebookPlan'){
            if($Mode -eq 'Verify'){Add-Check 'Dateien und Rechte' 'SharePoint' 'Websiterollen, Gruppen und direkte persönliche Zugriffe' {Test-SPWebAudience $snapshot}}
            else{
                Test-SPWebAudience $snapshot -BeforeRestore:($Mode -in 'Import','Delta' -and $batch.plan.options.siteAccess)
                if($Mode -in 'Import','Delta' -and $batch.plan.options.siteAccess){
                    Restore-WebAudience $snapshot
                    Test-SPWebAudience $snapshot
                }
            }
        }
        if($FilesOnly){
            if($Mode -eq 'Delta'){Assert-Condition ($job.team -eq $batch.previousTargets[$Item.id].id) 'Falsches Nachtragsziel.'}
            Import-Files $snapshot
            $batch.staged[$Item.id]=$issues.ToArray()
            return
        }
        if($batch.staged){foreach($note in $batch.staged[$Item.id]){$issues.Add($note)}}
        if($Mode -notin 'Import','Delta','Verify'){
            Assert-Condition (Get-Step 'content-complete') 'Inhaltsimport fehlt oder ist unvollständig.'
        }
        switch($Mode){
            'Import' {Import-TeamContents $snapshot}
            'Delta' {Import-TeamDelta $snapshot $Item}
            'Verify' {
                Test-VerificationScope $snapshot
                Test-TeamImport $snapshot
                Test-ExtraContent $snapshot
                Save-TeamAudit $snapshot $Row
                Assert-Condition (!$job.errors) 'Abweichung im Ziel. Siehe Einzelbericht.'
            }
            'NotebookPlan' {Get-NotebookMapping $snapshot}
            'Notebooks' {Copy-CourseSections $snapshot}
            'Pages' {Publish-TeamPages $snapshot}
            'RepairPlan' {New-RepairOutline $snapshot}
            'Repair' {Invoke-ApprovedRepairs $snapshot}
            'Finalize' {Set-FinalState $snapshot}
            default {Invoke-AcademicAction $snapshot}
        }
    }catch{
        $why=Get-Failure $_
        Add-Issue $Mode 'Abbruch' $why Fehler
        throw
    }finally{
        if($job.team){$Row.target=$job.team}
        if((!$Structure -and !$FilesOnly) -or $job.errors){
            $name="$Mode-$runClock.html"
            $allIssues=@(Get-CurrentFindings $snapshot)
            $Row.notes=@($allIssues|Where-Object {$_.level -eq 'Hinweis'}).Count
            $Row.report="Teams/$($Item.id)/$name"
            Write-Report $snapshot (Join-Path $root $name) $Mode $allIssues
            Save-Text (Join-Path $root "$Mode-$runClock.json") (ConvertTo-Data ([ordered]@{tests=$ledger.ToArray();issues=$allIssues;target=$job.team;completed=$ui.completed}))
        }
    }
}
function Restore-TransferLinks($Data){
    Register-Link $Data.team.webUrl (Get-Step 'team-id').webUrl
    foreach($c in $Data.channels){
        $route=Get-Step "route/$($c.info.id)"
        Register-Link $c.info.webUrl $route.webUrl
        Register-SharedHost $Data $c $route
        foreach($p in Get-Posts $c){
            if($p.entry.info.webUrl){Register-Link $p.entry.info.webUrl (Get-Step $p.key).webUrl}
        }
    }
    foreach($drive in $Data.storage){
        foreach($file in $drive.entries){
            if(!$file.info.webUrl -and !$file.path){continue}
            $key="$($drive.info.id)/$($file.info.id)"
            $dest=(Get-Step "name/$key") ?? (Get-Step "file/$key")
            if($dest.id){
                $dstFolder=if($file.channel){Get-Step "folder/$($file.channel)"}else{Get-Step "drive/$($drive.info.id)"}
                Register-Document $file $drive $dest.webUrl $dstFolder.driveId $dest.id
            }
        }
    }
    foreach($site in $Data.sites){
        foreach($list in $site.lists){
            Register-Link $list.info.webUrl (Get-Step "list/$($list.info.id)").webUrl
            foreach($r in $list.records){Register-Link $r.webUrl (Get-Step "list-item/$($list.info.id)/$($r.id)").webUrl}
        }
        foreach($page in $site.pages){Register-Link $page.webUrl (Get-Step "site-page/$($page.id)").webUrl}
    }
    foreach($a in $Data.education.assignments){
        $dest=Get-Step "assignment/$($a.info.id)"
        if($dest){$cache.ids[$a.info.id]=$dest.id;Register-Link $a.info.webUrl $dest.webUrl}
    }
    foreach($plan in $Data.plans){
        $dest=Get-Step "plan/$($plan.info.id)"
        if($dest){
            $cache.ids[$plan.info.id]=$dest.id
            Register-PlanLink plan $plan.info.id $dest.id
            foreach($t in $plan.tasks){Register-PlanLink task $t.info.id (Get-Step "task/$($plan.info.id)/$($t.info.id)").id}
        }
    }
    foreach($tag in $Data.tags){
        $dest=Get-Step "tag/$($tag.info.id)"
        if($dest){$cache.ids[$tag.info.id]=$dest.id}
    }
    foreach($book in $Data.notes){
        $bookKey=Get-BookKey $book
        $targetUrl=(Get-Step $bookKey).webUrl
        if(!$targetUrl){
            $mapped=@(foreach($row in Get-SourceSections $book.tree $bookKey){(Get-Step $row.key).webUrl})
            $distinct=@($mapped|Where-Object {$_}|Sort-Object -CaseSensitive -Unique)
            if($distinct.Count -eq 1 -and $mapped.Count -eq @($mapped|Where-Object {$_}).Count){$targetUrl=$distinct[0]}
        }
        Register-Link $book.info.links.oneNoteWebUrl.href $targetUrl
        foreach($s in Get-SourceSections $book.tree $bookKey){
            foreach($pg in $s.part.pages){
                if($pg.info.links.oneNoteWebUrl.href){Register-Link $pg.info.links.oneNoteWebUrl.href (Get-Step "$($s.key)/page/$($pg.info.id)").webUrl}
            }
        }
    }
}
function Initialize-AllFiles($Items){
    # Dateien aller Teams zuerst. So lassen sich auch Querverweise auf spätere Teams ersetzen.
    Clear-Activity
    Write-Value 'Phase 2' 'Dateien, Versionen und Rechte aller Teams' brand
    $batch.staged=@{}
    foreach($item in $Items){
        $row=New-SummaryRow $item
        Set-ProgressStage 'Dokumente kopieren' ($batch.results.Count+1) $Items.Count
        try{Invoke-TeamAction $item $row -FilesOnly}
        catch{
            $row.error=Get-Failure $_
            if($VerbosePreference -eq 'Continue'){Clear-Activity;Write-Verbose $_.ScriptStackTrace}
        }
        Add-BatchResult $row
        if($row.error -and !$ContinueOnTeamError){break}
    }
    Assert-Condition (!$batch.failed) 'Dateiübernahme nicht beendet. Vor dem Import der verknüpften Inhalte Fehler beheben.'
    $batch.results.Clear();$batch.notices=0
    Write-Host ''
    Write-Value 'Phase 3' 'Verknüpfte Inhalte, Kurse und Beiträge' brand
}
