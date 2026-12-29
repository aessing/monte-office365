
# Statusanzeige. Nur der Informationsstrom erhält Text, nie die Nutzdaten-Pipeline.
$ui=@{
    clock=[Diagnostics.Stopwatch]::StartNew(); calls=0; index=0; phase=''; started=0L
    last=-1000L; note=''; bar=0; totalItems=0; busy=$false; previous=0
    completed=0; reused=0; checks=0; result=@{}
    widths=74; rich=$false; live=$false; colors=@{}
}
function ConvertTo-ConsoleText([string]$Text){
    # Namen und Texte aus der Cloud dürfen keine Terminalbefehle enthalten.
    ($Text -replace '[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',' ').Trim()
}
function Format-Accent([string]$Text,[string]$Color='normal'){
    if(!$ui.rich){return $Text}
    $ui.colors[$Color]+$Text+"`e[0m"
}
function Get-ConsoleWidth {
    try{$columns=$Host.UI.RawUI.WindowSize.Width}catch{$columns=80}
    if(!$columns -or $columns -lt 10){$columns=80}
    [math]::Min(94,[int]$columns-4)
}
function Write-Rule {
    $symbol=if($ui.rich){'─'}else{'-'}
    Write-Host ('  '+(Format-Accent ($symbol*$ui.widths) border))
}
function Write-Pair([string]$Left,[string]$Right,[string]$Tone='normal',[string]$EndTone='dim'){
    $space=$ui.widths-$Left.Length-$Right.Length
    if($space -lt 2){$line=$Left+'  '+$Right;Write-Host ('  '+(Format-Accent $line $Tone))}
    else{Write-Host ('  '+(Format-Accent $Left $Tone)+(' '*$space)+(Format-Accent $Right $EndTone))}
}
function Write-Value([string]$Name,[string]$Value,[string]$Tone='normal'){
    if([string]::IsNullOrWhiteSpace($Value)){return}
    $safe=ConvertTo-ConsoleText $Value
    $label=$Name.PadRight(14)
    if($safe.Length+$label.Length -gt $ui.widths){
        Write-Host ('  '+(Format-Accent $Name dim))
        Write-Host ('  '+(Format-Accent $safe $Tone))
    }else{
        Write-Host ('  '+(Format-Accent $label dim)+(Format-Accent $safe $Tone))
    }
}
function Start-Overview {
    $ui.widths=Get-ConsoleWidth
    $ui.rich=($Style -ne 'Plain' -and !$env:CI -and !(Test-Path Env:NO_COLOR) -and
        $env:TERM -ne 'dumb' -and $Host.UI.SupportsVirtualTerminal -and
        $PSStyle.OutputRendering -ne 'PlainText' -and ![Console]::IsOutputRedirected)
    $ui.live=($ui.rich -and !$NoProgress -and $Host.Name -eq 'ConsoleHost' -and $ui.widths -ge 44 -and $VerbosePreference -ne 'Continue')
    if($ui.rich){
        $light=($Style -eq 'Light')
        if($Style -eq 'Auto'){
            try{$light=$Host.UI.RawUI.BackgroundColor -in 'White','Gray','Yellow','Cyan'}catch{$light=$false}
            if($env:COLORFGBG -match ';(7|15)$'){$light=$true}
        }
        $palette=if($light){@{brand=24;dim=240;border=247;good=29;warn=130;bad=160;step=25;normal=234}}
        else{@{brand=81;dim=250;border=242;good=79;warn=221;bad=210;step=111;normal=255}}
        foreach($key in $palette.Keys){
            $bold=if($key -in 'brand','good','bad','warn'){'1;'}else{''}
            $ui.colors[$key]="`e[$($bold)38;5;$($palette[$key])m"
        }
    }
    $ui.full=1
    $teamLabel=@{Demo='Offline-Demo';Inventory='Bestand';Export='Export';Plan='Zielplanung';Check='Kontenprüfung';Prepare='Teams und Kanalrechte';Import='Import';Verify='Zielvergleich';Notes='OneNote';Notebooks='Notizbücher';NotebookPlan='Notizbuchzuordnung';Archive='Archiv';Publish='Kursfreigabe';Work='Abgaben';Grades='Bewertungen';Release='Rückgabe';WorkCopies='Arbeitskopien';PrivateDrafts='Private Korrekturen';Compare='Änderungsvergleich';Delta='Nachmigration';Pages='Seitenfreigabe';RepairPlan='Reparaturplan';Repair='Korrekturen';Finalize='Abschluss';Status='Status'}[$Mode]
    $logo=if($ui.rich){'▰▰  TEAMS'}else{'TEAMS'}
    $badge=if($Mode -in 'Demo','Check','Compare','Status'){'LOKAL'}elseif($Mode -in 'Export','Inventory'){'QUELLE LESEN'}elseif($Apply){'ZIEL SCHREIBEN'}else{'ZIEL LESEN'}
    $tone=if($Apply){'warn'}else{'dim'}
    Write-Host ''
    Write-Pair "$logo  /  $teamLabel" $badge brand $tone
    Write-Rule
    if($TenantId){Write-Value 'Tenant' "$TenantId"}
    Write-Value 'Ordner' $Path
    Write-Host ''
}
function Clear-Activity {
    if($ui.busy){
        Write-Host -NoNewline "`r`e[2K"
        $ui.busy=$false
    }
}
function Show-Activity {
    param([string]$Text,[int]$Current=0,[int]$Total=0,[switch]$Now)
    if(!$ui.live -or !$ui.phase){return}
    if($PSBoundParameters.ContainsKey('Text')){
        $ui.note=ConvertTo-ConsoleText $Text
        $ui.bar=$Current; $ui.totalItems=$Total
    }
    $nowMs=$ui.clock.ElapsedMilliseconds
    if(!$Now -and ($nowMs-$ui.last) -lt 180){return}
    $ui.last=$nowMs
    $width=Get-ConsoleWidth
    if($width -lt 44){Clear-Activity;return}
    $spinner='◐◓◑◒'[[int][math]::Floor($nowMs/220)%4]
    $number='{0:00}/{1:00}' -f $ui.index,$ui.full
    $label=if($ui.note){$ui.note}else{$ui.phase}
    $tail=if($ui.totalItems -gt 0){"$($ui.bar)/$($ui.totalItems)"}
        elseif($ui.calls){"$($ui.calls) API"}else{''}
    $suffix=$ui.clock.Elapsed.ToString('hh\:mm\:ss')
    $hint="$tail  $suffix".Trim()
    $range=if($ui.totalItems -gt 0){$ui.bar/[double]$ui.totalItems}else{($ui.index-1)/[double]$ui.full}
    $count=[math]::Clamp([int][math]::Floor(10*$range),0,10)
    $room=$width-$hint.Length-25
    if($label.Length -gt $room){$label=$label.Substring(0,$room-1)+'…'}
    $line="`r`e[2K  "+(Format-Accent "$spinner  $number" step)+'  '+(Format-Accent $label.PadRight($room) normal)+'  '+
        (Format-Accent ('━'*$count) brand)+(Format-Accent ('─'*(10-$count)) border)+'  '+(Format-Accent $hint dim)
    Write-Host -NoNewline $line
    $ui.busy=$true
}
function Format-NumberLabel([int]$Count,[string]$One,[string]$Many){
    if($Count -eq 1){return "1 $One"}
    "$Count $Many"
}
function Complete-Overview([string]$Failure){
    $tone=if($batch.pendingStrict -and !$batch.failed){'warn'}elseif($Failure -or $batch.failed){'bad'}elseif($batch.notices){'warn'}else{'good'}
    $status=if($tone -eq 'bad'){'[!] Lauf mit Fehlern'}elseif($tone -eq 'warn'){'[!] Ergebnisse prüfen'}elseif($ui.rich){'✓  Lauf beendet'}else{'[OK] Lauf beendet'}
    Write-Rule
    Write-Pair $status ($ui.clock.Elapsed.ToString('hh\:mm\:ss')) $tone dim
    if($batch.results.Count){Write-Value 'Teams' "$($batch.results.Count) geprüft  /  $($batch.failed) Fehler  /  $($batch.notices) mit Hinweisen"}
    if($Mode -eq 'Verify' -or $batch.verifiedFinal){
        $checks=[int](($batch.results|ForEach-Object {$_.tests}|Measure-Object -Sum).Sum)
        $passed=[int](($batch.results|ForEach-Object {$_.passed}|Measure-Object -Sum).Sum)
        $open=[int](($batch.results|ForEach-Object {$_.open}|Measure-Object -Sum).Sum)
        $accent=if($batch.green -and !$Failure){'good'}else{'warn'}
        Write-Value 'Prüfungen' "$passed von $checks bestanden  /  $(Format-NumberLabel $open 'offener Punkt' 'offene Punkte')" $accent
    }
    if(($Mode -eq 'Verify' -or $batch.verifiedFinal) -and $batch.results.Count){
        $greenTeams=@($batch.results|Where-Object {$_.green -and !$_.error}).Count
        if($batch.plan.teams.Count -gt 1){Write-Value 'Grün' "$greenTeams von $($batch.plan.teams.Count) Teams ohne offene automatische Prüfungen" $accent}
        $effective=[int](($batch.details|ForEach-Object {$_.effectiveChecks}|Measure-Object -Sum).Sum)
        if($effective){Write-Value 'Zugriffe' "$effective wirksame Berechtigungen geprüft" brand}
        $resolved=[int](($batch.results|ForEach-Object {$_.resolved}|Measure-Object -Sum).Sum)
        if($resolved){Write-Value 'Nachweis' "$resolved frühere Hinweise im Ziel geklärt" brand}
        foreach($group in $batch.todo|Group-Object next|Sort-Object Count -Descending|Select-Object -First 4){
            Write-Value 'Nacharbeit' "$($group.Name) · $($group.Count)" warn
        }
    }
    if($batch.areas.Count -and ($Mode -eq 'Status' -or $Mode -eq 'Verify' -or $batch.verifiedFinal)){
        $verifiedCount=@($batch.areas|Where-Object {$_.green}).Count
        $passedTone=if($batch.failed){'bad'}elseif($verifiedCount -ne $batch.areas.Count){'warn'}else{'good'}
        Write-Value 'Bereiche' "$verifiedCount von $($batch.areas.Count) erfassten Bereichen ohne offene Punkte" $passedTone
        if($batch.results.Count -eq 1 -or $verifiedCount -ne $batch.areas.Count){
            foreach($area in $batch.areas|Sort-Object @{Expression={$_.errors};Descending=$true},@{Expression={$_.open};Descending=$true},{$_.name}){
                if($area.green -and $batch.results.Count -gt 1){continue}
                $sign=if($area.errors){'!'}elseif(!$area.green){'?'}elseif($ui.rich){'✓'}else{'+'}
                $color=if($area.errors){'bad'}elseif(!$area.green){'warn'}else{'good'}
                $detail=if($area.errors){" · $($area.errors) Fehler"}elseif($area.open){" · $($area.open) offen"}else{''}
                Write-Pair "  $sign  $(ConvertTo-ConsoleText $area.name)" "$([int]$area.passed) / $([int]$area.checked)$detail" $color $color
            }
        }
    }
    if($Mode -in 'Demo','Export','Plan','Verify','Import','Delta','Check' -and $batch.results.Count){
        $channels=0;$private=0;$files=0;$posts=0;$submissions=0
        foreach($row in $batch.results){
            $channels+=[int]$row.counts.Kanäle;$private+=[int]$row.counts.Privat
            $files+=[int]$row.counts.Dateien
            $posts+=[int]$row.counts.Beiträge+[int]$row.counts.Antworten
            $submissions+=[int]$row.counts.Abgabeobjekte
        }
        Write-Value 'Quellbestand' "$(Format-NumberLabel $channels Kanal Kanäle) ($private privat)  /  $(Format-NumberLabel $files Datei Dateien)"
        Write-Value 'Nachrichten' "$(Format-NumberLabel $posts Kanalnachricht Kanalnachrichten)"
        if($submissions){Write-Value 'Unterricht' "$(Format-NumberLabel $submissions 'erfasster Abgabestand' 'erfasste Abgabestände')"}
    }
    if($batch.stageFile){Write-Value 'Etappen' "$(Format-NumberLabel $batch.stages.Count Gruppe Gruppen) · $($batch.stageFile)" brand}
    if($batch.people){Write-Value 'Zuordnung' (Format-NumberLabel $batch.people Konto Konten)}
    if($ui.completed -or $ui.reused -or ($Mode -in $writeModes -and $batch.results.Count)){Write-Value 'Journal' "$($ui.completed) neu  /  $($ui.reused) wiederverwendet"}
    if($batch.report){Write-Value 'Bericht' $batch.report brand}
    if($batch.hash){Write-Value 'Export-ID' $batch.hash}
    if($batch.planId){Write-Value 'Plan-ID' $batch.planId}
    if($batch.repairId){Write-Value 'Reparatur-ID' $batch.repairId}
    if($batch.notebookHash){Write-Value 'Notizbuch-ID' $batch.notebookHash}
    if($batch.deltaHash){Write-Value 'Vergleich-ID' $batch.deltaHash}
    if($batch.extraHash){Write-Value 'Zusatz-ID' $batch.extraHash}
    $hint=if($batch.pendingStrict){$batch.next} elseif($Failure){'Behalte die Quelle. Prüfe den Bericht vor der Wiederholung.'}
        elseif($batch.next){$batch.next}
        else{'Behalte die Quelle bis zur fachlichen Abnahme.'}
    $lead=Format-Accent '> ' brand
    $part=''
    foreach($word in ((ConvertTo-ConsoleText $hint) -split '\s+')){
        if($part -and $word.Length+$part.Length+3 -gt $ui.widths){
            Write-Host ('  '+$lead+(Format-Accent $part normal))
            $part='';$lead='  '
        }
        $part=($part+' '+$word).Trim()
    }
    if($part){Write-Host ('  '+$lead+(Format-Accent $part normal))}
    Write-Host ''
}
function Write-TeamLine($Row){
    Clear-Activity
    $status=if($Row.error){'FEHLER'}elseif($Row.notes){'PRÜFEN'}elseif($ui.rich){'✓ OK'}else{'OK'}
    $tone=if($Row.error){'bad'}elseif($Row.notes){'warn'}else{'good'}
    $prefix='[{0:00}/{1:00}]' -f $batch.results.Count,$ui.full
    $name=ConvertTo-ConsoleText $Row.name
    $room=[math]::Max(12,$ui.widths-22)
    if($name.Length -gt $room){$name=$name.Substring(0,$room-1)+'…'}
    Write-Pair "$prefix  $name" $status normal $tone
    if($Row.error){Write-Value 'Fehler' $Row.error bad}
}
