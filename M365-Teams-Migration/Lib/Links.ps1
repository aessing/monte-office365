# Nur eindeutig bekannte Ziele umschreiben. Keine Anfragen an URLs aus Nachrichten.
function Initialize-Links {
    if($batch.aliases){return}
    if($null -eq $batch.aliases){
        $batch.aliases=[hashtable]::new([StringComparer]::Ordinal)
        $batch.ambiguous=[hashtable]::new([StringComparer]::Ordinal)
        $batch.sourceHosts=@{}
        $batch.documents=[hashtable]::new([StringComparer]::Ordinal)
        $batch.plannerIds=[hashtable]::new([StringComparer]::Ordinal)
    }
}
function Set-LinkAlias([string]$Identifier,[string]$Url){
    if(!$Identifier -or !$Url -or $batch.ambiguous[$Identifier]){return}
    if($batch.aliases[$Identifier] -and $batch.aliases[$Identifier] -cne $Url){
        $batch.ambiguous[$Identifier]=$true
        $batch.aliases.Remove($Identifier)
        return
    }
    $batch.aliases[$Identifier]=$Url
}
function Get-WebUri([string]$Url){
    if(!$Url -or $Url -notmatch '^https://' -or $Url -match '[\x00-\x1f\\]'){return}
    $item=$Url -as [uri]
    if($item -and $item.IsAbsoluteUri -and $item.IsDefaultPort -and !$item.UserInfo -and $item.Scheme -eq 'https'){$item}
}
function Get-LinkParameters([uri]$Address){
    $values=@{}
    foreach($part in $Address.Query.TrimStart('?').Split('&')){
        if(!$part){continue}
        $pair=$part.Split('=',2)
        $key=[uri]::UnescapeDataString($pair[0])
        if($values.ContainsKey($key)){$values['_duplicate']=$true;continue}
        $values[$key]=[uri]::UnescapeDataString(($pair[1] ?? '').Replace('+',' '))
    }
    $values
}
function Get-SPLinkKey([uri]$Address){
    if($Address.Host -notmatch '^[a-z0-9-]+\.sharepoint\.com$'){return}
    $q=Get-LinkParameters $Address
    if($q['_duplicate']){return}
    $path=$Address.AbsolutePath -replace '^/:[a-z]:/r/','/'
    if($q.sourcedoc -and $path -match '/_layouts/(15/)?doc\.aspx$'){
        $sourceGuid=$q.sourcedoc -as [guid]
        if($sourceGuid -and $sourceGuid -ne [guid]::Empty){return "doc/$($Address.Host)/$sourceGuid"}
        return
    }
    if($path -match '/Forms/AllItems\.aspx$'){
        $path=$q.id ?? $q.RootFolder
        if(!$path -or $path -notmatch '^/(sites|teams)/' -or $path -match '(^|/)\.\.?(/|$)|[\\\x00-\x1f]'){return}
        return "path/$($Address.Host)$($path.TrimEnd('/').ToLowerInvariant())"
    }
    if($path -match '^/:|/_layouts/|\.aspx$' -or $path -match '%(2f|5c)'){return}
    # Reine Ansichtsparameter dürfen entfallen. Links mit Navigationszielen
    # oder unbekannten Parametern sind kein Beleg für dieselbe Datei.
    if(@($q.Keys|Where-Object {$_ -notin 'web','d','e','csf','wdOrigin','action','cid','mobileredirect','download','wde','nav'}).Count){return}
    if($q.d -and $q.d -match '^[a-z]([0-9a-f]{32})$'){return "doc/$($Address.Host)/$([guid]$Matches[1])"}
    $clean=[uri]::UnescapeDataString($path).TrimEnd('/').ToLowerInvariant()
    if($clean){"path/$($Address.Host)$clean"}
}
function Get-TeamsLinkKey([uri]$Address){
    if($Address.Host -notin 'teams.microsoft.com','teams.cloud.microsoft'){return}
    $q=Get-LinkParameters $Address
    if($q['_duplicate'] -or ($q.tenantId -and $batch.plan.source -and $q.tenantId -ne $batch.plan.source)){return}
    if($Address.AbsolutePath -match '^/l/channel/([^/]+)(?:/[^/]*)?/?$'){return 'channel/'+[uri]::UnescapeDataString($Matches[1])}
    if($Address.AbsolutePath -match '^/l/team/[^/]+(?:/conversations)?/?$' -and ($q.groupId -as [guid])){return 'team/'+[guid]$q.groupId}
    if($Address.AbsolutePath -match '^/l/message/([^/]+)/([^/]+)/?$'){
        return 'message/'+[uri]::UnescapeDataString($Matches[1])+'/'+[uri]::UnescapeDataString($Matches[2])
    }
}
function Register-Link([string]$Old,[string]$New){
    if(!$Old){return}
    Initialize-Links
    $address=Get-WebUri $Old
    if(!$address){return}
    if($address.Host -match '^[a-z0-9-]+\.sharepoint\.com$'){$batch.sourceHosts[$address.Host]=$true}
    if(!(Get-WebUri $New)){return}
    foreach($pair in @(@{k=$Old;v=$New},@{k=[Net.WebUtility]::HtmlEncode($Old);v=[Net.WebUtility]::HtmlEncode($New)})){
        Set-LinkAlias "full/$($pair.k)" $pair.v
        if($batch.ambiguous["full/$($pair.k)"]){
            $batch.links.Remove($pair.k);$cache.links.Remove($pair.k)
        }else{$batch.links[$pair.k]=$pair.v;$cache.links[$pair.k]=$pair.v}
    }
    Set-LinkAlias (Get-SPLinkKey $address) $New
    Set-LinkAlias (Get-TeamsLinkKey $address) $New
}
function Register-Document($File,$Drive,[string]$Dest,[string]$TargetDrive,[string]$TargetId){
    if(!$Dest -or !(Get-WebUri $Dest)){return}
    Initialize-Links
    Register-Link $File.info.webUrl $Dest
    Register-Link $File.info.webDavUrl $Dest
    if($File.info.file -and $TargetDrive -and $TargetId -and !$File.archiveOnly){
        $prior=$batch.documents[$Dest]
        if($prior -and ($prior.id -cne $TargetId -or $prior.drive -cne $TargetDrive)){
            $batch.ambiguous["reference/$Dest"]=$true
        }else{
            $batch.documents[$Dest]=@{name=$File.info.name;id=$TargetId;drive=$TargetDrive;hash=$File.content.hash}
        }
    }
    $old=Get-WebUri $File.info.webUrl
    $rootAddress=Get-WebUri $Drive.root.webUrl
    if($File.path -and $rootAddress -and $rootAddress.Host -match '^[a-z0-9-]+\.sharepoint\.com$'){
        $path=[uri]::UnescapeDataString($rootAddress.AbsolutePath.TrimEnd('/'))+'/'+$File.path.TrimStart('/')
        Set-LinkAlias "path/$($rootAddress.Host)$($path.TrimEnd('/').ToLowerInvariant())" $Dest
    }
    $unique=$File.info.sharepointIds.listItemUniqueId -as [guid]
    $hostName=$old.Host ?? $rootAddress.Host
    if($unique -and $unique -ne [guid]::Empty -and $hostName -match '^[a-z0-9-]+\.sharepoint\.com$'){
        Set-LinkAlias "doc/$hostName/$unique" $Dest
    }
}
function Register-PlanLink([string]$Type,[string]$Original,[string]$Result){
    Initialize-Links
    if($Original -and $Result){Set-LinkAlias "planner/$Type/$Original" $Result}
}
function Resolve-PlanLink([uri]$Address){
    if($Address.Host -notin 'planner.cloud.microsoft','tasks.office.com','planner.microsoft.com'){return}
    # Die moderne Planner-URL ohne den alten Mandantenpfad neu aufbauen.
    $path=$Address.AbsolutePath
    if($Address.Fragment -like '#/*'){$path=$Address.Fragment.TrimStart('#')}
    if($path -notmatch '/plan/([a-z0-9_-]+)(?:/(.*))?$'){return}
    $planId=$batch.aliases["planner/plan/$($Matches[1])"]
    $rest=[string]$Matches[2]
    if(!$planId -or $planId -notmatch '^[a-z0-9_-]+$'){return}
    $suffix='/view/board'
    if($rest -match '^view/(board|grid|charts|schedule)(?:/|$)'){$suffix='/view/'+$Matches[1]}
    if($rest -match '(?:^|/)task/([a-z0-9_-]+)'){
        $newTask=$batch.aliases["planner/task/$($Matches[1])"]
        if(!$newTask -or $newTask -notmatch '^[a-z0-9_-]+$'){return}
        $suffix+='/task/'+$newTask
    }elseif($rest -and $rest -notmatch '^view/(board|grid|charts|schedule)/?$'){return}
    $parameters=Get-LinkParameters $Address
    if($parameters['_duplicate'] -or @($parameters.Keys|Where-Object {$_ -notin 'tid','tenantId'}).Count){return}
    "https://planner.cloud.microsoft/webui/plan/$planId$suffix`?tid=$($batch.plan.tenant)"
}
function Resolve-TransferUrl([string]$Value){
    $raw=[Net.WebUtility]::HtmlDecode($Value)
    if($batch.ambiguous["full/$raw"]){return $Value}
    if($batch.links.ContainsKey($raw)){$dest=$batch.links[$raw]}
    else{
        $address=Get-WebUri $raw
        if(!$address){return $Value}
        $sp=Get-SPLinkKey $address
        $teams=Get-TeamsLinkKey $address
        $dest=if($sp){$batch.aliases[$sp]}elseif($teams){$batch.aliases[$teams]}else{Resolve-PlanLink $address}
        if(!$dest -and $address.Fragment){
            $without=$raw.Substring(0,$raw.LastIndexOf('#'))
            $dest=$batch.links[$without]
        }
        if($dest -and $address.Fragment -and $address.Host -like '*.sharepoint.com' -and !$dest.Contains('#')){$dest+=$address.Fragment}
    }
    if(!$dest){return $Value}
    if($Value -cne $raw){return [Net.WebUtility]::HtmlEncode($dest)}
    $dest
}
function Convert-Links([string]$Text){
    if(!$Text -or $Text -notmatch 'https://'){return $Text}
    Initialize-Links
    if($batch.links.ContainsKey($Text) -and !$batch.ambiguous["full/$Text"]){return $batch.links[$Text]}
    [regex]::Replace($Text,'(?i)https://[^\s''"<>]+',[Text.RegularExpressions.MatchEvaluator]{
        param($link)
        $out=Resolve-TransferUrl $link.Value
        if($out -ceq $link.Value){
            $trim=$link.Value.TrimEnd([char[]]'.,;!)]')
            if($trim.Length -ne $link.Length){
                $out=(Resolve-TransferUrl $trim)+$link.Value.Substring($trim.Length)
            }
        }
        $out
    })
}
function Test-SourceReferences([string]$Text,[string]$Scope){
    if(!$Text){return}
    Initialize-Links
    foreach($match in [regex]::Matches($Text,'(?i)https://[^\s''"<>]+')){
        $address=Get-WebUri ([Net.WebUtility]::HtmlDecode($match.Value))
        if(!$address){continue}
        $unchanged=$batch.sourceHosts[$address.Host] -or $batch.ambiguous["full/$($match.Value)"]
        if($address.Host -in 'teams.microsoft.com','teams.cloud.microsoft','planner.cloud.microsoft','tasks.office.com','planner.microsoft.com'){
            $unchanged=($batch.plan.source -and $address.AbsoluteUri.Contains($batch.plan.source,[StringComparison]::OrdinalIgnoreCase)) -or ((Resolve-TransferUrl $match.Value) -cne $match.Value)
        }
        if($unchanged){
            Add-Gap 'Quellverweis' $Scope "Link zu $($address.Host) weist noch auf die Quelle oder ist mehrdeutig. Dokumentzuordnung und Freigabe prüfen."
            break
        }
    }
}
