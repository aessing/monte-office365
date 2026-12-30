# Das Serienmanifest bindet jeden einzelnen Snapshot an den zugehörigen Quelltenant.
function New-Cache {
    $out=@{persons=@{};blobs=@{};target=$batch.targetUsers}
    foreach($key in 'ids','links','courseFiles','channels','items','byFile','destDrives','libraries','siteMap','spoRoots','notes','objects','bookLinks','lists'){
        $out[$key]=[hashtable]::new([StringComparer]::Ordinal)
    }
    $out
}
function New-Job {
    @{pending=@{};done=@{};name='';stateFile='';team='';errors=0;gaps=0;accessChecked=0;resolved=@{}}
}
function Get-TeamDirectory($Id,[string]$BaseDir=$batchRoot){
    Assert-Condition ($Id -match '^[a-f0-9]{8}-([a-f0-9]{4}-){3}[a-f0-9]{12}$') 'Ungültige Team-ID im Manifest.'
    $parent=Join-Path $BaseDir 'Teams'
    $folder=Join-Path $parent $Id
    Assert-Condition (!([IO.DirectoryInfo]$parent).LinkTarget -and !([IO.DirectoryInfo]$folder).LinkTarget) 'Verknüpfte Arbeitsordner werden nicht verarbeitet.'
    $folder
}
function Set-SourceAccountExclusions($Data,[string[]]$Excluded){
    Assert-Condition ($Data.team.specialization -eq 'none' -and $Data.team.visibility -eq 'private' -and
        !$Data.incoming.Count -and !@($Data.channels|Where-Object {$_.info.membershipType -ne 'standard'}).Count) 'Kontenausschlüsse sind für private Standardteams mit Standardkanälen verfügbar.'
    $departed=@($Data.people|Where-Object {$_.id -in $Excluded})
    Assert-Condition ($departed.Count -eq $Excluded.Count) 'Ausgeschlossene Quellkonten fehlen im Export.'
    foreach($person in $departed){
        Assert-Condition ($person.usage.Count -and !@($person.usage|Where-Object {$_ -notin 'Team','Beitrag'}).Count) 'Ein ausgeschlossenes Konto wird auch für andere Inhalte oder Rechte benötigt.'
    }
    $members=@($Data.members|Where-Object {$_.userId -notin $Excluded})
    Assert-Condition (@($members|Where-Object {$_.roles -contains 'owner'}).Count -gt 0) 'Nach dem Ausschluss muss mindestens ein Teambesitzer übrig bleiben.'
    $Data.members=$members
    $Data.people=@($Data.people|Where-Object {$_.id -notin $Excluded})
    $archived=0
    foreach($channel in $Data.channels){
        $before=@(Get-Posts $channel).Count
        $channel.members=@($channel.members|Where-Object {$_.userId -notin $Excluded})
        $channel.allMembers=@($channel.allMembers|Where-Object {$_.userId -notin $Excluded})
        foreach($thread in $channel.history){
            if($thread.info.from.user.id -in $Excluded){$thread.archiveOnly=$true}
            foreach($reply in $thread.replies){
                if($reply.info.from.user.id -in $Excluded){$reply.archiveOnly=$true}
            }
        }
        $archived+=$before-@(Get-Posts $channel).Count
    }
    $scopes=@(
        $Data.sites
        foreach($library in $Data.storage){$library.sp;foreach($entry in $library.entries){$entry.sp}}
        foreach($book in $Data.notes){foreach($section in Get-SourceSections $book.tree (Get-BookKey $book)){$section.part.access}}
    )
    foreach($scope in $scopes){
        if($scope.effective -is [Collections.IDictionary]){
            foreach($id in $Excluded){$null=$scope.effective.Remove($id)}
            Assert-Condition $scope.effective.Count 'Nach einem Kontenausschluss fehlt der Vergleich für die effektiven Rechte.'
        }
    }
    $Data.issues=@($Data.issues)+[ordered]@{level='Hinweis';area='Kontenausschlüsse';object=$Data.sourceTeam;message="Ausgeschlossene Quellkonten: $($Excluded.Count). Zusätzliche Nachrichten im Archiv: $archived."}
}
function Read-TeamData($Item,[string]$BaseDir=$batchRoot){
    $file=Join-Path (Get-TeamDirectory $Item.id $BaseDir) 'snapshot.json'
    Assert-Condition ([IO.File]::Exists($file) -and !([IO.FileInfo]$file).LinkTarget -and (Get-Digest $file) -ceq $Item.hash) "Snapshot fehlt oder wurde verändert ($($Item.id))."
    $d=Read-Data $file
    Assert-Condition ($d.sourceTeam -eq $Item.id -and $d.sourceTenant -eq $Item.tenant -and $d.completeRead -and $d.exportId -eq $Item.exportId) 'Snapshot und Serienmanifest weichen ab oder der Export ist unvollständig.'
    if($batch.excluded.Count){Set-SourceAccountExclusions $d $batch.excluded}
    $d
}
function Get-SelectedTeams($Items){
    if(!$TeamIds.Count){return $Items}
    $filtered=@($Items|Where-Object {$_.id -in $TeamIds})
    Assert-Condition ($filtered.Count -eq $TeamIds.Count) 'Unbekannte oder doppelte Team-ID in der Auswahl.'
    $filtered
}
function Read-Batch([string]$BaseDir,[string]$Expected){
    $file=Join-Path $BaseDir 'Serie.json'
    Assert-Condition ([IO.File]::Exists($file) -and !([IO.FileInfo]$file).LinkTarget) 'Vollständige Serie.json fehlt. Prüfe den Exportbericht.'
    $actual=Get-Digest $file
    if(!$Expected){$Expected=[IO.File]::ReadAllText((Join-Path $BaseDir 'Serie.sha256')).Trim()}
    Assert-Condition ($actual -eq $Expected) 'Prüfsumme der Serie stimmt nicht mit der Export-ID überein.'
    $set=Read-Data $file
    Assert-Condition ($set.format -eq 2 -and $set.teams.Count -gt 0 -and $set.sourceTenant -as [guid]) 'Unbekanntes Format oder leere Serie.'
    $seen=@{}
    foreach($it in $set.teams){
        Assert-Condition (!$seen[$it.id] -and $it.tenant -eq $set.sourceTenant) 'Team doppelt oder aus falschem Quelltenant.'
        $seen[$it.id]=$true
    }
    $set
}
function Set-ProgressStage([string]$Title,[int]$Number,[int]$Total){
    Clear-Activity
    $ui.index=$Number
    $ui.full=$Total
    $ui.phase=$Title
    Show-Activity $Title $Number $Total -Now
}
function Add-BatchResult($Row){
    $batch.results.Add($Row)
    if($Row.error){$batch.failed++}
    if($Row.notes){$batch.notices++}
    Write-TeamLine $Row
    $log=Join-Path $batchRoot "$Mode-$runClock.jsonl"
    [IO.File]::AppendAllText($log,(ConvertTo-Data $Row)+"`n",$utf8)
}
function New-SummaryRow($Item){
    [ordered]@{id=$Item.id;name=$Item.name ?? $Item.displayName;target='';counts=$Item.counts;error='';notes=0;report='';tests=0;passed=0;differences=0;open=0}
}
function Find-Teams {
    if($TeamIds.Count){
        foreach($tid in $TeamIds){
            $info=Invoke-Graph "/teams/$tid"
            Assert-Condition ($info.id -eq "$tid") 'Unbekannte Team-ID.'
            $info
        }
    }else{
        Assert-Condition ($AllTeams -or $Mode -eq 'Inventory') 'TeamIds oder AllTeams erforderlich.'
        Get-Collection '/teams'
    }
}
function Start-Inventory {
    Start-Authentication
    $teams=@(Find-Teams | Sort-Object {$_.displayName},{$_.id})
    Assert-Condition ($teams.Count) 'Im Tenant wurde kein Team gefunden.'
    $scan=[Collections.Generic.List[object]]::new()
    foreach($info in $teams){
        Set-ProgressStage 'Inventar lesen' ($batch.results.Count+1) $teams.Count
        $row=New-SummaryRow $info
        try{
            $uri="/teams/$(ConvertTo-Segment $info.id)"
            $team=Invoke-Graph $uri
            $members=@(Get-Collection "$uri/members")
            $channels=@(Get-Collection "$uri/channels")
            $rosters=@(foreach($c in $channels){
                $direct=@()
                if($c.membershipType -ne 'standard'){$direct=@(Get-Collection "$uri/channels/$(ConvertTo-Segment $c.id)/members")}
                @{channel=$c;direct=$direct}
            })
            $plans=@(Get-Collection "/groups/$($info.id)/planner/plans")
            $scan.Add(@{team=$team;members=$members;channels=$rosters;plans=$plans})
            $row.counts=@{Teammitglieder=$members.Count;Kanäle=$channels.Count;Privat=@($channels|Where-Object {$_.membershipType -eq 'private'}).Count;Pläne=$plans.Count}
        }catch{$row.error=Get-Failure $_}
        Add-BatchResult $row
    }
    Save-Text (Join-Path $batchRoot 'Inventar.json') (ConvertTo-Data $scan.ToArray())
    $batch.next='Wähle die Team-IDs für den Pilotlauf. Verwende für Export einen neuen Ordner.'
}
function Get-ExportOrder {
    $setup=Join-Path $batchRoot 'Auftrag.json'
    if($Resume){
        Assert-Condition ((Test-Path -LiteralPath $setup) -and !(Test-Path -LiteralPath $batchFile)) 'Kein unvollständiger Export zum Fortsetzen.'
        $order=Read-Data $setup
        Assert-Condition ($order.tenant -eq "$TenantId" -and $order.client -eq "$ClientId" -and $order.notes -eq "$NotesAccount" -and $order.options -ceq (Get-ExportOptions)) 'Quelltenant, Konto, App oder Umfang beim Fortsetzen verändert.'
        if($TeamIds.Count){Assert-Condition ((($TeamIds|Sort-Object)-join ',') -eq (($order.items.id|Sort-Object)-join ',')) 'Geänderte Auswahl beim Fortsetzen.'}
        return $order
    }
    $items=@(if($Mode -eq 'Demo'){
        foreach($i in 1..$DemoTeams){
            [ordered]@{id=('10000000-0000-4000-8000-{0:000000000000}' -f ($i+1));name=(@('Schulleitung','Sekretariat','Kollegium')[$i-1] ?? "Verwaltung $i")}
        }
    }else{
        foreach($t in Find-Teams | Sort-Object {$_.displayName},{$_.id}){
            [ordered]@{id=$t.id;name=$t.displayName}
        }
    })
    Assert-Condition ($items.Count -and @($items.id|Select-Object -Unique).Count -eq $items.Count) 'Keine oder doppelte Team-ID.'
    $order=[ordered]@{tenant="$TenantId";client="$ClientId";notes="$NotesAccount";options=(Get-ExportOptions);id=[guid]::NewGuid().ToString();items=$items}
    Save-Text $setup (ConvertTo-Data $order)
    $order
}
function Get-ExportOptions {
    $spec="$SharePoint|$CheckEffectiveAccess|$SkipNotes|$SkipVersions|$NotesClientId|$TeacherAccount|$TeacherClientId"
    if($CheckSourceChanges){$spec+='|Quellvergleich'}
    if($TeacherByCourse){$spec+="|Kurse|$(Get-RecordHash $CourseTeachers)"}
    $spec
}
function Export-OneTeam($Item,$Order){
    $TeamId=$Item.id
    $root=Get-TeamDirectory $TeamId
    $manifest=Join-Path $root 'snapshot.json'
    $cache=New-Cache
    $job=New-Job
    $issues=[Collections.Generic.List[object]]::new()
    $ledger=[Collections.Generic.List[object]]::new()
    if(Test-Path -LiteralPath $root){
        Assert-Condition $Resume 'Teamexport existiert bereits.'
        $marker=Join-Path $root 'Fertig.json'
        if([IO.File]::Exists($marker)){
            $sealed=Read-Data $marker
            if($sealed.series -eq $Order.id){
                $snapshot=Read-TeamData $sealed
                Test-Export $snapshot
                return $snapshot
            }
        }
        # Unvollständige Versuche bleiben erhalten. Sie werden bei einem neuen Export nicht gemischt.
        [IO.Directory]::Move($root,"$root.abbruch-$runClock")
    }
    New-Folder $root
    New-Folder (Join-Path $root 'Daten')
    $snapshot=New-Snapshot
    $snapshot.series=$Order.id
    try{
        if($Mode -eq 'Demo'){
            New-DemoData $snapshot
            $snapshot.sourceTeam=$TeamId
            $snapshot.team.id=$TeamId
            $snapshot.team.displayName=$Item.name
            $snapshot.team.specialization='none'
            $snapshot.group=@{groupTypes=@('Unified')}
            $snapshot.channels[1].info.id="19:priv-$TeamId@thread.tacv2"
            $snapshot.storage[1].rootChannel=$snapshot.channels[1].info.id
            $snapshot.storage[1].entries[0].channel=$snapshot.channels[1].info.id
            $snapshot.channels[1].history[0].info.messageType='message'
            $snapshot.channels[1].history[0].replies=@(@{info=@{id='101';messageType='message';from=@{user=@{id=$snapshot.members[1].userId;displayName=$snapshot.members[1].displayName}};createdDateTime='2025-03-05T10:14:30Z';body=@{contentType='text';content='Danke, das Material ist angekommen.'}}})
        }else{Export-TeamData $snapshot}
        Save-Snapshot $snapshot
        Assert-Condition $snapshot.completeRead 'Lesefehler im Export. Siehe Einzelbericht. Nach Behebung Export mit -Resume fortsetzen.'
        $cache=New-Cache
        Test-Export $snapshot
        $stamp=[ordered]@{series=$Order.id;id=$TeamId;tenant="$TenantId";hash=(Get-Digest $manifest);exportId=$snapshot.exportId}
        Save-Text (Join-Path $root 'Fertig.json') (ConvertTo-Data $stamp)
        return $snapshot
    }catch{
        $failure=Get-Failure $_
        Save-Text (Join-Path $root 'Abbruch.json') (ConvertTo-Data @{error=$failure;issues=$issues.ToArray()})
        throw
    }
}
function Add-Identity($Person){
    $id=$Person.id
    if(!$batch.identities.ContainsKey($id)){
        $batch.identities[$id]=[ordered]@{id=$id;name=$Person.name;upn=$Person.upn;type=$Person.type;countTeams=0;usage=@()}
    }
    $u=$batch.identities[$id]
    if($Person.upn -and $u.upn -and $Person.type -and $u.type){
        Assert-Condition ($u.upn -eq $Person.upn) 'Ein Quellkonto wurde während des Exports umbenannt.'
    }
    if($Person.type){$u.name=$Person.name;$u.upn=$Person.upn;$u.type=$Person.type}
    $u.countTeams++
    $u.usage=@(($u.usage+$Person.usage)|Sort-Object -Unique)
}
function Start-ExportSeries {
    if($Mode -eq 'Demo'){
        $TenantId=[guid]'10000000-0000-4000-8000-000000000001'
    }else{
        Assert-Condition (!$CheckEffectiveAccess -or $SharePoint) 'Für effektive Berechtigungen ist -SharePoint erforderlich.'
        Assert-Condition (!$SharePoint -or !$PromptForSecret) 'SharePoint benötigt ein Zertifikat.'
        Assert-Condition ($SkipNotes -or ($NotesClientId -and $NotesAccount)) 'Für OneNote die Desktop-App und das Lesekonto angeben. Bewusste Ausnahme mit -SkipNotes.'
        Start-Authentication
        $null=Get-GraphToken
    }
    $order=Get-ExportOrder
    $batch.identities=@{}
    $batch.prefill=@{}
    $sealedItems=[Collections.Generic.List[object]]::new()
    New-Folder (Join-Path $batchRoot 'Teams')
    foreach($item in $order.items){
        Set-ProgressStage 'Team exportieren' ($batch.results.Count+1) $order.items.Count
        $row=New-SummaryRow $item
        try{
            $data=Export-OneTeam $item $order
            $row.counts=Get-Counts $data
            $row.notes=@($data.issues|Where-Object {$_.level -eq 'Hinweis' -and $_.area -ne 'Demo'}).Count
            $row.name=$data.team.displayName
            foreach($person in $data.people){Add-Identity $person}
            $sealedItems.Add([ordered]@{
                id=$item.id;tenant="$TenantId";name=$row.name;type=$data.team.specialization;exportId=$data.exportId
                hash=(Get-Digest (Join-Path (Get-TeamDirectory $item.id) 'snapshot.json'));counts=$row.counts;ids=@($data.people|ForEach-Object {$_.id})
            })
        }catch{
            $row.error=Get-Failure $_
            if($VerbosePreference -eq 'Continue'){Clear-Activity;Write-Verbose $_.ScriptStackTrace}
        }
        if([IO.File]::Exists((Join-Path (Get-TeamDirectory $item.id) 'Export.html'))){$row.report="Teams/$($item.id)/Export.html"}
        Add-BatchResult $row
        $data=$null
    }
    Assert-Condition (!$batch.failed) 'Unvollständige Serie. Erfolgreiche Exporte bleiben erhalten. Fehler beheben und mit -Resume fortsetzen.'
    $dataSet=[ordered]@{format=2;demo=$batch.demo;sourceTenant="$TenantId";exportId=$order.id;teams=$sealedItems.ToArray();people=@($batch.identities.Values|Sort-Object {$_.id})
        sharePoint=[bool]$SharePoint;sourceCheck=[bool]$CheckSourceChanges;effective=[bool]$CheckEffectiveAccess;notes=!$SkipNotes;versions=!$SkipVersions}
    if($PreviousPath){Copy-ExistingMappings $dataSet}
    $tmpBook=Join-Path $batchRoot "Tabelle-$runClock.xlsx"
    New-Workbook $dataSet $tmpBook
    [IO.File]::Move($tmpBook,$mappingFile,$false)
    Save-Text $batchFile (ConvertTo-Data $dataSet)
    $batch.hash=Get-Digest $batchFile
    Save-Text (Join-Path $batchRoot 'Serie.sha256') $batch.hash
    $batch.people=$dataSet.people.Count
    $batch.next=if($batch.demo){'Öffne Berechtigungen.xlsx. Fülle im Blatt „Konten“ nur Spalte C aus.'}
        else{'Sichere die Export-ID getrennt. Ergänze in Berechtigungen.xlsx unter „Konten“ nur Spalte C.'}
}
