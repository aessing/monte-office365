# Nur fehlende, eindeutig rekonstruierbare Elemente und belegte Metadaten.
# Keine Löschung, keine Änderung von Rollen, Noten, Texten oder bestehenden Tabs.
function Get-TabEvidence([string]$Key){
    $saved=Get-Step $Key
    $chain=0
    while($true){
        $replacement=Get-Step "restored/$Key/$($saved.id)"
        if(!$replacement){return $saved}
        Assert-Condition ($replacement.id -and ++$chain -lt 100) 'Widersprüchliche Registerkartenhistorie.'
        $saved=$replacement
    }
}
function Get-MetadataCandidate($Data,$Library,$Entry){
    if(!$Entry.sp.author -or !$Entry.sp.editor -or !$Entry.content.hash -or $Entry.archiveOnly){return}
    $sourceKey="$($Library.info.id)/$($Entry.info.id)"
    $saved=Get-Step "file/$sourceKey"
    if(!$saved.id){return}
    $targetFolder=if($Entry.channel){$cache.channels[$Entry.channel].folder}else{Get-Step "drive/$($Library.info.id)"}
    $driveId=$targetFolder.parentReference.driveId ?? $targetFolder.driveId
    $ref=Get-SPRef $driveId $saved.id
    $now=Get-SPItemInfo $ref
    $missing=@(Get-MetadataDifferences $Entry $now)
    if(!$missing.Count){return}
    $dest=Invoke-Graph (Get-FileRoute $driveId $saved.id)
    $sourceRoot=if($Entry.channel){@($Data.channels|Where-Object {$_.info.id -ceq $Entry.channel})[0].files.id}else{$Library.root.id}
    $expected=if($Entry.parent -ceq $sourceRoot){$targetFolder.id}else{(Get-Step "file/$($Library.info.id)/$($Entry.parent)").id}
    Assert-Condition ($expected -and $dest.id -ceq $saved.id -and $dest.name -ceq $Entry.info.name -and $dest.parentReference.id -ceq $expected -and $dest.eTag) 'Keine Metadatenkorrektur bei verschobener oder umbenannter Datei.'
    Test-ParentAccess $Entry $driveId $expected
    Test-SavedAccess $Entry $driveId $saved.id
    Test-RemoteFile $driveId $saved.id $Entry.content.hash
    $versionInfo=@(Get-Collection "$(Get-FileRoute $driveId $saved.id)/versions"|ForEach-Object {Select-Fields $_ @('id','lastModifiedDateTime','size')})
    [ordered]@{kind='Metadaten';key=$sourceKey;name=$Entry.path;id=$saved.id;drive=$driveId;etag=$dest.eTag
        proof=Get-RecordHash @{before=$now;versions=$versionInfo};detail=($missing -join ', ')}
}
function Get-RepairItems($Data){
    if($Data.apps.Count){
        $installed=@(Get-InstalledApps)
        foreach($app in $Data.apps){
            $appId=Get-AppIdentity $app.teamsApp
            if(!$appId -or $appId -cnotin $batch.plan.options.apps){continue}
            if(!@($installed|Where-Object {(Get-AppIdentity $_.teamsApp) -ceq $appId}).Count){
                [ordered]@{kind='App';name=$app.teamsApp.displayName;key=$appId;detail='Genehmigte App erneut installieren'}
            }
        }
    }
    foreach($c in $Data.channels){
        if(!$c.tabs.Count){continue}
        $tabs=@(Get-Collection "$($cache.channels[$c.info.id].route)/tabs?`$expand=teamsApp")
        foreach($tab in $c.tabs){
            if(!$tab.id -or !$tab.displayName -or @($c.tabs|Where-Object {$_.displayName -eq $tab.displayName}).Count -ne 1){continue}
            $key="tab/$($c.info.id)/$($tab.id)"
            $saved=Get-TabEvidence $key
            if(@($tabs|Where-Object {$_.displayName -eq $tab.displayName -or $_.id -ceq $saved.id}).Count){continue}
            $proposal=Get-TabProposal $Data $tab
            if(!$proposal.config -or $proposal.external -or $proposal.fallback){continue}
            [ordered]@{kind='Registerkarte';key=$key;name="$($c.info.displayName) / $($tab.displayName)";target=$cache.channels[$c.info.id].id
                old=$saved.id;proof=Get-RecordHash $proposal;detail=$proposal.config.contentUrl}
        }
    }
    if($batch.plan.options.metadata){
        foreach($library in $Data.storage){
            foreach($entry in $library.entries){Get-MetadataCandidate $Data $library $entry}
        }
    }
}
function New-RepairOutline($Data){
    $actions=@(Get-RepairItems $Data)
    $batch.details.Add([ordered]@{source=$Data.sourceTeam;name=$Data.team.displayName;target=$job.team;journal=Get-Digest $job.stateFile;actions=$actions})
}
function Save-RepairOutline {
    $spec=[ordered]@{plan=$batch.planId;manifest=$batch.hash;teams=$batch.details.ToArray()}
    $content=ConvertTo-Data $spec
    $batch.repairId=Get-Fingerprint $content
    Save-Text (Join-Path $batchRoot "Reparatur-$($batch.repairId).json") $content
    $count=[int](($spec.teams|ForEach-Object {$_.actions.Count}|Measure-Object -Sum).Sum)
    $batch.next=if($count){"$count Vorschläge prüfen. Mit der Reparatur-ID und Repair gezielt nacharbeiten."}else{'Keine eindeutigen automatischen Korrekturen. Siehe Verify für verbleibende Punkte.'}
}
function Read-RepairOutline {
    Assert-Condition ($RepairHash -match '^[a-f0-9]{64}$' -and $ConfirmRepair) 'Geprüfte Reparatur-ID und -ConfirmRepair erforderlich.'
    $batch.repairId=$RepairHash.ToUpperInvariant()
    $file=Join-Path $batchRoot "Reparatur-$($batch.repairId).json"
    Assert-Condition ([IO.File]::Exists($file) -and !([IO.FileInfo]$file).LinkTarget -and (Get-Digest $file) -eq $batch.repairId) 'Reparaturplan fehlt oder ist verändert.'
    $spec=Read-Data $file
    Assert-Condition ($spec.plan -ceq $batch.planId -and $spec.manifest -ceq $batch.hash) 'Reparaturplan gehört zu einer anderen Migration.'
    Assert-SameList $batch.plan.teams.source $spec.teams.source 'Abweichende Teamauswahl im Reparaturplan.'
    $batch.repairs=$spec.teams
}
function Invoke-ApprovedRepairs($Data){
    $entries=@($batch.repairs|Where-Object {$_.source -eq $Data.sourceTeam -and $_.target -eq $job.team})
    Assert-Condition ($entries.Count -eq 1) 'Keine eindeutige Arbeitsliste für das Zielteam.'
    $spec=$entries[0]
    $start=Get-Step "repair-start/$($batch.repairId)"
    Assert-Condition ($spec.journal -ceq (Get-Digest $job.stateFile) -or $start.hash -ceq $spec.journal) 'Seit der Reparaturplanung wurde geschrieben. Neuen Plan erstellen.'
    $pending=@(Get-RepairItems $Data)
    foreach($action in $pending){
        $match=@($spec.actions|Where-Object {$_.kind -eq $action.kind -and $_.key -ceq $action.key})
        Assert-Condition ($match.Count -eq 1 -and (Get-RecordHash $match[0]) -ceq (Get-RecordHash $action)) 'Zielzustand hat sich geändert. Reparaturplan neu erstellen.'
    }
    if(!$pending.Count){return}
    $null=Invoke-Step "repair-start/$($batch.repairId)" {@{hash=$spec.journal}}
    foreach($action in $pending){
        switch($action.kind){
            'Registerkarte' {
                $c=@($Data.channels|Where-Object {$cache.channels[$_.info.id].id -ceq $action.target})[0]
                $tab=@($c.tabs|Where-Object {"tab/$($c.info.id)/$($_.id)" -ceq $action.key})[0]
                $proposal=Get-TabProposal $Data $tab
                $route=$cache.channels[$c.info.id].route
                $conflicts=@(Get-Collection "$route/tabs?`$expand=teamsApp"|Where-Object {$_.displayName -eq $tab.displayName -or $_.id -ceq $action.old})
                Assert-Condition (!$conflicts.Count -and $tab.id -and (Get-RecordHash $proposal) -ceq $action.proof) 'Registerkarte inzwischen vorhanden oder Verknüpfung geändert.'
                $result=Invoke-Step "restored/$($action.key)/$($action.old)" {Add-TargetTab $route $tab $proposal}
                $null=Wait-Graph {
                    @(Get-Collection "$route/tabs?`$expand=teamsApp"|Where-Object {$_.id -ceq $result.id -and $_.displayName -ceq $tab.displayName -and (Test-TabMatch $_ $proposal)}).Count -eq 1
                } 'Wiederhergestellte Registerkarte'
            }
            'App' {
                $record=@($Data.apps|Where-Object {(Get-AppIdentity $_.teamsApp) -ceq $action.key})
                Assert-Condition ($record.Count -eq 1) 'App lässt sich nicht eindeutig wiederherstellen.'
                Import-Apps @{apps=$record} -Restore
            }
            'Metadaten' {
                $entry=$cache.byFile[$action.key]
                $lib=$cache.libraries[$entry.sp.driveId]
                $fresh=Get-MetadataCandidate $Data $lib $entry
                Assert-Condition ($fresh -and (Get-RecordHash $fresh) -ceq (Get-RecordHash $action)) 'Datei seit der Planung verändert.'
                Set-SavedMetadata $entry $action.drive $action.id $action.key -Restore
            }
        }
    }
    Assert-Condition (!@(Get-RepairItems $Data).Count) 'Nicht jede Korrektur ist nachweisbar. Mit Verify und neuem RepairPlan kontrollieren.'
}
