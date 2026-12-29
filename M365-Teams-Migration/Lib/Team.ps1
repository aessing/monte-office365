
function Get-TeamSettings($Team) {
    $out=Select-Fields $Team @('description')
    $sets=@{
        memberSettings=@('allowCreateUpdateChannels','allowCreatePrivateChannels','allowDeleteChannels','allowAddRemoveApps','allowCreateUpdateRemoveTabs','allowCreateUpdateRemoveConnectors')
        guestSettings=@('allowCreateUpdateChannels','allowDeleteChannels')
        messagingSettings=@('allowUserEditMessages','allowUserDeleteMessages','allowOwnerDeleteMessages','allowTeamMentions','allowChannelMentions')
        funSettings=@('allowGiphy','giphyContentRating','allowStickersAndMemes','allowCustomMemes')
    }
    foreach($name in $sets.Keys){
        $pick=Select-Fields $Team.$name $sets[$name]
        if($pick.Count){$out[$name]=$pick}
    }
    $out
}
function Initialize-Team($Data) {
    $destId="$TeamId"
    $recommend=@()
    if($NewTeamName){
        $first=@(Get-TargetRoster $Data.members|Where-Object {$_.roles -contains 'owner'})[0]
        $template=switch($Data.team.specialization){
            'educationClass' {'educationClass'}
            'educationStaff' {'educationStaff'}
            'educationProfessionalLearningCommunity' {'educationProfessionalLearningCommunity'}
            default {'standard'}
        }
        $body=@{'template@odata.bind'="$base/teamsTemplates('$template')";displayName=$NewTeamName;members=@(New-Binding $first)}
        # Die Microsoft-Kursvorlage setzt HiddenMembership fest.
        if($template -ne 'educationClass'){$body.visibility='private'}
        if($Data.team.description){$body.description=$Data.team.description}
        $general=@($Data.channels|Where-Object {$_.info.id -ceq $Data.primaryId})[0]
        if($general.info.displayName){$body.firstChannelName=$general.info.displayName}
        $recommend=@($Data.channels|Where-Object {$_.info.id -cne $Data.primaryId -and $_.info.membershipType -eq 'standard' -and $_.info.isFavoriteByDefault})
        if($recommend.Count){
            $body.channels=@(foreach($c in $recommend){
                Select-Fields $c.info @('displayName','description','layoutType','isFavoriteByDefault')
            })
        }
        $ticket=Invoke-Step 'new-team' {New-AsyncResource '/teams' $body}
        $destId=(Get-Step 'created-id').id
        if(!$destId){
            $destId=Resolve-Resource $ticket
            $null=Invoke-Step 'created-id' {@{id=$destId}}
        }
    }
    Assert-Condition (($destId -as [guid]) -and $destId -ne $Data.sourceTeam) 'Ungültige Zielteam-ID.'
    $job.team=$destId
    $teamRoute="/teams/$destId"
    $dest=Wait-Graph {Invoke-Graph $teamRoute -Allow404} 'Zielteam'
    Assert-Condition (!$dest.isArchived -and $dest.visibility -in 'private','hiddenMembership') 'Ziel ist nicht geschlossen oder archiviert.'
    Assert-Condition ($dest.specialization -eq $Data.team.specialization -or ($dest.specialization -in 'none','educationStandard' -and $Data.team.specialization -in 'none','educationStandard')) 'Ziel hat einen anderen Teamtyp.'
    $primary=Wait-Graph {Invoke-Graph "$teamRoute/primaryChannel" -Allow404} 'Primärkanal'
    $allowed=@($primary.id)
    foreach($r in $recommend){
        $prebuilt=Wait-Graph {
            $matchesName=@(Get-Collection "$teamRoute/channels"|Where-Object {
                $_.membershipType -eq 'standard' -and $_.displayName -ceq $r.info.displayName -and $_.id -cne $primary.id
            })
            if($matchesName.Count -eq 1){$matchesName[0]}
        } 'Empfohlener Kanal'
        $pin=Invoke-Step "channel/$($r.info.id)" {@{id=$prebuilt.id}}
        Assert-Condition ($pin.id -ceq $prebuilt.id) 'Empfohlener Kanal hat sich geändert.'
        $allowed+=@($pin.id)
    }
    foreach($c in $Data.channels){
        $saved=(Get-Step "route/$($c.info.id)") ?? (Get-Step "channel/$($c.info.id)")
        if($saved){$allowed+=@(Resolve-Resource $saved)}
    }
    foreach($current in Get-Collection "$teamRoute/allChannels"){
        Assert-Condition ($current.id -cin $allowed) 'Nicht zum Import gehörender Kanal im Ziel.'
    }
    $null=Test-CurrentRoster @(Get-TargetRoster $Data.members) @(Get-Collection "$teamRoute/members")
    $settings=Get-TeamSettings $Data.team
    if($settings.Count){$null=Invoke-Step 'settings' {Invoke-Graph $teamRoute PATCH $settings}}
    if($Data.photo.hash){
        $null=Invoke-Step 'team-photo' {
            Invoke-Graph "$teamRoute/photo/`$value" PUT ([IO.File]::ReadAllBytes((Get-BlobPath $Data.photo.hash))) -ContentType 'image/jpeg'
        }
    }
    Sync-Roster $teamRoute $Data.members
    if($Data.education){
        $expectTeachers=@($Data.education.teachers|ForEach-Object {(Get-TargetUser $_.id).id}|Sort-Object)
        $expectRoster=@($Data.education.members|ForEach-Object {(Get-TargetUser $_.id).id}|Sort-Object)
        $null=Wait-Graph {
            $teachers=@(Get-Collection "/education/classes/$destId/teachers"|ForEach-Object {$_.id}|Sort-Object)
            $classUsers=@(Get-Collection "/education/classes/$destId/members"|ForEach-Object {$_.id}|Sort-Object)
            ($teachers -join '|') -ceq ($expectTeachers -join '|') -and ($classUsers -join '|') -ceq ($expectRoster -join '|')
        } 'Abgleich von Lehrkräften und Kursteilnehmern'
    }
    foreach($ch in $Data.channels){
        $info=$ch.info
        $kind=$info.membershipType
        $old=$info.id
        if($old -ceq $Data.primaryId){
            $newId=$primary.id
            $diff=@{}
            foreach($key in 'displayName','description','layoutType'){
                if($info.$key -and $primary.$key -cne $info.$key){$diff[$key]=$info.$key}
            }
            if($diff.Count){$null=Invoke-Step 'primary-settings' {Invoke-Graph "$teamRoute/channels/$(ConvertTo-Segment $newId)" PATCH $diff}}
        }else{
            $params=Select-Fields $info @('displayName','description','membershipType','layoutType')
            if($kind -ne 'standard'){
                $owner=@(Get-TargetRoster $ch.members|Where-Object {$_.roles -contains 'owner'})[0]
                $params.members=@(New-Binding $owner)
            }
            $ticket=Invoke-Step "channel/$old" {New-AsyncResource "$teamRoute/channels" $params}
            $newId=(Get-Step "route/$old").id
            if(!$newId){$newId=Resolve-Resource $ticket}
        }
        $route="$teamRoute/channels/$(ConvertTo-Segment $newId)"
        $new=Wait-Graph {Invoke-Graph $route -Allow404} 'Kanal'
        Assert-Condition ($new.id -ceq $newId -and $new.membershipType -eq $kind) "Falscher Kanaltyp bei $($info.displayName)."
        $null=Invoke-Step "route/$old" {@{id=$newId;webUrl=$new.webUrl}}
        if($kind -ne 'standard'){Sync-Roster $route $ch.members}
        $folder=Wait-Graph {Invoke-Graph "$route/filesFolder" -Allow404} 'SharePoint-Kanalordner'
        Assert-Condition ($folder.id -and $folder.parentReference.driveId) 'Leerer Zielordnerbezug.'
        foreach($other in $cache.channels.Values){
            if($other.folder.parentReference.driveId -ceq $folder.parentReference.driveId){
                Assert-Condition ($other.folder.id -cne $folder.id -and $kind -eq 'standard' -and $other.kind -eq 'standard') 'Zielordner überschneiden sich.'
            }
        }
        $savedFolder=Invoke-Step "folder/$old" {@{id=$folder.id;driveId=$folder.parentReference.driveId}}
        Assert-Condition ($savedFolder.id -ceq $folder.id -and $savedFolder.driveId -ceq $folder.parentReference.driveId) 'Kanalordner seit dem ersten Aufruf geändert.'
        $cache.channels[$old]=@{id=$newId;route=$route;folder=$folder;kind=$kind}
        Register-Link $info.webUrl $new.webUrl
        Register-Link $ch.files.webUrl $folder.webUrl
    }
    $null=Invoke-Step 'team-id' {@{id=$destId;webUrl=$dest.webUrl}}
}
function Assert-Audience($Data) {
    $id=$job.team
    $targetTeam=Invoke-Graph "/teams/$id"
    $publicOK=($Mode -in 'Verify','Finalize' -and $Data.team.visibility -eq 'public' -and $targetTeam.visibility -eq 'public' -and (Get-Step 'visibility'))
    $archiveOK=($Mode -in 'Verify','Finalize' -and $Data.team.isArchived -and (Get-Step 'archive-team'))
    Assert-Condition (($targetTeam.visibility -in 'private','hiddenMembership' -or $publicOK) -and (!$targetTeam.isArchived -or $archiveOK)) 'Zielteam nicht mehr geschlossen oder aktiv.'
    Assert-Condition (Test-CurrentRoster @(Get-TargetRoster $Data.members) @(Get-Collection "/teams/$id/members") -Exact) 'Abweichende Teammitgliedschaft.'
    foreach($ch in $Data.channels){
        $to=$cache.channels[$ch.info.id]
        $current=Invoke-Graph $to.route
        Assert-Condition ($current.id -ceq $to.id -and $current.membershipType -eq $ch.info.membershipType) 'Kanaltyp oder ID stimmt nicht.'
        if($ch.info.membershipType -ne 'standard'){
            Assert-Condition (Test-CurrentRoster @(Get-TargetRoster $ch.members) @(Get-Collection "$($to.route)/members") -Exact) "Kanalrechte abweichend ($($ch.info.displayName))."
            if($ch.info.membershipType -eq 'shared'){
                if($Mode -ne 'Verify'){Test-SharedAccess $Data $ch $to.route}
            }
        }
    }
}
function New-DriveFolder([string]$Drive,[string]$ParentId,[string]$Name){
    $uri="/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $ParentId)/children"
    $r=Invoke-Graph $uri POST @{name=$Name;folder=@{};'@microsoft.graph.conflictBehavior'='fail'}
    Assert-Condition ($r.id -and $r.folder) 'Neuer Ordner ohne ID.'
    $r
}
function Send-DriveFile([string]$Drive,[string]$ParentId,[string]$Name,[string]$File,[string]$ExistingId,[string]$ETag){
    Assert-Condition ($Name -notmatch '[/\\]' -and $Name -notin '.','..') 'Ungültiger Dateiname.'
    $prefix="/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $ParentId):/$(ConvertTo-Segment $Name):"
    if($ExistingId){
        Assert-Condition $ETag 'Zum Fortschreiben muss die aktuell gelesene Dateiversion bekannt sein.'
        $prefix="/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $ExistingId)"
    }
    $source=[IO.File]::OpenRead($File)
    try{
        $total=$source.Length
        if($total -le 4MB){
            $bytes=[byte[]]::new([int]$total)
            $source.ReadExactly($bytes,0,$bytes.Length)
            if($ExistingId){
                $result=Invoke-Graph "$prefix/content" PUT $bytes -Headers @{'If-Match'=$ETag} -ContentType 'application/octet-stream'
            }else{
                $result=Invoke-Graph "$prefix/content?@microsoft.graph.conflictBehavior=fail" PUT $bytes -Headers @{'If-None-Match'='*'} -ContentType 'application/octet-stream'
            }
        }else{
            if($ExistingId){
                $upload=Invoke-Graph "$prefix/createUploadSession" POST @{item=@{'@microsoft.graph.conflictBehavior'='replace'}} -Headers @{'If-Match'=$ETag}
            }else{
                $upload=Invoke-Graph "$prefix/createUploadSession" POST @{item=@{'@microsoft.graph.conflictBehavior'='fail';name=$Name}}
            }
            $pos=0L
            while($pos -lt $total){
                $len=[int][math]::Min(10MB,[long]($total-$pos))
                $piece=[byte[]]::new($len)
                $source.ReadExactly($piece,0,$len)
                $end=$pos+$len-1
                $result=Invoke-Graph $upload.uploadUrl PUT $piece -Headers @{'Content-Range'="bytes $pos-$end/$total"} -ContentType 'application/octet-stream' -Transfer
                $pos=$end+1
                if($pos -lt $total){Assert-Condition ($result.nextExpectedRanges[0] -like "$pos-*") 'Unerwartete Upload-Position.'}
            }
        }
        Assert-Condition ($result.id -and $result.size -eq $total -and $result.name -ceq $Name) 'Unvollständige oder umbenannte Zieldatei.'
        Assert-Condition (!$ExistingId -or $result.id -ceq $ExistingId) 'Versions-Upload hat eine andere Datei erzeugt.'
        $result
    }finally{$source.Dispose()}
}
function Test-RemoteFile([string]$Drive,[string]$ItemId,[string]$Hash) {
    $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
    try{
        $null=Invoke-Graph "/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $ItemId)/content" -OutFile $tmp
        Assert-Condition ((Get-Digest $tmp) -ceq $Hash) 'SHA-256 der Zieldatei weicht ab.'
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Import-Files($Data){
    foreach($d in $Data.storage){
        foreach($entry in $d.entries){
            if(!$entry.channel -or $entry.isChannelRoot -or $entry.archiveOnly){continue}
            $folder=$cache.channels[$entry.channel].folder
            $driveId=$folder.parentReference.driveId
            $channel=@($Data.channels|Where-Object {$_.info.id -ceq $entry.channel})[0]
            $parentId=if($entry.parent -ceq $channel.files.id){$folder.id}else{$cache.items["$($d.info.id)/$($entry.parent)"].id}
            Assert-Condition $parentId "Fehlender übergeordneter Ordner ($($entry.path))."
            $key="$($d.info.id)/$($entry.info.id)"
            if($entry.courseRoot){Connect-CourseFolder $Data $d $entry $driveId $parentId $key}
            else{Copy-StoredItem $entry $driveId $parentId $key $d}
        }
    }
}
