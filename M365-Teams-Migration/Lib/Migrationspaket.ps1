# Das Paket enthält genau eine neue Datei mit ihrer vollständigen Versionsfolge.
# Es verweist ausschließlich auf die reservierte, leere Datei. Die Ordner- und
# Listeneinträge des bestehenden Zielteams werden als unveränderlich beschrieben.
function Get-RevisionEditor($Entry,$Revision,[bool]$Latest){
    $who=$Revision.info.lastModifiedBy.user.id
    if($who -and $cache.target[$who]){return $who}
    if($Latest -and !$who){return $Entry.sp.editor}
}
function Get-MigrationExclusion($Entry,$Timeline){
    if(!$Entry.info.file -or $Timeline.Count -lt 2){return 'Keine historischen Stände'}
    if($Entry.sp.unique -or !$Entry.sp.supported){return 'Eigene Objektberechtigungen'}
    if(!$Entry.sp.author -or !$Entry.sp.editor -or !$Entry.sp.original.Created){return 'Autor oder Zeit fehlt'}
    if($Timeline.Count -ne $Entry.versions.Count){return 'Keine vollständigen Versionsnummern'}
    $prev=-1L
    for($i=0;$i -lt $Timeline.Count;$i++){
        $v=$Timeline[$i]
        if($v.size -gt 15GB){return 'Größe überschreitet das Limit der Migrations-API'}
        if($v.id -notmatch '^(\d{1,7})\.(\d{1,3})$'){return 'Unbekannte Versionsnummer'}
        $order=([long]$Matches[1])*512+[long]$Matches[2]
        if($order -le $prev -or [int]$Matches[2] -ge 512){return 'Versionsreihenfolge nicht eindeutig'}
        $prev=$order
        if(!$v.info.lastModifiedDateTime -or !(Get-RevisionEditor $Entry $v ($i -eq $Timeline.Count-1))){return 'Bearbeiter oder Bearbeitungszeit eines Stands fehlt'}
    }
}
function New-SPPackageLocation([string]$DriveId,[string]$ItemId,[string]$ExpectedName){
    $ref=Get-SPRef $DriveId $ItemId
    $address=[uri]$ref.site
    $web=[uri]::UnescapeDataString($address.AbsolutePath.TrimEnd('/'))
    $webId=$ref.siteId.Split(',')[-1] -as [guid]
    $item=Invoke-SP $ref.site "$($ref.route)?`$select=Id,GUID,File/UniqueId,File/Name,File/ServerRelativeUrl,File/Length&`$expand=File"
    $file=$item.File
    $path=[string]$file.ServerRelativeUrl
    Assert-Condition ($webId -and $webId -ne [guid]::Empty -and ($file.UniqueId -as [guid]) -and ($item.GUID -as [guid]) -and
        $file.Name -ceq $ExpectedName -and $item.Id -eq $ref.number -and $null -ne $file.Length -and [long]$file.Length -eq 0 -and
        $path.StartsWith("$web/",[StringComparison]::OrdinalIgnoreCase) -and $path.EndsWith("/$ExpectedName",[StringComparison]::Ordinal)) 'Reservierte Migrationsdatei ohne eindeutige SharePoint-IDs.'
    $parent=$path.Substring(0,$path.LastIndexOf('/'))
    $library=Invoke-SP $ref.site "/web/lists(guid'$($ref.list)')?`$select=Id,EnableVersioning,EnableMinorVersions,MajorVersionLimit,RootFolder/ServerRelativeUrl,RootFolder/UniqueId&`$expand=RootFolder"
    $listPath=$library.RootFolder.ServerRelativeUrl
    Assert-Condition ($library.Id -eq $ref.list -and $library.EnableVersioning -eq $true -and $listPath -and
        $listPath.StartsWith("$web/",[StringComparison]::OrdinalIgnoreCase) -and $path.StartsWith("$listPath/",[StringComparison]::OrdinalIgnoreCase)) 'Versionsverwaltung oder Bibliothekszuordnung im Ziel stimmt nicht.'
    $safe=[uri]::EscapeDataString($parent.Replace("'","''"))
    $folder=Invoke-SP $ref.site "/web/GetFolderByServerRelativePath(decodedUrl=@v)?@v='$safe'&`$select=UniqueId,ServerRelativeUrl"
    Assert-Condition (($folder.UniqueId -as [guid]) -and $folder.ServerRelativeUrl -ceq $parent) 'Zielordner der Migrationsdatei hat sich geändert.'
    @{site=$ref.site;web=$web;webId="$webId";list=$ref.list;listPath=$listPath;folder=$parent;folderId=$folder.UniqueId
        path=$path.Substring($web.Length+1);fileId=$file.UniqueId;itemId=$item.GUID;number=[int]$item.Id;name=$file.Name
        minor=$library.EnableMinorVersions;limit=$library.MajorVersionLimit}
}
function New-PackageXml([string]$RootName,[string]$Kind){
    $xml=[xml]::new()
    $xml.XmlResolver=$null
    $null=$xml.AppendChild($xml.CreateXmlDeclaration('1.0','utf-8',$null))
    $null=$xml.AppendChild($xml.CreateElement($RootName,"urn:deployment-$Kind-schema"))
    $xml
}
function Add-PackageElement($Parent,[string]$Name,$Attributes=@{}){
    $child=$Parent.OwnerDocument.CreateElement($Name,$Parent.NamespaceURI)
    foreach($key in $Attributes.psbase.Keys){
        $string=[Xml.XmlConvert]::VerifyXmlChars([string]$Attributes[$key])
        $child.SetAttribute($key,$string)
    }
    $null=$Parent.AppendChild($child)
    $child
}
function Get-PackageTime($Value){
    Assert-Condition $Value 'Migrationszeitstempel fehlt.'
    ([datetimeoffset]$Value).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'",[cultureinfo]::InvariantCulture)
}
function New-VersionManifest($Entry,$Timeline,$Location){
    $loc=$Location
    Assert-Condition (!(Get-MigrationExclusion $Entry $Timeline)) 'Datei nicht für Versionspaket geeignet.'
    $major=@($Timeline|Where-Object {$_.id -match '\.0$'}).Count
    Assert-Condition (($loc.minor -or $major -eq $Timeline.Count) -and (!$loc.limit -or $loc.limit -ge $major)) 'Versionseinstellungen im Ziel reichen nicht für die Quelldatei.'
    $docs=[ordered]@{}
    $manifest=New-PackageXml SPObjects manifest
    $docs['Manifest.xml']=$manifest
    $settings=New-PackageXml ExportSettings exportsettings
    $docs['ExportSettings.xml']=$settings
    $settings.DocumentElement.SetAttribute('SiteUrl',$loc.site)
    $settings.DocumentElement.SetAttribute('IncludeSecurity','None')
    $settings.DocumentElement.SetAttribute('SourceType','SharePointOnline')
    $export=Add-PackageElement $settings.DocumentElement ExportObjects
    $null=Add-PackageElement $export DeploymentObject @{Id=$loc.list;Type='List';ParentId=$loc.webId}
    # Leere Abhängigkeitslisten ausdrücklich benennen, um optionale Warnungen zu vermeiden.
    $docs['LookupListMap.xml']=New-PackageXml LookupLists lookuplistmap
    $docs['Requirements.xml']=New-PackageXml Requirements requirements
    $docs['ViewFormsList.xml']=New-PackageXml ViewFormsList viewformlist
    $roots=New-PackageXml RootObjects rootobjectmap
    $docs['RootObjectMap.xml']=$roots
    $null=Add-PackageElement $roots.DocumentElement RootObject @{Id=$loc.list;Type='List';ParentId=$loc.webId;WebUrl=$loc.web;Url=$loc.listPath;IsDependency='false'}
    $system=New-PackageXml SystemData systemdata
    $docs['SystemData.xml']=$system
    $null=Add-PackageElement $system.DocumentElement SchemaVersion @{Version='15.0.0.0';Build='16.0.3111.1200';DatabaseVersion='11552';SiteVersion='15'}
    $files=Add-PackageElement $system.DocumentElement ManifestFiles
    $null=Add-PackageElement $files ManifestFile @{Name='Manifest.xml'}
    $objects=Add-PackageElement $system.DocumentElement SystemObjects
    $null=Add-PackageElement $objects SystemObject @{Id=$loc.webId;Type='Web';Url=$loc.web}
    $null=Add-PackageElement $objects SystemObject @{Id=$loc.list;Type='List';Url=$loc.listPath}
    $null=Add-PackageElement $objects SystemObject @{Id=$loc.folderId;Type='Folder';Url=$loc.folder}
    $null=Add-PackageElement $system.DocumentElement RootWebOnlyLists
    $usersXml=New-PackageXml UserGroupMap usergroupmap
    $docs['UserGroupMap.xml']=$usersXml
    $users=Add-PackageElement $usersXml.DocumentElement Users
    $null=Add-PackageElement $usersXml.DocumentElement Groups
    $allUsers=@($Entry.sp.author,$Entry.sp.editor)
    for($i=0;$i -lt $Timeline.Count;$i++){
        $allUsers+=@(Get-RevisionEditor $Entry $Timeline[$i] ($i -eq $Timeline.Count-1))
    }
    $ids=@{}
    foreach($userId in $allUsers|Sort-Object -Unique){
        $mapped=Get-TargetUser $userId
        $ids[$userId]=$ids.Count+1
        $null=Add-PackageElement $users User @{Id=$ids[$userId];Name=$mapped.displayName;Login="i:0#.f|membership|$($mapped.userPrincipalName)";Email=$mapped.userPrincipalName
            IsDomainGroup='false';IsSiteAdmin='false';IsDeleted='false';Flags=0}
    }
    $binary=[ordered]@{}
    foreach($type in 'File','ListItem'){
        $isFile=$type -eq 'File'
        $objectId=if($isFile){$loc.fileId}else{$loc.itemId}
        $parentId=if($isFile){$loc.folderId}else{$loc.list}
        $wrapper=Add-PackageElement $manifest.DocumentElement SPObject @{ObjectType="SP$type";Id=$objectId;ParentId=$parentId;ParentWebId=$loc.webId;ParentWebUrl=$loc.web;Url=$loc.path;IsDeleted='false'}
        $versions=$null
        # Aktuelle Fassung im äußeren Element, darunter die früheren Fassungen.
        $indexes=@($Timeline.Count-1)+@(0..($Timeline.Count-2))
        foreach($idx in $indexes){
            $revision=$Timeline[$idx]
            $latest=$idx -eq $Timeline.Count-1
            $editor=Get-RevisionEditor $Entry $revision $latest
            $attributes=[ordered]@{Id=$objectId;Name=$loc.name;ParentWebId=$loc.webId;Version=$revision.id
                Author=$ids[$Entry.sp.author];ModifiedBy=$ids[$editor];TimeCreated=Get-PackageTime $Entry.sp.original.Created
                TimeLastModified=Get-PackageTime $revision.info.lastModifiedDateTime}
            if($isFile){
                $value='{0:00000000}.dat' -f ($idx+1)
                $binary[$value]=$revision.hash
                $attributes.Url=$loc.path;$attributes.ParentWebUrl=$loc.web;$attributes.ParentId=$loc.folderId
                $attributes.ListId=$loc.list;$attributes.ListItemIntId=$loc.number
                $attributes.FileValue=$value;$attributes.FileSize=$revision.size;$attributes.IsGhosted='false'
                $attributes.Level=if($revision.id -match '\.0$'){1}else{2}
                if($revision.info.checkInComment){$attributes.CheckinComment=$revision.info.checkInComment}
            }else{
                $attributes.IntId=$loc.number;$attributes.ParentListId=$loc.list
                $attributes.DirName=$loc.folder.TrimStart('/');$attributes.DocType='File'
                if($latest){
                    $attributes.DocId=$loc.fileId;$attributes.ParentFolderId=$loc.folderId
                    $attributes.FileUrl=$loc.path
                }
            }
            if($latest){
                $node=Add-PackageElement $wrapper $type $attributes
                $versions=Add-PackageElement $node Versions
            }else{$null=Add-PackageElement $versions $type $attributes}
        }
    }
    @{xml=$docs;files=$binary}
}
function Assert-Reservation([string]$DriveId,[string]$ParentId,$Reserved){
    $actual=Invoke-Graph (Get-FileRoute $DriveId $Reserved.id)
    Assert-Condition ($Reserved.id -and $Reserved.eTag -and $Reserved.name -cmatch '^Transfer-[0-9a-f]{32}\.[a-zA-Z0-9]{1,14}$' -and
        $actual.id -ceq $Reserved.id -and $actual.name -ceq $Reserved.name -and $actual.eTag -ceq $Reserved.eTag -and
        $actual.parentReference.id -ceq $ParentId -and $actual.file -and $null -ne $actual.size -and $actual.size -eq 0) 'Reservierte leere Datei wurde verändert. Kein Versionsauftrag.'
}
function Assert-FreeName($DriveId,$ParentId,[string]$Name){
    $target="$(Get-FileRoute $DriveId $ParentId):/$(ConvertTo-Segment $Name)"
    Assert-Condition (!(Invoke-Graph $target -Allow404)) 'Zieldatei bereits vorhanden. Keine Ersetzung bestehender Dateien.'
}
function Copy-NativeHistory($Entry,$Timeline,[string]$DriveId,[string]$ParentId,[string]$SourceKey,$SourceDrive){
    Assert-Condition ($batch.plan.options.nativeVersions -and $batch.plan.options.sharePoint -and $batch.plan.options.metadata -and
        !$Entry.sp.unique -and $ConfirmFileAccess) 'Versionspaket ist für diese Datei nicht freigegeben.'
    $complete=Get-Step "file/$SourceKey"
    if(!$complete){
        Assert-FreeName $DriveId $ParentId $Entry.info.name
        $reserved=Invoke-Step "native-empty/$SourceKey" {
            $extension=[IO.Path]::GetExtension($Entry.info.name)
            if($extension -notmatch '^\.[a-z0-9]{1,14}$'){$extension='.bin'}
            $tempName="Transfer-$([guid]::NewGuid().ToString('N'))$extension"
            $prefix="$(Get-FileRoute $DriveId $ParentId):/$(ConvertTo-Segment $tempName):/content"
            $emptyFile=Invoke-Graph "$prefix`?@microsoft.graph.conflictBehavior=fail" PUT ([byte[]]::new(0)) -Headers @{'If-None-Match'='*'} -ContentType 'application/octet-stream'
            Assert-Condition ($emptyFile.id -and $emptyFile.name -ceq $tempName -and $emptyFile.eTag -and $emptyFile.size -eq 0) 'Anlage der leeren Migrationsdatei nicht bestätigt.'
            $emptyFile
        }
        $ticket=Get-Step "native-job/$SourceKey"
        $siteUrl=Register-SPSite $cache.siteMap[$Entry.sp.siteId]
        if(!$ticket){
            Assert-Reservation $DriveId $ParentId $reserved
            Test-SavedAccess $Entry $DriveId $reserved.id
            $location=New-SPPackageLocation $DriveId $reserved.id $reserved.name
            Assert-Condition ($location.site -eq $siteUrl) 'Migrationsauftrag für eine falsche Website.'
            $package=New-VersionManifest $Entry $Timeline $location
            $ticket=Invoke-Step "native-job/$SourceKey" {Send-VersionManifest $package $location $reserved $DriveId $ParentId}
        }
        Assert-Condition ($ticket.ref -ceq $reserved.id) 'Migrationsauftrag mit abweichender Reservierung.'
        $finished=Get-Step "native-end/$SourceKey"
        if(!$finished){
            $status=Wait-VersionJob $siteUrl $ticket.id
            $finished=Invoke-Step "native-end/$SourceKey" {$status}
        }
        Assert-Condition ($finished.id -ceq $ticket.id) 'Falsche Auftragsbestätigung.'
        $arrived=Wait-Graph {
            $current=Invoke-Graph (Get-FileRoute $DriveId $reserved.id) -Allow404
            if($current.id -ceq $reserved.id -and $current.name -ceq $reserved.name -and $current.parentReference.id -ceq $ParentId -and $current.size -eq $Entry.content.size -and $current.eTag -and $current.eTag -cne $reserved.eTag){$current}
        } 'Geprüfter Eingang der Versionen'
        Test-SavedAccess $Entry $DriveId $arrived.id
        Test-RemoteFile $DriveId $arrived.id $Entry.content.hash
        Test-VersionHistory $Entry $DriveId $arrived.id
        Assert-FreeName $DriveId $ParentId $Entry.info.name
        $complete=Invoke-Step "file/$SourceKey" {
            $renamed=Invoke-Graph (Get-FileRoute $DriveId $arrived.id) PATCH @{name=$Entry.info.name;'@microsoft.graph.conflictBehavior'='fail'} -Headers @{'If-Match'=$arrived.eTag}
            Assert-Condition ($renamed.id -ceq $arrived.id -and $renamed.name -ceq $Entry.info.name -and $renamed.parentReference.id -ceq $ParentId) 'Versionsdatei unter unerwartetem Namen oder Ort.'
            $renamed.hash=$Entry.content.hash
            $renamed.meta=@{native=$true;warnings=$finished.meta.warnings}
            $renamed
        }
    }
    $cache.items[$SourceKey]=$complete
    Register-Document $Entry $SourceDrive $complete.webUrl $DriveId $complete.id
    Test-SavedAccess $Entry $DriveId $complete.id
    Test-RemoteFile $DriveId $complete.id $Entry.content.hash
    Set-SavedMetadata $Entry $DriveId $complete.id $SourceKey
}
function Test-RevisionProperties($Entry,$Desired,$Remote,[bool]$Latest){
    if(!$batch.plan.options.metadata){return}
    $expected=Get-RevisionEditor $Entry $Desired $Latest
    $missing=@(
        if($Desired.id -match '^\d+\.\d+$' -and $Desired.id -cne $Remote.id){'Nummer'}
        if($Desired.info.lastModifiedBy.user.id -and (!$expected -or (Get-TargetUser $expected).id -ne $Remote.lastModifiedBy.user.id)){'Bearbeiter'}
        if($Desired.info.lastModifiedDateTime -and (!$Remote.lastModifiedDateTime -or
            ([datetimeoffset]$Desired.info.lastModifiedDateTime).ToUnixTimeSeconds() -ne ([datetimeoffset]$Remote.lastModifiedDateTime).ToUnixTimeSeconds())){'Zeitpunkt'}
        if($Desired.info.checkInComment -and $Desired.info.checkInComment -cne $Remote.checkInComment){'Kommentar'}
    )
    if($missing.Count){Add-Gap 'Versionsmetadaten' "$($Entry.path) · $($Desired.id)" "Abweichung bei $($missing -join ', '). Originalwerte stehen im Archiv."}
}
