# Teams aus der Verwaltung in die Schule übernehmen

**Version 3. Beginne mit einem Testteam und erfundenen Daten.** Das Paket kann den Quelltenant auslesen und im Schultenant neue Teams aufbauen. Ein vollständiger Abgleich mit eurer Microsoft-365-Umgebung steht noch aus. Lass die Quelle erhalten, bis ihr die Abnahme für jedes Team abgeschlossen habt.

Die Skripte bearbeiten die gewählten Teams und die zugehörigen Dienste. Sie verarbeiten keine Direktchats, Postfächer oder persönlichen Laufwerke. Zu einem Team gehörende Dokumentbibliotheken liegen in SharePoint. Auf sie greift das Skript über die Graph-Ressource `drive` zu.

Eine [Excel-Beispieldatei für zwei Kurse](Beispiele/Berechtigungen.xlsx), eine [Konsolenvorschau](Beispiele/Konsole.png), ein [vollständig geprüfter Beispielkurs](Beispiele/Zielpruefung.html), ein [Beispiel mit offenen Punkten](Beispiele/Nacharbeit.html) und das [Offline-Prüfprotokoll](TESTS.md) liegen bei. Alle enthalten ausschließlich Testdaten. Für einen echten Umzug verwendest du die `Berechtigungen.xlsx` aus dem jeweiligen Exportordner.

## In zwei Minuten ausprobieren

Öffne PowerShell ab Version 7.5 im Ordner mit `Start.ps1`. Im Repository heißt dieser Ordner `M365-Teams-Migration`. Wenn du die ZIP-Datei verwendest, entpacke sie vorher vollständig. Im macOS-Terminal startest du PowerShell mit `pwsh -NoProfile`. Die Demo benötigt kein Modul, keine Zugangsdaten und keinen Internetzugang.

```powershell
./Start.ps1 -Schritt Demo -Ordner ./Probe
```

Öffne in `Probe` den HTML-Bericht und `Berechtigungen.xlsx`. Trage unter **Konten** nur in der gelben Spalte **C** für jede Person einen eigenen fiktiven Ziel-UPN ein. Verwende etwa `anna@schule.example`, `ben@schule.example` und `cara@schule.example`. Speichere und schließe die Mappe.

```powershell
./Start.ps1 -Schritt Check -Ordner ./Probe
./Start.ps1 -Schritt Status -Ordner ./Probe
```

Die Demo ist für Online-Schritte gesperrt. Mit `./Teams.ps1 -Mode Demo -Path ./Probe50 -DemoTeams 50` lässt sich eine größere Serie erzeugen. Verwende jedes Mal einen neuen Ordner.

```powershell
./Tests/Selbsttest.ps1
```

Der Selbsttest legt temporäre Testdaten an, simuliert Microsoft-Antworten und prüft auch absichtlich falsche Zuordnungen. Er räumt danach seinen eigenen Testordner auf. Ein bestandener Test bestätigt den Programmablauf unter diesen Annahmen. Er sagt nichts über Lizenzen, Richtlinien und reale Serverantworten eurer Schule aus.

## Was „1:1“ hier bedeutet

Das Ziel ist dieselbe benutzbare Struktur mit zugeordneten Konten und nachprüfbaren Inhalten. Microsoft legt neue Objekt-IDs, URLs und Dienstereignisse an. Historische Benachrichtigungen, Berechnungen, Teilen-Links, Freigaben, App-Daten und frühere Bearbeitungsstände lassen sich nicht pauschal wiederherstellen. **Archiviert** bedeutet, dass ein lesbarer Quelldatensatz gesichert wurde. Bei einem externen Verweis kann das nur der Link sein. Die Skripte geben dadurch keine Garantie für den Fortbestand externer Inhalte.

