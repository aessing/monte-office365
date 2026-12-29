
# Vorbedingungen, schreibfreier Plan und dauerhaftes Journal.
function Test-Export($Data) {
    Assert-Condition (!([IO.DirectoryInfo](Join-Path $root 'Daten')).LinkTarget) 'Der Datenspeicher darf keine Verknüpfung sein.'
    Assert-Condition ($Data.format -eq 1 -and $Data.team.id -eq $Data.sourceTeam) 'Format oder Quell-ID stimmt nicht.'
    Assert-Condition ($Data.exportId -as [guid]) 'Export-ID fehlt.'
    foreach($p in $Data.people){
        Assert-Condition ($p.id -and !$cache.persons.ContainsKey($p.id)) 'Doppelte Person in der Quelle.'
        $cache.persons[$p.id]=$p
    }
    $fileIndex=0
    foreach($id in $Data.blobs.psbase.Keys){
        Show-Activity 'Prüfsummen' (++$fileIndex) $Data.blobs.psbase.Count
        $loc=Get-BlobPath $id
        Assert-Condition ([IO.File]::Exists($loc) -and !([IO.FileInfo]$loc).LinkTarget -and ([IO.FileInfo]$loc).Length -eq $Data.blobs[$id] -and (Get-Digest $loc) -ceq $id) "Datei fehlt oder wurde verändert ($id)."
    }
    foreach($book in $Data.notes){
        if($book.original){
            Assert-Condition ($book.original.content.hash -and $book.original.files.Count -and $Data.blobs.Contains($book.original.content.hash)) 'Verweis auf eine Originalsicherung fehlt.'
        }
    }
    $teams=@{}
    foreach($m in $Data.members){
        Assert-Condition ($cache.persons[$m.userId] -and !$teams.ContainsKey($m.userId)) 'Teammitglied fehlt oder wurde doppelt geliefert.'
        $teams[$m.userId]=$m
    }
    Assert-Condition (@($Data.members|Where-Object {$_.roles -contains 'owner'}).Count -gt 0) 'Teambesitzer fehlt.'
    $ids=@{}
    foreach($channel in $Data.channels){
        $c=$channel.info
        Assert-Condition ($c.id -and !$ids.ContainsKey($c.id) -and $c.membershipType -in 'standard','private','shared') 'Unklarer Kanal oder doppelte ID.'
        $ids[$c.id]=$true
        if($c.membershipType -ne 'standard'){
            $roster=@{}
            foreach($m in $channel.members){
                Assert-Condition ($cache.persons[$m.userId] -and !$roster.ContainsKey($m.userId)) "Unklare Identität in $($c.displayName)."
                if($c.membershipType -eq 'private'){
                    Assert-Condition $teams[$m.userId] "Privates Kanalmitglied gehört nicht zum Team ($($c.displayName))."
                }
                $roster[$m.userId]=$true
            }
            Assert-Condition (@($channel.members|Where-Object {$_.roles -contains 'owner'}).Count -gt 0) "Kein Besitzer für $($c.displayName)."
        }
    }
    Assert-Condition $ids[$Data.primaryId] 'Primärkanal fehlt.'
    foreach($ch in $Data.channels){
        if(!$ch.files.id){throw "Prüfung: Keine Dateizuordnung für $($ch.info.displayName)."}
        $lib=@($Data.storage|Where-Object {$_.info.id -ceq $ch.files.parentReference.driveId})
        Assert-Condition ($lib.Count -eq 1) "Bibliothek fehlt ($($ch.info.displayName))."
        $match=@($lib[0].entries|Where-Object {$_.isChannelRoot -and $_.info.id -ceq $ch.files.id -and $_.channel -ceq $ch.info.id})
        Assert-Condition (($lib[0].rootChannel -ceq $ch.info.id -and $lib[0].root.id -ceq $ch.files.id) -or $match.Count -eq 1) "Kanalordner fehlt ($($ch.info.displayName))."
    }
    foreach($d in $Data.storage){
        foreach($f in $d.entries){
            $cache.byFile["$($d.info.id)/$($f.info.id)"]=$f
            if($f.channel){Assert-Condition $ids[$f.channel] 'Datei mit unbekanntem Kanal.'}
            if($f.info.file -and !$f.archiveOnly -and $f.channel){
                Assert-Condition ($f.content.hash -and $Data.blobs.Contains($f.content.hash)) "Kanaldatei unvollständig ($($f.path))."
            }
        }
    }
}
function Resolve-TargetUsers($Data,$Upns){
    $seen=@{}
    $countWho=0
    foreach($who in $Data.people){
        Show-Activity 'Zielkonten' (++$countWho) $Data.people.Count
        $upn=$Upns[$who.id]
        $user=Invoke-Graph "/users/$(ConvertTo-Segment $upn)?`$select=id,displayName,userPrincipalName,userType,accountEnabled"
        Assert-Condition (($user.id -as [guid]) -and $user.userPrincipalName -eq $upn -and $user.accountEnabled -eq $true) "Zielkonto fehlt, ist gesperrt oder hat einen anderen UPN ($upn)."
        Assert-Condition (!$seen[$user.id]) "Zwei Konten verweisen auf dieselbe Entra-ID ($upn)."
        if($who.type){Assert-Condition ($who.type -eq $user.userType) "Kontotyp stimmt nicht überein ($upn)."}
        $seen[$user.id]=$true
        $cache.target[$who.id]=$user
    }
}
function Get-TargetUser([string]$SourceId){
    Assert-Condition ($SourceId -and $cache.target[$SourceId].id) "Keine eindeutige Zuordnung für $SourceId."
    $cache.target[$SourceId]
}
function Get-TargetRoster($Members){
    foreach($m in $Members){
        $target=Get-TargetUser $m.userId
        @{userId=$target.id;roles=$m.roles}
    }
}
function Test-CurrentRoster($Expected,$Actual,[switch]$Exact){
    $want=@{}
    foreach($e in $Expected){$want[$e.userId]=Get-Role $e}
    foreach($m in $Actual){
        Assert-Condition ($m.userId -and $want[$m.userId] -eq (Get-Role $m)) 'Unerwartetes Zielmitglied oder abweichende Rolle. Keine Inhalte freigegeben.'
    }
    if($Exact){return (Get-RosterKey $Expected) -ceq (Get-RosterKey $Actual)}
    return $true
}
function Test-EmptyTeam([string]$Id,$Data) {
    $q="/teams/$Id"
    $dest=Invoke-Graph $q
    Assert-Condition (!$dest.isArchived -and $dest.id -eq $Id -and $dest.visibility -in 'private','hiddenMembership') 'Ziel muss ein aktives, geschlossenes Team sein.'
    Assert-Condition ($dest.specialization -eq $Data.team.specialization) 'Teamtyp im Ziel weicht ab.'
    $null=Test-CurrentRoster @(Get-TargetRoster $Data.members) @(Get-Collection "$q/members")
    $primary=Invoke-Graph "$q/primaryChannel"
    $all=@(Get-Collection "$q/allChannels")
    Assert-Condition ($all.Count -eq 1 -and $all[0].id -ceq $primary.id) 'Nur ein frisch angelegtes Team mit Hauptkanal verwenden.'
    $p="$q/channels/$(ConvertTo-Segment $primary.id)"
    $posts=@(Get-Collection "$p/messages?`$top=50"|Where-Object {$_.messageType -ne 'systemEventMessage'})
    Assert-Condition (!$posts.Count) 'Der Zielkanal enthält schon Beiträge.'
    $f=Invoke-Graph "$p/filesFolder"
    $files=@(Get-Collection "/drives/$(ConvertTo-Segment $f.parentReference.driveId)/items/$(ConvertTo-Segment $f.id)/children")
    if($files.Count){
        # Ein vorbereiteter Kurs kann bereits einen von Teams angelegten
        # Ordner haben. Vor dem ersten Upload folgen die echten Rechteprüfungen.
        $roots=@(foreach($library in $Data.storage){
            foreach($entry in $library.entries){
                if($entry.courseRoot -and !$entry.archiveOnly -and (Test-CourseLocation $Data $library $entry)){$entry}
            }
        })
        Assert-Condition ($files.Count -eq 1 -and $roots.Count -eq 1 -and $roots[0].sp.effective -and
            (Test-CourseName $files[0].name)) 'Der Zielkanal enthält bereits Ordner oder Dateien.'
        Assert-CourseFolder $files $f.parentReference.driveId $f.id
        Assert-CourseBlank $files[0] $f.parentReference.driveId
    }
    Assert-Condition (@(Get-Collection "/groups/$Id/planner/plans").Count -eq 0) 'Im Ziel existieren Planner-Pläne.'
    if($Data.education){
        Assert-Condition (@(Get-Collection "/education/classes/$Id/assignments").Count -eq 0) 'Im Ziel existieren Aufgaben.'
        Assert-Condition (@(Get-Collection "/education/classes/$Id/modules").Count -eq 0) 'Im Ziel existieren Kursmodule.'
    }
}
function Open-Journal([string]$Scope,[string]$Binding){
    $job.name=$Scope
    $job.stateFile=Join-Path $root "$Scope.jsonl"
    Assert-Condition (!([IO.FileInfo]$job.stateFile).LinkTarget) 'Journal darf keine Verknüpfung sein.'
    if([IO.File]::Exists($job.stateFile)){
        Assert-Condition ($Resume -or $Mode -eq 'Verify' -or ($Scope -eq 'Import' -and $Mode -notin 'Prepare','Import','Delta')) "Journal $Scope vorhanden. Zum Fortsetzen -Resume verwenden."
        $records=0
        foreach($line in [IO.File]::ReadLines($job.stateFile)){
            $rec=ConvertFrom-Json -InputObject $line -AsHashtable -DateKind String
            if($records++ -eq 0){Assert-Condition ($rec.binding -ceq $Binding) 'Export, Plan, Anwendung oder Ziel geändert.'; continue}
            if($rec.state -eq 'begin'){$job.pending[$rec.key]=$rec.result.operation ?? $rec.key}
            elseif($rec.state -eq 'done'){$job.pending.Remove($rec.key);$job.done[$rec.key]=$rec.result}
            elseif($rec.state -eq 'reject'){$job.pending.Remove($rec.key)}
            else{throw 'Prüfung: Ungültiger Journalzustand.'}
        }
        Assert-Condition ($records -gt 0) 'Leeres Journal.'
        if($job.pending.Count){
            $operation=[string]($job.pending.Values | Select-Object -First 1)
            $actionName=($operation -split '/')[0]
            Assert-Condition $false "Unklarer Schreibvorgang ($actionName). Vergleiche den letzten offenen Eintrag in $Scope.jsonl mit dem Ziel. Keine automatische Wiederholung."
        }
    }else{
        Assert-Condition ($Mode -ne 'Verify' -and ($Scope -ne 'Import' -or $Mode -in 'Prepare','Import','Delta')) 'Kein Journal für diesen Aufruf.'
        Save-Text $job.stateFile ((ConvertTo-Data @{binding=$Binding})+"`n")
    }
}
function Add-Journal([string]$Key,[string]$State,$Result){
    $line=ConvertTo-Data ([ordered]@{time=[datetime]::UtcNow.ToString('o');key=$Key;state=$State;result=$Result})
    [IO.File]::AppendAllText($job.stateFile,$line+"`n",$utf8)
}
function Invoke-Step([string]$Key,[scriptblock]$Action){
    $keyHash=Get-Fingerprint $Key
    if($job.done.ContainsKey($keyHash)){$ui.reused++;return $job.done[$keyHash]}
    Assert-Condition ($Apply -and $Mode -in $writeModes) 'Schreiben nicht freigegeben.'
    Write-Verbose $Key
    Add-Journal $keyHash 'begin' @{operation=$Key}
    try{
        $value=& $Action
        if($null -eq $value){$value=@{ok=$true}}
        Assert-Condition ($value -is [Collections.IDictionary]) "Mehrdeutige Antwort beim Schritt $Key."
        $summary=Select-Fields $value @('id','webUrl','operation','ok','size','name','hash','textDigest','displayName','driveId','siteId','fileId','ref','eTag','version','meta','uri','fields','stamp','collection','targetResourceId','membershipType','createdDateTime')
        if(!$summary.Count){$summary.ok=$true}
        Add-Journal $keyHash 'done' $summary
        $job.done[$keyHash]=$summary
        $ui.completed++
        return $summary
    }catch{
        if($_.Exception.Data['NoJobSubmitted'] -or $_.Exception.Data['Status'] -in 400,401,403,404,405,409,412,413,415,422,423,429){
            Add-Journal $keyHash 'reject' $null
        }
        throw
    }
}
function Get-Step([string]$Key){$job.done[(Get-Fingerprint $Key)]}
function New-Binding($Member) {
    $roles=@()
    if($Member.roles -contains 'owner'){$roles=@('owner')}
    @{'@odata.type'='#microsoft.graph.aadUserConversationMember';roles=$roles;'user@odata.bind'="$base/users('$($Member.userId)')"}
}
function Sync-Roster([string]$Route,$Members) {
    $expected=@(Get-TargetRoster $Members)
    $found=@(Get-Collection "$Route/members")
    $null=Test-CurrentRoster $expected $found
    foreach($m in $expected|Sort-Object @{Expression={$_.roles -contains 'owner'};Descending=$true}){
        if($m.userId -in $found.userId){continue}
        $null=Invoke-Step "member/$Route/$($m.userId)" {Invoke-Graph "$Route/members" POST (New-Binding $m)}
    }
    $null=Wait-Graph {Test-CurrentRoster $expected @(Get-Collection "$Route/members") -Exact} 'Mitgliedschaften'
}
function New-AsyncResource([string]$Route,$Body){
    $result=Invoke-Graph $Route POST $Body -Full
    if($result.status -eq 202){
        Assert-Condition $result.location 'Fehlender Verweis auf Hintergrundauftrag.'
        $url=[uri]::new([uri]"$base/",$result.location)
        if($url.AbsolutePath.StartsWith('/teams')){$url=[uri]("$base"+$url.PathAndQuery)}
        Test-GraphUri $url
        return @{operation=$url.AbsoluteUri}
    }
    Assert-Condition $result.value.id 'Keine ID in der Graph-Antwort.'
    $result.value
}
function Resolve-Resource($Ticket) {
    if($Ticket.id){return $Ticket.id}
    Assert-Condition $Ticket.operation 'Hintergrundauftrag fehlt im Journal.'
    $op=Wait-Graph {
        $state=Invoke-Graph $Ticket.operation
        if($state.status -in 'failed','cancelled','invalid'){throw 'Ziel: Hintergrundauftrag fehlgeschlagen.'}
        if($state.status -eq 'succeeded' -and $state.targetResourceId){$state}
    } 'Bereitstellung'
    return $op.targetResourceId
}
