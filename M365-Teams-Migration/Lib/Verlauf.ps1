
function Get-Posts($Channel){
    foreach($thread in $Channel.history){
        if($thread.archiveOnly){continue}
        [pscustomobject]@{entry=$thread;parent='';key="message/$($Channel.info.id)/$($thread.info.id)";time=([datetimeoffset]$thread.info.createdDateTime).ToUnixTimeMilliseconds()}
        foreach($reply in $thread.replies){
            if($reply.archiveOnly){continue}
            [pscustomobject]@{entry=$reply;parent=$thread.info.id;key="message/$($Channel.info.id)/$($thread.info.id)/$($reply.info.id)";time=([datetimeoffset]$reply.info.createdDateTime).ToUnixTimeMilliseconds()}
        }
    }
}
function Get-PostAttachment([string]$Destination){
    if(!$Destination -or !$batch.documents -or $batch.ambiguous["reference/$Destination"]){return}
    $item=$batch.documents[$Destination]
    if(!$item.id -or !$item.drive -or !$item.hash){return}
    $graph=Get-FileRoute $item.drive $item.id
    $node=Invoke-Graph "$graph`?`$select=id,eTag,webDavUrl,sharepointIds,name,webUrl"
    Assert-Condition ($node.id -ceq $item.id -and $node.name -ceq $item.name -and $node.webUrl -ceq $Destination) 'Verknüpfte Zieldatei verschoben oder umbenannt.'
    $url=Get-WebUri $node.webDavUrl
    if(!$url -or $url.Query -or $url.Fragment -or $url.Host -ne ([uri]$Destination).Host -or $url.Host -notmatch '^[a-z0-9-]+\.sharepoint\.com$' -or
        $url.Host -match '-(admin|my)\.' -or $url.AbsolutePath -notmatch '^/(teams|sites)/' -or
        [uri]::UnescapeDataString($url.Segments[-1]) -cne $node.name -or
        $node.eTag -notmatch '^\s*"?\{?([0-9a-f-]{36})\}?,\d+"?\s*$'){return}
    $id=$Matches[1] -as [guid]
    if(!$id -or $id -eq [guid]::Empty){return}
    Assert-Condition (!$node.sharepointIds.listItemUniqueId -or $id -eq $node.sharepointIds.listItemUniqueId) 'Widersprüchliche Identität einer SharePoint-Anlage.'
    @{id=$id.ToString();contentType='reference';contentUrl=$node.webDavUrl;name=$node.name}
}
function Convert-Post($Record,[long]$Time){
    $msg=$Record.entry.info
    $u=Get-TargetUser $msg.from.user.id
    $body=Select-Fields $msg.body @('contentType','content')
    $body.content=Convert-Links $body.content
    $out=Select-Fields $msg @('importance','subject','summary')
    $out.body=$body
    $out.createdDateTime=[datetimeoffset]::FromUnixTimeMilliseconds($Time).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'")
    $out.from=@{user=@{id=$u.id;displayName=$u.displayName;userIdentityType='aadUser'}}
    $mediaNumber=0
    $media=@(foreach($asset in $Record.entry.media){
        $n=[string](1+$mediaNumber++)
        if(!$asset.blob.hash -or $asset.blob.mime -notlike 'image/*'){Add-Issue 'Medien' $Record.key 'Nicht als Inlinebild importierbar. Nur Archiv.';continue}
        $escaped=[regex]::Escape($asset.id)
        $encoded=[regex]::Escape([uri]::EscapeDataString($asset.id))
        $pattern='(?i)(?:https://[^"''<>\s]+/|\.\./)hostedContents/(?:'+$escaped+'|'+$encoded+')/(?:\$|%24)value(?:\?[^"''<>\s]*)?'
        $changed=[regex]::Replace($body.content,$pattern,[Text.RegularExpressions.MatchEvaluator]{"../hostedContents/$n/`$value"})
        if($changed -ceq $body.content){Add-Issue 'Bildverweis' $Record.key 'Bildadresse konnte nicht umgeschrieben werden.';continue}
        $body.content=$changed
        @{'@microsoft.graph.temporaryId'=$n;contentType=$asset.blob.mime;contentBytes=[Convert]::ToBase64String([IO.File]::ReadAllBytes((Get-BlobPath $asset.blob.hash)))}
    })
    if($media.Count){$out.hostedContents=$media}
    $mentions=@(foreach($a in $msg.mentions){
        $m=Select-Fields $a @('id','mentionText')
        if($a.mentioned.user){
            if(Test-ChannelIdentity $a.mentioned.user $snapshot.sourceTenant){
                $person=Get-TargetUser $a.mentioned.user.id
                $m.mentioned=@{user=@{id=$person.id;displayName=$person.displayName;userIdentityType='aadUser'}}
            }
        }elseif($a.mentioned.conversation.id){
            $ref=$a.mentioned.conversation
            $newId=if($ref.id -eq $snapshot.sourceTeam -or $ref.conversationIdentityType -eq 'team'){$job.team}else{$cache.channels[$ref.id].id}
            if($newId){$m.mentioned=@{conversation=@{id=$newId;displayName=$ref.displayName;conversationIdentityType=$ref.conversationIdentityType}}}
        }elseif($a.mentioned.tag.id -and $cache.ids[$a.mentioned.tag.id]){
            $m.mentioned=@{tag=@{id=$cache.ids[$a.mentioned.tag.id];displayName=$a.mentionText}}
        }
        if($m.mentioned){$m}else{
            $body.content=$body.content -replace ('(?is)<at\s+id=["'']'+[int]$a.id+'["'']\s*>(.*?)</at>'),'$1'
            Add-Issue 'Erwähnung' $Record.key 'Nicht auflösbare Erwähnung bleibt Text.'
        }
    })
    if($mentions.Count){$out.mentions=$mentions}
    $reactions=@(foreach($react in Get-SupportedReaction $msg $snapshot.sourceTenant){
        $who=Get-TargetUser $react.user.user.id
        $rn=Select-Fields $react @('reactionType','createdDateTime')
        $rn.user=@{user=@{id=$who.id;displayName=$who.displayName;userIdentityType='aadUser'}}
        $rn
    })
    if($reactions.Count){$out.reactions=$reactions}
    if($msg.reactions.Count -gt $reactions.Count){Add-Issue 'Reaktionen' $Record.key 'Nur unterstützte Reaktionen übertragen. Übrige im Archiv.'}
    $files=[Collections.Generic.List[object]]::new()
    foreach($a in $msg.attachments){
        $title=[Net.WebUtility]::HtmlEncode([string]($a.name ?? $a.contentType))
        $link=Convert-Links $a.contentUrl
        $nativeCard=if(Test-PostCard $a){Get-PostCard $a $Record}
        if($nativeCard){
            Assert-Condition ($nativeCard.id -cnotin $files.id) 'Doppelte Karten-ID in einem Kanalbeitrag.'
            $files.Add($nativeCard)
            $rendered='<attachment id="'+$nativeCard.id+'"></attachment>'
        }elseif($a.contentType -eq 'reference' -and $link -match '^https://'){
            $native=if($link -cne $a.contentUrl){Get-PostAttachment $link}
            if($native.id){
                $rendered='<attachment id="'+$native.id+'"></attachment>'
                if($native.id -notin $files.id){$files.Add($native)}
            }else{
                $rendered='<a href="'+[Net.WebUtility]::HtmlEncode($link)+'">'+$title+'</a>'
                Add-Issue 'Anlagenlink' $Record.key 'Datei als Link. Anzeige und Zugriffsrechte der Datei prüfen.'
            }
        }else{
            $rendered="[Anlagenhinweis: $title]"
            Add-Issue 'Anlagenkarte' $Record.key 'Die Karte ist als Originaldatensatz gesichert. Zielbeitrag enthält einen Texthinweis, keine interaktive App.'
        }
        if($body.contentType -ne 'html'){$body.content=[Net.WebUtility]::HtmlEncode($body.content);$body.contentType='html'}
        $pat='(?is)<attachment\s+id=["'']'+[regex]::Escape($a.id)+'["'']\s*(?:/>|>\s*</attachment>)'
        if($body.content -match $pat){$body.content=[regex]::Replace($body.content,$pat,[Text.RegularExpressions.MatchEvaluator]{$rendered})}
        else {
            $body.content+="<br>$rendered"
        }
    }
    if($files.Count){$out.attachments=$files.ToArray()}
    $out
}
function Get-PostTextDigest($Message){
    $text=[string]$Message.body.content
    if($Message.body.contentType -eq 'html'){
        $text=$text -replace '(?i)<(?:br\b[^>]*|/(?:p|div|li|tr|td|h[1-6]))\s*>',' '
        $text=[Net.WebUtility]::HtmlDecode(($text -replace '<[^>]*>',''))
    }
    # Teams kann die HTML-Struktur und Leerzeichen beim Import vereinheitlichen.
    $text=($text -replace '[\s\u200B\uFEFF]+',' ').Trim().Normalize()
    Get-Fingerprint (ConvertTo-Data @([string]$Message.subject,$text))
}
function Import-History($Data){
    foreach($channel in $Data.channels){
        $cid=$channel.info.id
        $to=$cache.channels[$cid]
        $pathChannel=$to.route
        $order=@(Get-Posts $channel|Sort-Object time,parent,key)
        if(!$order.Count){continue}
        foreach($record in $order){
            Assert-Condition (Test-ChannelIdentity $record.entry.info.from.user $Data.sourceTenant) 'Fremder oder nicht unterstützter Absender im älteren Export. Bitte neu exportieren.'
        }
        Initialize-QuoteMap $order
        $minimum=[datetimeoffset]::FromUnixTimeMilliseconds($order[0].time-1000).UtcDateTime
        # Der frühere Beginn des Kanals ist dem künstlichen Zeitpuffer vorzuziehen.
        if($channel.info.createdDateTime){
            $origin=([datetimeoffset]$channel.info.createdDateTime).UtcDateTime
            if($origin -lt [datetimeoffset]::FromUnixTimeMilliseconds($order[0].time).UtcDateTime){$minimum=$origin}
        }
        $current=Invoke-Graph $pathChannel
        if(!(Get-Step "start/$cid")){
            Assert-Condition ($current.migrationMode -ne 'inProgress') 'Kanal ist bereits im Migrationsmodus.'
            if($current.createdDateTime -and $minimum -ge ([datetimeoffset]$current.createdDateTime).UtcDateTime){$minimum=([datetimeoffset]$current.createdDateTime).UtcDateTime.AddSeconds(-1)}
            $null=Invoke-Step "start/$cid" {Invoke-Graph "$pathChannel/startMigration" POST @{conversationCreationDateTime=$minimum.ToString('o')}}
        }
        if(!(Get-Step "finish/$cid")){
            $null=Wait-Graph {(Invoke-Graph $pathChannel).migrationMode -eq 'inProgress'} 'Beginn des Migrationsmodus'
            $last=0L
            $postIndex=0
            foreach($record in $order){
                Show-Activity 'Nachrichten im aktuellen Kanal' (++$postIndex) $order.Count
                $stamp=[math]::Max([long]$record.time,[long]($last+1))
                if($stamp -ne $record.time){Add-Issue 'Zeitkollision' $record.key "Verschiebung um $($stamp-$record.time) ms."}
                $last=$stamp
                $uri="$pathChannel/messages"
                if($record.parent){
                    $parent=Get-Step "message/$cid/$($record.parent)"
                    Assert-Condition $parent.id 'Antwort ohne Zielbeitrag.'
                    $uri+="/$(ConvertTo-Segment $parent.id)/replies"
                }
                if(!(Get-Step $record.key)){$payload=Convert-Post $record $stamp}
                $new=Invoke-Step $record.key {
                    Start-Sleep -Milliseconds 210
                    $textDigest=Get-PostTextDigest $payload
                    $reply=Invoke-Graph $uri POST $payload
                    Assert-Condition $reply.id 'Importierte Nachricht ohne ID.'
                    $reply['textDigest']=$textDigest
                    $reply['meta']=Get-PostRelations $payload
                    $reply
                }
                Register-Link $record.entry.info.webUrl $new.webUrl
            }
            $null=Invoke-Step "finish/$cid" {Invoke-Graph "$pathChannel/completeMigration" POST}
        }
        $null=Wait-Graph {(Invoke-Graph $pathChannel).migrationMode -eq 'completed'} 'Ende des Migrationsmodus'
    }
}
function Get-PageCount($Tree){
    $n=0
    foreach($section in $Tree.sections){$n+=$section.pages.Count}
    foreach($g in $Tree.groups){$n+=Get-PageCount $g.tree}
    $n
}
function New-NotePage($Page,[string]$Uri){
    $html=[IO.File]::ReadAllText((Get-BlobPath $Page.html.hash))
    $multipart=[Net.Http.MultipartFormDataContent]::new()
    $i=0
    try {
        $parts=@(foreach($asset in $Page.assets){
            if(!$asset.content.hash){continue}
            $part='part'+(++$i)
            $html=$html.Replace($asset.url,"name:$part").Replace([Net.WebUtility]::HtmlEncode($asset.url),"name:$part")
            @{name=$part;content=$asset.content}
        })
        $html=Convert-Links $html
        $html=$html -replace '(?i)\s+data-id="[^"]+"',''
        Assert-Condition ($html -notmatch '(?i)(?:src|data|data-fullres-src)\s*=\s*[''"](?:https?:)?//') 'Externe OneNote-Ressource. Kein automatischer Abruf.'
        $multipart.Add([Net.Http.StringContent]::new($html,$utf8,'text/html'),'Presentation')
        foreach($part in $parts){
            $blob=[Net.Http.StreamContent]::new([IO.File]::OpenRead((Get-BlobPath $part.content.hash)))
            $blob.Headers.ContentType=[Net.Http.Headers.MediaTypeHeaderValue]::Parse(($part.content.mime ?? 'application/octet-stream'))
            $multipart.Add($blob,$part.name)
        }
        $new=Invoke-Graph $Uri POST $multipart
        Assert-Condition $new.id 'Neue OneNote-Seite ohne ID.'
        @{id=$new.id;webUrl=$new.links.oneNoteWebUrl.href;name=$new.title}
    }finally{$multipart.Dispose()}
}
function Import-NoteTree($Tree,[string]$Prefix,[string]$Node,[string]$Key,$Book,[string]$NotebookId,[string[]]$Names=@()){
    foreach($section in $Tree.sections){
        $sectionKey="$Key/section/$($section.info.id)"
        if($batch.plan.options.effective -and !$section.access.effective){
            Add-Gap 'Notizrechte' $sectionKey 'Ohne bestätigte Abschnittsrechte werden keine Seiten übertragen.'
            continue
        }
        $dest=Invoke-Step $sectionKey {Invoke-Graph "$Node/sections" POST @{displayName=$section.info.displayName}}
        Test-SectionAccess $snapshot $Book $section $dest.id $NotebookId (@($Names)+@($section.info.displayName))
        $pageUri="$Prefix/sections/$(ConvertTo-Segment $dest.id)/pages"
        foreach($page in $section.pages|Sort-Object {$_.info.order}){
            $pageResult=Invoke-Step "$sectionKey/page/$($page.info.id)" {New-NotePage $page $pageUri}
            Register-Link $page.info.links.oneNoteWebUrl.href $pageResult.webUrl
        }
        $null=Wait-Graph {@(Get-Collection $pageUri).Count -eq $section.pages.Count} 'OneNote-Seitenzahl'
    }
    foreach($group in $Tree.groups){
        $groupKey="$Key/group/$($group.info.id)"
        $dest=Invoke-Step $groupKey {Invoke-Graph "$Node/sectionGroups" POST @{displayName=$group.info.displayName}}
        Import-NoteTree $group.tree $Prefix "$Prefix/sectionGroups/$(ConvertTo-Segment $dest.id)" $groupKey $Book $NotebookId (@($Names)+@($group.info.displayName))
    }
}