| Bereich | Was der Import tut | Was du vor der Abnahme prüfst |
|---|---|---|
| Team | Erstellt ein geschlossenes Team mit passender Vorlage oder verwendet ein ausdrücklich zugeordnetes leeres Team. Übernimmt viele Einstellungen, Teamfoto, Mitglieder, Besitzer und Standardtags. | Vorlage, Sperren, dynamische Mitgliedschaft, Schutzbezeichnungen, Gasteinstellungen und Schulfunktionen. Öffentliche Sichtbarkeit erst beim Abschluss. |
| Kanäle | Legt Standardkanäle, private Kanäle und im Team gehostete geteilte Kanäle an. Prüft direkte Mitglieder, Besitzer, Kanaltyp und die tatsächlichen Dateiordner. | Mit einem Nichtmitglied den Zugriff auf einen privaten Kanal und einen direkten Dateilink testen. Eingehende und teamübergreifende Freigaben beim jeweiligen Host erneuern. Mit beiden Teams in derselben Serie kann `Verify` die Freigabe und indirekte Mitglieder auf beiden Seiten prüfen. |
| Kanalverlauf | Importiert zuordenbare Beiträge und Antworten mit Autor und Zeit, Betreff, unterstützten Erwähnungen, Inlinebildern und bis zu 250 Reaktionen. Ordnet bekannte Links neu zu, überträgt rein eingebettete Ankündigungskarten, Codeausschnitte und belegbare Zitate desselben Kanals und baut Dateianlagen bei eindeutiger Ziel-ID und passender Datei-URL wieder als Anlage auf. | Originalzeit bei Millisekundenkollisionen, externe Links, Karten, Systemereignisse, gelöschte oder bearbeitete Beiträge sowie Formatierung prüfen. Dateianlagen können als Link erscheinen. Beiträge mit erkennbar föderierten Absendern und Antworten darauf bleiben im Archiv. |
| Dokumente | Sichert lesbare Dateiinhalte und Versionen, spielt übertragbare Stände in Reihenfolge ein, vergleicht Inhalte per SHA-256 und kann Endmetadaten setzen. | Versionsnummern, historische Bearbeiter, Zeitstempel, Kommentare, Genehmigungen und geschützte Dateien prüfen. Zusätzliche Zielversionen sind möglich. Für die native Historie gibt es einen getrennt aktivierbaren Pilotmodus. |
| Dateirechte | Prüft Websiterollen, direkte Personen, Mitglieder zugewiesener SharePoint-Gruppen und die Vererbung. Übernimmt unterstützte Einzelrechte vor dem Hochladen des Inhalts. Prüft mit `EffektiveRechte` die von SharePoint berechneten Rechte. Erstellt in neuen Teams unterstützte eigene Gruppen und direkte Websiterollen. | In SharePoint tatsächliche Gruppenmitglieder, Websitezugriff, Links, Sondergruppen, Ordner mit eigenen Rechten und Kursordner gesondert prüfen. Unklare Objekte bleiben im Export. |
| Teamwebsite | Überträgt unterstützte weitere Bibliotheken, einfache Listen mit Einträgen und Anhängen sowie unterstützte Seiten als Entwürfe. `Pages` veröffentlicht auf Wunsch geprüfte Seiten, die schon in der Quelle veröffentlicht waren. | Webparts, Nachschlagefelder, Formulare, besondere Spaltentypen, Navigation, Berechtigungen und Veröffentlichungszustand abgleichen. |
| Planner | Rekonstruiert zugängliche Gruppenpläne, Buckets, Aufgaben, Zuordnungen, Fortschritt, Termine, Kategorien, Checklisten, unterstützte Verweise und vergleichbare Reihenfolgen auf Listen und Boards. | Ansichten, Reihenfolge, Dateien, Kommentare, Premium-Pläne, Abhängigkeiten und Spezialfunktionen direkt in Planner prüfen. |
| OneNote | Baut zugängliche normale Notizbücher, Gruppen, Abschnitte und Seiten mit lesbaren eingebetteten Dateien auf. Bei geschützten Büchern schlägt `NotebookPlan` anhand der Pfade und Konten passende Abschnitte vor. Wenn der Originalordner verlässlich zuzuordnen ist, sichert der Export zusätzlich die OneNote-Originaldateien als ZIP. | Abschnittsrechte, Unterseiten, Freihand, Layout, Seitenreihenfolge, Versionsverlauf und mehrdeutige Personen prüfen. |
| Kursmaterialien | Übernimmt lesbaren Unterrichtsstoff in einen leeren, bereits geschützten Ordner des Primärkanals. Prüft die Kursliste, die Rollen und den Schreibschutz. | Im Ziel als Schüler öffnen und einen Bearbeitungsversuch mit Testmaterial machen. Der Systemordner behält seinen vom Dienst vergebenen Namen und seine Verwaltungsdaten. |
| Unterricht | Erstellt unterstützte Schulaufgaben und Kursmodule mit Material zunächst als Entwürfe. Übernimmt unterstützte Kategorien, Raster, Bewertungsschemata, Abgabedateien, Punkte und Feedback in getrennten Schritten. | Empfänger, Sichtbarkeit, ursprüngliche Fristen, neue Ereignisse, veröffentlichte und private Noten sowie berechnete Gesamtnoten mit der Lehrkraft prüfen. |
| Apps und Registerkarten | Installiert nur explizit erlaubte Apps. Baut unterstützte Datei-, Website- und Bibliotheksregisterkarten auf. Verwendet bei eindeutigem Ziel teilweise Weblinks. | Native Planner- und OneNote-Tabs, Drittanbieter, Forms, Whiteboards, Loop, Power Apps, Workflows und dienstspezifische Daten einzeln abnehmen. Eine App-Installation überträgt keinen Anbieter-Datenbestand. |

Die technischen Regeln und Links zu Microsoft stehen in [TECHNIK.md](TECHNIK.md). Die [Abnahmeliste](ABNAHME.md) kannst du für jedes Team kopieren.

## Den ersten echten Pilot vorbereiten

1. Verwende zunächst ein eigenes Testteam im Verwaltungstenant mit einem privaten Kanal, einem Beitrag mit Antwort und Bild, zwei Dateiversionen und einem Testkurs. Nimm fiktive Schülerkonten. Verwende keinen aktiven Jahrgang als ersten Versuch.
2. Lege zu allen Personen im Schultenant ein aktives Gegenkonto mit den benötigten Diensten an. Das gilt auch für Gäste, frühere Autoren und Personen aus Einzelberechtigungen. Weise frühere Beiträge keiner unbeteiligten Person zu.
3. Richte die getrennten Registrierungen für Quelle und Ziel gemäß [TECHNIK.md](TECHNIK.md) ein. Für den vollen Umfang brauchst du die App-Anmeldung mit Zertifikaten und die interaktiven Anmeldungen für OneNote und Unterricht. Globaler Administrator in beiden Tenants erleichtert die Einrichtung. Einige Vorgänge erfordern zusätzlich ein tatsächlich berechtigtes Nutzerkonto.
4. Lege die Arbeitsordner lokal auf einem verschlüsselten, zugriffsbeschränkten Datenträger mit Platz für alle Dateiversionen und einen zweiten Export an. Keine allgemeine Teamablage, Synchronisation oder Freigabe. Die Dateien, Excel-Mappen, Berichte und Journale sind **nicht selbst verschlüsselt**. Sie können private Beiträge, Schülerdaten und unveröffentlichtes Feedback enthalten.
5. Wähle für den Auftrag einen **bereits vorhandenen, geschützten Ordner außerhalb des Git-Repositories**. Lass die mitgelieferte Konfigurationsvorlage und die Beispielmappen unverändert. Verwende je Pilot oder Freigabegruppe eine eigene Datei. Trage keine Kennwörter, privaten Schlüssel oder Tokens ein.

