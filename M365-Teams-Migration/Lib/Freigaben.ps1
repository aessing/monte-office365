# Geteilte Kanäle gehören zum Hostteam. Anhand der IDs beider Richtungen prüfen.
function Add-ShareSnapshot($Record,[string]$Route,[string]$Owner){
    $Record.allowedTeams=@()
    Add-Participants $Record.allMembers 'Geteilter Kanal, direkter oder indirekter Zugriff'
    foreach($peer in $Record.sharedWith){
        if($peer.isHostTeam -or $peer.id -eq $Owner){continue}
        Assert-Condition ($peer.id -as [guid]) 'Partnerteam ohne gültige ID.'
        $people=@(Get-Collection "$Route/sharedWithTeams/$(ConvertTo-Segment $peer.id)/allowedMembers")
        Add-Participants $people 'Partnerteam'
        $Record.allowedTeams+=@([ordered]@{id=$peer.id;tenant=$peer.tenantId;users=$people})
    }
}
function Register-SharedHost($Data,$Channel,$Route){
    if($Channel.info.membershipType -ne 'shared' -or !$Route.id){return}
    foreach($peer in $Channel.sharedWith){
        if($peer.isHostTeam -or $peer.id -eq $Data.sourceTeam){continue}
        $key="$($peer.id)/$($Channel.info.id)"
        $prior=$batch.hosted[$key]
        Assert-Condition (!$prior -or ($prior.team -eq $Data.sourceTeam -and $prior.channel -ceq $Route.id)) 'Freigabe mehreren Hostteams zugeordnet.'
        $batch.hosted[$key]=@{team=$Data.sourceTeam;channel=$Route.id;name=$Channel.info.displayName}
    }
}
function Get-SharedTargetIds($Source){
    @(foreach($m in $Source){
        $p=Get-TargetUser $m.userId
        $p.id
    })|Sort-Object -Unique
}
function Test-SharedMembership($Expected,$Actual,[string]$Scope){
    $want=@(Get-SharedTargetIds $Expected)
    $have=@(foreach($a in $Actual){
        Assert-Condition ($a.userId -and $a.userId -in $want -and (!$a.tenantId -or $a.tenantId -eq $batch.plan.tenant)) "Unerwarteter direkter oder indirekter Zugriff ($Scope)."
        $a.userId
    })
    $missing=@($want|Where-Object {$_ -notin $have})
    if($missing.Count){
        if($Mode -ne 'Verify'){throw "Prüfung: Unvollständige Freigabe ($Scope)."}
        Add-Gap 'Indirektes Mitglied' $Scope "$($missing.Count) Personen fehlen. Mitgliedschaft des Zielteams und Freigabe des Kanals kontrollieren."
        return $false
    }
    $true
}
function Test-SharedAccess($Data,$Channel,[string]$Route){
    $live=@(Get-Collection "$Route/sharedWithTeams")
    $peers=@($live|Where-Object {$_.id -ne $job.team})
    $expected=@($Channel.sharedWith|Where-Object {$_.id -ne $Data.sourceTeam -and !$_.isHostTeam})
    $targets=@(foreach($original in $expected){if($batch.refs[$original.id]){$batch.refs[$original.id]}})
    foreach($other in $peers){
        Assert-Condition (!$other.isHostTeam -and $other.id -in $targets -and (!$other.tenantId -or $other.tenantId -eq $batch.plan.tenant)) 'Ungeplante externe Teamfreigabe.'
    }
    $everyone=@(Get-Collection "$Route/allMembers")
    $scope=$Channel.info.displayName
    # Vor dem erneuten Teilen sind nur die Direktmitglieder zulässig.
    if(!$peers.Count -and $Mode -ne 'Verify'){
        $null=Test-SharedMembership $Channel.members $everyone $scope
        return
    }
    $complete=Test-SharedMembership $Channel.allMembers $everyone $scope
    foreach($old in $expected){
        $peerId=$batch.refs[$old.id]
        $linked=@($peers|Where-Object {$_.id -eq $peerId})
        if(!$peerId -or !$linked.Count){
            $complete=$false
            if($Mode -eq 'Verify'){
                $hint=if($peerId){"In Teams mit dem Zielteam $peerId teilen und die Einladung annehmen. Danach Verify."}else{'Partnerteam in derselben Serie migrieren oder Freigabe fachlich prüfen.'}
                Add-Gap 'Teamfreigabe' "$scope · $($old.displayName) ($($old.id))" $hint
            }elseif($peers.Count){throw 'Prüfung: Unvollständig erneuerte Teamfreigaben.'}
            continue
        }
        Assert-Condition ($linked.Count -eq 1) 'Partnerteam im Ziel mehrfach verbunden.'
        $prior=@($Channel.allowedTeams|Where-Object {$_.id -eq $old.id})
        if($prior.Count -ne 1){
            if($Mode -ne 'Verify'){throw 'Prüfung: Berechtigungsnachweis des Partnerteams fehlt.'}
            Add-Gap 'Teamfreigabe' $old.id 'Neuen Export mit Einzelzugriffen je Partnerteam erstellen.'
            $complete=$false
            continue
        }
        $allowed=@(Get-Collection "$Route/sharedWithTeams/$(ConvertTo-Segment $peerId)/allowedMembers")
        if(!(Test-SharedMembership $prior[0].users $allowed "$scope · $($old.displayName)")){$complete=$false}
    }
    if($Mode -eq 'Verify' -and $complete -and $expected.Count){
        Confirm-SourceNotice 'Geteilter Kanal' $Channel.info.id "Partnerteams, erlaubte Personen je Partnerteam und alle sichtbaren Kanalmitglieder stimmen in »$scope« überein."
    }
}
function Test-IncomingShares($Data){
    $ownChannels=@($cache.channels.Values|ForEach-Object {$_.id})
    $active=@(Get-Collection "/teams/$($job.team)/allChannels"|Where-Object {$_.id -cnotin $ownChannels})
    $seen=[hashtable]::new([StringComparer]::Ordinal)
    foreach($old in $Data.incoming){
        $mapped=$batch.hosted["$($Data.sourceTeam)/$($old.id)"]
        $match=@($active|Where-Object {$mapped -and $_.id -ceq $mapped.channel})
        if(!$match.Count){continue} # Der Exporthinweis bleibt offen.
        Assert-Condition ($match.Count -eq 1 -and $match[0].membershipType -eq 'shared' -and $match[0].displayName -ceq $old.displayName) 'Eingehender Kanal weicht ab.'
        $hostId=$batch.refs[$mapped.team]
        Assert-Condition $hostId 'Hostteam nicht eindeutig zugeordnet.'
        $live=@(Get-Collection "/teams/$hostId/channels/$(ConvertTo-Segment $mapped.channel)/sharedWithTeams"|Where-Object {$_.id -eq $job.team -and !$_.isHostTeam})
        Assert-Condition ($live.Count -eq 1) 'Das Hostteam bestätigt die eingehende Freigabe nicht.'
        $seen[$mapped.channel]=$true
        Confirm-SourceNotice 'Eingehende Freigabe' $old.id "Kanal »$($old.displayName)« über das zugeordnete Hostteam in beiden Richtungen bestätigt."
    }
    foreach($channel in $active){Assert-Condition ($channel.id -and $seen[$channel.id]) 'Unerwarteter eingehender Kanal im Zielteam.'}
}
