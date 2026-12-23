# Offline-Prüfprotokoll

**163 von 163 Tests bestanden.** Der Lauf fand am 23.12.2026 mit PowerShell 7.7.1 unter macOS statt. Die automatisierten Tests verwenden fiktive Teams und synthetische Antworten auf die Schnittstellenaufrufe. Ein erwarteter Abbruch, etwa bei falschen Zugriffsrechten, ist ein bestandener Sicherheitstest.

## Aussagekraft

- Der Selbsttest startet die tatsächlichen PowerShell-Einstiegspunkte als getrennte Prozesse. Für die Dienstaufrufe wird in einem temporären Verzeichnis eine isolierte Programmkopie mit simuliertem Transport verwendet. Das ausgelieferte Hauptprogramm lädt diese Testantworten nicht.
- Die Demo mit 50 Teams erprobt die lokale Serie, die Berichte und die Kontenzuordnung. Sie ist kein Lasttest mit 50 echten Teams. Simuliert wurden ein einzelner Kurs, zwei über einen Kanal verbundene Kurse mit verschiedenen Lehrkräften sowie Verwaltungsteams mit und ohne föderierte Beiträge.
- Zusätzlich wurde eine mit LibreOffice neu gespeicherte Excel-Mappe der 50-Team-Demo über den Assistenten erneut eingelesen. Die HTML- und Terminalausgabe wurden visuell kontrolliert. Skripte und PowerShell-Beispiele wurden auf Syntax geprüft.
- Die Anmeldebibliothek aus dem Modul `Microsoft.Graph.Authentication` 2.42.0 wurde lokal geladen. Die normale .NET-PFX-Anmeldung konnte in dieser macOS-Testumgebung keinen Schlüsselbund anlegen. Der optionale Schalter `PortablePfx` wurde zusätzlich mit einer kurzlebigen, lokal erzeugten PFX-Datei getestet. Geprüft wurden Zertifikatszuordnung, Signatur, Adressbindung, Ablehnung eines falschen Kennworts und der von MSAL an einen lokalen Testtransport übergebene Anmeldeaufruf. Kein echtes Zugangstoken wurde angefordert.
- Der Assistent wurde separat mit simulierten Antworten vom Export bis zum Abschluss bedient. Auch die Ablehnung einer Freigabe wurde geprüft.
- Im Test der optionalen nativen Versionsübernahme hat ein lokaler Testtransport das Manifest, die verschlüsselten Daten und die Wiederaufnahme des Auftrags geprüft. Ob SharePoint ein Paket annimmt und die gewünschte Historie erzeugt, muss der Pilot zeigen.
- Es gab keinen Online-Pilot, keine Anmeldung an einem Schulteam und keine Änderungen an einem Tenant. Richtlinien, Lizenzen, tatsächliche Microsoft-Antworten, Laufzeit, Sichtbarkeit und Datenvollständigkeit sind erst am Pilotteam prüfbar.

## Wiederholen

```powershell
./Tests/Selbsttest.ps1
```

`-Kurz` lässt unter anderem den 50-Team-Lauf und den Nachtrag aus. Mit `-Behalten` kannst du temporäre Testdaten und die einzelnen Programmprotokolle lokal aufbewahren. Diese Tests enthalten keine echten Schülerdaten. Die zusätzlichen lokalen Kontrollen der Microsoft-Anmeldebibliothek und des Office-Rundlaufs gehören nicht zum automatischen Selbsttest.

## Ergebnis im simulierten Kurs

Der [Beispielbericht](Beispiele/Zielpruefung.html) zeigt die Zielprüfung für einen einzelnen fiktiven Kurs. Die 52 Prüfungen sind die Einzelprüfungen dieses Abgleichs. Die 163 Testfälle umfassen die gesamte Testsuite einschließlich absichtlich ausgelöster Fehler. Der Rechtevergleich zählt zusätzlich 30 geprüfte Zugriffe. Ein Konto kann an mehreren Stellen geprüft werden.

| Bereich im Beispielkurs | Bestanden | Offen |
|---|---:|---:|
| Abgaben und Noten | 2 von 2 | 0 |
| Apps und Registerkarten | 5 von 5 | 0 |
| Dateien und Rechte | 19 von 19 | 0 |
| Kanalbeiträge | 8 von 8 | 0 |
| Kurse und Aufgaben | 4 von 4 | 0 |
| Listen und Seiten | 2 von 2 | 0 |
| OneNote | 3 von 3 | 0 |
| Planner | 3 von 3 | 0 |
| Prüfumfang | 1 von 1 | 0 |
| Team und Kanäle | 5 von 5 | 0 |

Grün gilt für die erfassten und geprüften Daten. Auch bei grünen Anzeigen bleibt die [Abnahme mit mehreren Konten](ABNAHME.md) erforderlich.

Im [Beispiel mit föderierten Beiträgen](Beispiele/Nacharbeit.html) bleibt der Kanalverlauf offen. Das Programm archiviert die nicht übertragbaren Beiträge mit den zugehörigen Antworten. Die anderen Bereiche werden davon unabhängig geprüft.

