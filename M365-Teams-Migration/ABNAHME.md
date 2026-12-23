# Abnahme pro Team

Für jedes Team eine Kopie dieser Liste im geschützten Arbeitsordner ablegen. Keine echten Schülernamen, Noten oder Kennwörter in allgemein zugängliche Tickets oder Protokolle übertragen.

| Angabe | Eintrag |
|---|---|
| Teamname und Typ | |
| Quell-ID und Ziel-ID | |
| Export-ID und Plan-ID | |
| Letztes Änderungsfenster der Quelle | |
| Verwendeter Prüfbericht | |
| Technisch geprüft durch und Datum | |
| Fachlich geprüft durch und Datum | |
| Offene Punkte und Entscheidung | |

## Vor dem Import

- [ ] Die gesicherten Quellinhalte stimmen stichprobenartig mit der Benutzeransicht überein. Alle in Teams sichtbaren Anwendungen, Pläne und Notizbücher sind bekannt.
- [ ] Zuordnung aller Konten überprüft. Bei gleichnamigen Personen, Gästen und früheren Autoren sind die Identitäten eindeutig.
- [ ] Geschützte lokale Ablage, Speicherplatz und getrennte Sicherung der IDs sind geklärt. Es gibt keine unberechtigten Leser der Migrationsdaten.
- [ ] Eigentümer, Gastzugriff, dynamische Mitgliedschaft, Schutzbezeichnung und Richtlinien sind im Ziel fachlich vergleichbar.
- [ ] Optionaler Schritt `Prepare` durchgeführt. Hauptwebsite und separate Kanalwebsites sind identifiziert. App-Zuweisungen und effektive Zugriffe sind geprüft.

## Personen, Dateien und Kanäle

| Probe mit getrennten Konten | Erwartung | Ergebnis |
|---|---|---|
| Mitglied eines privaten Kanals | Kann den Kanal, einen Beitrag und die zugehörige Datei sehen. | |
| Teammitglied außerhalb dieses Kanals | Kann weder den privaten Beitrag noch einen direkten Link zur geschützten Datei öffnen. | |
| Eigentümer des privaten Kanals | Hat die vorgesehene Besitzerrolle und kann die berechtigten Mitglieder nachvollziehen. | |
| Person mit eigenem Dateirecht | Kann genau die genehmigten Aktionen ausführen. | |
| Person ohne Dateirecht | Kann auch per direktem Ziel-Link keine geschützte Datei lesen. | |
| Partner eines geteilten Kanals | Sieht nach erneuter Freigabe ausschließlich den vorgesehenen Bereich. | |
| Schülerkonto A und Schülerkonto B | Jedes Konto sieht nur den eigenen persönlichen Notizbereich, die eigenen Abgaben und die freigegebenen eigenen Noten. | |
| Lehrkraft | Sieht den richtigen Kurs, den vollständigen Teilnehmerkreis und alle ihr zustehenden Bereiche. | |

- [ ] Etappen und Freigabewege zwischen Host- und Empfängerteams geprüft. Lehrkraftkonto je Kurs stimmt mit der zuständigen Person überein.
- [ ] Alle Standard-, privaten und gehosteten geteilten Kanäle sowie die eingehenden Freigaben sind einzeln abgeglichen.
- [ ] Den ältesten und neuesten Beitrag, mindestens eine Antwortkette, Bild, Dateianlage, Erwähnung und Reaktion vergleichen. Alte Links ohne aktiven Zugang zum Verwaltungstenant testen.
- [ ] Aktuelle Datei, ältere Version, große Datei, Sonderzeichen und tief verschachtelter Ordner geprüft. Abweichende Versionen und Freigaben untersucht.
- [ ] Bekanntes Objekt mit eigenem Zugriff und gegebenenfalls gebrochene Vererbung geprüft. Auch Websitegruppen, Gastzugriff und zusätzliche Freigabelinks kontrolliert.
- [ ] Effektive SharePoint-Rechte pro geprüftem Konto ausgewertet. Bekannte direkte Rollen, eigene Gruppen, Mitglieder, Besucher und Besitzer abgeglichen.
- [ ] Bei Versionspaketen jede Auftragswarnung bewertet. Mindestens eine ältere Fassung einschließlich Bearbeiter, Zeitpunkt, Versionsnummer und Inhalt geprüft.
- [ ] Listen, Seitenentwürfe, zusätzliche Bibliotheken, Navigation, Registerkarten und Apps direkt geöffnet. Jede Abhängigkeit vom bisherigen Tenant ist dokumentiert.
- [ ] Nach `Pages` Veröffentlichung und Genehmigung in SharePoint geprüft. Vor und nach `Repair` die freigegebenen Änderungen kontrolliert.
- [ ] Planner-Aufgaben, Empfänger, Fälligkeiten, Buckets, Reihenfolge auf Boards, Checklisten, Anhänge und Links geprüft. Premium-Pläne getrennt im Client inventarisiert. Graph stellt ihre Aufgaben nicht bereit.