```powershell
$ablage = (Resolve-Path -LiteralPath (Read-Host 'Geschützter Arbeitsordner außerhalb von Git') -ErrorAction Stop).ProviderPath
$auftragPfad = Join-Path $ablage 'Auftrag.psd1'
if (Test-Path -LiteralPath $auftragPfad) { throw 'Auftragsdatei existiert bereits.' }
Copy-Item -LiteralPath ./Auftrag.Beispiel.psd1 -Destination $auftragPfad -ErrorAction Stop
./Start.ps1 -Auftrag $auftragPfad -Schritt Inventory -Vorschau
```

Bearbeite die Kopie in der geschützten Ablage. `-Vorschau` zeigt nur die ausgewählten Argumente an. Die Option führt keine Prüfung gegen Microsoft 365 durch. `./Start.ps1 -Auftrag $auftragPfad` öffnet ein nummeriertes Menü. Je Start läuft genau ein Schritt. Die Beispiele verwenden dieselbe PowerShell-Sitzung. Nach einem Neustart setze `$ablage` und `$auftragPfad` wieder auf die vorhandenen Pfade und überspringe das Kopieren.

### Die wichtigsten Angaben in Auftrag.psd1

| Feld | Inhalt |
|---|---|
| `Ordner`, `Inventar` | Zwei verschiedene, zunächst nicht vorhandene Ordner. Relative Pfade beginnen am Verzeichnis der Konfiguration. |
| `Quelle`, `Ziel` | Jeweils Tenant-ID, Anwendungs-ID, Pfad zur PFX-Datei und die benötigten Desktop-App-IDs mit Konten. |
| `TeacherByCourse`, `CourseTeachers` | Im Abschnitt `Quelle` bzw. `Ziel` optional verschiedene Lehrkräfte in derselben Serie verwenden. Für jede Seite gelten die UPNs des jeweiligen Tenants. |
| `QuellTeams` | Array der gewünschten Quell-Team-GUIDs. Zum Beispiel `@('aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa')`. |
| `AlleTeams` | Für den Pilot auf `$false` lassen. Bei `$true` muss `QuellTeams` leer sein. |
| `Auswahl` | Optional eine Teilmenge der bereits exportierten Quell-IDs für Prüfung, Plan, Import und Folgeschritte. Leeres Array verarbeitet alle exportierten Teams. |
| `AusgeschlosseneQuellkonten` | Bewusst ausgeschlossene Quell-IDs für ein privates Standardteam mit Standardkanälen. Die Ziel-UPNs dieser Konten bleiben leer. |
| `Zielvorgaben` | Optionaler Pfad zu einer JSON-Datei für eindeutige eigene Zielnamen oder vorab angelegte leere Teams. |
| `PortablePfx` | Bei einem fehlenden macOS-Schlüsselbund auf `$true` setzen. Verwende eine kennwortgeschützte RSA-PFX wie in [TECHNIK.md](TECHNIK.md) beschrieben. |
| `SharePoint`, `Metadaten`, `Website`, `Notizbuecher` | Die Vorlage aktiviert den umfassenden Modus. Die ersten drei Schalter gehören zusammen. |
| `Quellvergleich` | Aktiv. Vor Abschluss jedes Exports die Verzeichnisse, Kanalbeiträge und weitere ausgewählte Daten des gerade gelesenen Teams erneut vergleichen. |
| `EffektiveRechte` | Die Vorlage prüft pro Konto die Website, die Bibliotheken und die Objekte mit eigenen Berechtigungen. Das kann viele Anfragen erfordern. Für die Übernahme des Kursmaterialordners erforderlich. |
| `WebsiteRechte` | Übernimmt eng begrenzte, eindeutig zuordenbare eigene SharePoint-Gruppen und Rollen. Auf einem vorbereiteten fremden Ziel wird keine bestehende Gruppe umgebaut. |
| `Versionspakete` | Standardmäßig aus. Test mit der SharePoint-Migrationsschnittstelle für geeignete Dateien. Vor dem Einschalten [die Voraussetzungen](TECHNIK.md#native-dateiversionen) lesen. |
| `NurGruen` | In der Vorlage aktiv. Gelbe Punkte führen bei `Verify` zu einem Rückgabecode ungleich null. `Finalize` prüft unabhängig von dieser Option immer streng. |
| `Apps` | Liste der einzeln geprüften App-IDs. Leer bedeutet keine zusätzlichen Installationen. Bereits installierte Apps werden berücksichtigt. |
| `Farbschema` | `Auto`, `Dark`, `Light` oder `Plain`. Für Logdateien ist `Plain` geeignet. |
| `ExportId`, `PlanId`, `NotizbuchId`, `ReparaturId` | Die geprüften SHA-256-Werte. Bei leeren Feldern fragt der Assistent sie im passenden Schritt ab. Bewahre die freigegebenen Werte getrennt vom Export auf. |
| `Vorher` | Bleibt beim Erstlauf leer. Die Angaben sind für einen zweiten Export und den Nachtrag vorgesehen. |

## Von der Bestandsaufnahme zur Zielprüfung

### 1. Teams aussuchen und exportieren

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Inventory
```

`Inventar.json` enthält die Team-IDs, Mitglieder, Kanäle und Pläne. Öffne den zugehörigen HTML-Bericht. Übernimm zuerst nur die Quell-ID des Testteams in `QuellTeams`.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Export
```

Der Export liest die Quelle. Mit `Quellvergleich` prüft das Skript am Ende jedes Teams den erfassten Stand noch einmal. Eine Abweichung stoppt das betroffene Team. Warte, bis die Quelle ruht, und verwende `Export -Fortsetzen`. Bereits zuvor exportierte Teams werden dabei nicht noch einmal vollständig aus Microsoft 365 eingelesen. Für den abschließenden Stand ist der Nachtrag vorgesehen. Bei OneNote oder Unterricht kann ein Browserfenster zur Anmeldung erscheinen. Prüfe den Tenant und das Konto im Anmeldefenster. Sichere die angezeigte **Export-ID** separat. In jedem Unterordner `Teams/<Quell-ID>` findest du `Export.html` und `Archiv.html`. Letztere Datei enthält den lesbaren Verlauf einschließlich privater Beiträge und gegebenenfalls Noten. Sie gehört ausschließlich in berechtigte Hände.

### 2. Die Excel-Datei ausfüllen

Öffne **die vom Export erzeugte** `Berechtigungen.xlsx`. Die Datei `Zuordnung.xlsx` im Programmordner ist eine interne Vorlage. Lass sie unverändert.

- Ergänze in **Konten** nur die gelbe Spalte **C** mit dem jeweiligen vollständigen Anmeldenamen im Ziel. Bei Gästen verwende den tatsächlichen UPN aus dem Zielverzeichnis.
- Bei geteilten Kanälen kennzeichnet `Kanäle` rein indirekte Mitglieder mit **Über Partnerteam**. Die betroffenen Teams findest du in `Freigaben`. Das Skript fügt diese Personen nicht zusätzlich als direkte Mitglieder hinzu.
- Unter `Dateirechte` stehen die Quelldaten zu Websitezugriffen, Dokumentbibliotheken, Dateien und Notizabschnitten. Bei OneNote zeigen die Zeilen mit „Wirksame Rechte“ die erfassten Konten mit Lesezugriff und gegebenenfalls das Recht zum Bearbeiten. Für den Vergleich verwendet das Skript die vollständigen ermittelten Rechte. Gruppen und individuelle Rechte können neben den Rollen in Teams bestehen. Prüfe jede Abweichung vor dem Import.
- Jede Quell-ID erscheint im Kontenblatt pro Serie einmal. Eine Person kann in mehreren Teams unterschiedliche Rollen haben. Die anderen Blätter dienen dir zur Kontrolle. Die eigentlichen Rechte liest der Import aus den geprüften Quelldaten.
- Verwende keine Formeln. Ändere keine Objekt-IDs, kein Dateiformat und keine Spalten. Speichere und schließe die Mappe.

Falls ein Konto im Ziel entfällt, kannst du bei einem privaten Standardteam mit Standardkanälen seine Quell-ID aus Spalte E in `AusgeschlosseneQuellkonten` eintragen. Lass für dieses Konto Spalte C leer. Die Ausnahme gilt für Teammitglieder und Beitragsautoren. Mindestens ein zugeordneter Teambesitzer muss übrig bleiben. Beiträge und davon abhängige Antworten bleiben im ursprünglichen Archiv. Prüfe die aufgeführten Ausschlüsse im Planbericht vor dem Import.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Check
./Start.ps1 -Auftrag $auftragPfad -Schritt Plan
```

`Check` liest lokale Daten. `Plan` prüft im Ziel unter anderem Kontostatus, eindeutige Objekt-IDs, Kontotypen und Namenskonflikte. Er legt keine Teams an. Prüfe die Zuordnung im HTML-Bericht und in `Plan-<ID>.json`, gerade bei Namensgleichheit. Sichere anschließend die **Plan-ID** separat. Der Plan bindet die gewählten Teams, die Konten, die Anwendung, den Zieltenant und die verwendeten Optionen. Eine geänderte Excel-Zuordnung erfordert vor Beginn des Imports einen neuen Plan.

### 3. Im Schultenant aufbauen

Für euren Pilot empfehle ich, zuerst die Struktur anzulegen. Dieser optionale Schritt schreibt die echten Teams, Kanäle, Rollen, Einstellungen und gegebenenfalls das Teamfoto. Er kann bereits Benachrichtigungen an die Mitglieder auslösen. Dateien, Nachrichten und Unterrichtsdaten werden dabei noch nicht übertragen.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Prepare
```

Prüfe im HTML-Bericht die Zielwebsites und im JSON-Status die Kanal- und Ordner-IDs. Kontrolliere direkte und indirekte Zugriffe mit Testkonten. Richte auf den neuen Websites noch erforderliche App-Zuweisungen ein. Ein explizit zugeordneter vorbereiteter Kurs darf im Hauptkanal bereits genau einen leeren Systemordner für die zugehörigen Quellmaterialien enthalten. Die Planung prüft den Ort und den Inhalt. Vor dem Hochladen folgen die Rechteprüfungen. Prüfe bei Kursen, ob Teams den schreibgeschützten Ordner `Kursmaterialien`, `Klassenmaterialien` oder `Class Materials` im Primärkanal bereitgestellt hat. Das Skript legt keinen ungeschützten Ersatz an. Verwende dann das Journal der Vorbereitung.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Import -Fortsetzen -Vorschau
./Start.ps1 -Auftrag $auftragPfad -Schritt Import -Fortsetzen
```

Falls du **kein** `Prepare` verwendet hast, lautet der direkte Aufruf wie folgt.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Import -Vorschau
./Start.ps1 -Auftrag $auftragPfad -Schritt Import
```

Bei Schreibschritten zeigt der Assistent Zieltenant, Ordner und Wirkung an. Bestätige erst nach der Prüfung mit dem angezeigten Wort in Großbuchstaben. Eine leere Eingabe bricht ab. Die Bestätigung von `IMPORT` schließt die geprüften Datei- und Notizbuchzugriffe ein.

Das Skript legt bei mehreren Teams zuerst Strukturen, dann Dateien und zuletzt verknüpfte Inhalte an. Es kann Mitglieder hinzufügen und Benachrichtigungen auslösen. Auch ein geschlossenes Team ist für seine Mitglieder erreichbar. Halte die Zielteams bis zum Abschluss der Arbeiten frei von parallelen Bearbeitungen.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
```

Lies die Serienübersicht und den verlinkten Einzelbericht. `Verify` ruft die Zielobjekte erneut ab und gleicht sie mit dem Export ab. Dateiinhalte und eingebettete Medien werden dafür erneut heruntergeladen. Der Vergleich prüft auch den Inhalt der zugeordneten Bibliotheken außerhalb der Kanäle. Fehlende Objekte sperren die Abnahme. Ungeplante zusätzliche Ordner und Dateien bleiben erhalten und erscheinen zur Kontrolle im Bericht. Warte bei gerade erst angelegten Objekten die Synchronisierung ab und wiederhole die Prüfung.

| Anzeige | Was du jetzt tust |
|---|---|
| Grün · Geprüft | Die konkret genannte technische Prüfung ist bestanden. Prüfe daneben die echte Benutzeransicht. Ein grüner Export bestätigt nur den Export. |
| Gelb · Nacharbeit oder Prüfen | Öffne den betroffenen Bereich im Bericht. Durchlaufe fehlende Fachschritte, verbinde Apps, korrigiere die Zielkonfiguration oder dokumentiere die verbleibende Grenze. Starte `Verify` erneut. Hinweise zu ursprünglichen Quelleigenschaften bleiben als Nachweis erhalten. |
| Rot · Fehler oder Abweichung | Freigabe stoppen, Ursache prüfen und den betroffenen Lauf erst nach Behebung fortsetzen. Lass die Quelle verfügbar. |

#### Offene Punkte bearbeiten

In jedem Prüfbericht stehen die Ampeln der tatsächlich erfassten Bereiche. Die Zahlen geben an, wie viele technische Prüfungen bestanden wurden. Ein Bereich kann trotz aller bestandenen Einzelprüfungen gelb sein, wenn noch ein Exporthinweis offen ist. Fehlt im Quellteam beispielsweise eine Unterrichtsfunktion, erscheint dafür kein grüner Platzhalter. Bei mehreren Teams siehst du die Anzahl der beteiligten Teams pro Bereich. `Status` stellt das zuletzt gespeicherte Ergebnis lokal dar. Für aktuelle Werte starte `Verify`.

Die Übersicht zeigt je Team die Zahl der bestandenen Prüfungen und die nächsten Schritte. Im Einzelbericht nennt jeder offene Befund einen nächsten Schritt. Bei einer technischen Grenze steht dort auch, welcher Originalstand im Archiv zu prüfen ist. In `Nacharbeit-<Plan-ID>.json` findest du pro Hinweis den Quell- und Zielbezug. `Pruefung-<Plan-ID>.json` trennt einen technisch fehlerfreien Vergleich (`technical`) von einem vollständigen Vergleich ohne offene Befunde (`green`). Ein früherer Hinweis wird nur mit einem passenden Nachweis in `Verify` als belegt markiert. Verkleinern des Prüfumfangs, ein Archiv oder eine manuelle Notiz reichen dafür nicht aus.

| Befund | Nächster Schritt |
|---|---|
| Fehlende genehmigte App, eindeutig zugeordnete Registerkarte oder abweichende Dateimetadaten | `RepairPlan` lesen, freigeben, `Repair` und `Verify`. |
| SharePoint-Seite noch im Entwurf | Inhalt und Freigabe prüfen, dann separat `Pages`. Bei Genehmigungspflicht auch den ausstehenden Prozess in SharePoint abschließen. |
| Eingehende Freigabe oder fehlendes Partnerteam | Im Hostteam die Freigabe für das richtige Zielteam erneuern. Beide Seiten gemeinsam prüfen. Externe Organisationen einzeln kontrollieren. |
| Notizbuch, Unterricht oder Arbeitskopie | Die passenden Schritte aus Abschnitt 4 und 5 ausführen. |
| Nur geplante Sichtbarkeit oder Archivierung | Prüfe die ausstehenden Aktionen. Erst nach fachlicher Freigabe `Finalize` und anschließend erneut `Verify`. |
| Föderierter Beitrag oder fremde Tenant-ID | Im Archiv Absender, Text und Antworten prüfen. Verwende kein Ersatzkonto. Solche Beiträge bleiben offen. |
| Frühere Bearbeitungen, Sonderobjekte, Domänenlinks, unbekannte Gruppen oder Inhalte einer Drittanbieter-App | Original im Schutzarchiv und den Dienst selbst kontrollieren. Nicht jede Einschränkung lässt sich zu einem automatischen Nachweis auflösen. |

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt RepairPlan
```

Prüfe Namen, Ziele, Änderungen und die Reparatur-ID im Bericht. Die Reparatur ist optional. Sie ersetzt keine bestehenden Registerkarten, löscht keine Apps und ändert keine Berechtigungen oder Noten. Bei Metadaten müssen die Datei, ihre Versionen und der geprüfte Stand noch passen. Bei unklaren Änderungen stoppt die Reparatur.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Repair -Vorschau
./Start.ps1 -Auftrag $auftragPfad -Schritt Repair
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
```

Sind nach Kontrolle der Entwürfe ursprünglich veröffentlichte SharePoint-Seiten freizugeben, verwende separat die folgenden Befehle.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Pages
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
```

### 4. Kurs- und Personalnotizbücher

Bei einem Kurs, einem Personalteam oder einer Lerngemeinschaft muss die Schule das passende geschützte Zielnotizbuch mit den richtigen Teilnehmern in Teams einrichten. Prüfe, dass die geschützten Schülerbereiche existieren. Ein fehlender Abschnitt in einer eindeutigen, bereits bestehenden Gruppe kann nach deiner Bestätigung angelegt werden. Bei gleichnamigen vorhandenen Standardnotizbüchern wird ebenfalls der Abschnittsplan verwendet.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt NotebookPlan
```

Der HTML-Serienbericht stellt Quellabschnitte und Vorschläge für Zielabschnitte nebeneinander. Unter `Notizbuchplan-<Plan-ID>.json` stehen je Website die angebotenen Zielabschnitte in `targets` und die Quellabschnitte in `sections`. Ein übereinstimmender Pfad oder eine Zuordnung über Excel ist ein Vorschlag. `new:<Gruppen-ID>` bedeutet, dass in genau dieser bestehenden Abschnittsgruppe ein Abschnitt mit dem Quellnamen angelegt werden soll. `groups` enthält die hierfür verfügbaren Gruppen. Stimmen Namen oder UPNs nicht eindeutig überein, bleibt die Zuordnung offen. Prüfe jeden Namen gegen die tatsächliche Identität und den Zielbereich. Falls nötig, ändere ausschließlich `sections[].target` auf die eindeutige passende `targets[].id` derselben Website. Die Prüfung der Schüleridentität gilt auch für manuelle Zuordnungen. Verwende nie einen gemeinsamen Abschnitt für private Schülerseiten.

Teste die Rechte im Ziel mit zwei verschiedenen Lernenden und einer Lehrkraft. Bei nachträglich erstellten Abschnitten die bisherige Plandatei unter anderem Namen sichern und `NotebookPlan` neu aufrufen. Nach Abschluss der Kontrolle die Prüfsumme der **tatsächlich freigegebenen Datei** ermitteln.

```powershell
$auftrag = Import-PowerShellDataFile -LiteralPath $auftragPfad
$planId = Read-Host 'Geprüfte Plan-ID'
$ordner = [IO.Path]::GetFullPath($auftrag.Ordner, (Split-Path -Parent $auftragPfad))
$datei = Join-Path $ordner "Notizbuchplan-$planId.json"
(Get-FileHash -LiteralPath $datei -Algorithm SHA256).Hash
./Start.ps1 -Auftrag $auftragPfad -Schritt Notebooks
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
```

Mit `EffektiveRechte` prüft das Skript die zugehörigen `.one`-Dateien pro Abschnitt. Dafür muss OneNote einen Link auf die Datei in genau diesem Buch und auf der bestätigten Teamwebsite liefern. In der Quelle nicht eindeutig erreichbare Abschnitte werden ohne automatischen Seitentransfer gemeldet. Im Ziel prüft das Skript die Rechte der erfassten Konten gegen die Quellwerte. Bei einem persönlichen Schülerbereich darf kein anderer Lernender im Kurs lesen. Fehlt der Nachweis im Ziel oder weichen Rechte ab, stoppt die Übernahme. Beim Erstellen eines Abschnitts kann in diesem Fall bereits ein leerer Abschnitt im Ziel bestehen. Kontrolliere Rechte und Pfade und setze nach Klärung mit demselben Plan fort.

Gib den neuen Hash als Notizbuch-ID an. Ein veränderter Seitenbestand vor der Übernahme stoppt den Lauf. Vergleiche Seiten, Anlagen und Freihandanschriebe visuell. Ein automatischer Abgleich von Text und Dateien deckt die Darstellung nicht vollständig ab.

### 5. Unterricht und Noten

Im Importbericht kannst du je Schulaufgabe die zugeordneten Schülerkonten aufklappen. Diese Schritte betreffen echte Kursaktionen. Für jeden Kurs muss im Plan das richtige Lehrkraftkonto feststehen. Der Abschnitt zur Arbeit in Etappen erklärt, wie du mehrere Lehrkräfte in einem Auftrag verwendest. Kläre vorab, ob eine erneute Veröffentlichung, Abgabe oder Rückgabe mit heutigem Datum schulisch gewollt ist. Jeder dieser Schritte kann die Anzeige in Teams verändern oder Benachrichtigungen auslösen.

| Aufruf | Wirkung und Abnahmepunkt |
|---|---|
| `./Start.ps1 -Auftrag $auftragPfad -Schritt Publish` | Veröffentlicht unterstützte ursprünglich veröffentlichte Aufgaben und Module bzw. bereitet zulässige Zeitpläne vor. Prüfe alle Empfänger, Fristen, Kurskanäle und Materialien vorher. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt Work` | Kopiert Bearbeitungen oder abgegebene Dateien zum zugeordneten Schüler. Die Lehrkraft kann eine Abgabe erneut auslösen. Aktuelle Ereigniszeit und ausführende Person entstehen im Ziel neu. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt Grades` | Schreibt unterstützte Punkte, Feedback und Rasterwerte. Kontrolliere auch Nullpunkte, unbewertete Aufgaben, veröffentlichte Werte und private Korrekturen. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt Release` | Bearbeitet ursprünglich zurückgegebene, erneut zugewiesene oder erlassene Abgaben. Kontrolliere zuvor die für Lernende sichtbaren Werte. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt PrivateDrafts` | Bei abweichenden privaten Korrekturen nach der Rückgabe. Schreibt geeignete private Punkte, Feedback und Rasterwerte getrennt vom veröffentlichten Stand. Löst keine neue Rückgabe aus. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt WorkCopies` | Bei einer neueren Arbeitsdatei nach erfolgter Abgabe. Schreibt nur bei nachweislich getrennter, unveränderter Arbeitskopie. Der eingereichte Stand bleibt bestehen. |
| `./Start.ps1 -Auftrag $auftragPfad -Schritt Verify` | Vergleicht Zielwerte. Ergänze eine echte Stichprobe mit Lehrkraft und Schülerkonto. |

Verwende `PrivateDrafts` und `WorkCopies` nur bei entsprechender Nacharbeit. Öffne vorher beide Ansichten mit Testkonten. Sind die Dateien, der Empfänger oder der veröffentlichte Zwischenstand nicht eindeutig, bleibt der abweichende Stand im geschützten Export. Kopiere unveröffentlichtes Feedback nie in ein öffentliches Feld. Bei einer vergangenen Frist, fehlender Lehrkraft, geändertem Empfänger oder einer blockierten Aktion zuerst den Bericht lesen. Ändere Originalfristen und Noten nicht pauschal, um einen Prüfschritt zu bestehen.

## 25 bis 50 Teams in Etappen

Plane ein Zeitfenster ohne Änderungen. Microsoft stellt hier keine transaktionssichere Kopie aller Dienste zu einem Zeitpunkt bereit. Die Laufzeit hängt mehr von der Nachrichtenanzahl, den Versionen und der Drosselung ab als von der Zahl der Teams.

1. Exportiere nach dem Pilot eine zusammengehörige Gruppe über `QuellTeams`. Wenn für alle Teams dieselben Quellzugriffe möglich sind, kannst du auch eine gemeinsame Serie exportieren. Der OneNote-Zugriff hängt vom angemeldeten Konto ab.
2. Fülle das Kontenblatt einmal aus. Stelle für eine erste Gruppe `Auswahl` auf die gewünschten Quell-IDs. Öffne nach `Check` die Etappen im Serienbericht. Lass über Kanalfreigaben verbundene Teams möglichst in derselben Gruppe.
3. Verwende pro Gruppe denselben Exportordner, dieselbe Export-ID und jeweils eine eigene Kopie der Auftragsdatei mit eigener Plan-ID. Eine Team-ID darf nur zu einem Importplan gehören. Starte keine parallelen Läufe im selben Ordner.
4. Übernimm zuerst zwei geeignete Teams. Prüfe danach weitere kleine Gruppen. Kontrolliere vor allem Verweise über die Gruppengrenze hinweg. Ein Link kann nur dann automatisch umgeschrieben werden, wenn das zugehörige Ziel bereits bekannt ist.
5. Behalte den bisherigen Tenant und den vollständigen Export. Dokumentiere für jedes Team die Abnahme, offene Abweichungen und die tatsächlichen Ziel-IDs.

### Lehrkraft je Kurs

`Check` erstellt im Exportordner zusätzlich `Etappen-<Zeit>.json`. In `selection` stehen die Quell-IDs für `Auswahl`. Die Gruppierung folgt den erkannten Freigaben der Hostteams. `commonTeachers` enthält die laut Export und Excel für alle Kurse dieser Gruppe möglichen Zielkonten. `outside` weist auf weitere Partner oder eingehende Freigaben ohne zugeordnetes Hostteam hin. Einzelne Links zwischen Teams werden nicht als Beleg für eine gemeinsame Berechtigung gewertet.

Wenn eine Lehrkraft für alle ausgewählten Kurse zuständig ist, reicht `TeacherAccount`. Für verschiedene Lehrkräfte in einer Serie aktiviere `TeacherByCourse` jeweils in `Quelle` bzw. `Ziel`. Gib in dem Abschnitt auch `TeacherClientId` an. Die Auswahl der Lehrkraft hat diese Reihenfolge.

1. Eine ausdrücklich angegebene Zuordnung unter `CourseTeachers`. Der Schlüssel ist auf beiden Seiten die **Quell-Team-ID**. Verwende den UPN auf der jeweiligen Seite.
2. `TeacherAccount`, falls dieses Konto tatsächlich als Lehrkraft des Kurses aufgeführt ist.
3. Das einzige passende Lehrkraftkonto des Kurses. Im Ziel wird der UPN aus Excel übernommen. Bei mehreren Möglichkeiten stoppt der Lauf vor der automatischen Auswahl.

Beispiel für einen Ausschnitt aus dem Abschnitt `Ziel` der Auftragsdatei.

```powershell
@{
    TeacherClientId = '30000000-0000-4000-8000-000000000022'
    TeacherAccount  = ''
    TeacherByCourse = $true
    CourseTeachers  = @{
        'aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa' = 'lehrkraft@schule.example'
    }
}
```

Wenn alle Zuordnungen eindeutig sind, bleibt `CourseTeachers = @{}` leer. Prüfe jede Lehrkraft im Planbericht. Die Personen melden sich bei Bedarf mit ihrem eigenen Konto im Browser an. Das Skript wechselt zwischen getrennten Anmeldungen im laufenden Prozess. Es fragt keine Kennwörter für die Excel-Konten ab und erteilt keine Lehrkraftrollen. Wenn gemeinsame Anmeldetermine nicht praktikabel sind, verwende getrennte Etappen.

### Bei einem Abbruch

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Status
./Start.ps1 -Auftrag $auftragPfad -Schritt Export -Fortsetzen
```

Der zweite Aufruf gilt ausschließlich für eine **unvollständige** Exportserie. Bereits erfolgreiche Teams werden erneut lokal geprüft. Unvollständige Versuche bleiben getrennt erhalten. Zum Fortsetzen eines begonnenen Imports nach Fehlerbehebung gilt derselbe Auftrag mit denselben Freigaben.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Import -Fortsetzen
```

Ein offener Schreibvorgang im Journal kann bedeuten, dass der Server bereits geschrieben hat und die Antwort verloren ging. Bei dieser Meldung hält das Skript absichtlich an. Vergleiche Vorgang, Quell-ID und Zielbestand. Lösche oder editiere das Journal nicht. Beachte die [Hinweise zur Wiederaufnahme](TECHNIK.md#fehler-und-wiederaufnahme).

### Änderungen zwischen den Läufen

Ein Nachtrag setzt einen mit `Verify` erfolgreich geprüften, noch geschlossenen und **nicht finalisierten** Import voraus. Erstelle in derselben geschützten Ablage eine Kopie des Auftrags mit dem Namen `Nachtrag.psd1`. Setze `Ordner` auf einen neuen Pfad und leere `ExportId`, `PlanId`, `ReparaturId` und `NotizbuchId` auf der obersten Ebene. Trage unter `Vorher` den alten Ordner, seine Export-ID und die bisherige Plan-ID ein. Lass `Vorher.VergleichId` zunächst leer.

```powershell
$nachtragPfad = Join-Path $ablage 'Nachtrag.psd1'
./Start.ps1 -Auftrag $nachtragPfad -Schritt Export
./Start.ps1 -Auftrag $nachtragPfad -Schritt Compare
```

Der zweite Export liest die gewählte Quelle erneut und übernimmt die bisherigen UPN-Zuordnungen anhand derselben Quell-ID. Ergänze fehlende Personen. Prüfe `Vergleich-<ID>.json`, den HTML-Bericht und die Einzelberichte. Sichere die neue Export-ID und trage die geprüfte Vergleich-ID bei `Vorher.VergleichId` ein.

```powershell
./Start.ps1 -Auftrag $nachtragPfad -Schritt Check
./Start.ps1 -Auftrag $nachtragPfad -Schritt Plan
./Start.ps1 -Auftrag $nachtragPfad -Schritt Delta
./Start.ps1 -Auftrag $nachtragPfad -Schritt Verify
```

`Delta` verwendet die neue Plan-ID. Es kann geeignete Ergänzungen wie neue Nachrichten, Dateien, zusätzliche Dateiversionen bei unveränderter Historie und neue Planner-Aufgaben übernehmen. Es ist keine laufende Synchronisation. Ein geänderter alter Beitrag, andere Rechte, Löschungen und nicht eindeutig zuordenbare Änderungen sperren den automatischen Nachtrag für das betroffene Team. Prüfe diese Fälle einzeln. Für neu hinzugekommene Schulaufgaben gelten wieder die Fachschritte.

### Archiv und Abschluss

Verwende den zuletzt geprüften Auftrag. Wenn du einen Nachtrag übernommen und geprüft hast, setze vor den folgenden Aufrufen `$auftragPfad = $nachtragPfad`.

Der lokale Export enthält je Team ein vertrauliches `Archiv.html`, den Rohdatensatz `snapshot.json` und die zugehörigen Dateiblöcke unter `Daten`. Bewahre die gesamte Serie einschließlich der Pläne und Journale gesichert auf. Eine zusätzliche Archivkopie in einer eigens eingerichteten, getrennten SharePoint-Bibliothek ist optional.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Archive
```

Gib vorher deren **Drive-ID** in `ArchivBibliothek` an. Verwende eine separate, nur für berechtigte Personen zugängliche Website. Prüfe die realen Rechte für jede enthaltene Datenkategorie. Für verschiedene Empfängerkreise nutze getrennte Bibliotheken und Teilmengen. Der Archivschritt kopiert die Daten je Team einschließlich vertraulicher Inhalte und prüft die Kopie. Er ersetzt keine vollwertige Sicherung der gesamten Arbeitsserie.

Erst wenn kein Nachtrag mehr aussteht, die getrennten Fachschritte abgeschlossen sind und die Schule jede verbleibende Ausnahme akzeptiert hat, führe die Abschlussprüfung aus.

```powershell
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
./Start.ps1 -Auftrag $auftragPfad -Schritt Finalize -Vorschau
./Start.ps1 -Auftrag $auftragPfad -Schritt Finalize
./Start.ps1 -Auftrag $auftragPfad -Schritt Verify
```

**Finalize kann ursprünglich öffentliche Teams im Ziel öffentlich machen und den Archivstatus wiederherstellen.** Kursteams werden nicht automatisch öffentlich. Auch ein direkter Aufruf von `Teams.ps1` erlaubt vor dem Abschluss nur noch die geplanten Aktionen, die `Finalize` selbst durchführen kann. `Finalize` prüft die gesamte Auswahl vor der ersten Änderung nochmals live und führt nach dem Abschluss eine automatische Nachkontrolle durch. Bei vielen Teams, Versionen oder Anmeldungen kann das entsprechend lange dauern. Der letzte `Verify` ist die unabhängige Wiederholung nach der Synchronisierung. Die Schule prüft weiterhin mit echten Rollen die Darstellung und Zugriffe. Ein Archivstatus allein weist keinen SharePoint-Schreibschutz nach. Nach `Finalize` sperrt das Journal weitere Inhaltsimporte und Nachträge. Die Quelle bleibt unverändert. Kein Schritt berechtigt dazu, sie zu löschen.
