# Microsoft Teams zwischen zwei Microsoft-365-Tenants übertragen

Die PowerShell-Skripte exportieren ausgewählte Teams, ordnen die Konten über Excel zu und bauen die unterstützten Inhalte im Zieltenant auf. Dazu gehören auch private und geteilte Kanäle, Kanalbeiträge, SharePoint-Dateien, Planner, OneNote und Unterrichtsdaten. Direktchats, E-Mail und persönliche OneDrives bleiben außen vor.

**Vor dem ersten produktiven Umzug** einen Pilot mit fiktiven Daten durchführen und die [Abnahmeliste](ABNAHME.md) mit verschiedenen Testkonten durchgehen. Die automatischen Prüfungen vergleichen den erfassten Bestand. Auch bei grünen Anzeigen können Historie, Anwendungsdaten und Darstellung abweichen. Das Quellteam erhalten.

## Offline ausprobieren

In PowerShell ab Version 7.5 in diesen Ordner wechseln und einen freien Zielordner für die Demo wählen. Die Demo benötigt keine Anmeldung und keine zusätzlichen Module.

```powershell
./Start.ps1 -Schritt Demo -Ordner ./Probe
```

In `Probe/Berechtigungen.xlsx` auf dem Blatt **Konten** nur die gelbe Spalte **C** ausfüllen. Für jedes Konto einen eigenen fiktiven Ziel-UPN wie `anna@schule.example` verwenden. Speichern und schließen.

```powershell
./Start.ps1 -Schritt Check -Ordner ./Probe
./Start.ps1 -Schritt Status -Ordner ./Probe
```

Der vollständige [Selbsttest](TESTS.md) läuft lokal mit simulierten Antworten. Er testet auch Fälle, bei denen das Programm die Übernahme stoppen muss.

```powershell
./Tests/Selbsttest.ps1
```

![Simulierte Zielprüfung in PowerShell](Beispiele/Konsole.png)

## Einen Pilot vorbereiten

1. [Einrichtung, Berechtigungen und technische Grenzen](TECHNIK.md) lesen. Für die Anmeldungen werden eigene App-Registrierungen benötigt.
2. [Auftrag.Beispiel.psd1](Auftrag.Beispiel.psd1) in einen geschützten Ordner **außerhalb des Git-Repositories** kopieren. Eigene IDs und Pfade ausschließlich in der lokalen Kopie eintragen. Relative Pfade im Auftrag beziehen sich auf dessen Verzeichnis.
3. [Anleitung von der Bestandsaufnahme bis zur Abnahme](ANLEITUNG.md) befolgen. Bei jedem Aufruf des Assistenten den Pfad zur lokalen Kopie mit `-Auftrag` angeben. `-Vorschau` zeigt die Parameter ohne Dienstzugriff an.

```powershell
./Start.ps1 -Auftrag '/geschuetzter-ordner/Auftrag.psd1' -Schritt Inventory -Vorschau
```

**Vertrauliche Daten** wie PFX-Dateien, ausgefüllte Zuordnungen, Exporte, Protokolle und Berichte ausschließlich in geschützten, verschlüsselten Arbeitsordnern aufbewahren. Der Export enthält auch private Kanalinhalte und kann Noten enthalten. Die [lokale Git-Ausschlussliste](.gitignore) schützt vor dem versehentlichen Hinzufügen neuer Dateien. Bereits versionierte Vorlagen und Beispiele bleiben davon ausgenommen. Diese Dateien unverändert lassen und niemals mit echten Daten überschreiben.

## Beispiele mit Testdaten

- [Berechtigungen und Zuordnung für zwei Kurse](Beispiele/Berechtigungen.xlsx)
- [Zielprüfung eines Beispielkurses](Beispiele/Zielpruefung.html)
- [Offene Punkte bei föderierten Beiträgen](Beispiele/Nacharbeit.html)

Die HTML-Dateien lassen sich lokal im Browser öffnen.
