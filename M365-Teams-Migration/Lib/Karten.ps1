# Nur fest umrissene, passive Karten. Keine fremden Aktions-URLs, Skripte oder
# App-Aufrufe. Bei Zitaten muss der Beitrag im selben Kanal nachgewiesen sein.
function Test-PostCard($Attachment){
    $Attachment.contentType -in 'application/vnd.microsoft.card.announcement','application/vnd.microsoft.card.codesnippet','messageReference'
}
function Get-CardData($Attachment){
    if(!(Test-PostCard $Attachment) -or $Attachment.content -isnot [string] -or !$Attachment.content){return}
    try{$data=ConvertFrom-Json -AsHashtable -NoEnumerate -DateKind String -Depth 40 -InputObject $Attachment.content -ErrorAction Stop}
    catch{return}
    if($data -is [Collections.IDictionary] -and $data.psbase.Count){$data}
}
function Initialize-QuoteMap($Posts){
    $cache.quoteMap=[hashtable]::new([StringComparer]::Ordinal)
    foreach($post in $Posts){
        $id=[string]$post.entry.info.id
        if($cache.quoteMap.ContainsKey($id)){$cache.quoteMap[$id]=$null}
        else{$cache.quoteMap[$id]=$post}
    }
}
function Get-PostCard($Attachment,$Post){
    $card=Get-CardData $Attachment
    if(!$card -or $Attachment.id -notmatch '^[A-Za-z0-9._-]{1,128}$' -or $Attachment.contentUrl -or $Attachment.thumbnailUrl -or $Attachment.teamsAppId){return}
    if($Attachment.contentType -eq 'messageReference'){
        $origin=$cache.quoteMap[$Attachment.id]
        $source=$origin.entry.info
        if(!$origin -or $origin.key -ceq $Post.key -or $origin.time -gt $Post.time -or
            $source.id -cne $card.messageId -or $source.from.user.id -ne $card.messageSender.user.id -or
            !(Test-ChannelIdentity $card.messageSender.user $snapshot.sourceTenant) -or
            !$card.messagePreview -or $card.messagePreview -isnot [string] -or
            @($card.psbase.Keys|Where-Object {$_ -notin 'messageId','messagePreview','messageSender'}).Count){return}
        $original=Get-Step $origin.key
        if(!$original.id -or $original.id -notmatch '^[a-zA-Z0-9._-]{1,128}$'){return}
        $quoteAuthor=Get-TargetUser $source.from.user.id
        $reference=@{messageId=$original.id;messagePreview=Convert-Links $card.messagePreview
            messageSender=@{user=@{id=$quoteAuthor.id;displayName=$quoteAuthor.displayName;userIdentityType='aadUser'}}}
        return @{id=$original.id;contentType='messageReference';content=ConvertTo-Data $reference}
    }
    # Der Kartentext wird nie als PowerShell oder HTML ausgeführt. Nur vollständig
    # eingebettete Nutzdaten ohne externe Ressourcen oder Schaltflächen weitergeben.
    $serialized=ConvertTo-Data $card
    if($serialized -match '(?i)(["''](?:actions?|selectAction|tap|buttons?|[a-z]*url|[a-z]*uri|tenantId|appId|userId|conversationId|token)["'']\s*:|(?:https?|javascript|data|msteams):|hostedContents/|Action\.|<\s*(?:script|iframe|object|form)\b)'){return}
    $copy=Select-Fields $Attachment @('id','name','contentType')
    $copy.content=$serialized
    $copy
}
function Get-CardSignature($Attachment){
    $content=Get-CardData $Attachment
    Assert-Condition $content 'Ungültige Karteninhalte oder unlesbares Zitat.'
    Get-RecordHash @{id=$Attachment.id;kind=$Attachment.contentType;name=[string]$Attachment.name;data=$content}
}
function Test-ReturnedCard($Post,$Source,$Returned){
    $wanted=Get-PostCard $Source $Post
    if(!$wanted){
        Add-Gap 'Anlagenkarte' $Post.key 'Kein eindeutig rekonstruierbarer statischer Inhalt oder Kanalbezug. Original im Archiv prüfen.'
        return
    }
    $matchesCard=@($Returned.attachments|Where-Object {$_.id -ceq $wanted.id -and $_.contentType -ceq $wanted.contentType})
    Assert-Condition ($matchesCard.Count -eq 1 -and !$matchesCard[0].contentUrl -and !$matchesCard[0].thumbnailUrl -and
        (Get-CardSignature $matchesCard[0]) -ceq (Get-CardSignature $wanted)) 'Ankündigung, Codeausschnitt oder Zitat im Ziel fehlt oder ist verändert.'
    Assert-Condition ($Returned.body.content -match ('<attachment\s+id=["'']'+[regex]::Escape($wanted.id)+'["'']')) 'Karte ohne Verweis im Nachrichtentext.'
}
