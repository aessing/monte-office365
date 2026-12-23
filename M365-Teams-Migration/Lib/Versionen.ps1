# Die API liefert die Stände absteigend. Die Reihenfolge wird beim Schreiben umgedreht.
# Originalnummern, Bearbeiter und Zeiten bleiben pro Stand in snapshot.json.
function Get-FileTimeline($Entry){
    $versions=@($Entry.versions | Where-Object {$_})
    for($i=$versions.Count-1;$i -ge 0;$i--){
        $v=$versions[$i]
        Assert-Condition ($v.info.id -and $v.content.hash) "Unvollständige Versionsfolge ($($Entry.path))."
        @{id=$v.info.id;hash=$v.content.hash;size=$v.content.size;info=$v.info}
    }
    if(!$versions.Count -or $versions[0].content.hash -cne $Entry.content.hash){
        @{id="aktuell-$($Entry.content.hash)";hash=$Entry.content.hash;size=$Entry.content.size;info=$Entry.info}
    }
}
function Get-FileRoute($DriveId,$FileId){
    "/drives/$(ConvertTo-Segment $DriveId)/items/$(ConvertTo-Segment $FileId)"
}
function Get-FileRevision($DriveId,$FileId,$ParentId,$Name,$Previous){
    $path=Get-FileRoute $DriveId $FileId
    $state=Invoke-Graph $path
    Assert-Condition ($state.id -ceq $FileId -and $state.name -ceq $Name -and $state.parentReference.id -ceq $ParentId -and $state.eTag) 'Zieldatei verschoben, unklar oder umbenannt.'
    Test-RemoteFile $DriveId $FileId $Previous
    $state
}
function Add-FileRevision($Entry,$DriveId,$ParentId,$FileId,$Previous,$Revision,$Operation){
    if(Get-Step $Operation){return}
    $before=Get-FileRevision $DriveId $FileId $ParentId $Entry.info.name $Previous
    if($batch.plan.options.sharePoint){Test-SavedAccess $Entry $DriveId $FileId}
    $null=Invoke-Step $Operation {
        $upload=Send-DriveFile $DriveId $ParentId $Entry.info.name (Get-BlobPath $Revision.hash) $FileId $before.eTag
        $upload.hash=$Revision.hash
        $upload
    }
    Test-RemoteFile $DriveId $FileId $Revision.hash
}
function Copy-StoredItem($Entry,[string]$DriveId,[string]$ParentId,[string]$SourceKey,$SourceDrive){
    $name=$Entry.info.name
    $special=[bool]$Entry.sp.unique
    $timeline=@()
    if($special -and !$batch.plan.options.sharePoint){
        Add-Issue 'Sonderrechte' $Entry.path 'Übertragung erfordert den im Plan aktivierten SharePoint-Abgleich.'
        return
    }
    if($Entry.content){
        $timeline=@(Get-FileTimeline $Entry)
        Assert-Condition $timeline.Count 'Datei ohne gesicherten Stand.'
    }
    Assert-Condition ($Entry.info.folder -or $timeline.Count) "Kein Inhalt für $name."
    $emptyHash=Get-Fingerprint ''
    $uploadName=if($special){"Transfer-$((Get-Fingerprint $SourceKey).Substring(0,20))"}else{$name}
    if($batch.plan.options.sharePoint){
        Assert-Condition ($Entry.sp.supported -and $cache.siteMap[$Entry.sp.siteId].id -eq (Get-DriveSite $DriveId).id) 'Keine geprüfte Zuordnung zur Dokumentbibliothek.'
        Test-ParentAccess $Entry $DriveId $ParentId
    }
    if($batch.plan.options.nativeVersions -and $timeline.Count -gt 1){
        $reason=Get-MigrationExclusion $Entry $timeline
        if(!$reason){
            Copy-NativeHistory $Entry $timeline $DriveId $ParentId $SourceKey $SourceDrive
            return
        }
        Add-Issue 'Versionspaket' $Entry.path "$reason. Die Inhaltsversionen werden mit Graph einzeln übernommen." Info
    }
    if($special -and $timeline.Count){
        $blank=Join-Path $root 'Leerdatei.tmp'
        Save-Text $blank ''
    }
    try{
        $saved=Invoke-Step "file/$SourceKey" {
            if($Entry.info.folder){New-DriveFolder $DriveId $ParentId $uploadName}
            else {
                $firstFile=if($special){$blank}else{Get-BlobPath $timeline[0].hash}
                $created=Send-DriveFile $DriveId $ParentId $uploadName $firstFile
                $created.hash=if($special){$emptyHash}else{$timeline[0].hash}
                $created
            }
        }
    }finally{if($special -and $timeline.Count -and [IO.File]::Exists($blank)){[IO.File]::Delete($blank)}}
    Assert-Condition $saved.id 'Fehlende Objektkennung nach Upload.'
    $cache.items[$SourceKey]=$saved
    if($batch.plan.options.sharePoint){
        if($special){Set-SavedAccess $Entry $DriveId $saved.id $SourceKey}
        Test-SavedAccess $Entry $DriveId $saved.id
    }
    $targetUrl=$saved.webUrl
    if($special){
        $renamed=Invoke-Step "name/$SourceKey" {
            $r=Get-FileRoute $DriveId $saved.id
            $held=Invoke-Graph $r
            Assert-Condition ($held.id -ceq $saved.id -and $held.name -ceq $uploadName -and $held.eTag -and $held.parentReference.id -ceq $ParentId) 'Leeres Objekt wurde verändert.'
            Invoke-Graph $r PATCH @{name=$name;'@microsoft.graph.conflictBehavior'='fail'} -Headers @{'If-Match'=$held.eTag}
        }
        Assert-Condition ($renamed.id -ceq $saved.id -and $renamed.name -ceq $name) 'Name des gesicherten Objekts abweichend.'
        $targetUrl=$renamed.webUrl
        Test-SavedAccess $Entry $DriveId $saved.id
    }
    Register-Document $Entry $SourceDrive $targetUrl $DriveId $saved.id
    $previous=$saved.hash
    $start=if($special){0}else{1}
    if($timeline.Count){
        for($idx=$start;$idx -lt $timeline.Count;$idx++){
            $stamp=$timeline[$idx]
            Add-FileRevision $Entry $DriveId $ParentId $saved.id $previous $stamp "revision/$SourceKey/$idx/$($stamp.hash)"
            $previous=$stamp.hash
        }
        Test-RemoteFile $DriveId $saved.id $Entry.content.hash
    }
    if($batch.plan.options.metadata){Set-SavedMetadata $Entry $DriveId $saved.id $SourceKey}
}
function Test-VersionHistory($Entry,$DriveId,$FileId){
    if(!$Entry.versions.Count){return}
    $path=Get-FileRoute $DriveId $FileId
    $sequence=@(Get-FileTimeline $Entry)
    $remote=@(Get-Collection "$path/versions")
    Assert-Condition ($remote.Count -ge $sequence.Count) "Weniger Versionen als im Export ($($Entry.path))."
    if($remote.Count -ne $sequence.Count){
        Add-Gap 'Versionsfolge' $Entry.path "Quelle $($sequence.Count), Ziel $($remote.Count). Leere Datei zur Rechtevergabe oder zusätzliche Metadatenversion prüfen."
    }
    # Der Inhalt der aktuellen Datei wurde bereits direkt verglichen. Jede weitere
    # Revision prüfen. Zusätzliche identische Stände können aus Metadatenupdates stammen.
    Test-RevisionProperties $Entry $sequence[-1] $remote[0] $true
    $next=$sequence.Count-2
    $lastHash=$sequence[-1].hash
    $blankHash=Get-Fingerprint ''
    for($i=1;$i -lt $remote.Count;$i++){
        $version=$remote[$i]
        $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
        try{
            $null=Invoke-Graph "$path/versions/$(ConvertTo-Segment $version.id)/content" -OutFile $tmp
            $hash=Get-Digest $tmp
            if($next -ge 0 -and $hash -ceq $sequence[$next].hash){
                Test-RevisionProperties $Entry $sequence[$next] $version $false
                $next--
            }elseif($hash -cne $lastHash -and !($next -lt 0 -and $Entry.sp.unique -and $hash -ceq $blankHash)){
                throw "Prüfung: Abweichender historischer Inhalt bei Zielversion $($version.id)."
            }
            $lastHash=$hash
        }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    }
    Assert-Condition ($next -lt 0) "Mindestens ein historischer Stand fehlt im Ziel ($($Entry.path))."
}
