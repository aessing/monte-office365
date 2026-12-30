#requires -Version 7.5
<#
.SYNOPSIS
Startet einen ausgewählten Übertragungsschritt. Ohne Konfiguration ist die Demo verfügbar.
.EXAMPLE
./Start.ps1 -Schritt Demo -Ordner ./Probe
.EXAMPLE
./Start.ps1 -Auftrag ./Auftrag.psd1 -Schritt Plan -Vorschau
#>
[CmdletBinding()]
param(
    [ValidateSet('Demo','Inventory','Export','Check','Plan','Prepare','Import','Verify','Archive','NotebookPlan','Notebooks','Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Pages','RepairPlan','Repair','Finalize','Compare','Delta','Status','Selbsttest')]
    [string]$Schritt,
    [string]$Auftrag=(Join-Path $PSScriptRoot 'Auftrag.psd1'),
    [string]$Ordner,
    [switch]$Fortsetzen,
    [switch]$Vorschau
)
$ErrorActionPreference='Stop'
function Get-JobPath([string]$Value){
    if(!$Value){return}
    [IO.Path]::GetFullPath($Value,$configRoot)
}
function Read-Approval([string]$Key,[string]$Value){
    if(!$Value -and !$Vorschau){$Value=(Read-Host "  Geprüfte $Key eingeben").Trim()}
    if($Vorschau -and !$Value){return '<vor dem Start erforderlich>'}
    if($Value -notmatch '^[a-f0-9]{64}$'){throw "Ungültige $Key. Den gesamten SHA-256-Wert angeben."}
    $Value.ToUpperInvariant()
}
$steps=[ordered]@{
    Demo='Beispiel mit drei Teams offline anlegen'
    Inventory='Teams des Verwaltungstenants auflisten'
    Export='Quelle und zugehörige Dienste auslesen'
    Check='Excel-Zuordnung und lokale Daten prüfen'
    Plan='Zielkonten, Teamnamen und Rollen prüfen'
    Prepare='Optional vorab Teams, Kanäle und Mitgliedschaften anlegen'
    Import='Teams und Inhalte anlegen'
    Verify='Ist-Zustand gegen den Export prüfen'
    NotebookPlan='Abschnitte der geschützten Notizbücher zuordnen'
    Notebooks='Geprüfte Notizabschnitte füllen'
    Publish='Schulaufgaben und Module veröffentlichen'
    Work='Bearbeitungen und Abgaben übernehmen'
    Grades='Bewertungen und Feedback übernehmen'
    Release='Ursprüngliche Rückgaben ausführen'
    PrivateDrafts='Private Korrekturen nach der Rückgabe einspielen'
    WorkCopies='Spätere Arbeitskopien nach der Einreichung ergänzen'
    Archive='Archiv in geschützte Bibliothek kopieren'
    Compare='Zwei Quellstände vergleichen'
    Delta='Freigegebene Ergänzungen nachtragen'
    Pages='Geprüfte SharePoint-Seiten veröffentlichen'
    RepairPlan='Fehlende Registerkarten, Apps und Metadaten ermitteln'
    Repair='Bestätigte Korrekturen übernehmen'
    Finalize='Sichtbarkeit und Archivstatus übernehmen'
    Status='Letzten lokalen Lauf ansehen'
    Selbsttest='Abläufe mit fiktiven Daten prüfen'
}
$writes=@('Prepare','Import','Notebooks','Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Archive','Delta','Pages','Repair','Finalize')
$local=@('Check','Status','Demo','Compare','Selbsttest')
if(!$Schritt){
    Write-Host '  ▰▰  TEAMS   /   Verwaltung → Schule' -ForegroundColor Cyan
    Write-Host '  Je Aufruf wird ein einziger Schritt ausgeführt.'
    $i=0
    $groups=@{Demo='Vorbereiten';Prepare='Übertragen und prüfen';NotebookPlan='Notizbücher und Unterricht';Archive='Archiv und Nachträge';Pages='Freigabe und Nacharbeit';Status='Kontrolle'}
    foreach($key in $steps.Keys){
        if($groups[$key]){Write-Host ("`n  ▸ "+$groups[$key].ToUpperInvariant()) -ForegroundColor Cyan}
        $badge=if($key -in $local){'lokal'}elseif($key -in $writes){'schreiben'}else{'lesen'}
        $tone=if($key -in $writes){'Yellow'}else{'Cyan'}
        Write-Host ('  {0:00}  {1,-13}  {2,-10}  {3}' -f (++$i),$key,$badge,$steps[$key]) -ForegroundColor $tone
    }
    $inputText=Read-Host '  Nummer oder Name, leer zum Beenden'
    if(!$inputText){return}
    if($inputText -match '^\d{1,2}$' -and [int]$inputText -ge 1 -and [int]$inputText -le $steps.Count){$Schritt=@($steps.Keys)[[int]$inputText-1]}
    else{$Schritt=$inputText}
    if(!$steps.Contains($Schritt)){throw 'Unbekannter Schritt.'}
}
if($Schritt -eq 'Selbsttest'){
    if(!$Vorschau){& (Join-Path $PSScriptRoot 'Tests/Selbsttest.ps1')}
    return
}
$configPath=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Auftrag)
$configRoot=Split-Path -Parent $configPath
if($Schritt -eq 'Demo'){
    $config=@{}
    if(!$Ordner){$Ordner='./Teams-Probe'}
}elseif(!(Test-Path -LiteralPath $configPath) -and $Ordner -and $Schritt -in 'Check','Status'){$config=@{}}
else{
    if(!(Test-Path -LiteralPath $configPath)){throw 'Kopiere zuerst Auftrag.Beispiel.psd1 als Auftrag.psd1 und trage eure Kennungen ein.'}
    $config=Import-PowerShellDataFile -LiteralPath $configPath
}
$path=if($Ordner){$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Ordner)}
    elseif($Schritt -eq 'Inventory'){Get-JobPath $config.Inventar}
    else{Get-JobPath $config.Ordner}