## Kurse und Unterricht

- [ ] Kursmaterialien als Lehrkraft und mit zwei Schülerkonten geöffnet. Schüler können das Testmaterial sehen, aber nicht überschreiben.
- [ ] Zielnotizbuch in Teams eingerichtet. Die manuell geprüfte Zuordnung enthält keine vertauschten persönlichen Abschnitte.
- [ ] Das Originalarchiv enthält die erwarteten Abschnitte. Effektive Rechte jeder zugeordneten `.one`-Datei und direkte Links auf persönliche Bereiche mit getrennten Konten geprüft.
- [ ] Je eine einfache und eine komplexe Notizseite mit Bildern, Anlagen, Freihand und Unterseiten geprüft. Lehrkräftebereich bleibt für Lernende geschlossen.
- [ ] Falls vorhanden, zusätzliche Originalabschnitte im ZIP aus dem geschützten Archiv auf Lesbarkeit geprüft. Kein persönlicher Inhalt in gemeinsamen Bereichen.
- [ ] Vor `Publish` kontrolliert, ob die Schule die erneute Veröffentlichung gestattet. Teilgruppen und nachträglich eingetretene oder ausgeschiedene Schüler berücksichtigt.
- [ ] Vor `Work` neue Abgabezeit und Vertretung durch die Lehrkraft geklärt. Originalzeit und ehemals abgegebener Inhalt sind im geschützten Export zugänglich.
- [ ] Vor `Grades` Gewichtungen, Notenschlüssel und Raster geprüft. Mindestens je einen Fall mit 0 Punkten, ohne Bewertung und mit korrigiertem Feedback getestet, soweit vorhanden.
- [ ] Vor `Release` alle zu veröffentlichenden Werte mit der Historie verglichen. Kein privater Entwurf oder falscher Empfänger. Ursprünglich unveröffentlichte Bewertungen bleiben geschützt.
- [ ] Nach `Release` sichtbare Note, Punkte, Feedback und berechnete Kursnote in den jeweiligen Benutzeransichten geprüft.

- [ ] Nach `PrivateDrafts` sichtbaren Stand mit Schülerkonto und privaten Entwurf mit Lehrkraftkonto getrennt verglichen. Keine zusätzliche Rückgabe.
- [ ] Nach `WorkCopies` die eingereichte und die später bearbeitete Fassung getrennt geöffnet. Keine erneute Abgabe.

## Entscheidung

- [ ] Bearbeitung der Quelle beendet. Letzten Export oder Nachtrag abgeglichen. Alle offenen Konflikte einzeln entschieden.
- [ ] `Verify` durchgeführt. Keine harten Fehler. `Nacharbeit-<Plan-ID>.json` bearbeitet. Für den strikten Abschluss sind ausschließlich die als Abschlussaktionen markierten Hinweise zulässig. Übrige Unterschiede einzeln dokumentieren und Quelle erhalten.
- [ ] Archiv enthält die erforderlichen Originaldaten. Lesbarkeit, Wiederzugriff und Schutz sind auch unabhängig von der Quelle bewertet.
- [ ] `Finalize` nach ausdrücklicher Freigabe durchgeführt. Sichtbarkeit, Archivstatus und ggf. Schreibschutz der Website danach erneut kontrolliert.
- [ ] Abschließender `Verify`-Bericht gesichert. Laufende Migrationssitzungen beendet. Nicht mehr benötigte Berechtigungen entzogen.

**Das Ergebnis dieser Prüfung ist keine Löschfreigabe.** Die zuständige Stelle entscheidet separat über Aufbewahrung, Archivzugriff und eine eventuelle spätere Stilllegung des Quellbestands.
