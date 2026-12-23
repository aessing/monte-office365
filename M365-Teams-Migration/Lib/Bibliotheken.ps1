# Zusätzliche Dokumentbibliotheken, einfache benutzerdefinierte Listen und moderne Seiten.
function Get-ListRef($Site,$ListId,$RecordId){
    Assert-Condition ($ListId -as [guid]) 'Listen-ID fehlt.'
    $path="/web/lists(guid'$ListId')"
    if($RecordId){
        Assert-Condition ($RecordId -match '^[1-9][0-9]*$') 'Listenelement ohne numerische ID.'
        $path+="/items($RecordId)"
    }
    @{site=(Register-SPSite $Site);route=$path}
}
function Get-AttachmentRoute($Ref,[string]$Name,[switch]$Add){
    Assert-Condition ($Name -and $Name -notmatch '[/\\\x00-\x1f]' -and $Name -notin '.','..') 'Unzulässiger Anlagenname.'
    $encoded=ConvertTo-Segment ($Name.Replace("'","''"))
    if($Add){return "$($Ref.route)/AttachmentFiles/add(FileName='$encoded')"}
    "$($Ref.route)/AttachmentFiles/getByFileName('$encoded')/`$value"
}
function Get-ListAttachments($Ref){
    foreach($a in Get-SPRows $Ref.site "$($Ref.route)/AttachmentFiles"){
        $tmp=Join-Path $root ('Daten/'+[guid]::NewGuid().ToString('N')+'.part')
        try{
            Invoke-SP $Ref.site (Get-AttachmentRoute $Ref $a.FileName) -OutFile $tmp
            $digest=Get-Digest $tmp
            $length=([IO.FileInfo]$tmp).Length
            $dest=Get-BlobPath $digest
            if(![IO.File]::Exists($dest)){[IO.File]::Move($tmp,$dest)}
            $cache.blobs[$digest]=$length
            @{name=$a.FileName;content=@{hash=$digest;size=$length}}
        }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    }
}
function Get-ListData($Site,$List,$Route){
    $data=[ordered]@{info=$List;columns=@(Get-Collection "$Route/columns");records=@(Get-Collection "$Route/items?`$expand=fields");users=@{}}
    if(!$SharePoint -or $List.list.template -ne 'genericList'){return $data}
    $listRef=Get-ListRef $Site $List.id
    $data.access=Read-SPAccess $listRef
    $behavior=Invoke-SP $listRef.site "$($listRef.route)?`$select=ReadSecurity,WriteSecurity,EnableAttachments"
    $data.scope=$behavior
    $people=@($data.columns|Where-Object {$_.personOrGroup -and !$_.readOnly -and !$_.hidden})
    foreach($record in $data.records){
        $ref=Get-ListRef $Site $List.id $record.id
        $record.access=Read-SPAccess $ref
        if($record.fields.Attachments -in $true,1,'1','True'){
            $record.files=@(Get-ListAttachments $ref)
        }
        foreach($col in $people){
            foreach($userRef in $record.fields["$($col.name)LookupId"]){
                if(!$userRef -or $data.users[[string]$userRef]){continue}
                if($userRef -notmatch '^[1-9][0-9]*$'){continue}
                $u=Invoke-SP $ref.site "/web/siteusers/getbyid($userRef)?`$select=LoginName"
                $data.users[[string]$userRef]=Find-SPAccount $u.LoginName 'Listenfeld'
            }
        }
    }
    $data
}
function Get-SitePageData($Site,$Page,$AllLists){
    if(!$SharePoint -and !$batch.plan.options.sharePoint){return $Page}
    $library=@($AllLists|Where-Object {$_.webUrl -and $Page.webUrl.StartsWith(([string]$_.webUrl).TrimEnd('/')+'/',[StringComparison]::OrdinalIgnoreCase)})
    if($library.Count -ne 1 -or !($Page.id -as [guid])){$Page.restricted=$true;return $Page}
    $ref=Get-ListRef $Site $library[0].id
    $listAccess=Read-SPAccess $ref
    $current=Invoke-SP $ref.site "/web/GetFileById('$($Page.id)')/ListItemAllFields?`$select=Id,HasUniqueRoleAssignments"
    $Page.restricted=($listAccess.unique -or $current.HasUniqueRoleAssignments -ne $false)
    $Page
}
function Get-ExtraDrive($Data,$Library){
    $id=$Library.info.id
    $target=$cache.siteMap[$Library.siteId]
    Assert-Condition ($target.id -and !$Library.sp.unique) 'Keine freigegebene Zielbibliothek.'
    $existing=@($Data.channels|Where-Object {$_.files.parentReference.driveId -ceq $id})
    if($existing.Count){
        $did=$cache.channels[$existing[0].info.id].folder.parentReference.driveId
    }else{
        $siteRoute="/sites/$(ConvertTo-Segment $target.id)"
        $name=$Library.info.name
        $created=Invoke-Step "library/$id" {
            Assert-Condition ($name -and !@(Get-Collection "$siteRoute/drives"|Where-Object {$_.name -eq $name}).Count) 'Bibliothek im Ziel bereits vorhanden.'
            Invoke-Graph "$siteRoute/lists" POST @{displayName=$name;list=@{template='documentLibrary'}}
        }
        $dest=Wait-Graph {Invoke-Graph "$siteRoute/lists/$(ConvertTo-Segment $created.id)/drive" -Allow404} 'Zusätzliche Bibliothek'
        $did=$dest.id
    }
    Assert-Condition ((Get-DriveSite $did).id -eq $target.id) 'Falsche Bibliothekswebsite.'
    $folder=Invoke-Graph "/drives/$(ConvertTo-Segment $did)/root?`$select=id,webUrl"
    $record=Invoke-Step "drive/$id" {@{id=$folder.id;driveId=$did;webUrl=$folder.webUrl}}
    Assert-Condition ($record.id -ceq $folder.id -and $record.driveId -ceq $did) 'Bibliothekswurzel hat sich geändert.'
    Register-Link $Library.root.webUrl $record.webUrl
    $record
}
function Copy-ExtraFiles($Data){
    foreach($library in $Data.storage){
        $items=@($library.entries|Where-Object {!$_.channel -and !$_.archiveOnly})
        if(!$items.Count){continue}
        if(!$cache.siteMap[$library.siteId] -or $library.sp.unique -or $library.info.name -match '^(Student Work|Submitted Files|Working Files|Class Materials|Schülerarbeiten|Kursmaterialien|Form Templates|Site Pages|Site Assets|Style Library)$'){
            Add-Gap 'Zusatzbibliothek' $library.label 'Keine sichere automatische Zielzuordnung oder verwaltete Bibliothek.'
            continue
        }
        $dest=Get-ExtraDrive $Data $library
        foreach($file in $items){
            $key="$($library.info.id)/$($file.info.id)"
            $parent=if($file.parent -ceq $library.root.id){$dest.id}else{$cache.items["$($library.info.id)/$($file.parent)"].id}
            Assert-Condition $parent 'Fehlender Ordner in Zusatzbibliothek.'
            Copy-StoredItem $file $dest.driveId $parent $key $library
        }
    }
}
function Get-ColumnSpec($Column){
    if($Column.readOnly -or $Column.hidden -or $Column.name -in 'Title','ContentType','Attachments','LinkTitle','LinkTitleNoMenu','Edit','_UIVersionString','ItemChildCount','FolderChildCount','DocIcon','FileLeafRef','ComplianceAssetId','AppAuthor','AppEditor','_ColorTag'){return}
    $kind=@('text','boolean','choice','number','currency','dateTime','personOrGroup','hyperlinkOrPicture'|Where-Object {$Column.$_})
    if($kind.Count -ne 1 -or $Column.personOrGroup.allowMultipleSelection -or $Column.choice.displayAs -eq 'checkBoxes'){
        return @{unsupported=$true;name=$Column.name}
    }
    $schema=Select-Fields $Column @('name','displayName','description','required','enforceUniqueValues','indexed','defaultValue')
    $schema[$kind[0]]=$Column[$kind[0]]
    $schema
}
function Convert-ListFields($List,$Row,$Columns,$SiteUrl){
    $fields=Select-Fields $Row.fields @('Title')
    foreach($column in $Columns){
        $name=$column.name
        if($column.personOrGroup){
            $name+='LookupId'
            $old=$Row.fields[$name]
            if(!$old){continue}
            $account=$List.users[[string]$old]
            Assert-Condition $account 'Personenfeld nicht zugeordnet.'
            $fields[$name]=[string](Get-SPTargetPrincipal $SiteUrl $account).id
        }elseif($null -ne $Row.fields[$name]){
            $raw=$Row.fields[$name]
            if($raw -is [string]){$raw=Convert-Links $raw}
            if($column.hyperlinkOrPicture -and $raw.Url){
                $raw=Select-Fields $raw @('Url','Description')
                $raw.Url=Convert-Links $raw.Url
            }
            $fields[$name]=$raw
        }
    }
    $fields
}
function Test-ListAttachments($Ref,$Files){
    $visible=@(Get-SPRows $Ref.site "$($Ref.route)/AttachmentFiles")
    Assert-SameList @($Files|ForEach-Object {$_.name}) @($visible|ForEach-Object {$_.FileName}) 'Anlagen einer Liste abweichend.'
    foreach($file in $Files){
        $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
        try{
            Invoke-SP $Ref.site (Get-AttachmentRoute $Ref $file.name) -OutFile $tmp
            Assert-Condition ((Get-Digest $tmp) -ceq $file.content.hash) 'Datei einer Listenanlage ist verändert.'
        }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    }
}
function Copy-GenericList($List,$Target){
    $id=$List.info.id
    $title=$List.info.displayName
    $columns=@(foreach($col in $List.columns){Get-ColumnSpec $col})
    if(!$List.access -or $List.access.unique -or $List.scope.ReadSecurity -ne 1 -or $List.scope.WriteSecurity -ne 1 -or
       @($List.records|Where-Object {$_.access.unique -or !$_.access -or $_.contentType.name -eq 'Folder'}).Count -or
       @($columns|Where-Object {$_.unsupported}).Count){
        Add-Gap 'Liste' $title 'Spezialspalten, Ordner, eingeschränkte Sichtbarkeit oder Einzelrechte. Liste nur im Archiv.'
        return
    }
    $route="/sites/$(ConvertTo-Segment $Target.id)/lists"
    $siteUrl=Register-SPSite $Target
    $created=Invoke-Step "list/$id" {
        Assert-Condition (!@(Get-Collection $route|Where-Object {$_.displayName -eq $title}).Count) 'Liste bereits im Ziel vorhanden.'
        $body=@{displayName=$title;columns=$columns;list=@{template='genericList'}}
        if($List.info.description){$body.description=$List.info.description}
        Invoke-Graph $route POST $body
    }
    $ref=Get-ListRef $Target $created.id
    $acl=Read-SPAccess $ref
    Assert-Condition (!$acl.unique) 'Unerwartete Sonderrechte an der Zielliste.'
    Register-Link $List.info.webUrl $created.webUrl
    foreach($row in $List.records){
        $srcKey="$id/$($row.id)"
        $fields=Convert-ListFields $List $row $columns $siteUrl
        $new=Invoke-Step "list-item/$srcKey" {
            $saved=Invoke-Graph "$route/$($created.id)/items" POST @{fields=$fields}
            @{id=$saved.id;webUrl=$saved.webUrl;hash=(Get-Fingerprint (ConvertTo-Data $fields))}
        }
        Register-Link $row.webUrl $new.webUrl
        if(!$row.files.Count){continue}
        $dest=Get-ListRef $Target $created.id $new.id
        foreach($file in $row.files){
            Assert-Condition ($file.content.size -le 250MB) 'Listenanlage zu groß für direkten Upload.'
            $null=Invoke-Step "list-file/$srcKey/$($file.name)" {
                $null=Invoke-SP $dest.site (Get-AttachmentRoute $dest $file.name -Add) POST ([IO.File]::ReadAllBytes((Get-BlobPath $file.content.hash)))
                @{ok=$true}
            }
        }
        Test-ListAttachments $dest $row.files
    }
}
function Convert-Canvas($Value){
    if($Value -is [Collections.IDictionary]){
        $copy=[ordered]@{}
        foreach($k in $Value.psbase.Keys){
            if($k -match '^@(odata|microsoft)\.' -and $k -ne '@odata.type'){continue}
            $copy[$k]=Convert-Canvas $Value[$k]
        }
        return $copy
    }
    if($Value -is [array]){return ,@(foreach($part in $Value){Convert-Canvas $part})}
    if($Value -is [string]){return Convert-Links $Value}
    $Value
}
function Copy-SitePage($Page,$Target){
    $id=$Page.id
    $route="/sites/$(ConvertTo-Segment $Target.id)/pages"
    if($Page.restricted -ne $false -or !$Page.canvasLayout -or $Page.name -notmatch '^[^/\\]+\.aspx$'){
        Add-Gap 'Seite' $Page.name 'Keine eindeutig zugängliche moderne Seite mit Layout.'
        return
    }
    if(!(Get-Step "site-page/$id") -and @(Get-Collection "$route/microsoft.graph.sitePage"|Where-Object {$_.name -eq $Page.name}).Count){
        Add-Gap 'Seite' $Page.name 'Gleichnamige Seite existiert bereits. Zielseite nicht überschrieben.'
        return
    }
    $body=Get-PageFields $Page
    $body=Convert-Canvas $body
    $body['@odata.type']='#microsoft.graph.sitePage'
    $supported='e377ea37-9047-43b9-8cdb-a761be2f8e09','0f087d7f-520e-42b7-89c0-496aaf979d58','df8e44e7-edd5-46d5-90da-aca1539313b8','2161a1c6-db61-4731-b97c-3cdb303f7cbb','b7dd04e1-19ce-4b24-9132-b60a1c2b910d','d1d91016-032f-456d-98a4-721247c305e8','af8be689-990e-492a-81f7-ba3e4cd3ed9c','6410b3b6-d440-4663-8744-378976dc041e','e84a8ca2-f63c-4fb9-bc0b-d8eef5ccb22b','7f718435-ee4d-431c-bdbf-9c4ff326f46e','c70391ea-0b10-4ee9-b2b4-006d3fcad0cd','8654b779-4886-46d4-8ffb-b5ed960ee986','544dd15b-cf3c-441b-96da-004d5a8cea1d','cbe7b0a9-3504-44dd-a3a3-0e5cacd07788'
    foreach($part in [regex]::Matches((ConvertTo-Data $body),'"webPartType"\s*:\s*"([^"]+)"')){
        if($part.Groups[1].Value -notin $supported){Add-Gap 'Webpart' $Page.name 'Nicht unterstütztes Webpart. Seite im Archiv.';return}
    }
    $new=Invoke-Step "site-page/$id" {Invoke-Graph $route POST $body}
    Register-Link $Page.webUrl $new.webUrl
    if($Page.publishingState.level -eq 'published'){Add-Gap 'Seitenfreigabe' $Page.name 'Seiteninhalt und Links im Entwurf prüfen und anschließend mit Pages veröffentlichen.'}
}
function Import-SiteContent($Data){
    Copy-ExtraFiles $Data
    foreach($source in $Data.sites){
        $target=$cache.siteMap[$source.info.id]
        if(!$target){Add-Gap 'Website' $source.info.id 'Website ohne passende Zielwebsite.';continue}
        foreach($list in $source.lists){
            if($list.info.list.template -eq 'genericList'){Copy-GenericList $list $target}
            else{Add-Gap 'Liste' $list.info.displayName 'Nicht unterstützte Listenvorlage.'}
        }
        foreach($page in $source.pages){Copy-SitePage $page $target}
    }
}
function Test-SiteContent($Data){
    foreach($source in $Data.sites){
        $target=$cache.siteMap[$source.info.id]
        foreach($list in $source.lists){
            $dest=Get-Step "list/$($list.info.id)"
            if(!$dest){Add-Gap 'Liste' $list.info.displayName 'Liste noch nicht ins Ziel übernommen.';continue}
            Add-Check 'Listen und Seiten' $list.info.displayName 'Listenfelder, Elemente, Anlagen und Vererbung' {
                $siteUrl=Register-SPSite $target
                $ref=Get-ListRef $target $dest.id
                Assert-Condition (!(Read-SPAccess $ref).unique) 'Besondere Zugriffsrechte der Liste im Ziel.'
                $current=@(Get-Collection "/sites/$(ConvertTo-Segment $target.id)/lists/$($dest.id)/items?`$expand=fields")
                Assert-Condition ($current.Count -eq $list.records.Count) 'Anzahl der Listeneinträge abweichend.'
                $columns=@(foreach($col in $list.columns){Get-ColumnSpec $col})
                foreach($r in $list.records){
                    $item=Get-Step "list-item/$($list.info.id)/$($r.id)"
                    $actual=@($current|Where-Object {$_.id -ceq $item.id})
                    Assert-Condition ($actual.Count -eq 1) 'Listenelement nicht gefunden.'
                    Assert-FieldsEqual (Convert-ListFields $list $r $columns $siteUrl) $actual[0].fields 'Listenspalten'
                    Test-ContentReferences $actual[0].fields $list.info.displayName
                    $recordRef=Get-ListRef $target $dest.id $item.id
                    Assert-Condition (!(Read-SPAccess $recordRef).unique) 'Ungeplante Einzelrechte in Liste.'
                    if($r.files.Count -or $actual[0].fields.Attachments){Test-ListAttachments $recordRef $r.files}
                }
            }
        }
        foreach($page in $source.pages){
            $saved=Get-Step "site-page/$($page.id)"
            if(!$saved){Add-Gap 'Seite' $page.name 'Seite im Archiv. Im Ziel prüfen.';continue}
            Add-Check 'Listen und Seiten' $page.name 'Seiteninhalt, Webparts, Links, Layout, Berechtigungen und Veröffentlichung' {
                $current=(Get-CheckedPage $page $target $saved).current
                if($current.publishingState.level -ne $page.publishingState.level){
                    if($page.publishingState.level -eq 'published'){Add-Gap 'Seitenfreigabe' $page.name 'Entwurf prüfen und mit Pages veröffentlichen oder Freigabefluss abschließen.'}
                    else{throw 'Prüfung: Seite wurde entgegen dem Quellstatus veröffentlicht oder verändert.'}
                }
            }
        }
    }
}
function Test-ArchiveTarget($Set){
    $drive=Invoke-Graph "/drives/$(ConvertTo-Segment $ArchiveDriveId)"
    Assert-Condition ($drive.id -ceq $ArchiveDriveId -and $drive.driveType -eq 'documentLibrary') 'Archiv muss eine SharePoint-Dokumentbibliothek sein.'
    $folder=Invoke-Graph "/drives/$(ConvertTo-Segment $ArchiveDriveId)/root?`$select=id,webUrl,sharepointIds,parentReference"
    $sid=Get-DriveSiteId $folder
    Assert-Condition ($folder.id -and $sid) 'Archivwebsite nicht feststellbar.'
    $permissions=@(Get-Collection "/drives/$(ConvertTo-Segment $ArchiveDriveId)/items/$(ConvertTo-Segment $folder.id)/permissions")
    Assert-Condition ($permissions.Count -and !@($permissions|Where-Object {$_.link -or $_.invitation}).Count) 'Verlinkter oder ungeprüfter Archiv-Stamm.'
    foreach($team in $Set.teams){
        $snap=Read-TeamData $team
        Assert-Condition ($ArchiveDriveId -cnotin @($snap.storage|ForEach-Object {$_.info.id}) -and $sid -notin @($snap.sites|ForEach-Object {$_.info.id})) 'Archiv liegt in einer Quellwebsite.'
        $state=Join-Path (Get-TeamDirectory $team.id) 'Import.jsonl'
        if(![IO.File]::Exists($state)){continue}
        foreach($line in [IO.File]::ReadLines($state)){
            $step=ConvertFrom-Json -AsHashtable -DateKind String -InputObject $line
            if($step.state -ne 'done' -or !$step.result.driveId){continue}
            Assert-Condition ($step.result.driveId -cne $ArchiveDriveId) 'Archiv gehört zu einer migrierten Schulgruppe.'
            $r=Invoke-Graph "/drives/$(ConvertTo-Segment $step.result.driveId)/root?`$select=id,webUrl,sharepointIds,parentReference"
            Assert-Condition ((Get-DriveSiteId $r) -ne $sid) 'Archiv muss auf einer separaten Website liegen.'
        }
    }
}