## Testfälle

### Grundfunktionen, Serien und Transport

1. Mehrdeutige und kodierte Datei-, Teams- und Planner-Verweise
2. Planner-Listen, Boards, Personen und Wiederaufnahme
3. Versionspaket, verschlüsselter Upload und Auftragsfortsetzung
4. Kursauswahl und getrennte Anmeldungen
5. HTTP-Transport ohne Netz
6. Originalprogramm mit 50 Teams
7. Fehlende UPNs gesperrt
8. Doppelte UPNs gesperrt
9. Drei Konten für 50 Teams
10. Online-Aktionen mit Demo gesperrt
11. Vorschau des Assistenten ohne Schreibzugriff
12. Vorhandene Arbeitsordner bleiben erhalten
13. Inventar
14. Material aus einer verwalteten Kursbibliothek
15. Verweis auf fremdes Laufwerk abgewiesen

### Quellstand, Konten und Plan

16. Unlesbare Zugriffsmaske ist kein Nullrecht
17. Änderung während des Exports erkannt · Antworten
18. Änderung während des Exports erkannt · Dateibestand
19. Änderung während des Exports erkannt · Bewertungen
20. Export nach stabilisiertem Quellstand fortsetzen
21. Vorbereiteter Kurs mit belegtem Ordner gesperrt
22. Vorbereiteter Kurs mit leerem Systemordner zulässig
23. Export mit privaten und geteilten Kanälen
24. Während der Sicherung geändertes OneNote-Original
25. Lokale Prüfung
26. Quelltenant als Ziel gesperrt
27. Belegter Zielname gesperrt
28. Freigabeplan
29. Schreiben ohne Apply gesperrt
30. Veränderter Plan gesperrt

### Einspielen und Abgrenzen von Zugriffsrechten

31. Zusätzlicher Leser auf privater Website sperrt Upload
32. Gesamtes Team auf privater Website sperrt Upload
33. Abweichende Zuordnung der Teamgruppe erkannt
34. Effektiv lesbares privates Material sperrt Upload
35. Kursmaterialien ohne Systemordner gesperrt
36. Keine Mischung mit bestehenden Kursmaterialien
37. Kein Upload bei Schreibrecht der Schüler
38. Kein Upload bei fehlendem Leserecht
39. Dateiversionen, Einzelrechte, Listen, Planner und Unterricht
40. Freigabe vor Abgleich gesperrt
41. Wiederholung ohne doppelte Schreibvorgänge
42. Abweichender Zugriff auf privaten Kanal erkannt
43. Ungeplanter indirekter Zugriff erkannt
44. Geänderter Beitrag erkannt
45. Falsche Datei im Beitrag trotz identischem Text erkannt
46. Falscher Zeitpunkt einer Reaktion erkannt
47. Geändertes Inlinebild erkannt
48. Zusätzliche Person in eigener SharePoint-Gruppe erkannt
49. Erhöhte wirksame Dateirechte trotz gleicher Rollen erkannt
50. Kursmaterialien mit geänderter Rollenzuordnung erkannt
51. Kursmaterialien mit nachträglichen Schreibrechten erkannt
52. Abweichendes Dateirecht erkannt
53. Fehlende Datei außerhalb der Kanäle erkannt
54. Zusätzlicher Zielordner außerhalb der Kanäle erkannt
55. Beschädigte Altversion erkannt
56. Zusätzliche unveränderte Metadatenversion geprüft

### SharePoint-Seiten und Notizbuchabschnitte

57. Keine Seitenfreigabe ohne Zustimmung
58. Verändertes Seitenlayout sperrt Veröffentlichung
59. Ursprüngliche SharePoint-Seite veröffentlichen
60. Seite nur einmal veröffentlichen
61. Zuordnung der Kursabschnitte
62. Geänderte Abschnittsfreigabe gesperrt
63. Geänderter Schülerbereich vor Erstzugriff gesperrt
64. Abschnitt auf fremder Website gesperrt
65. Mitlesen im persönlichen Schülerabschnitt verhindert
66. Übernahme von Notizseiten und Anlagen
67. Kein doppelter neuer persönlicher Abschnitt
68. Keine unbeabsichtigte Veröffentlichung

### Unterricht, Korrekturen und Zugriff

