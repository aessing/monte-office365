
# Struktur des Exports. Alle Binärdaten erhalten inhaltsbasierte Dateinamen.
function Get-BlobPath([string]$Hash) {
    Assert-Condition ($Hash -cmatch '^[0-9A-F]{64}$') 'Ungültige Referenz im Dateispeicher.'
    Join-Path $root "Daten/$Hash.bin"
}
function Save-Blob([string]$Route,[long]$Length=-1,[hashtable]$Headers=@{}) {
    $tmp=Join-Path $root ('Daten/'+[guid]::NewGuid().ToString('N')+'.part')
    try{
        $mime=Invoke-Graph $Route -OutFile $tmp -Headers $Headers
        $bytes=([IO.FileInfo]$tmp).Length
        Assert-Condition ($Length -lt 0 -or $bytes -eq $Length) 'Dateigröße stimmt nicht mit Metadaten überein.'
        $digest=Get-Digest $tmp
        $file=Get-BlobPath $digest
        if(![IO.File]::Exists($file)){[IO.File]::Move($tmp,$file)}
        $cache.blobs[$digest]=$bytes
        @{hash=$digest;size=$bytes;mime=$mime}
    } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Add-Person([string]$Id,[string]$Name,[string]$Mail,[string]$Usage){
    if(!$Id -or $Id -eq "$empty"){return}
    if(!$cache.persons.ContainsKey($Id)){
        $cache.persons[$Id]=[ordered]@{id=$Id;name=$Name;upn=$Mail;usage=@()}
    }
    $entry=$cache.persons[$Id]
    if(!$entry.name){$entry.name=$Name}
    if(!$entry.upn){$entry.upn=$Mail}
    if($Usage -notin $entry.usage){$entry.usage+=@($Usage)}
}
function Add-Participants($Members,[string]$Usage) {
    foreach($m in $Members){
        if(!$m.userId){Add-Issue 'Identität' $Usage 'Mitglied ohne Benutzer-ID.' Fehler; continue}
        Add-Person $m.userId $m.displayName $m.email $Usage
    }
}
function Get-RosterKey($Members) {
    (@(foreach($m in $Members){"$($m.userId):$(Get-Role $m)"})|Sort-Object) -join '|'
}
# Die API erlaubt keine föderierten Beiträge. Auch bei einer zufällig passenden
# ID in der Zuordnung bleiben fremde oder nicht zuordenbare Personen im Archiv.
function Test-ChannelIdentity($Identity,[string]$ExpectedTenant){
    if(!($Identity.id -as [guid]) -or $Identity.id -eq "$([guid]::Empty)"){return $false}
    if($Identity.userIdentityType -and $Identity.userIdentityType -notin 'aadUser','onPremiseAadUser'){return $false}
    return (!$Identity.tenantId -or ($ExpectedTenant -and $Identity.tenantId -eq $ExpectedTenant))
}
function Get-SupportedReaction($Message,[string]$ExpectedTenant){
    $count=0
    foreach($r in $Message.reactions){
        if($count -ge 250){break}
        if(Test-ChannelIdentity $r.user.user $ExpectedTenant){
            $r
            $count++
        }
    }
}
function Get-MessageEntry($Message,[string]$Route,[switch]$ParentArchived) {
    $u=$Message.from.user
    $obj=[ordered]@{info=$Message;media=@();replies=@()}
    if($Message.deletedDateTime -or $Message.messageType -ne 'message' -or !$u.id){
        Add-Issue 'Kanalverlauf' $Message.id 'Gelöschter Beitrag, Dienstereignis oder fehlende Benutzeridentität. Nur Archiv.'
        $obj.archiveOnly=$true
    }elseif(!(Test-ChannelIdentity $u $TenantId)){
        Add-Issue 'Kanalverlauf' $Message.id 'Föderierte, fremde oder nicht unterstützte Absenderidentität. Keine Zuordnung zu einem Zielkonto. Nur Archiv.'
        $obj.archiveOnly=$true
    }elseif($ParentArchived){$obj.archiveOnly=$true}
    if(!$obj.archiveOnly){
        Add-Person $u.id $u.displayName '' 'Beitrag'
        $eligible=@(Get-SupportedReaction $Message $TenantId)
        if($eligible.Count -lt $Message.reactions.Count){
            Add-Issue 'Reaktionen' $Message.id 'Reaktionen ohne lokale Identität oder über dem Limit von 250 bleiben im Archiv.'
        }
        foreach($r in $eligible){Add-Person $r.user.user.id $r.user.user.displayName '' 'Reaktion'}
        foreach($mention in $Message.mentions){
            if(!$mention.mentioned.user){continue}
            if(Test-ChannelIdentity $mention.mentioned.user $TenantId){
                Add-Person $mention.mentioned.user.id $mention.mentioned.user.displayName '' 'Erwähnung'
            }else{
                Add-Issue 'Erwähnung' $Message.id 'Erwähnung ohne lokale Identität bleibt Text. Original im Archiv.'
            }
        }
    }
    if($Message.attachments){
        $cards=@($Message.attachments|Where-Object {($_.contentType -ne 'reference' -or !$_.contentUrl) -and !(Test-PostCard $_)})
        if($cards.Count){Add-Issue 'Anlagen' $Message.id 'Karten und andere App-Anlagen werden als Verweis oder Texthinweis gesichert. Original in der App prüfen.'}
        else{Add-Issue 'Anlagenprüfung' $Message.id 'Verify prüft die unterstützten Dateiverweise, Ankündigungen, Codeausschnitte und Zitate.' Info}
    }
    if($Message.body.content -match 'hostedContents|<img\b|<code\b' -or $Message.attachments){
        $obj.media=@(Get-Optional 'Eingebettete Inhalte' $Message.id {
            foreach($part in Get-Collection "$Route/hostedContents"){
                $blob=Save-Blob "$Route/hostedContents/$(ConvertTo-Segment $part.id)/`$value"
                @{id=$part.id;blob=$blob}
            }
        })
    }
    $obj
}
function Get-ChannelHistory([string]$Route){
    foreach($msg in Get-Collection "$Route/messages?`$top=50"){
        $uri="$Route/messages/$(ConvertTo-Segment $msg.id)"
        $obj=Get-MessageEntry $msg $uri
        $obj.replies=@(Get-Optional 'Antworten' $msg.id {
            foreach($reply in Get-Collection "$uri/replies?`$top=50"){
                Get-MessageEntry $reply "$uri/replies/$(ConvertTo-Segment $reply.id)" -ParentArchived:([bool]$obj.archiveOnly)
            }
        })
        if($obj.archiveOnly -and $obj.replies.Count){Add-Issue 'Kanalverlauf' $msg.id 'Antworten ohne importierbaren Stammbeitrag bleiben im Archiv.'}
        $obj
    }
}
function Get-SourceChannels($Data) {
    $teamRoute="/teams/$TeamId"
    $hosted=@(Get-Collection "$teamRoute/channels")
    $all=@(Get-Collection "$teamRoute/allChannels")
    $hostedIds=@($hosted|ForEach-Object {$_.id})
    $Data.incoming=@($all|Where-Object {$_.id -notin $hostedIds})
    foreach($incoming in $Data.incoming){Add-Issue 'Eingehende Freigabe' $incoming.id "Kanal »$($incoming.displayName)« über das Hostteam erneut freigeben. Inhalte gehören dem Host."}
    Assert-Condition ($Data.primaryId -in $hostedIds) 'Hauptkanal fehlt in Kanalliste.'
    $chIndex=0
    foreach($channel in $hosted){
        $route="$teamRoute/channels/$(ConvertTo-Segment $channel.id)"
        $id=$channel.id
        Show-Activity 'Kanalverlauf' (++$chIndex) $hosted.Count -Now
        $record=[ordered]@{info=$channel;members=@();files=$null;history=@();tabs=@();sharedWith=@();allMembers=@()}
        if($channel.membershipType -in 'private','shared'){
            $record.members=@(Get-Optional 'Kanalrechte' $id {Get-Collection "$route/members"})
            Add-Participants $record.members $channel.membershipType
            if($channel.membershipType -eq 'shared'){
                $record.sharedWith=@(Get-Optional 'Freigaben' $id {Get-Collection "$route/sharedWithTeams"})
                $record.allMembers=@(Get-Optional 'Indirekte Mitglieder' $id {Get-Collection "$route/allMembers"})
                $null=Get-Optional 'Partnerzugriffe' $id {Add-ShareSnapshot $record $route "$TeamId"}
                if(@($record.sharedWith|Where-Object {!$_.isHostTeam -and $_.id -ne "$TeamId"}).Count){
                    Add-Issue 'Geteilter Kanal' $id 'Nur direkt zugeordnete Mitglieder. Teamübergreifende Freigaben separat erneuern.'
                }
            }
        }elseif($channel.membershipType -eq 'standard'){$record.members=$Data.members}
        else {Add-Issue 'Kanaltyp' $id 'Unbekannter Kanaltyp.' Fehler}
        $record.files=Get-Optional 'Kanalordner' $id {Invoke-Graph "$route/filesFolder"}
        if($record.files){$record.files.Remove('@microsoft.graph.downloadUrl')}
        $record.tabs=@(Get-Optional 'Registerkarten' $id {Get-Collection "$route/tabs?`$expand=teamsApp"})
        $record.history=@(Get-Optional 'Kanalbeiträge' $id {Get-ChannelHistory $route})
        $record
    }
}
function Get-DriveRecords([string]$Drive,[string]$Item,[string]$ParentPath,[string]$Channel,$Roots,[int]$Depth=0) {
    Assert-Condition ($Depth -lt 260) 'Verzeichnistiefe überschritten.'
    $parent="/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $Item)"
    $fields='id,name,size,description,webUrl,webDavUrl,eTag,cTag,createdDateTime,lastModifiedDateTime,createdBy,lastModifiedBy,parentReference,file,folder,fileSystemInfo,package,remoteItem,deleted,sharepointIds,publication'
    foreach($node in Get-Collection "$parent/children?`$select=$fields"){
        $node.Remove('@microsoft.graph.downloadUrl')
        $uri="/drives/$(ConvertTo-Segment $Drive)/items/$(ConvertTo-Segment $node.id)"
        $pathName="$ParentPath/$($node.name)"
        $isRoot=$Roots.ContainsKey($node.id)
        $cid=if($isRoot){$Roots[$node.id]}else{$Channel}
        $rec=[ordered]@{info=$node;parent=$Item;channel=$cid;isChannelRoot=$isRoot;path=$pathName;content=$null;versions=@();permissions=@()}
        $rec.permissions=@(Get-Optional 'Dateirechte' $pathName {Get-Collection "$uri/permissions"})
        if($node.remoteItem -or $node.package -or $node.deleted){
            Add-Issue 'Sonderobjekt' $pathName 'Verknüpfung, Paket oder gelöschtes Objekt. Metadaten gesichert, OneNote hat eigenen Export.'
            $rec.archiveOnly=$true
        }elseif($node.file){
            $rec.content=Get-Optional 'Datei' $pathName {Save-Blob "$uri/content" $node.size}
            if(!$SkipVersions){
                $rec.versions=@(Get-Optional 'Versionen' $pathName {
                    $firstVersion=$true
                    foreach($version in Get-Collection "$uri/versions"){
                        $version.Remove('@microsoft.graph.downloadUrl')
                        $editor=$version.lastModifiedBy.user
                        if($SharePoint -and ($editor.id -as [guid])){Add-Person $editor.id $editor.displayName $editor.email 'Versionsbearbeitung'}
                        $old=Get-Optional 'Versionsinhalt' "$pathName $($version.id)" {
                            try{Save-Blob "$uri/versions/$(ConvertTo-Segment $version.id)/content" ($version.size ?? -1)}
                            catch{
                                if($firstVersion -and $_.Exception.Data['Status'] -in 400,404 -and $rec.content -and $version.size -eq $node.size -and $version.lastModifiedDateTime -and $node.lastModifiedDateTime -and ([datetimeoffset]$version.lastModifiedDateTime) -eq ([datetimeoffset]$node.lastModifiedDateTime)){
                                    $rec.content
                                }else{throw}
                            }
                        }
                        $firstVersion=$false
                        @{info=$version;content=$old}
                    }
                })
            }
            $after=Get-Optional 'Dateistand' $pathName {Invoke-Graph "$uri`?`$select=id,eTag,size"}
            if($after.eTag -cne $node.eTag){Add-Issue 'Dateistand' $pathName 'Datei hat sich während des Exports geändert.' Fehler}
        }elseif(!$node.folder){Add-Issue 'Dateityp' $pathName 'Unbekannter Dateityp.' Fehler}
        if(!$cid -and !$ParentPath){Add-Issue 'Weitere Dateien' $pathName 'Außerhalb der Kanalordner. Website und ggf. Sonderrechte prüfen.' Info}
        $cache.byFile["$Drive/$($node.id)"]=$rec
        $rec
        if($node.folder -and !$rec.archiveOnly){
            Get-Optional 'Unterordner' $pathName {Get-DriveRecords $Drive $node.id $pathName $cid $Roots ($Depth+1)}
        }
    }
}
function Get-Storage($Data) {
    $drives=@{}
    foreach($d in Get-Collection "/groups/$TeamId/drives"){$drives[$d.id]=$d}
    foreach($ch in $Data.channels){
        $did=$ch.files.parentReference.driveId
        if(!$did){Add-Issue 'Dateien' $ch.info.id 'Kanal ohne Laufwerkskennung.' Fehler;continue}
        if(!$drives.ContainsKey($did)){$drives[$did]=Invoke-Graph "/drives/$(ConvertTo-Segment $did)"}
    }
    $sites=@{}
    $main=Get-Optional 'SharePoint' "$TeamId" {Invoke-Graph "/groups/$TeamId/sites/root"}
    if($main.id){$sites[$main.id]=$main;$Data.mainSiteId=$main.id}
    foreach($d in @($drives.Values)){
        $r=Get-Optional 'Bibliothek' $d.id {Invoke-Graph "/drives/$(ConvertTo-Segment $d.id)/root?`$select=id,name,webUrl,parentReference,sharepointIds"}
        if(!$r){continue}
        $sid=$r.parentReference.siteId
        if($r.sharepointIds.siteId -and $r.sharepointIds.webId){
            $sid="$(([uri]$r.webUrl).Host),$($r.sharepointIds.siteId),$($r.sharepointIds.webId)"
        }
        if($sid -and !$sites.ContainsKey($sid)){
            $site=Get-Optional 'Kanalwebsite' $sid {Invoke-Graph "/sites/$(ConvertTo-Segment $sid)"}
            if($site.id){
                $sites[$site.id]=$site
                foreach($lib in Get-Optional 'Bibliotheken' $sid {Get-Collection "/sites/$(ConvertTo-Segment $site.id)/drives"}){$drives[$lib.id]=$lib}
            }
        }
        $d['exportRoot']=$r
        $d['sourceSiteId']=$sid
    }
    $Data.sites=@(foreach($site in $sites.Values){
        if($SharePoint){$null=Register-SPSite $site}
        $sitePath="/sites/$(ConvertTo-Segment $site.id)"
        $allLists=@(Get-Optional 'Listen' $site.id {Get-Collection "$sitePath/lists"})
        $lists=@(Get-Optional 'Listen' $site.id {
            foreach($list in $allLists){
                if($list.list.template -eq 'documentLibrary'){continue}
                $url="$sitePath/lists/$(ConvertTo-Segment $list.id)"
                Get-Optional 'Listenelemente' $list.id {Get-ListData $site $list $url}
            }
        })
        $pages=@(Get-Optional 'SharePoint-Seiten' $site.id {
            foreach($pg in Get-Collection "$sitePath/pages/microsoft.graph.sitePage"){
                Get-Optional 'Seiteninhalt' $pg.id {
                    $page=Invoke-Graph "$sitePath/pages/$(ConvertTo-Segment $pg.id)/microsoft.graph.sitePage?`$expand=canvasLayout"
                    Get-SitePageData $site $page $allLists
                }
            }
        })
        $webAccess=@(if($SharePoint){Get-Optional 'Websiteberechtigungen' $site.id {Get-SPWebAudience $site -Source}})
        @{info=$site;lists=$lists;pages=$pages;webAccess=$webAccess}
    })
    $libIndex=0
    foreach($d in $drives.Values){
        $did=$d.id
        $r=$d.exportRoot ?? (Get-Optional 'Bibliothek' $did {Invoke-Graph "/drives/$(ConvertTo-Segment $did)/root?`$select=id,name,webUrl,parentReference,sharepointIds"})
        if(!$r){continue}
        $roots=@{}
        foreach($c in $Data.channels){
            if($c.files.parentReference.driveId -ceq $did){
                Assert-Condition (!$roots.ContainsKey($c.files.id)) 'Mehrere Kanäle verweisen auf denselben Dateiordner.'
                $roots[$c.files.id]=$c.info.id
            }
        }
        $label=$d.webUrl ?? $d.name
        Show-Activity 'Dokumentbibliotheken' (++$libIndex) $drives.Count -Now
        $entries=@(Get-Optional 'Dokumentbibliothek' $did {Get-DriveRecords $did $r.id '' $roots[$r.id] $roots})
        @{info=$d;root=$r;siteId=($d.sourceSiteId ?? (Get-DriveSiteId $r));label=$label;entries=$entries;rootChannel=$roots[$r.id]}
    }
}
