# Einrichtung und technische Grenzen

Das Paket arbeitet mit PowerShell 7.5 oder neuer, Microsoft Graph v1.0, SharePoint REST und Microsofts Anmeldebibliothek MSAL. Es ist für die öffentliche Microsoft-365-Cloud mit `graph.microsoft.com` und SharePoint Online ausgelegt. Für andere Cloudinstanzen müssen Anmelde- und Dienstadressen geprüft und angepasst werden.

## Kosten, Zugang und Schutz

Es wird kein kostenpflichtiges Migrationstool benötigt. Microsoft berechnet seit 25. August 2025 für die Teams-APIs keine nutzungsabhängigen Gebühren mehr. Das schließt keinen zusätzlichen Speicher und keine fehlenden Lizenzen ein. Prüfe bei A1 und A3 pro Quell- und Zielkonto die tatsächlich aktivierten Dienste, die Teams-Richtlinien und die Speicherquote. [Microsoft zur Abrechnung der APIs](https://learn.microsoft.com/en-us/graph/metered-api-list)

Installiere die benötigte Anmeldebibliothek in einer frischen PowerShell-Sitzung, falls sie noch fehlt. Im Offline-Test war das Layout der Version 2.42.0 verfügbar. Das Skript lädt die beiden benötigten Bibliotheken aus dem Modulordner. Bereits geladene ältere Graph- oder Azure-Module können Versionskonflikte verursachen.

```powershell
$PSVersionTable.PSVersion
Get-Module -ListAvailable Microsoft.Graph.Authentication
Install-Module -Name Microsoft.Graph.Authentication -RequiredVersion 2.42.0 -Scope CurrentUser -Repository PSGallery
```

Das Paket enthält keine Anmeldedaten. Auf macOS und Windows können Zertifikate je nach System und Speicheranbieter den lokalen Zertifikatsspeicher nutzen. Halte die PFX-Datei und die Konfiguration außerhalb der Exportordner. Verwende keine gemeinsam genutzten Konten oder Terminalprotokolle. Trenne schulisch autorisierte Datensicherungen von privaten oder allgemeinen Arbeitsumgebungen.

### Zertifikat auf macOS

Verwende im Regelfall die Zertifikatsanmeldung der Microsoft-Bibliothek. Auf macOS benötigt .NET für das übliche Laden privater Zertifikatsschlüssel ein Schlüsselbundobjekt. Falls beim Laden der PFX-Datei die Meldung über einen fehlenden Schlüsselbund erscheint, kannst du in der Auftragsdatei `PortablePfx = $true` setzen. Beim direkten Aufruf ergänzt du `-PortablePfx` zusammen mit `-CertificatePath`. [Microsoft zur plattformabhängigen Behandlung von Zertifikaten](https://learn.microsoft.com/en-us/dotnet/standard/security/cross-platform-cryptography)

Der optionale Weg verwendet dieselbe kennwortgeschützte PFX-Datei. Sie muss genau einen darin verschlüsselten RSA-Schlüssel ab 2048 Bit und ein gültiges passendes Zertifikat enthalten. Der PFX-Container muss kennwortgeschützt und integritätsgesichert sein. Die Höchstgröße für diese Variante ist 4 MiB. Verwende nur ein eigenes, vertrauenswürdiges App-Zertifikat. Die Datei bleibt vertraulich. Es ist kein Export eines unverschlüsselten Schlüssels erforderlich.

`Lib/PortablePfx.cs` wird nur für diesen Schalter mit `Add-Type` lokal geladen. Die .NET-Bibliothek liest den PFX-Container. MSAL ruft für die eigene App und den bestätigten Tenant eine kurzlebige signierte Client-Assertion ab. Der private Schlüssel wird vom Skript weder ausgegeben noch in einen Zertifikatsspeicher geschrieben. Wenn eure Richtlinien das Kompilieren lokaler Hilfsklassen untersagen, verwende den normalen Zertifikatsweg auf einem passend verwalteten Rechner. [MSAL-Client-Assertions](https://learn.microsoft.com/en-us/entra/msal/dotnet/acquiring-tokens/web-apps-apis/confidential-client-assertions) und [Microsofts Format für Zertifikatsnachweise](https://learn.microsoft.com/en-us/entra/identity-platform/certificate-credentials)

## Registrierungen je Tenant

1. Im Microsoft Entra Admin Center je Tenant eine organisationsinterne **App-Registrierung** für den Graph- und SharePoint-Zugriff anlegen. Für die Quelle eine eigene Registrierung mit Leseaufgaben verwenden. Notiere Verzeichnis-ID und Anwendungs-ID. Die Objekt-ID der Registrierung ist eine andere Kennung.
2. Unter **Zertifikate und Geheimnisse** den öffentlichen Zertifikatsteil der jeweiligen Registrierung hinzufügen. Im Auftrag gehören `TenantId`, `ClientId` und `CertificatePath` zum passenden Tenant. Der Assistent fragt das PFX-Kennwort verdeckt ab. Für SharePoint REST verlangt Microsoft bei App-Anmeldung ein Zertifikat. [SharePoint mit Entra-App und Zertifikat](https://learn.microsoft.com/en-us/sharepoint/dev/solution-guidance/security-apponly-azuread)
3. Unter **API-Berechtigungen** die benötigten **Anwendungsberechtigungen** hinzufügen und genehmigen. Graph und SharePoint sind zwei verschiedene Ressourcen. Mit `Sites.Selected` muss zusätzlich auf jeder betroffenen Website eine passende App-Zuweisung vorhanden sein. Das umfasst auch die separaten Websites privater und geteilter Kanäle. Neu erstellte Websites können erst nach ihrer Bereitstellung zugewiesen werden. [Ausgewählte Berechtigungen](https://learn.microsoft.com/en-us/graph/permissions-selected-overview)
4. Für interaktiven Zugriff eine öffentliche Client-App mit der Plattform **Mobile und Desktopanwendungen** und der Umleitungs-URI `http://localhost` einrichten. Dieselbe Desktop-App kann bei entsprechender Zustimmung für die beiden delegierten Anmeldungen im jeweiligen Tenant dienen. Verwende als `NotesAccount` und `TeacherAccount` den jeweiligen echten Anmelde-UPN. Browser-Anmeldung und die Richtlinien für mehrstufige Authentifizierung bleiben aktiv.
5. Genehmige ausschließlich den erforderlichen Umfang für die geplanten Daten. Begrenze die Laufzeit der Zugänge. Lass die Ziel-App während einer offenen Nachrichtenmigration bestehen. Entferne nicht mehr benötigte Berechtigungen erst nach Abschluss und Nachprüfung.

### Berechtigungen für den Pilot

Die Tabelle ist eine Startkonfiguration für die verwendeten Endpunkte. Sie ist kein in euren Tenants getesteter Minimalumfang. Optionen wie App-Installation und öffentliche Teams benötigen zusätzliche Rechte. Manche der hier genannten Anwendungsrechte sind tenantweit. Die Teamauswahl im Skript begrenzt den Ablauf, aber nicht die durch Microsoft erteilten Rechte der App. Vergleiche die gewählten Einträge mit der [Microsoft-Berechtigungsreferenz](https://learn.microsoft.com/en-us/graph/permissions-reference).

| Ressource und Zweck | Quelle | Ziel |
|---|---|---|
| Graph · Verzeichnis und Gruppen | `User.Read.All`, `Group.Read.All` | `User.Read.All`, `Group.Read.All`. Zum Wiederherstellen öffentlicher Sichtbarkeit zusätzlich `Group.ReadWrite.All` |
| Graph · Teams, Kanäle und Mitgliedschaften | `TeamSettings.Read.All`, `TeamMember.Read.All`, `ChannelSettings.Read.All`, `ChannelMember.Read.All` | `Team.Create`, `TeamSettings.ReadWrite.All`, `TeamMember.ReadWrite.All`, `Channel.Create`, `ChannelSettings.ReadWrite.All`, `ChannelMember.ReadWrite.All` |
| Graph · Nachrichten und Tags | `ChannelMessage.Read.All`, `TeamworkTag.Read.All` | `ChannelMessage.Read.All`, `Teamwork.Migrate.All`, `TeamworkTag.ReadWrite.All` |
| Graph · Apps und Registerkarten | `TeamsTab.Read.All`, `TeamsAppInstallation.ReadForTeam.All` | `TeamsTab.Read.All`, `TeamsTab.Create`, `TeamsAppInstallation.ReadForTeam.All`. Für die geplante Installation von Apps `TeamsAppInstallation.ReadWriteForTeam.All` und `AppCatalog.Read.All` |
| Graph · Dateien und Website | `Sites.Read.All` | `Sites.ReadWrite.All`, für die Erstellung von Listen und Bibliotheken `Sites.Manage.All` |
| Graph · Planner | `Tasks.Read.All` | `Tasks.ReadWrite.All` |
| Graph · Unterricht | `EduRoster.Read.All`, `EduAssignments.Read.All`, `EduCurricula.Read.All` | `EduRoster.Read.All`, `EduAssignments.ReadWrite.All`, `EduCurricula.ReadWrite.All` |
| Graph · Versteckte Mitgliedschaften | Bei Bedarf `Member.Read.Hidden` | Bei Bedarf `Member.Read.Hidden` |
| SharePoint REST · Vererbung, Rollen und Metadaten | Berechtigung zum Lesen der Rollen und Listeneigenschaften auf allen Quellwebsites | Berechtigung zum Schreiben der Zielobjekte, Verwalten der Einzelrechte und Aktualisieren der Metadaten |
| Graph · delegiertes OneNote | `Notes.Read.All` | `Notes.ReadWrite.All` sowie `Notes.Read.All` für Planung und Prüfung |
| Graph · delegierter Unterricht | `EduAssignments.Read` für zusätzliche Notenschlüssel und Gewichtungen | `EduAssignments.ReadWrite`, `EduCurricula.ReadWrite` sowie `EduAssignments.Read` für den Abgleich |

Für SharePoint REST kann eine auf die einzelnen Websites begrenzte Freigabe mit der Rolle `fullcontrol` nötig sein, um die Berechtigungen zuverlässig auszulesen und im Ziel zu setzen. Eine organisationsweite Berechtigung wie `Sites.FullControl.All` ist entsprechend weitreichend. Prüfe mit der zuständigen Stelle, welches Modell zulässig ist. Eine Beschränkung nur bei SharePoint REST schränkt parallel vergebene globale Graph-Rechte nicht ein.

Der eingeschränkte Graph-Modus unterstützt alternativ die verdeckte Eingabe des App-Geheimnisses. Setze dazu `SharePoint`, `EffektiveRechte`, `WebsiteRechte`, `Metadaten`, `Versionspakete` und `Website` auf `$false`. Ein solcher Vergleich hat einen eingeschränkten Umfang und bleibt gelb. Ohne REST werden keine abweichenden Einzelberechtigungen nachgebaut. Für die gewünschte umfassende Übertragung ist der Zertifikatsmodus vorgesehen.

## Vorbereitetes Ziel oder neues Team

Standardmäßig wird der Quellname für ein neues geschlossenes Team verwendet. Der Assistent öffnet ein ursprünglich öffentliches Team frühestens bei `Finalize` nach ausdrücklicher Bestätigung. Microsoft setzt für die Kursvorlage die Sichtbarkeit `HiddenMembership` fest. [Übersicht der Vorlagen](https://learn.microsoft.com/en-us/microsoftteams/get-started-with-teams-templates)

Unter `Zielvorgaben` kann eine `Ziele.json` stehen. Der Schlüssel ist immer die Quell-Team-ID. Gib nur IDs aus der aktuellen Auswahl an. Ein Eintrag mit Name ohne ID erzeugt ein neues Team mit diesem Namen. Ein Eintrag mit ID verwendet ein ausdrücklich vorbereitetes Ziel. Die Beispiel-IDs sind frei erfunden.

```json
{
  "aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa": {
    "name": "Fachschaft Mathematik"
  },
  "cccccccc-1111-4444-8111-cccccccccccc": {
    "id": "dddddddd-1111-4444-8111-dddddddddddd",
    "name": "Schulverwaltung"
  }
}
```

Ein bestehendes Team muss aktiv, geschlossen und vom selben Typ sein. Es darf nur den Hauptkanal haben. Verwende ein frisch erstelltes Team mit vorgesehenen Besitzern und ohne zusätzliche Mitglieder, Beiträge, Dateien, Planner-Pläne, Aufgaben oder Module. Der technische Vorabcheck deckt nicht jeden möglichen App- und Websitebestand ab. Einige Kursvorlagen legen selbst Systeminhalte an. Überschreibe diese nicht durch manuelles Umgehen der Prüfung. Für dynamische Gruppen oder Schutzbezeichnungen verlangt das Skript ein vorbereitetes Ziel. Richtlinie, Labelbedeutung und künftige Gruppenregeln sind separat zu prüfen.

### Direkter Aufruf für Administratoren

Der Assistent übergibt die Parameter an `Teams.ps1`. Prüfe sie mit `./Start.ps1 -Auftrag $auftragPfad -Schritt Plan -Vorschau` aus der [Anleitung](ANLEITUNG.md). Folgende Befehle zeigen dieselbe Vorgehensweise ohne Menü. Ersetze die gekennzeichneten Pfade, IDs und Konten. Die Beispiele benötigen PowerShell, weil sie Arrays und Parametersätze verwenden.

```powershell
$ablage = (Resolve-Path -LiteralPath (Read-Host 'Geschützter Arbeitsordner außerhalb von Git') -ErrorAction Stop).ProviderPath
$ordner = Join-Path $ablage 'Pilot-A'
$teamIds = @([guid]'aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa')
$quelle = @{
    TenantId        = '<Verzeichnis-ID Verwaltung>'
    ClientId        = '<App-ID Verwaltung>'
    CertificatePath = '<Pfad zur Quell-PFX>'
    NotesClientId   = '<Desktop-App-ID Verwaltung>'
    NotesAccount    = '<Quell-UPN mit Notizbuchzugriff>'
    TeacherClientId = '<Desktop-App-ID Verwaltung>'
    TeacherAccount  = '<Quell-UPN Lehrkraft>'
}
$ziel = @{
    TenantId        = '<Verzeichnis-ID Schule>'
    ClientId        = '<App-ID Schule>'
    CertificatePath = '<Pfad zur Ziel-PFX>'
    NotesClientId   = '<Desktop-App-ID Schule>'
    NotesAccount    = '<Ziel-UPN mit Notizbuchzugriff>'
    TeacherClientId = '<Desktop-App-ID Schule>'
    TeacherAccount  = '<Ziel-UPN Lehrkraft>'
}
$umfang = @{SharePoint=$true; RestoreSiteAccess=$true; KeepMetadata=$true; CopySiteContent=$true; CopyNotes=$true}
./Teams.ps1 -Mode Export -Path $ordner @quelle -TeamIds $teamIds -SharePoint -CheckEffectiveAccess -CheckSourceChanges
```

Für eine Gruppe ohne Unterricht entfallen die beiden `Teacher`-Einträge. Für die Vollübernahme von Unterrichtsdaten die Lehrkraft vor Erstellung des Plans festlegen. Schließe vor dem nächsten Schritt `Berechtigungen.xlsx` mit den geprüften Ziel-UPNs.

```powershell
$export = Read-Host 'Getrennt gesicherte Export-ID'
./Teams.ps1 -Mode Check -Path $ordner -ExpectedHash $export
./Teams.ps1 -Mode Plan -Path $ordner @ziel @umfang -ExpectedHash $export
```

Die folgenden Beispiele ändern den Zieltenant. Führe sie jeweils einzeln nach Prüfung aus. Die Aufrufe mit `-Apply` enthalten bereits die fachlichen Bestätigungsschalter. Im Gegensatz zum Menü fragt `Teams.ps1` diese Freigaben nicht noch einmal ab.

```powershell
$freigabe = @{
    Path         = $ordner
    ExpectedHash = $export
    ApprovedPlan = (Read-Host 'Geprüfte Plan-ID')
}
$schreiben = @{Apply=$true; AcceptLimitations=$true}
./Teams.ps1 -Mode Prepare @ziel @umfang @freigabe @schreiben -ConfirmRoster
```

Prüfe Konten, Kanalrechte und Zielwebsites. Weise der REST-App ggf. die Websites zu. Nutze anschließend das angelegte Journal.

```powershell
./Teams.ps1 -Mode Import @ziel @umfang @freigabe @schreiben -ConfirmFileAccess -ConfirmNotebookAccess -Resume
./Teams.ps1 -Mode Verify @ziel @freigabe -RequireGreen
```

| Option | Wirkung |
|---|---|
| `-TeamIds` oder `-AllTeams` | Quell-IDs als Array oder vollständiger Export. Bei Folgeschritten kannst du mit `-TeamIds` die Auswahl des Plans festlegen. Verwende durchgehend dieselbe Auswahl. |
| `-Certificate`, `-CertificatePath` oder `-PromptForSecret` | Zertifikatsobjekt mit privatem Schlüssel, PFX-Pfad mit sicherer Kennwortabfrage oder App-Geheimnis ohne REST. Genau eine Methode verwenden. |
| `-CopyNotes`, `-SharePoint`, `-KeepMetadata`, `-CopySiteContent`, `-RestoreSiteAccess`, `-UseMigrationApi`, `-AllowedAppIds` | Bei Plan, Prepare, Import und Delta identisch setzen. Die App-Liste enthält erlaubte Katalog- oder Manifest-IDs. |
| `-TeacherByCourse`, `-CourseTeachers` | Abweichende Lehrkraft je Kurs bei `Export` oder im Ziel ab `Plan`. Optionale Hashtabelle aus Quell-Team-ID und UPN. Bei `Import`, Unterrichtsschritten und Nachträgen die Zuordnung des Plans beibehalten. |
| `-CheckSourceChanges` | Nur `Export`. Vergleicht am Ende des jeweiligen Teams erneut lesbare Beiträge, Antworten, geteilte Zugriffe, Registerkarten, Ordnerlisten mit Versionskennungen, Aufgaben in Planner, Kursmaterialverweise, Abgaben, Bewertungsobjekte und Notizseiten. Es ist keine gemeinsame Momentaufnahme aller Dienste. |
| `-CheckEffectiveAccess` | Ausschließlich bei `Export` zusammen mit `-SharePoint`. Der Prüfauftrag bleibt über Manifest und Plan gebunden. |
| `-RequireGreen` | Bei `Verify` führen auch offene Hinweise zu einem Rückgabecode ungleich null. Bei `Finalize` blockieren alle offenen Punkte außer den im Bericht ausdrücklich als geplante Abschlussaktion markierten. `NurGruen` bestimmt den Rückgabecode von `Verify`. `Finalize` aktiviert die strikte Prüfung auch ohne Schalter. |
| `-RepairHash -ConfirmRepair` | `RepairPlan` schreibt lokal eine Liste mit Prüfsumme. `Repair` verlangt diese geprüfte ID zusätzlich zur üblichen Freigabe. |
| `-ConfirmPagePublication` | Gibt `Pages` für geeignete, bereits in der Quelle veröffentlichte Seiten frei. |
| `-SkipVersions`, `-SkipNotes` | Bewusste Einschränkung eines Exports. Nicht für den geplanten vollständigen Pilot verwenden. |
| `-WaitMinutes` | Wartezeit je Bereitstellungsprüfung von 1 bis 120 Minuten. Die Vorlage verwendet 20 Minuten. `-NoProgress` unterdrückt die laufende Fortschrittsanzeige. |
| `-Resume`, `-ContinueOnTeamError` | Bestätigte Schritte aus dem Journal übernehmen bzw. nach einem Teamfehler weitere unabhängige Teams prüfen. Bei unvollständiger Struktur oder Dateiübertragung stoppt die nächste Phase. |
| `-NotebookHash -ConfirmNotebookAccess` | Freigegebener Notizbuchplan und bestätigte tatsächliche Zugriffe für `Notebooks`. |
| `-ConfirmAcademicActions` | Zusätzliche Freigabe je Aufruf von `Publish`, `Work`, `Grades`, `Release`, `PrivateDrafts` oder `WorkCopies`. Bei `WorkCopies` zusätzlich `-ConfirmWorkingCopies`. Reihenfolge und Auswirkungen stehen in der Anleitung. |
| `-ArchiveDriveId -ConfirmArchiveAccess` | Separate geprüfte Dokumentbibliothek für `Archive`. Dieser Ablauf benötigt eine Export-ID und keine Importplan-ID. |
| `-PreviousPath -PreviousHash` | Bisherige Serie bei Nachtragsexport und `Compare`. Der Nachtragsplan und `Delta` benötigen zusätzlich `-PreviousPlan` und `-DeltaHash`. |
| `-ConfirmVisibility` | Zusätzliche Freigabe bei `Finalize`. Kontrolliere vorab Öffentlichkeit, Mitgliedschaften und Archivierung. |

## Fehler und Wiederaufnahme

**Bei Unsicherheit die Quelle erhalten und keine weitere Ausgabe freigeben.** Ein Zieltenant bietet keine übergreifende Transaktion über Teams, SharePoint, Planner, OneNote und Unterricht. Bereits angelegte Objekte bleiben bei einem Fehler erhalten.

| Beobachtung | Vorgehen |
|---|---|
| `401` oder `403` | Prüfe Anwendungs-ID, Tenant, Zertifikat, Zustimmung und API-Ressource. Bei OneNote und Unterricht auch das tatsächlich angemeldete Konto, seine Mitgliedschaft und seinen Zugriff prüfen. |
| `404` direkt nach einer Neuanlage | Bereitstellung abwarten. Prüfe, ob das Zielteam, die SharePoint-Website und der Ordner schon verfügbar sind. Der Assistent kann mit längerer Wartezeit fortsetzen. |
| `409` oder `412` | Name, Zeitkollision, vorhandene Objekte und Versionsstand prüfen. Keinen vorhandenen Inhalt löschen, um einen Konflikt zu umgehen. |
| `429` oder vorübergehender Serverfehler | Der HTTP-Client berücksichtigt Wartehinweise und wiederholt geeignete Leseanfragen. Bei Drosselung die Gruppe verkleinern. Schreibvorgänge mit unklarem Ausgang werden nicht pauschal wiederholt. |
| `Plan fehlt oder ist verändert` | Freigegebene Originaldatei sowie Plan- und Export-ID aus der getrennten Sicherung prüfen. Nach Beginn eines Imports keinen anderen Plan unter das bisherige Journal legen. |
| `Unklarer Schreibvorgang` | Den letzten offenen Vorgang aus dem betroffenen Journal ermitteln. Ziel mit der erwarteten Aktion vergleichen und den Erfolg anhand der Ziel-ID und der Microsoft-Protokolle klären. Keine automatische Wiederholung. |
| Ausstehender Migrationsmodus | Dieselbe Ziel-App und dasselbe Journal beibehalten. Erst nach vollständigem Verlauf abschließen. Ein unklarer Zustand erfordert eine fallbezogene Prüfung, ggf. mit Microsoft-Support. |
| Fehlende Notizabschnitte oder Schülerzugriff | Zielnotizbuch im Kurs einrichten. Geschützte Abschnittsgruppen vor der Zuordnung anlegen und für jeden Schüler prüfen. `NotebookPlan` neu erzeugen, die Benutzeransicht prüfen und den endgültigen Hash bestätigen. |
| Inzwischen veränderte Abgabe oder Note | Schreibschritte stoppen. Fachlich mit der zuständigen Lehrkraft entscheiden, welcher Stand verbindlich ist. Der Nachtrag überschreibt keine solche Korrektur. |

Pro Team dokumentiert `Import.jsonl` den Beginn und die bestätigten Ergebnisse der Schreibaktionen. `Archive.jsonl` gehört ausschließlich zum Archiv. `begin` kennzeichnet einen gestarteten Schritt, `done` ein bestätigtes Ergebnis, `reject` eine vom Dienst abgelehnte Anfrage. Ein offener Beginn ohne sicheres Ergebnis blockiert die Wiederaufnahme, auch bei `-Resume`. Die Anwendung bietet absichtlich kein blindes Zurücksetzen des Journals. Wenn das Ergebnis nicht sicher rekonstruiert werden kann, das betroffene Ziel isolieren und nach fachlicher Entscheidung einen neuen, sauberen Pilot mit neuem Ordner und eindeutigem Zielnamen verwenden.

`Serie.json` verweist auf die einzelnen Snapshots und deren Prüfsummen. `Serie.sha256` ist eine lokale Vergleichskopie. Für einen freigegebenen Schreibvorgang wird eine unabhängig gesicherte Export-ID benötigt. Die Prüfsummen erkennen Abweichungen zur geprüften Fassung, ersetzen jedoch weder Zugriffsrechte noch Signaturen. Nach `Verify` enthält `Pruefung-<Plan-ID>.json` das technische Gesamtergebnis. `technical=true` sagt nur aus, dass die technischen Prüfungen ohne harte Fehler abgeschlossen wurden. Prüfe auch `open`, `findings`, `targetGaps` und die Benutzeransichten.

Die aktuelle Zeit in der Konsole zeigt die Dauer des Laufs. Berichtsnamen und interne Zeitangaben verwenden UTC. Verzichte im regulären Betrieb auf `-Verbose` und auf ungeschützte Mitschriften. Diagnoseausgaben können Objekt-IDs, Dateinamen oder andere geschützte Informationen enthalten.

## Was die Microsoft-Schnittstellen erlauben

- Der Nachrichtenimport benötigt eine App mit `Teamwork.Migrate.All`. Dieselbe App eröffnet und beendet den Migrationsmodus. Zielautoren müssen im Zieltenant auflösbar sein. Nachrichten brauchen eindeutige Zeitstempel im Kanal. Bei einer Kollision innerhalb der Serie verschiebt das Skript Folgemeldungen um Millisekunden. [Nachrichtenimport](https://learn.microsoft.com/en-us/microsoftteams/platform/graph-api/import-messages/import-external-messages-to-teams) und [Start der Kanalmigration](https://learn.microsoft.com/en-us/graph/api/channel-startmigration?view=graph-rest-1.0)
- Microsoft beschreibt die Importschnittstelle für Nachrichten aus externen Systemen. Daraus folgt keine Zusage für einen synchronen Wechsel zwischen zwei Teams-Tenants. Föderierte Inhalte, kanalübergreifende Veröffentlichungen und von SharePoint generierte Freigabelinks sind vom dokumentierten Importumfang ausgenommen. Beiträge mit föderierter, nicht unterstützter oder ausdrücklich fremder Absenderidentität und zugehörige Antworten werden nur archiviert. Eine solche Erwähnung im lokalen Beitrag bleibt normaler Text. Bis zu 250 zuordenbare Reaktionen werden ausgewählt. Die übrigen bleiben im Archiv. Die Zielprüfung kontrolliert die Absender und, wenn mitgeliefert, den zugehörigen Tenant. Eine solche Abweichung im Ziel sperrt den Abschluss. Die Prüfung kann keine Herkunft feststellen, die der Dienst nicht liefert. [Unterstützter Importumfang](https://learn.microsoft.com/en-us/microsoftteams/platform/graph-api/import-messages/import-external-messages-to-teams) und [Identität eines Benutzers in Teams](https://learn.microsoft.com/en-us/graph/api/resources/teamworkuseridentity?view=graph-rest-1.0)
- Microsoft kann Dateiversionen abhängig vom Dienst und der Aufbewahrung bereits entfernt haben. Graph liefert die noch verfügbaren Stände. Das Skript spielt die Binärstände erneut ein und kann letzte Metadaten setzen. Die neue Historie bleibt eine Zielhistorie. [Dateiversionen](https://learn.microsoft.com/en-us/graph/api/driveitem-list-versions?view=graph-rest-1.0)
- Die OneNote-API erfordert eine delegierte Anmeldung. Die freigegebene Person muss tatsächlich Zugriff auf die jeweiligen Notizbücher haben. Die API arbeitet beim Neuaufbau mit HTML und Ressourcen. [OneNote in Microsoft Graph](https://learn.microsoft.com/en-us/graph/integrate-with-onenote)
- Für verschiedene integrierte Registerkarten, darunter Planner, Forms und OneNote, unterstützt Graph keine native Konfiguration. Deshalb müssen einzelne Registerkarten im Client verbunden werden. [Integrierte Registerkarten](https://learn.microsoft.com/en-us/graph/teams-configuring-builtin-tabs)
- Die Planner-API unterstützt Basispläne. Premium-Pläne und deren Aufgaben sind dort nicht verfügbar. Solche Pläne und externe Inhalte direkt im Dienst prüfen. [Planner-Übersicht](https://learn.microsoft.com/en-us/graph/api/resources/planner-overview?view=graph-rest-1.0)
- Bei Kursmaterialien werden auch verwaltete Bibliotheken der Klasse in der Laufwerksliste berücksichtigt. Verweise auf fremde Speicherorte lösen keine beliebigen Downloads aus. [Auflistung der Laufwerke](https://learn.microsoft.com/en-us/graph/api/drive-list?view=graph-rest-1.0)
- Abgabeobjekte entstehen bei Veröffentlichung. Ihr Status wird durch Aktionen gesteuert. Lehrkräfte können für Lernende abgeben. Ein historischer Originalvorgang mit identischem Zeitstempel entsteht dadurch nicht. Bewertungsänderung und Rückgabe sind getrennte Aktionen. [Abgabeobjekt](https://learn.microsoft.com/en-us/graph/api/resources/educationsubmission?view=graph-rest-1.0), [Abgabe auslösen](https://learn.microsoft.com/en-us/graph/api/educationsubmission-submit?view=graph-rest-1.0) und [Bewertung ändern](https://learn.microsoft.com/en-us/graph/api/educationoutcome-update?view=graph-rest-1.0)

## Prüfung der SharePoint-Websites

Im umfassenden Modus ruft der Export pro zugeordneter Website die Webrollen, die Eigentümer-, Mitglieder- und Besuchergruppen sowie direkte Benutzer zugewiesener SharePoint-Gruppen ab. Die Excel-Ansicht `Dateirechte` enthält diese Zuordnungen. Direkte persönliche Berechtigungen außerhalb der Teams-Rollen werden nicht automatisch als Teammitgliedschaften vergeben.

Vor der Übernahme und beim späteren Vergleich prüft das Skript die im Ziel gelieferten Website-Prinzipale. Zu breite Zugriffe im geschlossenen Ziel, unbekannte Zielgruppen, eine Teamgruppe auf einer geschützten Kanalwebsite oder nicht passende Rollen können die Übertragung blockieren. Prüfe dann die Website aus dem Bericht von `Prepare` und die Berechtigungen vor Ort. Eine zusätzliche Berechtigung wird nie automatisch entfernt. Indirekte Freigaben, besondere Microsoft-Dienstprinzipale, Websiteadministratoren, organisationsweite Richtlinien und vom Client nachgeladene App-Daten erfordern weiterhin einen Test mit echten Konten.

Die Zuordnung der Microsoft-365-Gruppen folgt dem von Microsoft beschriebenen Unterschied zwischen Besitzer- und Mitgliedskennung. [Berechtigungen der verbundenen SharePoint-Website](https://learn.microsoft.com/en-us/sharepoint/dev/transform/modernize-connect-to-office365-group-permissions)

Mit `WebsiteRechte` erzeugt der Import in einem **vom Skript neu angelegten Team** bei Bedarf eigene SharePoint-Gruppen mit eindeutig aufgelösten direkten Mitgliedern. Bereits vorhandene Gruppen müssen einschließlich ihrer Einstellungen und Mitglieder passen. Nur in der Hauptwebsite kommen Zuweisungen für eigene Gruppen oder direkte interne Teammitglieder infrage. Besitzerrechte und die in Teams verwalteten Gruppen werden dabei nicht neu vergeben. Die Zuordnung vergleicht den Rollentyp und beide Teile der Berechtigungsmaske. Bei eigenen Berechtigungsstufen muss auch die Bezeichnung passen. Auf Kanalwebsites erweitert das Skript keine Websiterollen.

`EffektiveRechte` verwendet `GetUserEffectivePermissions` an Website, Dokumentbibliothek und unterstützten Ordnern bzw. Dateien mit eigener Vererbung. Es prüft die zum Bereich erfassten Konten, einschließlich der Team- und Kanalmitglieder und der erkannten direkten Empfänger. Eine unlesbare Antwort ist ein Fehler. Zusätzliche Bits im Ziel stoppen die Dateiübertragung bei der jeweiligen Prüfung. Fehlen Bits, bleibt der Befund offen. Ein Nichtmitglied mit Leserecht auf einer geschützten Kanalwebsite löst einen Fehler aus. Bei mehreren Tausend Einzelrechten oder großen Klassen kann dies entsprechend lange dauern. Das Verfahren erkennt keine nicht erfassten Personen über unbekannte externe Identitäten und ist kein Test im Browser des Schülers. [Effektive Rechte in SharePoint](https://learn.microsoft.com/en-us/dotnet/api/microsoft.sharepoint.client.web.getusereffectivepermissions?view=sharepoint-csom) und [Bedeutung der Rechte](https://learn.microsoft.com/en-us/dotnet/api/microsoft.sharepoint.client.permissionkind?view=sharepoint-csom)

Für Kursmaterialien im Primärkanal prüft der Import den vorhandenen Ordner, seine eindeutige Lage, die getrennten Berechtigungen, den Kurs mit Lehrkräften und die Leserechte ohne Bearbeitungsrechte für Schüler. Auch fehlende Rechte stoppen hier den Upload. Die Namen `Kursmaterialien`, `Klassenmaterialien` und `Class Materials` bezeichnen je nach Sprache denselben Zweck. Nur ein eindeutiger Ordner ist zulässig. Arbeits- und Abgabeordner bleiben den Education-Schritten vorbehalten. [Kursmaterialien und Schreibschutz](https://support.microsoft.com/de-de/teams/education/use-folders-to-create-read-only-files-for-students-or-other-team-members)

## Native Dateiversionen

**Dieser Zusatz ist im Auslieferungszustand aus.** Die lokale Prüfung hat den Paketaufbau, einen simulierten verschlüsselten Transport und die Verarbeitung der Antworten geprüft. Es liegt kein Nachweis vor, dass euer SharePoint das Paket, die Berechtigungen oder alle historischen Metadaten akzeptiert. Verwende zuerst eine neue, isolierte Testwebsite mit unkritischen Beispielfassungen. Plane die Freigabe der Daten für den temporären Microsoft-Speicher ein. Die von SharePoint bereitgestellten Container gehören laut Microsoft zur Grundleistung von SharePoint Online. Der Schalter beauftragt keinen vollständigen Websiteumzug und setzt kein eigenes Azure-Abonnement voraus. [Von SharePoint bereitgestellter Speicher](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-api-azure-container-and-queue)

1. Exportiere mit SharePoint und allen Versionen. Setze `Versionspakete = $true` vor dem ersten Plan in einer eigenen Pilotserie. Bei direkten Aufrufen gehört `-UseMigrationApi` zusammen mit `-SharePoint -KeepMetadata` in `Plan`, `Prepare` und `Import` bzw. den passenden Nachtrag.
2. Geeignet sind Dateien mit geerbten Rechten, mehreren vollständigen Fassungen, steigenden Versionsnummern, auflösbaren Bearbeitern und Zeitstempeln. Ungeeignete Dateien laufen über den Graph-Import. Prüfe in diesem Fall mögliche Unterschiede der Historie.
3. Der Import reserviert ein leeres Objekt unter einem temporären Namen. Das Paket verweist nur auf diese zuvor geprüfte Reservierung. Die Schnittstelle kann bestehende Inhalte ersetzen. Halte die Zielbibliothek frei von parallelen Bearbeitungen. Der Transport verschlüsselt die Inhalte und XML-Dateien mit dem von SharePoint bereitgestellten Schlüssel. Weder Schlüssel noch temporäre Speicher-URLs gehören in das Journal. [Inhaltspakete](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-content-package), [Manifest](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-manifest) und [Anforderungen an die Verschlüsselung](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-api-encryption)
4. Das Skript verfolgt eine bestätigte Auftrags-ID bis zum Abschluss. Bei einem Zeitlimit mit `-Fortsetzen` den schon bekannten Auftrag prüfen. Bei unklarer Übermittlung ohne Bestätigung keine zweite Einreichung starten. Erst nach dem Rücklesen und der Inhaltskontrolle wird die reservierte Datei auf den freien Zielnamen umbenannt. [Auftragsschnittstelle](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-api-reference) und [Fortschritt](https://learn.microsoft.com/en-us/sharepoint/dev/apis/migration-job-progress-api-reference)
5. Vergleiche unter `Verify` Anzahl, Reihenfolge, Hashes und gelieferte Versionsdetails sowie Autor und Zeit des aktuellen Dokuments. Kontrolliere die Versionsansicht direkt in SharePoint. Warnungen des Auftrags, zusätzliche Versionen oder abweichende historische Metadaten bleiben sichtbar. Die Reparatur von Endmetadaten stellt keinen früheren Bearbeiter einer historischen Fassung wieder her.

## Weitere Nachweise und Grenzen

- **Geteilte Kanäle.** Das Skript vergleicht das Hostteam, die empfangenden Teams im Plan, die erlaubten Mitglieder und die vom Dienst gelieferten tatsächlichen Mitglieder. Fehlt die Freigabe, muss das Hostteam sie in Teams einrichten. [Freigabeobjekt](https://learn.microsoft.com/en-us/graph/api/resources/sharedwithchannelteaminfo?view=graph-rest-1.0) und [Teilnehmer eines Kanals](https://learn.microsoft.com/en-us/graph/api/channel-list-allmembers?view=graph-rest-1.0)
- **Ankündigungen, Code und Zitate.** Passiv eingebettete JSON-Inhalte der Typen `application/vnd.microsoft.card.announcement` und `application/vnd.microsoft.card.codesnippet` sowie ein `messageReference` mit belegbarer Nachricht im selben Kanal werden als Anlage versucht. Die Übernahme verweigert mehrdeutige Verweise, eingebettete Aktionen und externe Ressourcen. Bei einem Zitat muss die Quellperson mit dem ursprünglichen Beitrag übereinstimmen. Die Ziel-ID und das zugeordnete Konto werden im Ergebnis erneut geprüft. Aussehen und Clientunterstützung erfordern den Pilot. [Nachrichten und Anlagen](https://learn.microsoft.com/en-us/graph/teams-messaging-overview) und [Anlagentypen](https://learn.microsoft.com/en-us/graph/api/resources/chatmessageattachment?view=graph-rest-1.0)
- **Anlagen.** Nur eine eindeutig identifizierte Zieldatei mit passender URL und eindeutiger Dokument-ID wird als native Dateireferenz versucht. Kontrolliere, ob der Migrationsmodus die Darstellung akzeptiert. Ein bloßer Weblink bleibt als Unterschied ausgewiesen. Standortgebundene URLs in HTML werden nur bei eindeutiger bekannter Zuordnung ersetzt. Externe Freigabetokens werden nicht neu erzeugt. [Beispiel für eine Dateireferenz](https://learn.microsoft.com/en-us/graph/api/chatmessage-post?view=graph-rest-1.0#example-4-send-a-message-with-file-attachment-in-it)
- **Planner.** Die von Microsoft vergebenen Zeichenfolgen zur Sortierung sind relativ. Der Vergleich prüft die Reihenfolge der zuordenbaren Objekte. Fehlende oder widersprüchliche Daten bleiben offen. [Sortierung in Planner](https://learn.microsoft.com/en-us/graph/api/resources/planner-order-hint-format?view=graph-rest-1.0)
- **OneNote.** Die zusätzliche Originalsicherung akzeptiert nur einen bestätigten Notizbuchordner auf der zugeordneten Website und prüft das Verzeichnis vor und nach dem Download. Die ZIP-Datei im zugriffsgeschützten Arbeitsordner enthält die gefundenen `.one`-, `.onetoc2`- und `.onetemp`-Dateien. Sie ist eine zusätzliche Kopie und darf nicht als gewöhnlicher Ordner in die Dokumentbibliothek hochgeladen werden. Ihre Vertraulichkeit hängt vom Speicherort ab. Das Zielnotizbuch entsteht über die API für Abschnitte und Seiten. Für die Abschnittsrechte wird `links.oneNoteClientUrl` aufgelöst. Anhand der Webadresse des Buches, des bestätigten SharePoint-Dateipfads und der eindeutigen Datei-ID ermittelt das Skript den Listeneintrag. Mit `-CheckEffectiveAccess` werden die Berechtigungsmasken pro erfasstem Konto vor dem Seitentransfer und erneut in `Verify` verglichen. Dateien im Original-ZIP ohne eindeutig zugehörigen sichtbaren Abschnitt bleiben auffällig. Externe Freigaben, Links und Personen außerhalb der erfassten Konten weiterhin gesondert prüfen. [Abschnitte und Links](https://learn.microsoft.com/en-us/graph/api/resources/onenotesection?view=graph-rest-1.0), [Abschnitt mit Notizbuchbezug abrufen](https://learn.microsoft.com/en-us/graph/api/onenotesection-get?view=graph-rest-1.0), [Dateien über ihren SharePoint-Pfad ansprechen](https://learn.microsoft.com/en-us/sharepoint/dev/solution-guidance/supporting-and-in-file-and-folder-with-the-resourcepath-api), [Migration von OneNote-Inhalten](https://learn.microsoft.com/en-us/sharepoint/dev/apis/onenote-migration-service) und [Abschnitte in Gruppen erstellen](https://learn.microsoft.com/en-us/graph/api/sectiongroup-post-sections?view=graph-rest-1.0)
- **Aufgaben.** `PrivateDrafts` ändert nur passende Entwürfe nach der Rückgabe. Prüfe mit getrennten Konten, ob der veröffentlichte Wert unverändert ist. `WorkCopies` erkennt nur eindeutig über die Abgabe, Ressourcen, Dateityp und vorher protokollierte Zieldatei gebundene Arbeitsstände. Stimmen die Dateikennung, Elternordner oder der Inhalt nicht mehr, stoppt das Skript. [Bewertung und Veröffentlichung](https://learn.microsoft.com/en-us/graph/api/resources/educationpointsoutcome?view=graph-rest-1.0) und [Rückgabe](https://learn.microsoft.com/en-us/graph/api/educationsubmission-return?view=graph-rest-1.0)
- **Website.** `Pages` kontrolliert den Entwurf erneut. Nur wenn die in der Quelle veröffentlichte Seite, der Zielinhalt und die Zugriffe zur Freigabe passen, fordert das Skript die Veröffentlichung an. Ein Genehmigungsverfahren kann sie verzögern. [Seite veröffentlichen](https://learn.microsoft.com/en-us/graph/api/sitepage-publish?view=graph-rest-1.0)