69. Veröffentlichen mit Zielidentitäten
70. Falsche Person bei der Abgabe gesperrt
71. Abgabe und Dateivergleich
72. Null Punkte, Raster und geschütztes Feedback
73. Veränderte Note blockiert die Rückgabe
74. Entwurf vor Rückgabe gesperrt
75. Arbeitskopie vor dem richtigen Abgabestatus gesperrt
76. Freigegebenes Feedback und Rückgabe
77. Prüfung aller Komponenten
78. Strikter Vergleich sperrt offene Korrektur
79. Status mit offener Nacharbeit ohne erneuten Abbruch
80. Keine Abschlussfreigabe bei offener Korrektur
81. Abschluss auch ohne strikten Schalter gesperrt
82. Zwischenzeitliche Änderung sperrt Korrektur
83. Korrektur von Punkten, Feedback und Raster nach Rückgabe
84. Keine doppelte Korrektur
85. Falsche sichtbare Punkte bei korrektem Entwurf erkannt
86. Falscher privater Text bei korrekter Freigabe erkannt
87. Arbeitskopie ohne Freigabe gesperrt
88. Arbeitskopie und Abgabe nicht dieselbe Datei
89. Geänderte Arbeitsdatei bleibt unangetastet
90. Spätere Arbeitsdatei getrennt von Abgabe einspielen
91. Keine doppelte Arbeitsdatei
92. Abweichende Arbeitsdatei bei korrekter Einreichung erkannt
93. Spätere Rechteänderung im Schülerabschnitt erkannt
94. Vertauschte Seiten bleiben offen
95. Veröffentlichte und private Bewertungen stimmen getrennt
96. Grüne Bereiche im späteren lokalen Status
97. Zusätzliche App bei leerem Quellkatalog erkannt
98. Fehlende direkte Websiterolle erkannt
99. Eingeschränkter Zugriff verhindert grüne Abnahme

### Reparatur, Archiv und Nachtrag

100. Fehlende Metadaten erkennen
101. Reparaturplan für Zeitstempel
102. Reparatur ohne Freigabe gesperrt
103. Geänderter Reparaturplan gesperrt
104. Geänderter Zielstand sperrt Metadatenkorrektur
105. Nur den Zeitstempel korrigieren
106. Keine doppelte Zeitstempelkorrektur
107. Abgleich nach der Korrektur
108. Geschütztes Archiv
109. Status ohne Zugriff auf Microsoft 365
110. Neuer Export mit übernommenen UPNs
111. Neue Antwort im Privatkanal erkannt
112. Export nach manueller Bearbeitung
113. Konflikt einer vorhandenen Antwort suchen
114. Kein Überschreiben des bisherigen Verlaufs
115. Zweiter Plan mit gebundenem Journal
116. Ausschließlich Nachtrag übernehmen
117. Ziel nach Nachtrag prüfen
118. Abschluss erst nach Verify

### Gemeinsame Migration zweier Kurse

119. Zwei Teams gemeinsam exportieren
120. Kanalteilung und unterschiedliche Lehrkräfte gruppiert
121. Ein einziges falsches Lehrkraftkonto gesperrt
122. Ein Plan und drei Konten für zwei Teams
123. Lehrkraftwechsel nach Planung gesperrt
124. Struktur ohne Freigabe gesperrt
125. Teamzugriff vor der Dateiübertragung
126. Drei Importphasen mit zwei Teams
127. Fehlende Partnerfreigabe bleibt offen
128. Zusätzliche Person im Partnerteam erkannt
129. Beide Zielteams erneut lesen

### Verwaltungsteam, Apps und Abschluss

130. Verwaltungsteam ohne Unterricht exportieren
131. Verwaltungsplan mit normalem Notizbuch
132. Keine neue Notizbuchfreigabe ohne Prüfung
133. Notizbuch, Seite und URL der Registerkarte übernehmen
134. Zielprüfung ohne pauschale Warnung für geprüfte Links
135. Anderer Codeausschnitt im Ziel erkannt
136. Veränderter Zitatgeber im Ziel erkannt
137. Geänderte URL der Zielkarte erkannt
138. Fehlende Registerkarte erkannt
139. Reparaturplan für fehlende Registerkarte
140. Vorhandene Registerkarte bleibt unverändert
141. Genehmigte Registerkarte wieder anlegen
142. Keine doppelte Registerkarte
143. Reparierte Registerkarte mit neuer ID und URL
144. Fehlende App erkannt
145. Reparaturplan für genehmigte App
146. App im Ziel wieder verfügbar
147. Genehmigte App erneut installieren
148. Keine zweite App installieren
149. Abweichende Appversion sperrt Freigabe
150. Öffnen bei abweichender App gesperrt
151. Geplante Sichtbarkeit noch offen
152. Zieländerung nach Verify verhindert das Öffnen
153. Erneuter Vergleich nach Korrektur
154. Nur genehmigte Sichtbarkeit ist noch offen
155. Nachweis der Freigabe und App
156. Manipulierte Exportdatei erkannt

### Föderierte Identitäten und Reaktionen

157. Föderierte Beiträge archivieren und interne Autoren zuordnen
158. Plan ohne unzulässige Zuordnung fremder Identitäten
159. Nur lokaler Beitrag mit lokaler Reaktion und Erwähnung
160. Fremde Zielidentität trotz richtiger Objekt-ID gesperrt
161. Archivierte Inhalte bleiben bei korrekten lokalen Daten offen
162. Identitätsarten und Grenze von 250 lokalen Reaktionen
163. Nur archivierte Inhalte verhindern den Abschluss