if(!$path){throw 'Kein Arbeitsordner angegeben.'}
$params=@{Mode=$Schritt;Path=$path;Style=$config.Farbschema ?? 'Auto';WaitMinutes=$config.WartezeitMinuten ?? 20}
if($Fortsetzen){$params.Resume=$true}
if($config.AusgeschlosseneQuellkonten.Count -and $Schritt -notin 'Inventory','Demo','Export','Archive','Status'){
    $params.ExcludedSourceAccounts=$config.AusgeschlosseneQuellkonten
}
if($Schritt -eq 'Finalize' -or ($Schritt -eq 'Verify' -and $config.NurGruen)){$params.RequireGreen=$true}
$isSource=$Schritt -in 'Inventory','Export'
$isDestination=$Schritt -notin $local -and !$isSource
if($isSource -or $isDestination){
    $app=if($isSource){$config.Quelle}else{$config.Ziel}
    foreach($field in 'TenantId','ClientId'){
        if(!($app[$field] -as [guid]) -and !$Vorschau){throw "Fehlende oder ungültige $field im Auftrag."}
        $params[$field]=$app[$field]
    }
    if($app.CertificatePath){
        $params.CertificatePath=Get-JobPath $app.CertificatePath
        if($config.PortablePfx){$params.PortablePfx=$true}
    }
    elseif(!$config.SharePoint -or $Schritt -in 'Inventory','Archive'){$params.PromptForSecret=$true}
    elseif(!$Vorschau){throw 'SharePoint erfordert einen Zertifikatspfad im Auftrag.'}
    if($Schritt -notin 'Inventory','Archive'){
        if($app.TeacherByCourse){
            $params.TeacherByCourse=$true
            if($app.CourseTeachers.Count){$params.CourseTeachers=$app.CourseTeachers}
        }
        foreach($key in 'TeacherClientId','TeacherAccount','NotesClientId','NotesAccount'){
            if($app[$key]){$params[$key]=$app[$key]}
        }
    }
}
if($Schritt -eq 'Export'){
    if($config.AlleTeams -and $config.QuellTeams.Count){throw 'Nur QuellTeams oder AlleTeams angeben.'}
    if($config.AlleTeams){$params.AllTeams=$true}
    elseif($config.QuellTeams.Count){$params.TeamIds=$config.QuellTeams}
    elseif(!$Vorschau){throw 'Wähle mindestens eine Quell-Team-ID im Auftrag.'}
    if($config.Quellvergleich){$params.CheckSourceChanges=$true}
    if($config.SharePoint -and $config.EffektiveRechte){$params.CheckEffectiveAccess=$true}
    if(!$config.Notizbuecher){$params.SkipNotes=$true}
}elseif($Schritt -notin 'Inventory','Demo','Status' -and $config.Auswahl.Count){$params.TeamIds=$config.Auswahl}
if($Schritt -in 'Plan','Prepare','Import','Delta','Export' -and $config.SharePoint){$params.SharePoint=$true}
if($Schritt -in 'Plan','Prepare','Import','Delta'){
    if($config.Versionspakete){$params.UseMigrationApi=$true}
    if($config.WebsiteRechte){$params.RestoreSiteAccess=$true}
    if($config.Website){$params.CopySiteContent=$true}
    if($config.Metadaten){$params.KeepMetadata=$true}
    if($config.Notizbuecher){$params.CopyNotes=$true}
    if($config.Apps.Count){$params.AllowedAppIds=$config.Apps}
    if($Schritt -eq 'Plan' -and $config.Zielvorgaben){$params.Destinations=Get-JobPath $config.Zielvorgaben}
}
if($Schritt -in 'Compare','Delta' -or ($Schritt -in 'Export','Plan' -and $config.Vorher.Ordner)){
    if(!$config.Vorher.Ordner){throw 'Den früheren Exportordner im Auftrag eintragen.'}
    $params.PreviousPath=Get-JobPath $config.Vorher.Ordner
    $params.PreviousHash=Read-Approval 'frühere Export-ID' $config.Vorher.ExportId
    if($Schritt -in 'Plan','Delta'){
        $params.PreviousPlan=Read-Approval 'frühere Plan-ID' $config.Vorher.PlanId
        $params.DeltaHash=Read-Approval 'Vergleich-ID' $config.Vorher.VergleichId
    }
}
if($isDestination){
    $params.ExpectedHash=Read-Approval 'Export-ID' $config.ExportId
    if($Schritt -notin 'Plan','Archive'){$params.ApprovedPlan=Read-Approval 'Plan-ID' $config.PlanId}
}
if($Schritt -eq 'Repair'){$params.RepairHash=Read-Approval 'Reparatur-ID' $config.ReparaturId}
if($Schritt -eq 'Notebooks'){$params.NotebookHash=Read-Approval 'Notizbuch-ID' $config.NotizbuchId}
if($Schritt -eq 'Archive'){$params.ArchiveDriveId=$config.ArchivBibliothek}
if($Vorschau){
    Write-Host '  VORSCHAU   /   Keine Dateien oder Tenantdaten geändert.' -ForegroundColor Cyan
    [pscustomobject]$params | Format-List
    return
}
if($Schritt -in $writes){
    Write-Host "  $Schritt   /   $($steps[$Schritt])" -ForegroundColor Yellow
    Write-Host "  Zieltenant  $($params.TenantId)"
    Write-Host "  Paket       $path"
    if($params.TeamIds){Write-Host "  Teamauswahl $($params.TeamIds -join ', ')"}
    else{Write-Host '  Alle Teams der Serie, gebunden an die eingegebene Freigabe.'}
    $warning=switch($Schritt){
        'Prepare' {'Erstellt echte Teams und Kanäle mit Mitgliedern, Einstellungen und Teamfoto. Mitglieder können Benachrichtigungen erhalten. Es folgen noch keine Dateien, Nachrichten oder Unterrichtsdaten.'}
        'Publish' {'Erzeugt echte Veröffentlichungen und ggf. Benachrichtigungen. Empfänger und Fälligkeiten müssen geprüft sein.'}
        'Work' {'Kann neue Abgaben im Namen der Schüler mit heutigen Zeitstempeln erzeugen.'}
        'Grades' {'Schreibt Bewertungen mit dem angemeldeten Lehrkraftkonto. Notenschlüssel und Gewichtungen müssen geprüft sein.'}
        'PrivateDrafts' {'Übernimmt spätere, unveröffentlichte Änderungen als Entwurf. Keine erneute Rückgabe. Währenddessen nicht parallel bewerten.'}
        'WorkCopies' {'Aktualisiert nur eindeutig getrennte und vom Import erzeugte Arbeitsdateien der Schüler. Währenddessen keine Bearbeitung im Kurs. Keine neue Einreichung.'}
        'Release' {'Gibt Bewertungen an die ursprünglichen Empfänger zurück. Rückgaben können sichtbar werden und Benachrichtigungen auslösen.'}
        'Archive' {"Archiv enthält auch private Daten und Noten. Zugriff auf die separate Bibliothek $($params.ArchiveDriveId) muss geprüft sein."}
        'Notebooks' {'Alle Abschnittszuordnungen und effektiven Zugriffsrechte der Schüler und Lehrkräfte müssen geprüft sein.'}
        'Pages' {'Veröffentlicht nur in der Quelle bereits veröffentlichte Seiten. Vorab Entwürfe im Ziel prüfen.'}
        'Repair' {'Legt fehlende, genehmigte Apps und Registerkarten an. Ändert nur die im Reparaturplan erfassten Felder von Dateien. Währenddessen keine Dateien bearbeiten.'}
        'Finalize' {'Kann ursprünglich öffentliche Teams im Ziel öffentlich machen und Teams oder Kanäle archivieren.'}
        default {'Dateizugriffe und Notizbuchrechte müssen geprüft sein. Übernahmegrenzen und mögliche Benachrichtigungen beachten.'}
    }
    if($params.UseMigrationApi -and $Schritt -in 'Import','Delta'){Write-Host '  Pilotmodus für historische Versionen mit verschlüsseltem temporärem Microsoft-Speicher.' -ForegroundColor Yellow}
    if($params.RestoreSiteAccess -and $Schritt -in 'Import','Delta'){Write-Host '  Im neuen Team auch Gruppen und zugeordnete Websiterechte für interne Konten übernehmen.' -ForegroundColor Yellow}
    Write-Host "  $warning" -ForegroundColor Yellow
    $typed=Read-Host "  Zum Bestätigen $($Schritt.ToUpperInvariant()) eingeben"
    if($typed -cne $Schritt.ToUpperInvariant()){Write-Host '  Abgebrochen. Keine Änderung.';return}
    $params.Apply=$true
    $params.AcceptLimitations=$true
    if($Schritt -eq 'Prepare'){$params.ConfirmRoster=$true}
    if($Schritt -in 'Import','Delta'){$params.ConfirmFileAccess=$true}
    if($Schritt -in 'Import','Delta','Notebooks'){$params.ConfirmNotebookAccess=$true}
    if($Schritt -in 'Publish','Work','Grades','Release','PrivateDrafts','WorkCopies'){$params.ConfirmAcademicActions=$true}
    if($Schritt -eq 'WorkCopies'){$params.ConfirmWorkingCopies=$true}
    if($Schritt -eq 'Archive'){$params.ConfirmArchiveAccess=$true}
    if($Schritt -eq 'Pages'){$params.ConfirmPagePublication=$true}
    if($Schritt -eq 'Repair'){$params.ConfirmRepair=$true}
    if($Schritt -eq 'Finalize'){$params.ConfirmVisibility=$true}
}
& (Join-Path $PSScriptRoot 'Teams.ps1') @params
