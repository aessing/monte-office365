
function Get-Counts($Data) {
    $counts=[ordered]@{Personen=$Data.people.Count;Teammitglieder=$Data.members.Count;Kanäle=$Data.channels.Count;Privat=0;Geteilt=0
        Beiträge=0;Antworten=0;ImportierbareNachrichten=0;Dateien=0;Kanaldateien=0;NurArchiv=0;WeitereDateien=0;Versionseinträge=0;Pläne=$Data.plans.Count
        PlannerAufgaben=0;Notizbücher=$Data.notes.Count;Seiten=0;Kursmodule=$Data.education.modules.Count;Schulaufgaben=$Data.education.assignments.Count
        Abgabeobjekte=0;Bewertungsobjekte=0;Dateiblöcke=$Data.blobs.psbase.Count}
    foreach($c in $Data.channels){
        if($c.info.membershipType -eq 'private'){$counts.Privat++}
        if($c.info.membershipType -eq 'shared'){$counts.Geteilt++}
        $counts.Beiträge+=$c.history.Count
        foreach($th in $c.history){$counts.Antworten+=$th.replies.Count}
        $counts.ImportierbareNachrichten+=@(Get-Posts $c).Count
    }
    foreach($drive in $Data.storage){foreach($f in $drive.entries){
        if($f.content){$counts.Dateien++;if($f.archiveOnly){$counts.NurArchiv++}elseif($f.channel){$counts.Kanaldateien++}else{$counts.WeitereDateien++}}
        $counts.Versionseinträge+=$f.versions.Count
    }}
    foreach($p in $Data.plans){$counts.PlannerAufgaben+=$p.tasks.Count}
    foreach($b in $Data.notes){$counts.Seiten+=Get-PageCount $b.tree}
    foreach($a in $Data.education.assignments){
        $counts.Abgabeobjekte+=$a.submissions.Count
        foreach($s in $a.submissions){$counts.Bewertungsobjekte+=$s.outcomes.Count}
    }
    return $counts
}
function ConvertTo-SafeText($Text){[Net.WebUtility]::HtmlEncode([string]$Text)}
function New-Html([string]$Title,[string]$Topline='Geschütztes Archiv'){
    $html=[Text.StringBuilder]::new()
    $null=$html.Append('<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src ''none''; style-src ''unsafe-inline''; base-uri ''none''; form-action ''none''"><title>')
    $null=$html.Append((ConvertTo-SafeText $Title))
    $null=$html.Append(@'
</title><style>
*{box-sizing:border-box}
body{background:#f3f6fa;color:#192f45;margin:0;font:15px/1.55 system-ui,-apple-system,"Segoe UI",sans-serif;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
main{max-width:1130px;margin:0 auto;padding:34px 40px 64px}
header{background:#112e47;color:white;border-radius:17px;padding:26px 32px 28px}
.brand{font-size:12px;letter-spacing:1.75px;font-weight:750;color:#8ee4d9;text-transform:uppercase}
.brand i{display:inline-block;width:7px;height:13px;margin:0 12px 0 3px;transform:skew(-22deg);background:#83dfca;box-shadow:9px 0 #91c9fc;vertical-align:-2px}
.brand span{color:#d5e5f3;letter-spacing:.6px;font-weight:500;margin-left:12px}
h1,h2,h3,p{margin:0}h1{font-size:clamp(26px,4vw,36px);line-height:1.2;letter-spacing:-.7px;margin:19px 0 0}
h2{font-size:21px;letter-spacing:-.35px;line-height:1.3;margin:32px 0 13px}h3{margin:22px 0 9px}
header p{font-size:14px;color:#c1d6e8;margin-top:8px}p{margin-top:10px}
.note{display:block;border-left:4px solid #337db3;background:#e2eef9;border-radius:0 9px 9px 0;padding:14px 19px;margin-top:18px}
.note strong{display:block;font-size:16px;margin-bottom:2px;color:inherit}
.note.attention{border-color:#b57617;background:#fff2d6;color:#633f04}
.note.fail{border-color:#bd4331;background:#ffe9e6;color:#80291d}
.note.pass{border-color:#188675;background:#def4ef;color:#13564c}
.metrics{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));border:1px solid #d6e1ea;border-radius:13px;background:white;padding:19px 0;margin-top:20px}
.metric{padding:0 22px;border-right:1px solid #dae4ec}.metric:last-child{border:0}
.metric b{display:block;font-size:32px;line-height:1.18;margin:5px 0 6px;letter-spacing:-1px}
.metric span,.hint{color:#486078;font-size:13px}
.metric label{font-size:13px;font-weight:620;color:#31506d}
table{width:100%;border-spacing:0;border:1px solid #d7e1eb;border-radius:11px;background:white;font-size:14px;overflow:hidden;text-align:left}
th{padding:11px 16px;font-weight:600;background:#e6edf5;color:#37516a;font-size:13px}
td{padding:12px 16px;vertical-align:top;border-top:1px solid #e1e9f0}
tr:hover td{background:#f6fafc}th.num,td.num{text-align:right}
.tag{display:inline-block;padding:2px 9px;border-radius:6px;color:#305a80;background:#eaf1fa;font-weight:620;font-size:12px}
.tag{overflow-wrap:normal;word-break:normal}td .tag{min-width:max-content}td .hint{display:block;margin-top:4px}
.private{color:#614490;background:#eee7fa}.shared,.good{color:#116454;background:#dcf4ec}
.bad{color:#922b25;background:#fce5e1}.warn{color:#794b06;background:#fff0c9}
details{margin-top:12px;border:1px solid #d7e1eb;border-radius:11px;background:white;padding:12px 16px}
summary{cursor:pointer;color:#1d516f;font-weight:640}summary:focus-visible,a:focus-visible{outline:2px solid #1979ae}
details table{margin-top:14px}details[open]>summary{margin-bottom:9px}
.areas{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
.area{background:#fff;border:1px solid #d7e1eb;border-radius:10px;padding:13px 109px 13px 15px;position:relative;break-inside:avoid}
.area strong{font-size:14px;display:block}.area .tag{position:absolute;top:14px;right:13px}
.area p{font-size:13px;color:#486078;margin-top:3px}
.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));column-gap:34px}
.grid p{display:flex;justify-content:space-between;gap:12px;border-bottom:1px solid #e7eef4;padding-bottom:7px;font-size:14px;margin-top:7px}
a{color:#0a5b88;text-underline-offset:2px}code,pre{font:13px/1.55 ui-monospace,"Cascadia Mono",monospace;overflow-wrap:anywhere;white-space:pre-wrap}
pre{background:#f1f5f8;padding:12px;border-radius:6px}
hr{border:0;border-top:1px solid #dce5ed;margin:16px 0}
footer{border-top:1px solid #cddbe7;margin-top:30px;padding:16px 0 0;font-size:13px;color:#455e75}
@media(max-width:760px){main{padding:15px 14px 36px}header{padding:20px}.metrics{grid-template-columns:1fr 1fr;row-gap:20px}.metric:nth-child(even){border:0}.metric{padding:0 14px}.grid,.areas{grid-template-columns:1fr}td,th{padding:9px 7px;font-size:12px}.tag{padding:2px 5px}h2{font-size:19px}.brand span{display:block;margin:6px 0 0}details{padding:11px}body{font-size:14px}}
@media(max-width:540px){table{display:block;overflow-x:auto}td,th{min-width:85px}.num{min-width:64px}}
@media print{body{background:white;color:#142d44;font-size:11pt}main{padding:0}header,.note,.metrics{break-inside:avoid;print-color-adjust:exact}header{border:1px solid #32536d;background:white;color:#112e47}header p,.brand,.brand span{color:#32536d}h2,summary{break-after:avoid}tr{break-inside:avoid}td,th{font-size:10pt;padding:6px}}
</style></head><body><main><header><div class="brand"><i aria-hidden="true"></i> Schulteam<span>
'@)
    $null=$html.Append((ConvertTo-SafeText $Topline)).Append('</span></div><h1>').Append((ConvertTo-SafeText $Title)).Append('</h1>')
    $html
}
function Add-Metric($Html,[string]$Name,[int]$Number,[string]$Subline){
    $null=$Html.Append('<div class="metric"><label>').Append((ConvertTo-SafeText $Name)).Append('</label><b>').Append($Number).Append('</b><span>').Append((ConvertTo-SafeText $Subline)).Append('</span></div>')
}
function Get-NoticeInstruction($Notice){
    if($Mode -eq 'Verify'){
        $next=Get-NextAction $Notice
        "<span class=`"hint`"><b>Nächster Schritt</b> · $(ConvertTo-SafeText $next)</span>"
    }
}
function Write-Report($Data,[string]$File,[string]$Title,$Findings){
    $head=@{Demo='Offline-Demo';Export='Export';Plan='Importplan';Prepare='Teams und Kanalrechte';Import='Import';Verify='Zielprüfung';Notebooks='Notizbücher';NotebookPlan='Notizbuchplan';Delta='Nachmigration';Publish='Veröffentlichen';Work='Abgaben';Grades='Bewertungen';Release='Rückgabe';WorkCopies='Arbeitskopien';PrivateDrafts='Private Korrekturen';Pages='Seitenfreigabe';RepairPlan='Reparaturplan';Repair='Korrekturen';Finalize='Abschluss';Archive='Archivübertragung'}[$Mode]
    $html=New-Html ($Data.team.displayName ?? $Title) $head
    $stamp=([datetimeoffset]$Data.started).ToUniversalTime().ToString("dd.MM.yyyy 'um' HH:mm 'UTC'")
    $null=$html.Append("<p>Export vom $stamp</p></header>")
    $fail=@($Findings|Where-Object {$_.level -eq 'Fehler'})
    $tips=@($Findings|Where-Object {$_.level -eq 'Hinweis' -and $_.area -ne 'Demo'})
    $confirmed=@($Findings|Where-Object {$_.level -eq 'Belegt'})
    $details=@($Findings|Where-Object {$_.level -eq 'Info'})
    $tone='pass'
    $status=@{Demo='Deine Demo ist bereit';Export='Export erstellt';Import='Importdurchlauf beendet';Plan='Zielkonten vor der Freigabe prüfen';Verify='Automatisierte Zielprüfungen bestanden';Archive='Archiv übertragen und geprüft';Notebooks='Kopierlauf für Kurs- und Personalnotizbücher beendet';NotebookPlan='Abschnitte zur Kontrolle erfasst';Publish='Veröffentlichung bearbeitet';Work='Abgaben bearbeitet';Grades='Bewertungen bearbeitet';Release='Rückgabe bearbeitet';WorkCopies='Arbeitskopien';PrivateDrafts='Spätere Korrekturen geprüft';Pages='Seitenfreigabe';RepairPlan='Reparaturplan';Repair='Korrekturen';Finalize='Zielstatus geprüft';Delta='Nachmigration beendet'}[$Mode]
    $instruction=@{
        Demo='Öffne Berechtigungen.xlsx und trage im Blatt „Konten“ nur in Spalte C die neuen UPNs ein. Alle Daten sind fiktiv. Die Demo hat keinen Zugriff auf Microsoft 365.'
        Export='Sichere die SHA-256-Prüfsumme getrennt. Prüfe die Hinweise und fülle in Berechtigungen.xlsx auf „Konten“ die gelbe Spalte C aus.'
        Plan='Vergleiche jede Zuordnung mit der Schule. Prüfe Berechtigungen für private Kanäle zusätzlich in der Excel-Datei. Der Plan ändert keine Daten im Ziel.'
        Import='Führe nach der Synchronisierung die separate Zielprüfung mit -Mode Verify aus. Der Exportbestand allein bestätigt keinen erfolgreichen Import.'
        Verify='Kontrolliere die Darstellung, Freigaben und Zugriffsrechte zusätzlich mit Lehrkraft- und Schülerkonten.'
        Archive='Prüfe, wer auf den Archivordner zugreifen kann. Der Inhalt ist vertraulich.'
        Notebooks='Prüfe Titel, Anlagen und Freihand. Teste den Zugriff mit getrennten Konten.'
        NotebookPlan='Abschnittsvorschläge, Zielsichtbarkeit und Schülernamen vor der Freigabe bestätigen.'
        Publish='Die Veröffentlichung erzeugt neue Kursereignisse. Im nächsten Schritt Abgaben übernehmen.'
        Work='Die ursprünglichen Zeitpunkte stehen im Export. Vor der Bewertung die Dateizugriffe stichprobenartig prüfen.'
        Grades='Bewertungen und private Rückmeldungen prüfen. Die Anzeige für Schüler erfordert einen getrennten Rückgabeschritt.'
        Release='Veröffentlichte Werte und Sichtbarkeit vor PrivateDrafts vergleichen.'
        WorkCopies='Abgegebenen Stand und spätere Bearbeitung mit Verify vergleichen.'
        PrivateDrafts='Beide Stände getrennt mit Verify prüfen. Für diesen Schritt ist keine erneute Rückgabe vorgesehen.'
        Pages='Seiten und Freigabeprozesse in SharePoint prüfen. Danach Verify ausführen.'
        RepairPlan='Die geplanten Korrekturen stehen im Serienbericht. Der Plan selbst ändert keine Inhalte.'
        Repair='Nach Korrekturen Verify für die ganze Serie wiederholen.'
        Finalize='Kontrolliere Sichtbarkeit und Archivstatus erneut mit Verify. Die Quelle bleibt erhalten.'
        Delta='Jetzt im neuen Exportordner Verify ausführen.'
    }[$Mode]
    if($Mode -eq 'Verify' -and !$Data.education){
        $instruction='Kontrolliere Darstellung und Zugriffe mit einem Besitzer, einem Mitglied und einer Person ohne Zugriff auf den privaten Kanal.'
    }
    if($tips.Count){
        $tone='attention'
        if($Mode -eq 'Verify'){$status='Ziel gelesen · offene Punkte vor der Abnahme'}
    }
    if($Mode -in 'Plan','Demo','NotebookPlan','RepairPlan'){$tone='info'}
    if($fail.Count){
        $tone='fail';$status="$(Format-NumberLabel $fail.Count Fehler Fehler) im Bericht"
        $instruction='Prüfe die Fehler und die aktuelle Zuordnung, bevor du fortfährst. Behalte das Quellteam.'
    }
    $null=$html.Append("<section class=`"note $tone`"><strong>$(ConvertTo-SafeText $status)</strong>$(ConvertTo-SafeText $instruction)</section>")
    if($fail.Count){
        $null=$html.Append('<h2>Fehler</h2><table><tr><th>Bereich</th><th>Objekt</th><th>Ursache</th></tr>')
        foreach($row in $fail){$null=$html.Append("<tr><td>$(ConvertTo-SafeText $row.area)</td><td>$(ConvertTo-SafeText $row.object)</td><td>$(ConvertTo-SafeText $row.message)$(Get-NoticeInstruction $row)</td></tr>")}
        $null=$html.Append('</table>')
    }
    if($Mode -notin 'Demo','Export'){
        $targetId=if($job.team){$job.team}elseif($TeamId -and $TeamId -ne $empty){"$TeamId"}
        $null=$html.Append("<p class=`"hint`">Zieltenant <code>$(ConvertTo-SafeText $TenantId)</code> · $(ConvertTo-SafeText $targetId) $(ConvertTo-SafeText $job.targetName) $(ConvertTo-SafeText $NewTeamName)</p>")
    }
    $n=Get-Counts $Data
    $null=$html.Append('<h2>Bestand im Export</h2><div class="metrics">')
    Add-Metric $html 'Konten' $n.Personen (Format-NumberLabel $n.Teammitglieder Teammitglied Teammitglieder)
    Add-Metric $html 'Kanäle' $n.Kanäle "$($n.Privat) privat · $($n.Geteilt) geteilt"
    Add-Metric $html 'Nachrichten' ($n.Beiträge+$n.Antworten) "$(Format-NumberLabel $n.Beiträge Beitrag Beiträge) · $(Format-NumberLabel $n.Antworten Antwort Antworten)"
    Add-Metric $html 'Dateien' $n.Dateien "$($n.NurArchiv) nur im Archiv"
    $null=$html.Append('</div><details><summary>Alle Zählwerte und Quell-ID</summary><div class="grid">')
    $labels=@{WeitereDateien='Weitere Dateien';PlannerAufgaben='Planner-Aufgaben';ImportierbareNachrichten='Für den Import vorgesehene Nachrichten';NurArchiv='Dateien nur im Archiv';Dateiblöcke='Unterschiedliche Dateiinhalte';Bewertungsobjekte='Bewertungsobjekte inkl. Feedback';Seiten='Notizbuchseiten';Privat='Private Kanäle';Geteilt='Geteilte Kanäle';Abgabeobjekte='Abgabestände inkl. offener Aufgaben'}
    foreach($k in $n.psbase.Keys){$null=$html.Append("<p>$(ConvertTo-SafeText ($labels[$k] ?? $k))<b>$($n[$k])</b></p>")}
    $null=$html.Append("</div><p>Quellteam <code>$(ConvertTo-SafeText $Data.sourceTeam)</code></p></details>")
    if($Mode -eq 'Verify'){
        if($ledger.Count){Add-AreaSummary $html @(Get-VerificationAreas $ledger $Findings)}
        $null=$html.Append('<p>Der Abgleich bezieht sich auf den geprüften Export. Microsoft vergibt im Ziel neue IDs und Adressen. Abgaben, Rückgaben und Benachrichtigungen erzeugen neue Ereignisse. Eine bestandene Prüfung bestätigt keine identische Historie.</p>')
        if($job.accessChecked){$null=$html.Append("<p><b>$($job.accessChecked) Zugriffsprüfungen</b> mit den von SharePoint berechneten Rechten einzelner Konten. Ein eingeschränkter Zugriff bleibt offen. Zusätzliche Rechte lösen einen Fehler aus.</p>")}
        $null=$html.Append('<h2>So liest du die Prüfung</h2><p><span class="tag good">Geprüft</span> Die genannten Werte stimmen überein. <span class="tag warn">Nacharbeit</span> Mindestens ein Punkt braucht noch deine Kontrolle. <span class="tag bad">Abweichung</span> Eine Prüfung ist fehlgeschlagen.</p><p>Exporthinweise werden bei nachgewiesener Übereinstimmung als erledigt ausgewiesen. Blaue Hinweise erklären den Umfang. Prüfe Sichtbarkeit, Schülerbereiche und externe Verknüpfungen mit getrennten Konten. Nach Korrekturen erneut <code>Verify</code> ausführen.</p>')
    }
    if($ledger.Count){
        if($Mode -eq 'Plan'){$null=$html.Append('<h2>Konten abgleichen</h2><table><tr><th>Quelle</th><th>Zielname</th><th>Ziel-UPN und Objekt-ID</th></tr>')}
        else{$null=$html.Append('<h2>Zielprüfung</h2><table><tr><th>Bereich</th><th>Ergebnis</th><th>Prüfung</th></tr>')}
        foreach($row in $ledger){
            $result=ConvertTo-SafeText $row.result
            if($Mode -ne 'Plan'){
                $css=if($row.result -eq 'Geprüft'){'good'}elseif($row.result -eq 'Nacharbeit'){'warn'}else{'bad'}
                $result="<span class=`"tag $css`">$result</span>"
            }
            $null=$html.Append("<tr><td>$(ConvertTo-SafeText $row.scope)</td><td>$result</td><td>$(ConvertTo-SafeText $row.test)</td></tr>")
        }
        $null=$html.Append('</table>')
    }
    $null=$html.Append('<h2>Kanäle und Zugriff</h2><table><tr><th>Kanal</th><th>Typ</th><th>Mitgliedschaft</th><th class="num">Personen</th><th class="num">Beiträge</th></tr>')
    foreach($c in $Data.channels){
        $kind=$c.info.membershipType
        $label=@{standard='Standard';private='Privat';shared='Geteilt'}[$kind]
        if(!$label){$kind='bad';$label='Unbekannt'}
        $access=if($kind -eq 'standard'){'Über das Team'}else{'Direkt im Kanal'}
        $null=$html.Append("<tr><td><b>$(ConvertTo-SafeText $c.info.displayName)</b></td><td><span class=`"tag $(ConvertTo-SafeText $kind)`">$label</span></td><td>$access</td><td class=`"num`">$($c.members.Count)</td><td class=`"num`">$($c.history.Count)</td></tr>")
    }
    $null=$html.Append('</table>')
    if($Mode -in 'Import','Delta','Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Verify'){Add-CourseDestinations $html $Data}
    if($Data.notes.Count -and $Mode -eq 'NotebookPlan'){$null=$html.Append('<p>Die Vorschläge für die Zielabschnitte findest du im Serienbericht.</p>')}
    if($confirmed.Count){
        $null=$html.Append('<h2>Erledigte Exporthinweise</h2>')
        foreach($item in $confirmed){
            $null=$html.Append("<p><span class=`"tag good`">Bestätigt</span> <b>$(ConvertTo-SafeText $item.area)</b> · $(ConvertTo-SafeText $item.message)</p>")
        }
    }
    if($details.Count){
        $null=$html.Append('<details><summary>Umfang und Grenzen der automatischen Prüfung</summary>')
        foreach($info in $details){$null=$html.Append("<p><b>$(ConvertTo-SafeText $info.area)</b> · $(ConvertTo-SafeText $info.message)</p>")}
        $null=$html.Append('</details>')
    }
    if($tips.Count){
        $null=$html.Append("<h2>$(Format-NumberLabel $tips.Count Hinweis Hinweise) zur Nacharbeit</h2><table><tr><th>Bereich</th><th>Objekt</th><th>Hinweis</th></tr>")
        foreach($issue in $tips){
            $null=$html.Append("<tr><td><span class=`"tag warn`">$(ConvertTo-SafeText $issue.area)</span></td><td>$(ConvertTo-SafeText $issue.object)</td><td>$(ConvertTo-SafeText $issue.message)$(Get-NoticeInstruction $issue)</td></tr>")
        }
        $null=$html.Append('</table>')
    }
    $null=$html.Append('<footer><b>Quellteam behalten.</b> Direkte Chats sind ausgeschlossen. Sonderrechte, Links, App-Daten, Notizbuchbereiche, Abgaben, Noten und frühere Versionen separat abgleichen. Nur für befugte Personen.</footer></main></body></html>')
    Save-Text $File $html.ToString()
}
function Get-BlobLink($Blob,[string]$Name){
    if(!$Blob.hash){return (ConvertTo-SafeText $Name)}
    $null=Get-BlobPath $Blob.hash
    $safe=ConvertTo-SafeText ($Name -replace '[/\\:*?"<>|]','_')
    "<a href=`"Daten/$($Blob.hash).bin`" download=`"$safe`">$(ConvertTo-SafeText $Name)</a>"
}
function Write-NotesIndex($Html,$Tree){
    foreach($s in $Tree.sections){
        $null=$Html.Append("<details><summary>$(ConvertTo-SafeText $s.info.displayName)</summary><ul>")
        foreach($p in $s.pages){
            $null=$Html.Append("<li>$(Get-BlobLink $p.html ($p.info.title+'.txt'))")
            foreach($asset in $p.assets){$null=$Html.Append(" · $(Get-BlobLink $asset.content 'Anlage.bin')")}
            $null=$Html.Append('</li>')
        }
        $null=$Html.Append('</ul></details>')
    }
    foreach($g in $Tree.groups){
        $null=$Html.Append("<details><summary>$(ConvertTo-SafeText $g.info.displayName)</summary>")
        Write-NotesIndex $Html $g.tree
        $null=$Html.Append('</details>')
    }
}
function Format-ArchiveTime($Time){
    if(!$Time){return ''}
    try{([datetimeoffset]$Time).ToUniversalTime().ToString("dd.MM.yyyy · HH:mm 'UTC'")}catch{ConvertTo-SafeText $Time}
}
function Write-ArchiveIndex($Data,[string]$File){
    $html=New-Html $Data.team.displayName
    $null=$html.Append("<p>Export $(ConvertTo-SafeText $Data.exportId)</p></header>")
    $null=$html.Append('<p class="note attention"><strong>Enthält auch private Kanäle und gegebenenfalls Schülerdaten. Nur für befugte Personen.</strong> Diese Übersicht dient zur lokalen Einsicht. Vollständige Metadaten stehen in <a href="snapshot.json">snapshot.json</a>.</p>')
    if($Data.education){
        $null=$html.Append('<h2>Schulaufgaben, Abgaben und Bewertungen</h2><p>Unveröffentlichte und veröffentlichte Bewertungen sind getrennt im Originaldatensatz erkennbar. Ein Abgabeobjekt kann auch eine noch offene Aufgabe sein.</p>')
        foreach($a in $Data.education.assignments){
            $null=$html.Append("<details><summary>$(ConvertTo-SafeText $a.info.displayName) · $(Format-NumberLabel $a.submissions.Count Eintrag Einträge)</summary><p>$(ConvertTo-SafeText $a.info.instructions.content)</p>")
            foreach($r in $a.resources){$null=$html.Append("<p>$(Get-BlobLink $r.content $r.info.resource.displayName)</p>")}
            $null=$html.Append('<table><tr><th>Schülerkonto</th><th>Status und Zeitpunkt</th><th>Abgabe und Bearbeitung</th><th>Punkte und Rückmeldung</th></tr>')
            foreach($sub in $a.submissions){
                $studentId=$sub.info.recipient.userId
                $student=if($studentId){$cache.persons[$studentId]}
                $subStatus=@{working='In Bearbeitung';submitted='Abgegeben';returned='Zurückgegeben';excused='Befreit';reassigned='Erneut zugewiesen'}[[string]$sub.info.status] ?? $sub.info.status
                $null=$html.Append("<tr><td>$(ConvertTo-SafeText ($student.name ?? $studentId))<br>$(ConvertTo-SafeText $student.upn)</td><td>$(ConvertTo-SafeText $subStatus)<br>$(Format-ArchiveTime $sub.info.submittedDateTime)</td><td>")
                foreach($r in $sub.submitted){$null=$html.Append("Abgabe $(Get-BlobLink $r.content $r.info.resource.displayName)<br>")}
                foreach($r in $sub.work){$null=$html.Append("Bearbeitung $(Get-BlobLink $r.content $r.info.resource.displayName)<br>")}
                $null=$html.Append('</td><td>')
                foreach($outcome in $sub.outcomes){
                    $o=$outcome.info
                    if($null -ne $o.points.points){$null=$html.Append("Bewertung $(ConvertTo-SafeText $o.points.points)<br>")}
                    if($null -ne $o.publishedPoints.points){$null=$html.Append("Veröffentlicht $(ConvertTo-SafeText $o.publishedPoints.points)<br>")}
                    if($o.feedback.text.content){$null=$html.Append("Feedback $(ConvertTo-SafeText $o.feedback.text.content)<br>")}
                    if($outcome.content){$null=$html.Append((Get-BlobLink $outcome.content $o.feedbackResource.displayName))}
                    $null=$html.Append("<details><summary>Originaldaten</summary><pre>$(ConvertTo-SafeText (ConvertTo-Data $o))</pre></details>")
                }
                $null=$html.Append('</td></tr>')
            }
            $null=$html.Append('</table></details>')
        }
    }
    $null=$html.Append('<h2>Kanalverlauf</h2>')
    foreach($ch in $Data.channels){
        $kind=@{standard='Standard';private='Privat';shared='Geteilt'}[[string]$ch.info.membershipType] ?? 'Unbekannt'
        $null=$html.Append("<details><summary>$(ConvertTo-SafeText $ch.info.displayName) · $kind · $(Format-NumberLabel $ch.history.Count Beitrag Beiträge)</summary>")
        foreach($thread in $ch.history | Sort-Object {$_.info.createdDateTime}){
            $null=$html.Append('<hr>')
            foreach($m in (@($thread)+@($thread.replies))){
                $null=$html.Append("<p><b>$(ConvertTo-SafeText $m.info.from.user.displayName)</b> $(Format-ArchiveTime $m.info.createdDateTime)</p>")
                if($m.archiveOnly -or $thread.archiveOnly){$null=$html.Append('<p><b>Nur im Archiv</b> · Keine Zuordnung im Ziel.</p>')}
                $text=$m.info.body.content
                if($m.info.body.contentType -eq 'html'){$text=[Net.WebUtility]::HtmlDecode(($text -replace '<[^>]*>',' '))}
                $null=$html.Append("<pre>$(ConvertTo-SafeText $text)</pre>")
                if($m.archiveOnly -or $thread.archiveOnly -or $m.info.reactions.Count -or $m.info.mentions.Count){
                    $details=Select-Fields $m.info @('id','replyToId','messageType','from','mentions','reactions','deletedDateTime','lastEditedDateTime')
                    $null=$html.Append("<details><summary>Identitäten, Erwähnungen und Reaktionen</summary><pre>$(ConvertTo-SafeText (ConvertTo-Data $details))</pre></details>")
                }
                foreach($card in $m.info.attachments){
                    $type=ConvertTo-SafeText ($card.name ?? $card.contentType)
                    $null=$html.Append("<p><b>Anlage</b> · $type</p>")
                    if($card.content){$null=$html.Append("<details><summary>Gesicherte Kartendaten</summary><pre>$(ConvertTo-SafeText $card.content)</pre></details>")}
                    if($card.contentUrl){$null=$html.Append("<pre>$(ConvertTo-SafeText $card.contentUrl)</pre>")}
                }
                foreach($asset in $m.media){$null=$html.Append((Get-BlobLink $asset.blob 'Anlage.bin'))}
            }
        }
        $null=$html.Append('</details>')
    }
    if($Data.notes.Count){$null=$html.Append('<h2>Notizbücher</h2>')}
    foreach($book in $Data.notes){
        $null=$html.Append("<h3>$(ConvertTo-SafeText $book.info.displayName)</h3>")
        if($book.original.content.hash){
            $link=Get-BlobLink $book.original.content ($book.info.displayName+'.zip')
            $null=$html.Append("<p>Originale aus SharePoint · $link · $($book.original.files.Count) Dateien. Vertraulich, kann mehrere persönliche Abschnitte enthalten.</p>")
        }
        Write-NotesIndex $html $book.tree
    }
    $null=$html.Append('<h2>Dateien und Versionen</h2>')
    foreach($drive in $Data.storage){
        if(!@($drive.entries|Where-Object {$_.info.file}).Count){continue}
        $null=$html.Append("<details><summary>$(ConvertTo-SafeText $drive.label)</summary><table><tr><th>Pfad</th><th>Aktuell</th><th>Versionen</th></tr>")
        foreach($entry in $drive.entries){
            if(!$entry.info.file){continue}
            $null=$html.Append("<tr><td>$(ConvertTo-SafeText $entry.path)</td><td>$(Get-BlobLink $entry.content $entry.info.name)</td><td>")
            foreach($v in $entry.versions){$null=$html.Append("$(Get-BlobLink $v.content ($v.info.id+'_'+$entry.info.name))<br>")}
            $null=$html.Append('</td></tr>')
        }
        $null=$html.Append('</table></details>')
    }
    $null=$html.Append('</main></body></html>')
    Save-Text $File $html.ToString()
}
function Save-Snapshot($Data){

    $Data.issues=$issues.ToArray()
    $Data.people=@($cache.persons.Values|Sort-Object {$_.id})
    $Data.blobs=$cache.blobs
    $Data.finished=[datetime]::UtcNow.ToString('o')
    $Data.completeRead=($job.errors -eq 0)
    Save-Text $manifest (ConvertTo-Data $Data)
    $hash=Get-Digest $manifest
    Save-Text (Join-Path $root 'snapshot.sha256') $hash
    $ui.result.hash=$hash

    # Die Zuordnung wird erst nach Abschluss aller Exporte angelegt.


    Write-Report $Data (Join-Path $root 'Export.html') 'Export des Schulteams' $Data.issues
    Write-ArchiveIndex $Data (Join-Path $root 'Archiv.html')
}
function Publish-Archive($Data,[string]$Digest){
    $route="/drives/$(ConvertTo-Segment $ArchiveDriveId)"
    $folder=Invoke-Graph "$route/root"
    $drive=Invoke-Graph $route
    Assert-Condition ($drive.id -ceq $ArchiveDriveId -and $drive.driveType -eq 'documentLibrary') 'Kein SharePoint-Archivlaufwerk.'
    $perms=@(Get-Collection "$route/items/$(ConvertTo-Segment $folder.id)/permissions")
    Assert-Condition (!@($perms|Where-Object {$_.link.scope -in 'anonymous','organization'}).Count) 'Breite Freigabe am Archiv-Stamm gefunden.'
    $new=Invoke-Step 'archive-root' {New-DriveFolder $ArchiveDriveId $folder.id "Schularchiv-$($Data.exportId)"}
    $bin=Invoke-Step 'archive-data' {New-DriveFolder $ArchiveDriveId $new.id 'Daten'}
    $fileIndex=0
    foreach($hash in $Data.blobs.psbase.Keys){
        Show-Activity 'Archivdateien' (++$fileIndex) $Data.blobs.psbase.Count
        $remote=Invoke-Step "archive/$hash" {Send-DriveFile $ArchiveDriveId $bin.id "$hash.bin" (Get-BlobPath $hash)}
        Test-RemoteFile $ArchiveDriveId $remote.id $hash
    }
    # Ableitungen aus dem geprüften Snapshot neu erzeugen, niemals fremde Dateien hochladen.
    $safe=Join-Path $root "Archiv-$runClock.html"
    Write-ArchiveIndex $Data $safe
    foreach($name in 'snapshot.json','Archiv.html'){
        $src=if($name -eq 'snapshot.json'){$manifest}else{$safe}
        $remote=Invoke-Step "archive/$name" {Send-DriveFile $ArchiveDriveId $new.id $name $src}
        Test-RemoteFile $ArchiveDriveId $remote.id (Get-Digest $src)
    }
    $ui.result.archive=$new.id
}

function Write-BatchReport([string]$Failure){
    $title=@{Export='Export';Inventory='Bestandsaufnahme';Demo='Offline-Demo';Check='Kontenprüfung';Plan='Importplan';Prepare='Teams und Kanalrechte';Import='Import';Verify='Zielvergleich';Archive='Archiv';NotebookPlan='Notizbuchzuordnung';Notebooks='Notizbücher';Compare='Änderungen';Delta='Nachmigration';Publish='Kursfreigabe';Work='Abgaben';Grades='Bewertungen';Release='Rückgabe';WorkCopies='Arbeitskopien';PrivateDrafts='Private Korrekturen';Pages='Seitenfreigabe';RepairPlan='Reparaturplan';Repair='Korrekturen';Finalize='Abschluss'}[$Mode]
    $html=New-Html $title 'Teams · Verwaltung und Schule'
    $when=[datetime]::UtcNow.ToString("dd.MM.yyyy 'um' HH:mm 'UTC'")
    $null=$html.Append("<p>$when · Dauer $($ui.clock.Elapsed.ToString('hh\:mm\:ss'))</p></header>")
    $tone='pass'
    $headline='Lauf beendet'
    if($batch.pendingStrict -and !$batch.failed){$tone='attention';$headline=if($batch.verifiedFinal){'Abgeschlossen · Nachkontrolle offen'}elseif($batch.finalOnly){'Nur geplante Abschlussaktionen offen'}else{'Abschluss gesperrt · Nacharbeit erforderlich'}}
    elseif($Failure -or $batch.failed){$tone='fail';$headline='Prüfung erforderlich'}
    elseif($batch.notices){$tone='attention';$headline='Offene Punkte vor der Abnahme'}
    elseif($batch.demo){$tone='info';$headline='Beispieldaten · nur lokal'}
    elseif(($Mode -eq 'Verify' -or $batch.verifiedFinal) -and $batch.green){$headline='Alle automatisierten Prüfungen bestanden'}
    $null=$html.Append("<section class=`"note $tone`"><strong>$headline</strong>$(ConvertTo-SafeText $Failure) $(ConvertTo-SafeText $batch.next)</section>")
    $total=0;$private=0;$posts=0;$files=0;$checks=0;$open=0
    foreach($r in $batch.results){
        $total+=[int]$r.counts.Kanäle;$private+=[int]$r.counts.Privat
        $posts+=[int]$r.counts.Beiträge+[int]$r.counts.Antworten;$files+=[int]$r.counts.Dateien
        $checks+=$r.tests;$open+=$r.open
    }
    $null=$html.Append('<h2>Umfang des Laufs</h2><div class="metrics">')
    Add-Metric $html 'Teams' $batch.results.Count "$($batch.failed) mit Fehlern"
    Add-Metric $html 'Kanäle' $total "$private privat"
    if($Mode -eq 'Verify' -or $batch.verifiedFinal){
        Add-Metric $html 'Prüfungen' $checks 'im Ziel'
        Add-Metric $html 'Offene Punkte' $open 'inkl. Hinweisen der Quelle'
    }elseif($Mode -eq 'Inventory'){
        Add-Metric $html 'Mitgliedschaften' ([int](($batch.results|ForEach-Object {$_.counts.Teammitglieder}|Measure-Object -Sum).Sum)) 'über alle Teams'
        Add-Metric $html 'Pläne' ([int](($batch.results|ForEach-Object {$_.counts.Pläne}|Measure-Object -Sum).Sum)) 'Planner'
    }else{
        Add-Metric $html 'Nachrichten' $posts 'Beiträge und Antworten im Export'
        Add-Metric $html 'Dateien' $files 'im Export, inkl. Archiv'
    }
    $null=$html.Append('</div>')
    if($batch.planId){$null=$html.Append("<p>Plan-ID <code>$(ConvertTo-SafeText $batch.planId)</code></p>")}
    if($batch.hash){$null=$html.Append("<p>Export-ID <code>$(ConvertTo-SafeText $batch.hash)</code></p>")}
    if($batch.deltaHash){$null=$html.Append("<p>Vergleich-ID <code>$(ConvertTo-SafeText $batch.deltaHash)</code></p>")}
    if($batch.repairId){$null=$html.Append("<p>Reparatur-ID <code>$(ConvertTo-SafeText $batch.repairId)</code></p>")}
    if($batch.notebookHash){$null=$html.Append("<p>Notizbuch-ID <code>$(ConvertTo-SafeText $batch.notebookHash)</code></p>")}
    if($batch.extraHash){$null=$html.Append("<p>Zusatz-ID <code>$(ConvertTo-SafeText $batch.extraHash)</code></p>")}
    if($batch.results.Count){
        $null=$html.Append('<h2>Ergebnis pro Team</h2><table><tr><th>Team und Quell-ID</th><th>Ziel</th><th>Ergebnis</th><th>Prüfungen</th><th>Details</th></tr>')
        foreach($row in $batch.results){
            $css=if($row.error){'bad'}elseif($row.notes){'warn'}else{'good'}
            $state=if($row.error){'Fehler'}elseif($row.notes){'Prüfen'}else{'Schritt erledigt'}
            $link=if($row.report){"<a href=`"$(ConvertTo-SafeText $row.report)`">Bericht</a>"}else{''}
            $count=if($row.tests){"$($row.passed) / $($row.tests)"}else{'–'}
            $null=$html.Append("<tr><td><b>$(ConvertTo-SafeText $row.name)</b><br><span class=`"hint`">$(ConvertTo-SafeText $row.id)</span></td><td>$(ConvertTo-SafeText $row.target)</td><td><span class=`"tag $css`">$state</span> $(ConvertTo-SafeText $row.error)</td><td>$count</td><td>$link<br>$(Format-NumberLabel $row.notes Hinweis Hinweise)</td></tr>")
        }
        $null=$html.Append('</table>')
    }
    if($Mode -eq 'Verify' -or $batch.verifiedFinal){
        if($batch.details.Count -eq $batch.plan.teams.Count){Add-AreaSummary $html $batch.areas -Series}
        else{$null=$html.Append('<p class="note fail">Unvollständige Prüfung. Es liegt kein Gesamtvergleich der Bereiche vor.</p>')}
    }
    if($Mode -eq 'Check' -and $batch.stages){Add-StageTable $html}
    if($Mode -eq 'Plan' -and $batch.plan.options.byCourse){
        $null=$html.Append('<h2>Lehrkraft je Zielkurs</h2><p>Die genannten Lehrkräfte melden sich selbst an. Bei einer falschen Zuordnung den Plan nicht freigeben.</p><table><tr><th>Kurs</th><th>Geplantes Konto</th></tr>')
        foreach($course in $batch.plan.teams|Where-Object {$_.teacher}){
            $null=$html.Append("<tr><td>$(ConvertTo-SafeText $course.name)</td><td>$(ConvertTo-SafeText $course.teacher)</td></tr>")
        }
        $null=$html.Append('</table>')
    }
    if($Mode -eq 'Prepare'){
        $null=$html.Append('<h2>Websites der Zielkanäle</h2><p>Vor der Dateiübertragung effektiven Zugriff, Gruppen und App-Zuweisung je Website kontrollieren. Die IDs und Ordner stehen auch im zugehörigen Statusbericht.</p>')
        foreach($row in $batch.results){
            if(!$row.provisioned){continue}
            $null=$html.Append("<h3>$(ConvertTo-SafeText $row.name)</h3><table><tr><th>Kanal</th><th>Konten</th><th>Website im Ziel</th><th>Kanal-ID im Ziel</th></tr>")
            foreach($item in $row.provisioned){
                $kind=@{standard='Standard';private='Privat';shared='Geteilt'}[$item.kind]
                $null=$html.Append("<tr><td>$(ConvertTo-SafeText $item.name)<br>$kind</td><td>$($item.members) direkt bzw. über das Team<br>$($item.owners.Count) Besitzer</td><td>$(ConvertTo-SafeText $item.url)<br><code>$(ConvertTo-SafeText $item.site)</code></td><td><code>$(ConvertTo-SafeText $item.target)</code></td></tr>")
            }
            $null=$html.Append('</table>')
        }
    }
    if($batch.todo.Count){
        $null=$html.Append('<h2>Nacharbeit über alle Teams</h2><p>Die Einzelberichte enthalten die betroffenen Objekte. Auch als <code>Nacharbeit-&lt;Plan-ID&gt;.json</code> im Exportordner.</p>')
        foreach($group in $batch.todo|Group-Object next|Sort-Object Count -Descending){
            $null=$html.Append("<details open><summary>$(ConvertTo-SafeText $group.Name) · $($group.Count)</summary><table><tr><th>Team</th><th>Bereich</th><th>Befund</th></tr>")
            foreach($notice in $group.Group){
                $null=$html.Append("<tr><td>$(ConvertTo-SafeText $notice.team)</td><td>$(ConvertTo-SafeText $notice.area)<br>$(ConvertTo-SafeText $notice.object)</td><td>$(ConvertTo-SafeText $notice.message)</td></tr>")
            }
            $null=$html.Append('</table></details>')
        }
    }
    if($Mode -eq 'RepairPlan' -and $batch.repairId){
        $null=$html.Append('<h2>Vorgeschlagene Korrekturen</h2><p>Vor der Freigabe prüfen. Bei Metadaten werden nur die genannten abweichenden Werte aus der Quelle wiederhergestellt. Es werden keine Inhalte gelöscht.</p>')
        foreach($repair in $batch.details){
            $null=$html.Append("<h3>$(ConvertTo-SafeText $repair.name) · $($repair.actions.Count)</h3>")
            if(!$repair.actions.Count){continue}
            $null=$html.Append('<table><tr><th>Art</th><th>Objekt</th><th>Änderung oder Ziel</th></tr>')
            foreach($change in $repair.actions){
                $null=$html.Append("<tr><td>$(ConvertTo-SafeText $change.kind)</td><td>$(ConvertTo-SafeText $change.name)</td><td>$(ConvertTo-SafeText $change.detail)</td></tr>")
            }
            $null=$html.Append('</table>')
        }
    }
    if($Mode -eq 'NotebookPlan' -and $batch.notebookHash){Add-NotebookProposals $html}
    if($batch.excluded.Count -and $Mode -in 'Check','Plan'){
        $null=$html.Append('<h2>Ausgeschlossene Quellkonten</h2><p>Diese Konten werden im Ziel nicht zugeordnet. Ihre Beiträge bleiben im ursprünglichen Archiv.</p><ul>')
        foreach($id in $batch.excluded){$null=$html.Append("<li><code>$(ConvertTo-SafeText $id)</code></li>")}
        $null=$html.Append('</ul>')
    }
    if($Mode -eq 'Plan' -and $batch.plan.users.Count){
        $null=$html.Append('<h2>Identitäten vor der Freigabe prüfen</h2><table><tr><th>Quelle</th><th>Ziel</th><th>Objekt-ID</th></tr>')
        foreach($u in $batch.plan.users){
            $null=$html.Append("<tr><td>$(ConvertTo-SafeText $u.oldName)<br>$(ConvertTo-SafeText $u.oldUpn)</td><td>$(ConvertTo-SafeText $u.name)<br>$(ConvertTo-SafeText $u.upn)</td><td><code>$(ConvertTo-SafeText $u.id)</code></td></tr>")
        }
        $null=$html.Append('</table>')
    }
    $null=$html.Append('<footer><b>Keine Löschfreigabe für die Quelle.</b> Die Anzeige bewertet den ausgeführten Schritt. Auch bei bestandenen Einzelprüfungen müssen historische Daten, Zugriffe, externe Verknüpfungen und Darstellung fachlich abgenommen werden. Berichte enthalten vertrauliche Daten.</footer></main></body></html>')
    $batch.report="$Mode-$runClock.html"
    Save-Text (Join-Path $batchRoot $batch.report) $html.ToString()
    Save-Text (Join-Path $batchRoot "Status-$runClock.json") (ConvertTo-Data ([ordered]@{
        date=$when;mode=$Mode;report=$batch.report;areas=$batch.areas;error=$Failure;pending=[bool]$batch.pendingStrict;next=$batch.next;teams=$batch.results.ToArray()
    }))
}
function Show-BatchStatus {
    $items=@(Get-ChildItem -LiteralPath $batchRoot -Filter 'Status-*.json' -File|Sort-Object Name -Descending)
    Assert-Condition $items.Count 'Kein vorheriger Lauf.'
    $last=Read-Data $items[0].FullName
    Write-Value 'Letzter Lauf' "$($last.mode) · $($last.date)"
    $ui.full=$last.teams.Count
    foreach($r in $last.teams){
        $batch.results.Add($r)
        if($r.error){$batch.failed++}
        if($r.notes){$batch.notices++}
        Write-TeamLine $r
    }
    $batch.report=$last.report
    $batch.areas=$last.areas
    if($last.pending){$batch.pendingStrict=$true;$batch.next=$last.next;return}
    if($last.error){throw "Prüfung: Letzter Lauf mit Fehler. $($last.error)"}
}

# Nur im geschützten Arbeitsordner. Die Vorschau enthält keine Notenwerte.
function Add-CourseDestinations($Html,$Data){
    if(!$Data.education -or !$Data.education.assignments.Count){return}
    $null=$Html.Append('<h2>Empfänger der Schulaufgaben</h2><p>Vor der Veröffentlichung den ursprünglichen Empfängerkreis mit den zugeordneten Konten im Schulteam vergleichen. Die Angaben stammen aus dem Export und dem genehmigten Plan.</p>')
    foreach($a in $Data.education.assignments){
        $status=@{draft='Entwurf';assigned='Zugewiesen';published='Veröffentlicht';scheduled='Geplant';inactive='Inaktiv'}[[string]$a.info.status] ?? $a.info.status
        $ids=@(if($a.info.assignTo.'@odata.type' -like '*IndividualRecipient'){$a.info.assignTo.recipients}
            elseif($a.info.assignTo.'@odata.type' -like '*ClassRecipient'){$Data.education.members|Where-Object {$_.id -notin $Data.education.teachers.id}|ForEach-Object {$_.id}})
        $null=$Html.Append("<details><summary>$(ConvertTo-SafeText $a.info.displayName) · $(ConvertTo-SafeText $status) · $(Format-NumberLabel $ids.Count Zielkonto Zielkonten)</summary>")
        if($a.info.dueDateTime){
            $null=$Html.Append("<p>Ursprüngliche Fälligkeit $(Format-ArchiveTime $a.info.dueDateTime)</p>")
        }
        if(!$ids.Count){
            $null=$Html.Append('<p>Empfängerkreis nicht eindeutig. Vor einer Veröffentlichung im Ziel prüfen.</p></details>')
            continue
        }
        $null=$Html.Append('<table><tr><th>Konten in der Verwaltung</th><th>Konten in der Schule</th><th>Stand in der Quelle</th></tr>')
        $byId=@{}
        foreach($submission in $a.submissions){
            if($submission.info.recipient.userId){$byId[$submission.info.recipient.userId]=$submission.info.status}
        }
        foreach($student in $ids){
            $old=$cache.persons[$student]
            $new=$batch.targetUsers[$student]
            $local=@{working='In Bearbeitung';submitted='Abgegeben';returned='Zurückgegeben';reassigned='Erneut zugewiesen';excused='Erlassen'}[[string]$byId[$student]] ?? $byId[$student] ?? 'Kein Abgabeobjekt'
            $null=$Html.Append("<tr><td>$(ConvertTo-SafeText ($old.upn ?? $student))</td><td>$(ConvertTo-SafeText ($new.userPrincipalName ?? 'Ungeklärt'))</td><td>$(ConvertTo-SafeText $local)</td></tr>")
        }
        $null=$Html.Append('</table></details>')
    }
}
function Add-NotebookProposals($Html){
    $null=$Html.Append('<h2>Abschnittszuordnung vor der Freigabe</h2><p>Konten und Abschnittspfade liefern Vorschläge. <code>new:</code> legt den Abschnitt in einer geprüften bestehenden Gruppe an. Prüfe jede Person und die wirksamen Rechte in Teams. Bei einer Korrektur nur <code>sections[].target</code> in der JSON-Datei anpassen und die Prüfsumme neu berechnen.</p>')
    foreach($location in $batch.details){
        $null=$Html.Append("<h3>$(ConvertTo-SafeText $location.teamName)</h3><p>Website <code>$(ConvertTo-SafeText $location.site)</code></p>")
        $lookup=[hashtable]::new([StringComparer]::Ordinal)
        foreach($entry in $location.targets){$lookup[$entry.id]=$entry}
        $null=$Html.Append('<table><tr><th>Quelle</th><th>Seiten</th><th>Vorschlag im Ziel</th><th>Ziel-ID</th></tr>')
        foreach($line in $location.sections){
            $selected=$lookup[$line.target]
            $path=if($selected){"$($selected.bookTitle) / $($selected.names -join ' / ')"}
                elseif($line.target -clike 'new:*'){
                    $group=@($location.groups|Where-Object {$_.id -ceq $line.target.Substring(4)})[0]
                    "$($group.bookTitle) / $($group.names -join ' / ') / $($line.names[-1])"
                }else{'Kein eindeutiger Vorschlag'}
            $null=$Html.Append("<tr><td>$(ConvertTo-SafeText $line.bookTitle) / $(ConvertTo-SafeText ($line.names -join ' / '))</td><td>$([int]$line.pages)</td><td>$(ConvertTo-SafeText $path)<br>$(ConvertTo-SafeText $line.reason)<br>$(ConvertTo-SafeText $line.account)</td><td><code>$(ConvertTo-SafeText $line.target)</code></td></tr>")
        }
        $null=$Html.Append('</table><details><summary>Alle angebotenen Zielabschnitte</summary><table><tr><th>Notizbuch und Abschnitt</th><th>Bereits vorhandene Seiten</th><th>Ziel-ID</th></tr>')
        foreach($option in $location.targets){
            $null=$Html.Append("<tr><td>$(ConvertTo-SafeText $option.bookTitle) / $(ConvertTo-SafeText ($option.names -join ' / '))</td><td>$($option.pages.Count)</td><td><code>$(ConvertTo-SafeText $option.id)</code></td></tr>")
        }
        $null=$Html.Append('</table></details>')
    }
}

function Add-AreaSummary($Html,$Areas,[switch]$Series){
    if(!$Areas.Count){return}
    $label=if($Series){'Bereiche der geprüften Teams'}else{'Prüfergebnis je Bereich'}
    $null=$Html.Append("<h2>$label</h2><div class=`"areas`">")
    foreach($row in $Areas|Sort-Object @{Expression={$_.errors};Descending=$true},@{Expression={$_.open};Descending=$true},{$_.name}){
        $css=if($row.errors){'bad'}elseif($row.green){'good'}else{'warn'}
        $badge=if($row.errors){"$($row.errors) Fehler"}elseif($row.green){'✓ Geprüft'}else{"$($row.open) offen"}
        $scope=if($Series){" · $(Format-NumberLabel $row.teams Team Teams)"}
        $null=$Html.Append("<div class=`"area`"><span class=`"tag $css`">$badge</span><strong>$(ConvertTo-SafeText $row.name)</strong><p>$($row.passed) von $($row.checked) bestanden$scope</p></div>")
    }
    $null=$Html.Append('</div><p class="hint">Nur erfasste Bereiche. Grün setzt bestandene Einzelprüfungen und keine offenen Hinweise in diesem Bereich voraus. Die Abnahme mit Testkonten bleibt erforderlich.</p>')
}
