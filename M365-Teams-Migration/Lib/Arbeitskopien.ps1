# Die Abgabe ist eine eigene Momentaufnahme. Den späteren Arbeitsstand nur dann
# schreiben, wenn die vor dem Einreichen protokollierte Arbeitsdatei unverändert ist.
function Get-WorkVariants($Pair){
    $work=@($Pair.source.work)
    $given=@($Pair.source.submitted)
    if($work.Count -ne $given.Count){return @{unsupported=$true}}
    $seen=@{}
    foreach($part in $work){
        $r=$part.info.resource
        $matchesByName=@($given|Where-Object {$_.info.resource.displayName -ceq $r.displayName -and $_.info.resource.'@odata.type' -ceq $r.'@odata.type'})
        $id=$matchesByName[0].info.id
        if($matchesByName.Count -ne 1 -or !$id -or $seen[$id]){@{unsupported=$true};continue}
        $seen[$id]=$true
        $old=$matchesByName[0]
        if($old.info.resource.link -cne $r.link){@{unsupported=$true};continue}
        if($old.content.hash -ceq $part.content.hash){continue}
        if(!$old.content.hash -or !$part.content.hash){@{unsupported=$true};continue}
        @{key="$($Pair.key)/$id";work=$part;initial=$old}
    }
}
function Find-WorkResource($Resources,$Part){
    $source=$Part.info.resource
    $matchesByName=@($Resources|Where-Object {$_.resource.displayName -ceq $source.displayName -and $_.resource.'@odata.type' -ceq $source.'@odata.type'})
    Assert-Condition ($matchesByName.Count -eq 1 -and $matchesByName[0].id) 'Arbeitskopie fehlt oder ist nicht eindeutig.'
    $matchesByName[0]
}
function Save-WorkIdentities($Pair,$Resources){
    foreach($v in Get-WorkVariants $Pair){
        if($v.unsupported){continue}
        $receipt=(Get-Step "work-file/$($v.key)") ?? (Get-Step "work-template/$($v.key)")
        if(!$receipt.id){continue}
        $material=Find-WorkResource $Resources $v.initial
        $address=Get-EduAddress $material.resource
        $folder=Get-WorkingFolder $Pair
        Assert-Condition ($address.drive -ceq $folder.drive -and $address.id -ceq $receipt.id) 'Verteilte Arbeitskopie stimmt nicht mit der erzeugten Datei überein.'
        $session.grading=$false
        try{
            $name=$material.resource.displayName
            $state=Get-FileRevision $address.drive $address.id $folder.id $name $v.initial.content.hash
            $proof=Invoke-Step "work-origin/$($v.key)" {
                @{id=$material.id;driveId=$address.drive;fileId=$address.id;name=$name;ref=$folder.id;eTag=$state.eTag;hash=$v.initial.content.hash}
            }
            Assert-Condition ($proof.eTag -ceq $state.eTag -and $proof.fileId -ceq $address.id -and $proof.id -ceq $material.id) 'Arbeitskopie vor dem Einreichen geändert.'
        }finally{$session.grading=$true}
    }
}
function Test-WorkingCopies($Pair,[switch]$Write){
    $check=Get-Step "work-checked/$($Pair.key)"
    if(!$check.meta.submitted){return}
    $variants=@(Get-WorkVariants $Pair)
    if($Write -and !$variants.Count){return}
    $current=@(Get-Collection "$($Pair.route)/resources")
    if(!$variants.Count){Test-MaterialCopies $Pair.source.work $current;return}
    if(@($variants|Where-Object {$_.unsupported}).Count){
        Add-Gap 'Arbeitskopie' $Pair.key 'Verschiedene Anlagenlisten oder Verweise. Beide Originalstände im Archiv prüfen.'
        return
    }
    $committed=@(Get-Collection "$($Pair.route)/submittedResources")
    $protected=@(foreach($resource in $committed){
        $p=Get-EduAddress $resource.resource
        if($p.id){"$($p.drive)/$($p.id)"}
    })
    $todo=[Collections.Generic.List[object]]::new()
    $unresolved=$false
    foreach($v in $variants){
        $item=Find-WorkResource $current $v.work
        $expected=$v.work.content.hash
        try{Test-AcademicFile $item.resource $expected;continue}
        catch{if($_.Exception.Message -notlike 'Prüfung: SHA-256*'){throw}}
        $start=Get-Step "work-origin/$($v.key)"
        $prior=Get-Step "work-revision/$($v.key)"
        Assert-Condition (!$prior) 'Bereits übertragene Arbeitskopie wurde verändert.'
        if(!$start.id){
            $unresolved=$true
            Add-Gap 'Arbeitskopie' $v.key 'Kein Nachweis einer vom Skript erzeugten Arbeitsdatei. Späteren Stand im geschützten Export prüfen.'
            continue
        }
        $dest=Get-EduAddress $item.resource
        $folder=Get-EduAddress @{fileUrl=$Pair.target.resourcesFolderUrl}
        $separate=$dest.id -and "$($dest.drive)/$($dest.id)" -cnotin $protected
        Assert-Condition ($separate -and $item.id -ceq $start.id -and $dest.id -ceq $start.fileId -and $dest.drive -ceq $start.driveId -and
            $folder.drive -ceq $start.driveId -and $folder.id -ceq $start.ref -and $item.resource.displayName -ceq $start.name -and
            $start.hash -ceq $v.initial.content.hash) 'Arbeitskopie und Abgabe nicht sicher getrennt oder verschoben.'
        $todo.Add(@{key=$v.key;proof=$start;hash=$expected})
    }
    if($unresolved){return}
    if(!$todo.Count){Test-MaterialCopies $Pair.source.work $current;return}
    if(!$Write){Add-Gap 'Arbeitskopie' $Pair.key 'Abgabe ist vorhanden, spätere Arbeitskopie fehlt. WorkCopies nach dem gewünschten Abgabestatus ausführen.';return}
    Assert-Condition ($Mode -eq 'WorkCopies' -and $ConfirmWorkingCopies -and $ConfirmAcademicActions -and $session.grading) 'Arbeitskopien nicht freigegeben.'
    Assert-Condition ($Pair.target.status -eq $Pair.source.info.status -and $Pair.target.status -in 'submitted','returned','reassigned') 'Für die Arbeitskopie muss der ursprüngliche Abgabestatus erreicht sein.'
    Assert-StudentWork $Pair
    foreach($pendingCopy in $todo){
        $stamp=$pendingCopy.proof
        $live=Invoke-Graph $Pair.route
        Assert-Condition ($live.id -eq $check.id -and $live.status -eq $Pair.target.status -and $live.recipient.userId -eq $Pair.target.recipient.userId -and
            $live.resourcesFolderUrl -ceq $Pair.target.resourcesFolderUrl) 'Empfänger, Arbeitsordner oder Abgabestatus geändert.'
        $session.grading=$false
        try{
            $file=Get-FileRevision $stamp.driveId $stamp.fileId $stamp.ref $stamp.name $stamp.hash
            Assert-Condition ($file.eTag -ceq $stamp.eTag) 'Arbeitskopie seit der Übertragung geändert. Keine fremden Arbeiten überschreiben.'
            $null=Invoke-Step "work-revision/$($pendingCopy.key)" {
                Send-DriveFile $stamp.driveId $stamp.ref $stamp.name (Get-BlobPath $pendingCopy.hash) $stamp.fileId $stamp.eTag
            }
            Test-RemoteFile $stamp.driveId $stamp.fileId $pendingCopy.hash
        }finally{$session.grading=$true}
    }
    Test-MaterialCopies $Pair.source.work @(Get-Collection "$($Pair.route)/resources")
    Assert-StudentWork $Pair
}
