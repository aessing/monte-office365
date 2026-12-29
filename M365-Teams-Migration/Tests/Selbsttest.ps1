#requires -Version 7.5
<#
.SYNOPSIS
Testet die echten CLI-Einstiegspunkte mit ausschließlich fiktiven Daten.
Es gibt keinen Online-Modus für die Testkopie. Kein Modul und kein Konto erforderlich.
#>
[CmdletBinding()]
param([switch]$Behalten,[switch]$Kurz)
$ErrorActionPreference='Stop'
$package=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$testBase=[IO.Path]::Join([IO.Path]::GetTempPath(),('Schulteam-Test-'+[guid]::NewGuid().ToString('N')))
$testDir=Join-Path $testBase 'Programm'
$testCount=0
$exe=Join-Path $PSHOME $(if($IsWindows){'pwsh.exe'}else{'pwsh'})
$utf8=[Text.UTF8Encoding]::new($false)
$flags=@('FIXTURE_HISTORY','FIXTURE_SITE','FIXTURE_ACL','FIXTURE_RETURN','FIXTURE_PRIVATEBOOK','FIXTURE_GRUPPE','FIXTURE_LATER_WORK')
$source=@('-TenantId','10000000-0000-4000-8000-000000000001','-ClientId','10000000-0000-4000-8000-000000000002',
    '-NotesClientId','10000000-0000-4000-8000-000000000003','-NotesAccount','admin@alt.example','-AllTeams','-SharePoint')
$target=@('-TenantId','20000000-0000-4000-8000-000000000001','-ClientId','20000000-0000-4000-8000-000000000002')
$features=@('-SharePoint','-KeepMetadata','-CopySiteContent','-TeacherClientId','30000000-0000-4000-8000-000000000022','-TeacherAccount','person0@neu.example',
    '-NotesClientId','30000000-0000-4000-8000-000000000033','-NotesAccount','person0@neu.example','-CopyNotes','-ConfirmNotebookAccess','-RestoreSiteAccess')
$apply=@('-Apply','-ConfirmFileAccess','-AcceptLimitations')
function Test-Process {
    param([string]$Case,[string]$ModeName,[string]$Dir,[string[]]$Params,[string[]]$Switches,[switch]$Reject,[string]$Pattern,
        [string]$File=(Join-Path $testDir 'Teams.ps1'))
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$exe
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    $info.WorkingDirectory=$testBase
    foreach($key in @($info.Environment.Keys)){if($key -like 'FIXTURE_*'){$info.Environment.Remove($key)|Out-Null}}
    foreach($key in @($flags)+@($Switches)){if($key){$info.Environment[$key]='1'}}
    $parameters=@('-NoLogo','-NoProfile','-NonInteractive','-File',$File)
    if($ModeName){$parameters+=@('-Mode',$ModeName,'-Path',$Dir,'-Style','Plain','-Verbose')}
    foreach($v in $parameters+$Params){if($v){$info.ArgumentList.Add($v)}}
    $child=[Diagnostics.Process]::Start($info)
    try{
        $stdout=$child.StandardOutput.ReadToEndAsync()
        $stderr=$child.StandardError.ReadToEndAsync()
        if(!$child.WaitForExit(180000)){$child.Kill($true);throw "Zeitlimit für $Case."}
        $log=$stdout.GetAwaiter().GetResult()+"`n"+$stderr.GetAwaiter().GetResult()
        $script:testCount++
        [IO.File]::WriteAllText((Join-Path $testBase "Lauf-$script:testCount.log"),$log)
        if(($child.ExitCode -ne 0) -ne [bool]$Reject -or ($Pattern -and $log -notmatch $Pattern)){
            throw "Test fehlgeschlagen · $Case`n$log"
        }
        Write-Host ('  {0:00}  OK   {1}' -f $script:testCount,$Case) -ForegroundColor Green
    }finally{$child.Dispose()}
}
function Set-SyntheticMappings($Folder,[switch]$Duplicate){
    # Nur eine Kopie der Testmappe ändern. Keine realen Quelldaten verwenden.
    $sourceBook=Join-Path $Folder 'Berechtigungen.xlsx'
    $z=[IO.Compression.ZipFile]::Open($sourceBook,'Update')
    try{
        $sheet=$z.GetEntry('xl/worksheets/sheet1.xml')
        $s=$sheet.Open()
        $xml=[xml]::new();$xml.XmlResolver=$null
        try{$xml.Load($s)}finally{$s.Dispose()}
        $rows=@($xml.DocumentElement.sheetData.row|Select-Object -Skip 1)
        if($rows.Count -ne 3){throw 'Konten sind nicht über alle Teams dedupliziert.'}
        foreach($row in $rows){
            $id=$row.c[4].is.InnerText
            $number=if($Duplicate){0}else{[int]$id.Substring($id.Length-1)}
            $row.c[2].is.FirstChild.InnerText="person$number@neu.example"
        }
        $sheet.Delete()
        $s=$z.CreateEntry('xl/worksheets/sheet1.xml').Open()
        try{$xml.Save($s)}finally{$s.Dispose()}
    }finally{$z.Dispose()}
}
function Get-TestId($Folder,$Prefix,$Except=''){
    $matchesId=@(Get-ChildItem -LiteralPath $Folder -Filter "$Prefix-*.json"|Where-Object {$_.BaseName -ne "$Prefix-$Except" -and $_.BaseName -match ('^'+$Prefix+'-[a-f0-9]{64}$')})
    if($matchesId.Count -ne 1){throw "Keine eindeutige ID für $Prefix."}
    (Get-FileHash -LiteralPath $matchesId[0].FullName).Hash
}
try{
    $null=[IO.Directory]::CreateDirectory($testDir)
    if(!$IsWindows){[IO.File]::SetUnixFileMode($testBase,[IO.UnixFileMode]448)}
    foreach($name in 'Teams.ps1','Zuordnung.xlsx','Lib'){Copy-Item -LiteralPath (Join-Path $package $name) -Destination $testDir -Recurse}
    $lib=Join-Path $testDir 'Lib'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Antworten.ps1') -Destination $lib
    [IO.File]::AppendAllText((Join-Path $lib 'Steuerung.ps1'),"`n"+'. "$PSScriptRoot/Antworten.ps1"'+"`n",$utf8)
    Write-Host '  Teams · Offline-Prüflauf' -ForegroundColor Cyan
    Test-Process 'Mehrdeutige und kodierte Datei-, Teams- und Planner-Verweise' -File (Join-Path $PSScriptRoot 'Verweise.ps1')
    Test-Process 'Planner-Listen, Boards, Personen und Wiederaufnahme' -File (Join-Path $PSScriptRoot 'Planer.ps1')
    Test-Process 'Versionspaket, verschlüsselter Upload und Auftragsfortsetzung' -File (Join-Path $PSScriptRoot 'Versionspaket.ps1')
    Test-Process 'Kursauswahl und getrennte Anmeldungen' -File (Join-Path $PSScriptRoot 'Etappen.ps1')
    Test-Process 'HTTP-Transport ohne Netz' -File (Join-Path $PSScriptRoot 'Transport.ps1')
    $demo=Join-Path $testBase 'Probe'
    $fresh=Join-Path $testBase 'Erste Serie'
    $course=Join-Path $fresh 'Teams/aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa'
    if(!$Kurz){
        $real=Join-Path $package 'Teams.ps1'
        Test-Process 'Originalprogramm mit 50 Teams' 'Demo' $demo @('-DemoTeams','50') -File $real
        Test-Process 'Fehlende UPNs gesperrt' 'Check' $demo -Reject -Pattern 'Ziel-UPN fehlt' -File $real
        Set-SyntheticMappings $demo -Duplicate
        Test-Process 'Doppelte UPNs gesperrt' 'Check' $demo -Reject -Pattern 'Doppelter Ziel-UPN' -File $real
        Set-SyntheticMappings $demo
        Test-Process 'Drei Konten für 50 Teams' 'Check' $demo -Pattern '3 Konten' -File $real
        $demoStages=Get-Content -Raw -LiteralPath (Get-ChildItem $demo -Filter 'Etappen-*.json')[0].FullName|ConvertFrom-Json -AsHashtable
        if($demoStages.groups.Count -ne 50){throw 'Fehler in der lokalen Serienplanung.'}
        Test-Process 'Online-Aktionen mit Demo gesperrt' 'Plan' $demo $target -Reject -Pattern 'Beispieldaten' -File $real
        $assistant=Join-Path $package 'Start.ps1'
        $example=Join-Path $package 'Auftrag.Beispiel.psd1'
        Test-Process 'Vorschau des Assistenten ohne Schreibzugriff' -Params @('-Schritt','Import','-Auftrag',$example,'-Vorschau') -Pattern 'VORSCHAU' -File $assistant
        Test-Process 'Vorhandene Arbeitsordner bleiben erhalten' -Params @('-Schritt','Demo','-Ordner',$demo) -Reject -Pattern 'existiert schon' -File $assistant
        Test-Process 'Inventar' 'Inventory' (Join-Path $testBase 'Inventar') $source
        Test-Process 'Material aus einer verwalteten Kursbibliothek' 'Export' (Join-Path $testBase 'Versteckte Kursdaten') $source @('FIXTURE_HIDDEN')
        Test-Process 'Verweis auf fremdes Laufwerk abgewiesen' 'Export' (Join-Path $testBase 'Fremder Link') $source @('FIXTURE_OUTSIDE') -Reject -Pattern 'Lesefehler'
        $trace=[IO.File]::ReadAllLines((Join-Path $lib 'log.txt'))
        if($trace -match '/drives/outside/' -or !($trace -match '/drives/courseFiles/items/doc/content')){throw 'Falsche Bibliothek beim Abruf der Unterrichtsdatei.'}
    }
    $source+=@('-CheckEffectiveAccess','-CheckSourceChanges')
    $flags+='FIXTURE_COURSE'
    Test-Process 'Unlesbare Zugriffsmaske ist kein Nullrecht' 'Export' (Join-Path $testBase 'Rechtefehler') $source @('FIXTURE_EMPTY_MASK') -Reject -Pattern 'Lesefehler'
    if(!$Kurz){
        foreach($scenario in @(
            @{type='Antworten';flag='FIXTURE_REPLY_CHANGE'},
            @{type='Dateibestand';flag='FIXTURE_FILE_CHANGE'},
            @{type='Bewertungen';flag='FIXTURE_SOURCE_GRADE'})){
            $dirty=Join-Path $testBase $scenario.type
            Test-Process "Änderung während des Exports erkannt · $($scenario.type)" 'Export' $dirty $source @($scenario.flag) -Reject -Pattern 'Lesefehler'
            $blocked=Get-Content -Raw -LiteralPath (Join-Path $dirty 'Teams/aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa/Abbruch.json')
            if($blocked -notlike "*Während des Exports verändert ($($scenario.type)*" -or (Test-Path -LiteralPath (Join-Path $dirty 'Serie.json'))){throw "Unvollständige Prüfung des Quellstands. $blocked"}
        }
        Test-Process 'Export nach stabilisiertem Quellstand fortsetzen' 'Export' $dirty ($source+@('-Resume'))
        Set-SyntheticMappings $dirty
        $whereTo=Join-Path $testBase 'Zielklasse.json'
        [IO.File]::WriteAllText($whereTo,'{"aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa":{"id":"bbbbbbbb-1111-4444-8111-bbbbbbbbbbbb","name":"Testkurs"}}')
        $existingArgs=$target+$features+@('-ExpectedHash',(Get-FileHash -LiteralPath (Join-Path $dirty 'Serie.json')).Hash,'-Destinations',$whereTo)
        Test-Process 'Vorbereiteter Kurs mit belegtem Ordner gesperrt' 'Plan' $dirty $existingArgs @('FIXTURE_FOREIGN_MATERIAL') -Reject -Pattern 'bereits gefüllt'
        Test-Process 'Vorbereiteter Kurs mit leerem Systemordner zulässig' 'Plan' $dirty $existingArgs
    }
    Test-Process 'Export mit privaten und geteilten Kanälen' 'Export' $fresh $source
    $originalBook=(Get-Content -Raw -LiteralPath (Join-Path $course 'snapshot.json')|ConvertFrom-Json -AsHashtable -DateKind String).notes[0].original
    if(!$originalBook.content.hash -or $originalBook.files.Count -ne 3){throw 'Fehlendes OneNote-Original.'}
    $originalZip=[IO.Compression.ZipFile]::OpenRead((Join-Path $course "Daten/$($originalBook.content.hash).bin"))
    try{if($originalZip.GetEntry('Beispiel/Notizen.one').Length -ne 4){throw 'Abschnitt im ZIP fehlt.'}}finally{$originalZip.Dispose()}
    if(!$Kurz){
        $unsynced=Join-Path $testBase 'Notizänderung'
        Test-Process 'Während der Sicherung geändertes OneNote-Original' 'Export' $unsynced $source @('FIXTURE_NOTE_EDIT')
        $unstable=Get-Content -Raw -LiteralPath (Join-Path $unsynced 'Teams/aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa/snapshot.json')|ConvertFrom-Json -AsHashtable
        if($unstable.notes[0].original -or !@($unstable.issues|Where-Object {$_.area -eq 'OneNote-Original' -and $_.message -match 'geändert'}).Count){throw 'Ungültiges ZIP nicht verworfen.'}
    }
    $bookZip=[IO.Compression.ZipFile]::OpenRead((Join-Path $fresh 'Berechtigungen.xlsx'))
    try{
        $reader=[IO.StreamReader]::new($bookZip.GetEntry('xl/worksheets/sheet5.xml').Open())
        try{[xml]$rights=$reader.ReadToEnd()}finally{$reader.Dispose()}
        $students=@($rights.DocumentElement.sheetData.row|Where-Object {$_.InnerText -like '*Mein Unterricht*'})
        if($students.Count -ne 2 -or $students.InnerText -match 'person2@alt' -or !($students.InnerText -match 'person1@alt')){throw 'Falsche OneNote-Leserechte in Excel.'}
    }finally{$bookZip.Dispose()}
    Set-SyntheticMappings $fresh
    $hash=(Get-FileHash -LiteralPath (Join-Path $fresh 'Serie.json')).Hash
    $planArgs=$target+$features+@('-ExpectedHash',$hash)
    Test-Process 'Lokale Prüfung' 'Check' $fresh @('-ExpectedHash',$hash)
    $same=@($planArgs)
    $same[1]=$source[1]
    Test-Process 'Quelltenant als Ziel gesperrt' 'Plan' $fresh $same -Reject -Pattern 'abweichende Zieltenant-ID'
    Test-Process 'Belegter Zielname gesperrt' 'Plan' $fresh $planArgs @('FIXTURE_COLLISION') -Reject -Pattern 'Zielname schon'
    Test-Process 'Freigabeplan' 'Plan' $fresh $planArgs
    $plan=Get-TestId $fresh 'Plan'
    $checked=$planArgs+@('-ApprovedPlan',$plan)
    $authorized=$checked+$apply
    Test-Process 'Schreiben ohne Apply gesperrt' 'Import' $fresh $checked -Reject -Pattern 'Apply'
    $pathPlan=Join-Path $fresh "Plan-$plan.json"
    $original=[IO.File]::ReadAllBytes($pathPlan)
    try{
        [IO.File]::AppendAllText($pathPlan,' ')
        Test-Process 'Veränderter Plan gesperrt' 'Import' $fresh $authorized -Reject -Pattern 'Plan fehlt oder ist verändert'
    }finally{[IO.File]::WriteAllBytes($pathPlan,$original)}
    Test-Process 'Zusätzlicher Leser auf privater Website sperrt Upload' 'Import' $fresh $authorized @('FIXTURE_SITE_EXTRA') -Reject -Pattern 'Websitezugriff'
    Test-Process 'Gesamtes Team auf privater Website sperrt Upload' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_SITE_TEAM') -Reject -Pattern 'geschützter Kanalwebsite'
    if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^Import (PUT|POST|PATCH) (?:/drives/|/education/|/planner/|/sites/|.*/messages)'){throw 'Inhalt vor Freigabe der privaten Website gesendet.'}
    Test-Process 'Abweichende Zuordnung der Teamgruppe erkannt' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_CLAIM_DRIFT') -Reject -Pattern 'Gruppenzuweisung'
    Test-Process 'Effektiv lesbares privates Material sperrt Upload' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_EXPANDED') -Reject -Pattern 'außerhalb des Kanals'
    Test-Process 'Kursmaterialien ohne Systemordner gesperrt' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_NO_FOLDER') -Reject -Pattern 'Kursmaterialordner fehlt'
    Test-Process 'Keine Mischung mit bestehenden Kursmaterialien' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_FOREIGN_MATERIAL') -Reject -Pattern 'bereits gefüllt'
    Test-Process 'Kein Upload bei Schreibrecht der Schüler' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_STUDENT_WRITE') -Reject -Pattern 'Zusätzliche effektive'
    Test-Process 'Kein Upload bei fehlendem Leserecht' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_STUDENT_NONE') -Reject -Pattern 'Unvollständige effektive'
    if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^Import (PUT|POST|PATCH) /drives/main/items/classroom'){throw 'Vorzeitig hochgeladen.'}
    Test-Process 'Dateiversionen, Einzelrechte, Listen, Planner und Unterricht' 'Import' $fresh ($authorized+@('-Resume'))
    Test-Process 'Freigabe vor Abgleich gesperrt' 'Finalize' $fresh ($authorized+@('-ConfirmVisibility')) -Reject -Pattern 'Verify'
    Test-Process 'Wiederholung ohne doppelte Schreibvorgänge' 'Import' $fresh ($authorized+@('-Resume')) @('FIXTURE_RESUME') -Pattern '0 neu'
    Test-Process 'Abweichender Zugriff auf privaten Kanal erkannt' 'Verify' $fresh $checked @('FIXTURE_LEAK') -Reject
    Test-Process 'Ungeplanter indirekter Zugriff erkannt' 'Verify' $fresh $checked @('FIXTURE_UNPLANNED') -Reject
    Test-Process 'Geänderter Beitrag erkannt' 'Verify' $fresh $checked @('FIXTURE_BADTEXT') -Reject
    Test-Process 'Falsche Datei im Beitrag trotz identischem Text erkannt' 'Verify' $fresh $checked @('FIXTURE_BAD_REFERENCE') -Reject
    Test-Process 'Falscher Zeitpunkt einer Reaktion erkannt' 'Verify' $fresh $checked @('FIXTURE_BAD_REACTION') -Reject
    Test-Process 'Geändertes Inlinebild erkannt' 'Verify' $fresh $checked @('FIXTURE_BADIMAGE') -Reject
    Test-Process 'Zusätzliche Person in eigener SharePoint-Gruppe erkannt' 'Verify' $fresh $checked @('FIXTURE_BAD_GROUP') -Reject
    Test-Process 'Erhöhte wirksame Dateirechte trotz gleicher Rollen erkannt' 'Verify' $fresh $checked @('FIXTURE_EXPANDED_FILE') -Reject
    Test-Process 'Kursmaterialien mit geänderter Rollenzuordnung erkannt' 'Verify' $fresh $checked @('FIXTURE_OTHER_CLASS') -Reject
    Test-Process 'Kursmaterialien mit nachträglichen Schreibrechten erkannt' 'Verify' $fresh $checked @('FIXTURE_STUDENT_WRITE') -Reject
    Test-Process 'Abweichendes Dateirecht erkannt' 'Verify' $fresh $checked @('FIXTURE_ACL_DRIFT') -Reject
    Test-Process 'Fehlende Datei außerhalb der Kanäle erkannt' 'Verify' $fresh $checked @('FIXTURE_MISSING_ROOT') -Reject
    Test-Process 'Zusätzlicher Zielordner außerhalb der Kanäle erkannt' 'Verify' $fresh $checked @('FIXTURE_EXTRA_ROOT')
    $inventory=Get-Content -Raw -LiteralPath (Join-Path $course 'Pruefung.json')|ConvertFrom-Json -AsHashtable
    if(!@($inventory.findings|Where-Object {$_.area -eq 'Zusätzliches Objekt' -and $_.object -eq 'Eigene Inhalte'}).Count -or $inventory.differences){throw 'Bestand im Stamm der Bibliothek falsch bewertet.'}
    Test-Process 'Beschädigte Altversion erkannt' 'Verify' $fresh $checked @('FIXTURE_BADVERSION') -Reject
    Test-Process 'Zusätzliche unveränderte Metadatenversion geprüft' 'Verify' $fresh $checked @('FIXTURE_EXTRAVERSION') -Pattern 'bestanden'
    $revision=Get-Content -Raw -LiteralPath (Join-Path $course 'Pruefung.json')|ConvertFrom-Json -AsHashtable
    if(!@($revision.findings|Where-Object {$_.area -eq 'Versionsfolge'}).Count -or $revision.differences){throw 'Zusätzliche Version nicht gesondert erkannt.'}
    Test-Process 'Keine Seitenfreigabe ohne Zustimmung' 'Pages' $fresh $authorized -Reject -Pattern 'ConfirmPagePublication'
    Test-Process 'Verändertes Seitenlayout sperrt Veröffentlichung' 'Pages' $fresh ($authorized+@('-ConfirmPagePublication')) @('FIXTURE_PAGE_DRIFT') -Reject -Pattern 'SharePoint-Seite'
    Test-Process 'Ursprüngliche SharePoint-Seite veröffentlichen' 'Pages' $fresh ($authorized+@('-ConfirmPagePublication'))
    Test-Process 'Seite nur einmal veröffentlichen' 'Pages' $fresh ($authorized+@('-ConfirmPagePublication')) -Pattern '0 neu'
    Test-Process 'Zuordnung der Kursabschnitte' 'NotebookPlan' $fresh $checked
    $bookPreview=Get-ChildItem -LiteralPath $fresh -Filter 'NotebookPlan-*.html'|Select-Object -First 1
    $coursePreview=Get-ChildItem -LiteralPath $course -Filter 'Import-*.html'|Select-Object -First 1
    if([IO.File]::ReadAllText($bookPreview.FullName) -notmatch 'Kurs / Wissen' -or
       [IO.File]::ReadAllText($coursePreview.FullName) -notmatch 'person1@neu.example'){throw 'Unvollständige Kursvorschau.'}
    $bookHash=(Get-FileHash -LiteralPath (Join-Path $fresh "Notizbuchplan-$plan.json")).Hash
    Test-Process 'Geänderte Abschnittsfreigabe gesperrt' 'Notebooks' $fresh ($authorized+@('-NotebookHash',('A'*64))) -Reject -Pattern 'Notizbuchplan'
    Test-Process 'Geänderter Schülerbereich vor Erstzugriff gesperrt' 'Notebooks' $fresh ($authorized+@('-NotebookHash',$bookHash)) @('FIXTURE_CHANGED_GROUP') -Reject -Pattern 'Zielgruppe'
    Test-Process 'Abschnitt auf fremder Website gesperrt' 'Notebooks' $fresh ($authorized+@('-NotebookHash',$bookHash)) @('FIXTURE_WRONG_NOTE_SITE') -Reject -Pattern 'Andere Website'
    Test-Process 'Mitlesen im persönlichen Schülerabschnitt verhindert' 'Notebooks' $fresh ($authorized+@('-NotebookHash',$bookHash)) @('FIXTURE_NOTE_LEAK') -Reject -Pattern 'außerhalb des erlaubten Kreises'
    if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^Notebooks POST .+/sections/[^/]+/pages$'){throw 'Notizseiten vor Bestätigung des Personenkreises übertragen.'}
    Test-Process 'Übernahme von Notizseiten und Anlagen' 'Notebooks' $fresh ($authorized+@('-NotebookHash',$bookHash))
    Test-Process 'Kein doppelter neuer persönlicher Abschnitt' 'Notebooks' $fresh ($authorized+@('-NotebookHash',$bookHash)) -Pattern '0 neu'
    $edu=$authorized+@('-ConfirmAcademicActions')
    Test-Process 'Keine unbeabsichtigte Veröffentlichung' 'Publish' $fresh $authorized -Reject -Pattern 'Bestätigung'
    Test-Process 'Veröffentlichen mit Zielidentitäten' 'Publish' $fresh $edu
    Test-Process 'Falsche Person bei der Abgabe gesperrt' 'Work' $fresh $edu @('FIXTURE_WRONG_STUDENT') -Reject -Pattern 'eindeutige Abgabe'
    Test-Process 'Abgabe und Dateivergleich' 'Work' $fresh $edu
    Test-Process 'Null Punkte, Raster und geschütztes Feedback' 'Grades' $fresh $edu
    Test-Process 'Veränderte Note blockiert die Rückgabe' 'Release' $fresh $edu @('FIXTURE_GRADE_DRIFT') -Reject -Pattern 'Bewertung'
    Test-Process 'Entwurf vor Rückgabe gesperrt' 'PrivateDrafts' $fresh $edu -Reject -Pattern 'Release'
    $copies=$edu+@('-ConfirmWorkingCopies')
    Test-Process 'Arbeitskopie vor dem richtigen Abgabestatus gesperrt' 'WorkCopies' $fresh $copies -Reject -Pattern 'Abgabestatus'
    Test-Process 'Freigegebenes Feedback und Rückgabe' 'Release' $fresh $edu
    Test-Process 'Prüfung aller Komponenten' 'Verify' $fresh $checked -Pattern 'bestanden'
    $result=Get-Content -Raw -LiteralPath (Join-Path $course 'Pruefung.json')|ConvertFrom-Json -AsHashtable
    if($result.checked -lt 30 -or $result.differences -or !@($result.findings|Where-Object {$_.area -eq 'Privater Bewertungsstand'}).Count){throw 'Prüftiefe oder Schutz der privaten Bewertung unzureichend.'}
    Test-Process 'Strikter Vergleich sperrt offene Korrektur' 'Verify' $fresh ($checked+@('-RequireGreen')) -Reject -Pattern 'Nacharbeit'
    Test-Process 'Status mit offener Nacharbeit ohne erneuten Abbruch' 'Status' $fresh -Pattern 'Nacharbeit'
    Test-Process 'Keine Abschlussfreigabe bei offener Korrektur' 'Finalize' $fresh ($authorized+@('-RequireGreen','-ConfirmVisibility')) -Reject -Pattern 'Abschluss gesperrt'
    Test-Process 'Abschluss auch ohne strikten Schalter gesperrt' 'Finalize' $fresh ($authorized+@('-ConfirmVisibility')) -Reject -Pattern 'Abschluss gesperrt'
    Test-Process 'Zwischenzeitliche Änderung sperrt Korrektur' 'PrivateDrafts' $fresh $edu @('FIXTURE_DRAFT_DRIFT') -Reject -Pattern 'Bewertung'
    Test-Process 'Korrektur von Punkten, Feedback und Raster nach Rückgabe' 'PrivateDrafts' $fresh $edu
    Test-Process 'Keine doppelte Korrektur' 'PrivateDrafts' $fresh $edu -Pattern '0 neu'
    if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^PrivateDrafts POST .*/(?:return|reassign|submit|publish)$'){throw 'Unerlaubte erneute Veröffentlichung.'}
    Test-Process 'Falsche sichtbare Punkte bei korrektem Entwurf erkannt' 'Verify' $fresh $checked @('FIXTURE_PUBLIC_DRIFT') -Reject
    Test-Process 'Falscher privater Text bei korrekter Freigabe erkannt' 'Verify' $fresh $checked @('FIXTURE_DRAFT_DRIFT') -Reject
    Test-Process 'Arbeitskopie ohne Freigabe gesperrt' 'WorkCopies' $fresh $edu -Reject -Pattern 'ConfirmWorkingCopies'
    Test-Process 'Arbeitskopie und Abgabe nicht dieselbe Datei' 'WorkCopies' $fresh $copies @('FIXTURE_SAME_FILE') -Reject -Pattern 'getrennt'
    Test-Process 'Geänderte Arbeitsdatei bleibt unangetastet' 'WorkCopies' $fresh $copies @('FIXTURE_DRAFT_TOUCH') -Reject -Pattern 'Arbeitskopie seit'
    Test-Process 'Spätere Arbeitsdatei getrennt von Abgabe einspielen' 'WorkCopies' $fresh $copies
    Test-Process 'Keine doppelte Arbeitsdatei' 'WorkCopies' $fresh $copies -Pattern '0 neu'
    Test-Process 'Abweichende Arbeitsdatei bei korrekter Einreichung erkannt' 'Verify' $fresh $checked @('FIXTURE_BAD_WORK') -Reject
    if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^WorkCopies (POST|PATCH) '){throw 'Unerlaubter Schreibzugriff bei Abgabedateien.'}
    Test-Process 'Spätere Rechteänderung im Schülerabschnitt erkannt' 'Verify' $fresh $checked @('FIXTURE_NOTE_LEAK') -Reject
    Test-Process 'Vertauschte Seiten bleiben offen' 'Verify' $fresh ($checked+@('-RequireGreen')) @('FIXTURE_BAD_ORDER') -Reject -Pattern 'Nacharbeit'
    $delayed=Get-Content -Raw -LiteralPath (Join-Path $course 'Pruefung.json')|ConvertFrom-Json -AsHashtable
    $delayedNotes=@($delayed.areas|Where-Object {$_.name -eq 'OneNote'})
    if($delayedNotes.Count -ne 1 -or $delayedNotes[0].green -or !$delayedNotes[0].open){throw 'Offener OneNote-Punkt in der Bereichsübersicht fehlt.'}
    Test-Process 'Veröffentlichte und private Bewertungen stimmen getrennt' 'Verify' $fresh ($checked+@('-RequireGreen')) -Pattern 'bestanden'
    $result=Get-Content -Raw -LiteralPath (Join-Path $course 'Pruefung.json')|ConvertFrom-Json -AsHashtable
    if(!$result.green -or $result.differences -or @($result.findings|Where-Object {$_.area -eq 'Privater Bewertungsstand'}).Count){throw 'Korrekturen nicht verifiziert.'}
    if($result.areas.Count -lt 8 -or ($result.areas|Measure-Object -Property checked -Sum).Sum -ne $result.checked -or
        @($result.areas|Where-Object {!$_.green}).Count){throw 'Bereichsübersicht und Einzelprüfungen stimmen nicht überein.'}
    Test-Process 'Grüne Bereiche im späteren lokalen Status' 'Status' $fresh -Pattern 'erfassten Bereichen ohne offene Punkte'
    if($result.effectiveChecks -lt 27){throw 'Nicht jedes Konto wurde an Website, Bibliothek und Einzeldokument überprüft.'}
    Test-Process 'Zusätzliche App bei leerem Quellkatalog erkannt' 'Verify' $fresh ($checked+@('-RequireGreen')) @('FIXTURE_EXTRA_APP') -Reject -Pattern 'Nacharbeit'
    Test-Process 'Fehlende direkte Websiterolle erkannt' 'Verify' $fresh ($checked+@('-RequireGreen')) @('FIXTURE_NO_DIRECT') -Reject -Pattern 'Nacharbeit'
    Test-Process 'Eingeschränkter Zugriff verhindert grüne Abnahme' 'Verify' $fresh ($checked+@('-RequireGreen')) @('FIXTURE_REDUCED') -Reject -Pattern 'Nacharbeit'
    $missing=@('FIXTURE_BAD_METADATA')
    Test-Process 'Fehlende Metadaten erkennen' 'Verify' $fresh ($checked+@('-RequireGreen')) $missing -Reject -Pattern 'Nacharbeit'
    Test-Process 'Reparaturplan für Zeitstempel' 'RepairPlan' $fresh $checked $missing
    $repairId=Get-TestId $fresh 'Reparatur'
    $repairArgs=$authorized+@('-ConfirmRepair','-RepairHash',$repairId)
    Test-Process 'Reparatur ohne Freigabe gesperrt' 'Repair' $fresh $authorized $missing -Reject -Pattern 'ConfirmRepair'
    Test-Process 'Geänderter Reparaturplan gesperrt' 'Repair' $fresh ($authorized+@('-ConfirmRepair','-RepairHash',('B'*64))) $missing -Reject -Pattern 'Reparaturplan fehlt'
    Test-Process 'Geänderter Zielstand sperrt Metadatenkorrektur' 'Repair' $fresh $repairArgs ($missing+@('FIXTURE_CHANGED_METADATA')) -Reject -Pattern 'Zielzustand'
    Test-Process 'Nur den Zeitstempel korrigieren' 'Repair' $fresh $repairArgs $missing -Pattern '2 neu'
    Test-Process 'Keine doppelte Zeitstempelkorrektur' 'Repair' $fresh $repairArgs $missing -Pattern '0 neu'
    Test-Process 'Abgleich nach der Korrektur' 'Verify' $fresh ($checked+@('-RequireGreen')) -Pattern 'bestanden'
    if(!$Kurz){
        Test-Process 'Geschütztes Archiv' 'Archive' $fresh ($target+$apply+@('-ExpectedHash',$hash,'-ArchiveDriveId','archive','-ConfirmArchiveAccess'))
        Test-Process 'Status ohne Zugriff auf Microsoft 365' 'Status' $fresh
        $next=Join-Path $testBase 'Zweite Serie'
        $prev=@('-PreviousPath',$fresh,'-PreviousHash',$hash)
        $plus=@('FIXTURE_NEWPOST')
        Test-Process 'Neuer Export mit übernommenen UPNs' 'Export' $next ($source+$prev) $plus
        Test-Process 'Neue Antwort im Privatkanal erkannt' 'Compare' $next $prev
        $deltaId=Get-TestId $next 'Vergleich'
        $difference=Get-Content -Raw -LiteralPath (Join-Path $next "Vergleich-$deltaId.json")|ConvertFrom-Json -AsHashtable
        if($difference.teams[0].entries.Count -ne 1 -or !$difference.teams[0].entries[0].automatic){throw 'Unklarer Nachtrag.'}
        $changed=Join-Path $testBase 'Abweichung'
        Test-Process 'Export nach manueller Bearbeitung' 'Export' $changed ($source+$prev) @('FIXTURE_EDIT')
        Test-Process 'Konflikt einer vorhandenen Antwort suchen' 'Compare' $changed $prev
        $chId=Get-TestId $changed 'Vergleich'
        $chHash=(Get-FileHash -LiteralPath (Join-Path $changed 'Serie.json')).Hash
        $badCompare=$target+$features+$prev+@('-ExpectedHash',$chHash,'-PreviousPlan',$plan,'-DeltaHash',$chId)
        Test-Process 'Kein Überschreiben des bisherigen Verlaufs' 'Plan' $changed $badCompare -Reject -Pattern 'Manueller Konflikt'
        $nextHash=(Get-FileHash -LiteralPath (Join-Path $next 'Serie.json')).Hash
        $args2=$target+$features+$prev+@('-ExpectedHash',$nextHash,'-PreviousPlan',$plan,'-DeltaHash',$deltaId)
        Test-Process 'Zweiter Plan mit gebundenem Journal' 'Plan' $next $args2 $plus
        $plan2=Get-TestId $next 'Plan'
        Test-Process 'Ausschließlich Nachtrag übernehmen' 'Delta' $next ($args2+$apply+@('-ApprovedPlan',$plan2)) $plus
        $after=$target+$features+@('-ExpectedHash',$nextHash,'-ApprovedPlan',$plan2)
        Test-Process 'Ziel nach Nachtrag prüfen' 'Verify' $next $after $plus
        Test-Process 'Abschluss erst nach Verify' 'Finalize' $next ($after+$apply+@('-ConfirmVisibility','-RequireGreen')) $plus
        $dual=Join-Path $testBase 'Zwei Teams'
        $flags=@('FIXTURE_SERIES')
        Test-Process 'Zwei Teams gemeinsam exportieren' 'Export' $dual (@($source|Where-Object {$_ -notin '-SharePoint','-CheckEffectiveAccess'})+@('-TeacherByCourse','-TeacherClientId',$features[4]))
        $partnerBook=[IO.Compression.ZipFile]::OpenRead((Join-Path $dual 'Berechtigungen.xlsx'))
        try{
            $reader=[IO.StreamReader]::new($partnerBook.GetEntry('xl/worksheets/sheet4.xml').Open())
            try{[xml]$sheet=$reader.ReadToEnd()}finally{$reader.Dispose()}
            if(!@($sheet.DocumentElement.sheetData.row|Where-Object {$_.InnerText -like '*person2@alt.example*Über Partnerteam*'}).Count){throw 'Indirektes Mitglied fehlt in Excel.'}
        }finally{$partnerBook.Dispose()}
        Set-SyntheticMappings $dual
        $bothHash=(Get-FileHash -LiteralPath (Join-Path $dual 'Serie.json')).Hash
        Test-Process 'Kanalteilung und unterschiedliche Lehrkräfte gruppiert' 'Check' $dual -Pattern 'Etappen'
        $dualStages=Get-Content -Raw -LiteralPath (Get-ChildItem $dual -Filter 'Etappen-*.json')[0].FullName|ConvertFrom-Json -AsHashtable
        if($dualStages.groups.Count -ne 1 -or $dualStages.groups[0].courses -ne 2 -or $dualStages.groups[0].commonTeachers.Count -or $dualStages.groups[0].outside.Count){throw 'Kursverbund falsch gruppiert.'}
        Test-Process 'Ein einziges falsches Lehrkraftkonto gesperrt' 'Plan' $dual ($target+@('-TeacherClientId',$features[4],'-TeacherAccount',$features[6],'-ExpectedHash',$bothHash)) -Reject -Pattern 'Lehrkraft gehört nicht'
        $bothPlan=$target+@('-TeacherClientId',$features[4],'-TeacherByCourse','-ExpectedHash',$bothHash)
        Test-Process 'Ein Plan und drei Konten für zwei Teams' 'Plan' $dual $bothPlan
        $bothId=Get-TestId $dual 'Plan'
        $plans=Get-Content -Raw -LiteralPath (Join-Path $dual "Plan-$bothId.json")|ConvertFrom-Json -AsHashtable
        if(($plans.teams.teacher -join ',') -ne 'person0@neu.example,person2@neu.example'){throw 'Lehrkräfte vertauscht.'}
        $bothReady=$bothPlan+@('-ApprovedPlan',$bothId)
        Test-Process 'Lehrkraftwechsel nach Planung gesperrt' 'Import' $dual (@($bothReady|Where-Object {$_ -ne '-TeacherByCourse'})+$apply) -Reject -Pattern 'Kurszuordnung'
        Test-Process 'Struktur ohne Freigabe gesperrt' 'Prepare' $dual ($bothReady+$apply) -Reject -Pattern 'ConfirmRoster'
        Test-Process 'Teamzugriff vor der Dateiübertragung' 'Prepare' $dual ($bothReady+$apply+@('-ConfirmRoster'))
        $prepared=Get-ChildItem -LiteralPath $dual -Filter 'Prepare-*.html'|Select-Object -First 1
        if(!$prepared -or [IO.File]::ReadAllText($prepared.FullName) -notmatch 'Websites der Zielkanäle'){throw 'Vorbereitungsbericht fehlt.'}
        $calls=[IO.File]::ReadAllLines((Join-Path $lib 'log.txt'))
        if($calls -match '^Prepare (POST|PATCH|PUT) /(?!teams(?:/[^/]+(?:/(?:channels(?:/[^/]+(?:/members)?)?|members|photo/\$value))?)?$)'){throw 'Inhalt vor Freigabe übertragen.'}
        Test-Process 'Drei Importphasen mit zwei Teams' 'Import' $dual ($bothReady+$apply+@('-Resume')) -Pattern 'Phase 3'
        Test-Process 'Fehlende Partnerfreigabe bleibt offen' 'Verify' $dual $bothReady @('FIXTURE_SHARE_ABSENT')
        $without=Get-Content -Raw -LiteralPath (Join-Path $dual "Pruefung-$bothId.json")|ConvertFrom-Json -AsHashtable
        if(!@($without.actions|Where-Object {$_.area -eq 'Teamfreigabe'}).Count -or $without.green){throw 'Fehlende Freigabe übersehen.'}
        Test-Process 'Zusätzliche Person im Partnerteam erkannt' 'Verify' $dual $bothReady @('FIXTURE_SHARE_WRONG') -Reject
        Test-Process 'Beide Zielteams erneut lesen' 'Verify' $dual $bothReady -Pattern 'bestanden'
        $dualResult=Get-Content -Raw -LiteralPath (Join-Path $dual "Pruefung-$bothId.json")|ConvertFrom-Json -AsHashtable
        if($dualResult.green -or !@($dualResult.actions|Where-Object {$_.area -eq 'Prüfumfang'}).Count){throw 'Eingeschränkte Rechteprüfung nicht ausgewiesen.'}
        if(($dualResult.teams.resolved|Measure-Object -Sum).Sum -ne 2){throw 'Freigaben nicht beidseitig belegt.'}
        if(!$dualResult.technical -or $dualResult.teams.Count -ne 2 -or @($dualResult.teams.target|Sort-Object -Unique).Count -ne 2){throw 'Unklare Zielzuordnung.'}
        $flags=@('FIXTURE_ADMIN','FIXTURE_APP','FIXTURE_PUBLIC','FIXTURE_CARDS')
        $admin=Join-Path $testBase 'Verwaltung'
        Test-Process 'Verwaltungsteam ohne Unterricht exportieren' 'Export' $admin $source
        Set-SyntheticMappings $admin
        $adminHash=(Get-FileHash -LiteralPath (Join-Path $admin 'Serie.json')).Hash
        $options=$target+$features[0..2]+$features[7..11]+@('-ExpectedHash',$adminHash,'-AllowedAppIds','99999999-1111-4444-8111-999999909933')
        Test-Process 'Verwaltungsplan mit normalem Notizbuch' 'Plan' $admin $options
        $adminPlan=Get-TestId $admin 'Plan'
        $noted=$options+@('-ApprovedPlan',$adminPlan)
        Test-Process 'Keine neue Notizbuchfreigabe ohne Prüfung' 'Import' $admin ($noted+$apply) -Reject -Pattern 'ConfirmNotebookAccess'
        Test-Process 'Notizbuch, Seite und URL der Registerkarte übernehmen' 'Import' $admin ($noted+$apply+@('-ConfirmNotebookAccess'))
        Test-Process 'Zielprüfung ohne pauschale Warnung für geprüfte Links' 'Verify' $admin $noted -Pattern '1 offener Punkt'
        Test-Process 'Anderer Codeausschnitt im Ziel erkannt' 'Verify' $admin $noted @('FIXTURE_BAD_CARD') -Reject
        Test-Process 'Veränderter Zitatgeber im Ziel erkannt' 'Verify' $admin $noted @('FIXTURE_BAD_QUOTE') -Reject
        Test-Process 'Geänderte URL der Zielkarte erkannt' 'Verify' $admin $noted @('FIXTURE_WRONG_URL') -Reject
        $gone=@('FIXTURE_MISSING_TAB')
        Test-Process 'Fehlende Registerkarte erkannt' 'Verify' $admin $noted $gone -Reject
        Test-Process 'Reparaturplan für fehlende Registerkarte' 'RepairPlan' $admin $noted $gone
        $tabArgs=$noted+$apply+@('-ConfirmRepair','-RepairHash',(Get-TestId $admin 'Reparatur'))
        Test-Process 'Vorhandene Registerkarte bleibt unverändert' 'Repair' $admin $tabArgs @('FIXTURE_WRONG_URL') -Pattern '0 neu'
        Test-Process 'Genehmigte Registerkarte wieder anlegen' 'Repair' $admin $tabArgs $gone -Pattern '2 neu'
        Test-Process 'Keine doppelte Registerkarte' 'Repair' $admin $tabArgs $gone -Pattern '0 neu'
        Test-Process 'Reparierte Registerkarte mit neuer ID und URL' 'Verify' $admin $noted $gone -Pattern '1 offener Punkt'
        $lostApp=@('FIXTURE_MISSING_APP')
        Test-Process 'Fehlende App erkannt' 'Verify' $admin $noted $lostApp -Reject
        Test-Process 'Reparaturplan für genehmigte App' 'RepairPlan' $admin $noted $lostApp
        $appArgs=$noted+$apply+@('-ConfirmRepair','-RepairHash',(Get-TestId $admin 'Reparatur' $tabArgs[-1]))
        Test-Process 'App im Ziel wieder verfügbar' 'Repair' $admin $appArgs -Pattern '0 neu'
        Test-Process 'Genehmigte App erneut installieren' 'Repair' $admin $appArgs $lostApp -Pattern '2 neu'
        Test-Process 'Keine zweite App installieren' 'Repair' $admin $appArgs $lostApp -Pattern '0 neu'
        Test-Process 'Abweichende Appversion sperrt Freigabe' 'Verify' $admin ($noted+@('-RequireGreen')) @('FIXTURE_NEW_APP') -Reject -Pattern '2 offene Punkte'
        $unlock=$noted+$apply+@('-ConfirmVisibility','-RequireGreen')
        Test-Process 'Öffnen bei abweichender App gesperrt' 'Finalize' $admin $unlock -Reject -Pattern 'Abschluss gesperrt'
        Test-Process 'Geplante Sichtbarkeit noch offen' 'Verify' $admin ($noted+@('-RequireGreen')) $lostApp -Reject -Pattern '1 offener Punkt'
        Test-Process 'Zieländerung nach Verify verhindert das Öffnen' 'Finalize' $admin $unlock @('FIXTURE_BAD_QUOTE') -Reject -Pattern 'Abschluss gesperrt'
        if([IO.File]::ReadAllLines((Join-Path $lib 'log.txt')) -match '^Finalize PATCH /groups/'){throw 'Vorzeitig geöffnet.'}
        Test-Process 'Erneuter Vergleich nach Korrektur' 'Verify' $admin $noted $lostApp -Pattern '1 offener Punkt'
        Test-Process 'Nur genehmigte Sichtbarkeit ist noch offen' 'Finalize' $admin $unlock -Pattern '0 offene Punkte'
        Test-Process 'Nachweis der Freigabe und App' 'Verify' $admin ($noted+@('-RequireGreen')) $lostApp -Pattern '0 offene Punkte'
        $binary=Get-ChildItem -LiteralPath (Join-Path $course 'Daten') -Filter '*.bin'|Select-Object -First 1
        [IO.File]::AppendAllText($binary.FullName,'x')
        Test-Process 'Manipulierte Exportdatei erkannt' 'Check' $fresh @('-ExpectedHash',$hash) -Reject -Pattern 'verändert'
        $flags=@('FIXTURE_ADMIN','FIXTURE_FEDERATED')
        $mixed=Join-Path $testBase 'Fremder Beitrag'
        Test-Process 'Föderierte Beiträge archivieren und interne Autoren zuordnen' 'Export' $mixed $source
        Set-SyntheticMappings $mixed
        $mixedTeam=Join-Path $mixed 'Teams/aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa'
        $mixedSnapshot=Get-Content -Raw -LiteralPath (Join-Path $mixedTeam 'snapshot.json')|ConvertFrom-Json -AsHashtable
        $threads=@($mixedSnapshot.channels|Where-Object {$_.info.membershipType -eq 'private'})[0].history
        $archiveContent=[IO.File]::ReadAllText((Join-Path $mixedTeam 'Archiv.html'))
        if($threads.Count -ne 2 -or $threads[0].archiveOnly -or !$threads[0].replies[0].archiveOnly -or
            !$threads[1].archiveOnly -or !$threads[1].replies[0].archiveOnly -or $mixedSnapshot.people.Count -ne 3 -or
            $archiveContent -notmatch 'Antwort nur im Original' -or $archiveContent -notmatch 'federatedUser' -or $archiveContent -notmatch 'Nur im Archiv'){throw 'Archiv oder Personenzuordnung falsch.'}
        $mixedArgs=$target+$features[0..2]+$features[7..11]+@('-ExpectedHash',(Get-FileHash -LiteralPath (Join-Path $mixed 'Serie.json')).Hash)
        Test-Process 'Plan ohne unzulässige Zuordnung fremder Identitäten' 'Plan' $mixed $mixedArgs
        $mixedId=Get-TestId $mixed 'Plan'
        $mixedReady=$mixedArgs+@('-ApprovedPlan',$mixedId)
        Test-Process 'Nur lokaler Beitrag mit lokaler Reaktion und Erwähnung' 'Import' $mixed ($mixedReady+$apply+@('-ConfirmNotebookAccess'))
        Test-Process 'Fremde Zielidentität trotz richtiger Objekt-ID gesperrt' 'Verify' $mixed $mixedReady @('FIXTURE_FOREIGN_TARGET') -Reject
        Test-Process 'Archivierte Inhalte bleiben bei korrekten lokalen Daten offen' 'Verify' $mixed $mixedReady
        $mixedResult=Get-Content -Raw -LiteralPath (Join-Path $mixed "Pruefung-$mixedId.json")|ConvertFrom-Json -AsHashtable
        if(!$mixedResult.technical -or $mixedResult.green -or $mixedResult.onlyFinalActions -or
            !@($mixedResult.actions|Where-Object {$_.area -eq 'Kanalverlauf' -and $_.message -match 'Föderierte'}).Count -or
            !@($mixedResult.actions|Where-Object {$_.area -eq 'Reaktionen'}).Count){throw 'Unvollständige Übernahme nicht ausgewiesen.'}
        $detailPage=Get-ChildItem -LiteralPath $mixedTeam -Filter 'Verify-*.html'|Sort-Object Name|Select-Object -Last 1
        $mixedHtml=[Net.WebUtility]::HtmlDecode([IO.File]::ReadAllText($detailPage.FullName))
        if($mixedHtml -notmatch 'Nächster Schritt' -or $mixedHtml -notmatch 'Archivierte Beiträge bleiben offen' -or
            $mixedHtml -notmatch 'Keine Person ersatzweise zuordnen' -or $mixedHtml -match 'Lehrkraft- und Schülerkonten'){throw 'Schritte zur Nacharbeit oder Kontotyp im Einzelbericht falsch.'}
        Test-Process 'Identitätsarten und Grenze von 250 lokalen Reaktionen' -File (Join-Path $PSScriptRoot 'Kanalidentitaet.ps1')
        Test-Process 'Nur archivierte Inhalte verhindern den Abschluss' 'Finalize' $mixed ($mixedReady+$apply+@('-ConfirmVisibility')) -Reject -Pattern 'Abschluss gesperrt'
    }
    $requests=[IO.File]::ReadAllLines((Join-Path $lib 'log.txt'))
    if($requests -match '(?i)^(Export|Inventory|Plan|Verify|NotebookPlan|RepairPlan) (POST|PATCH|PUT)|/chats/|/mailFolders/|/users/[^/]+/drive|/me/drive'){throw 'Unzulässiger API-Aufruf im Test.'}
    Write-Host "  $script:testCount Tests bestanden. Keine Verbindung zu einem Tenant." -ForegroundColor Cyan
}finally{
    if($Behalten){Write-Host "  Temporäre Testdaten unter $testBase"}
    elseif([IO.Directory]::Exists($testBase) -and !([IO.DirectoryInfo]$testBase).LinkTarget -and [IO.Path]::GetFileName($testBase) -match '^Schulteam-Test-[0-9a-f]{32}$'){
        [IO.Directory]::Delete($testBase,$true)
    }
}
