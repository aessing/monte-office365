# Die Website stammt immer aus einer Graph-Abfrage in der aktuellen Sitzung.
# Keine Anmeldedaten an gespeicherte Links, Seiteninhalte oder Umleitungen senden.
function Register-SPSite($Site) {
    $url=[uri]$Site.webUrl
    Assert-Condition ($url.IsAbsoluteUri -and $url.Scheme -eq 'https' -and $url.IsDefaultPort -and !$url.UserInfo -and !$url.Query -and !$url.Fragment -and
        $url.Host -match '^[a-z0-9-]+\.sharepoint\.com$' -and $url.Host -notmatch '-(my|admin)\.' -and
        ($url.AbsolutePath -match '^/(teams|sites)/[^/]+(/[^/]+)*/?$') -and $Site.id.Split(',')[0] -eq $url.Host) 'Keine unterstützte SharePoint-Teamwebsite.'
    $siteUrl=$url.AbsoluteUri.TrimEnd('/')
    $cache.spoRoots[$siteUrl]=$Site.id
    $siteUrl
}
function Invoke-SP {
    param([string]$SiteUrl,[string]$Route,[string]$Method='GET',$Body,[string]$OutFile)
    Assert-Condition ($cache.spoRoots[$SiteUrl] -and !$PromptForSecret -and $session.app) 'SharePoint-Website oder Zertifikatsanmeldung fehlt.'
    $migration=$Route -in '/site/ProvisionMigrationContainers','/site/CreateMigrationJobEncrypted' -or
        $Route -match "^/site/GetMigrationJobProgress\(jobId='[0-9a-f-]{36}',nextToken=[0-9]+\)$"
    if($migration){
        Assert-Condition ($batch.plan.options.nativeVersions -and $Mode -in 'Import','Delta' -and $Apply -and $ConfirmFileAccess -and
            (($Method -eq 'GET') -eq ($Route -like '/site/GetMigrationJobProgress*'))) 'Unzulässiger Migrationsaufruf.'
    }
    Assert-Condition (($migration -or $Route -match '^/web(?:[/?]|$)') -and $Route -notmatch '(\.\.|%2e%2e|\\|[\r\n#])') 'Unerwartete SharePoint-Route.'
    if($Method -ne 'GET'){
        $repair=$Mode -eq 'Repair' -and $ConfirmRepair -and $batch.repairId -and $Route -match '/(ensureuser|ValidateUpdateListItem)$'
        Assert-Condition ($Apply -and ($Mode -in 'Import','Delta' -or $repair) -and $batch.plan.options.sharePoint -and $session.tenant -eq $batch.plan.tenant -and $Method -eq 'POST') 'SharePoint-Schreibzugriff gesperrt.'
        if($Route -match '^/web/(sitegroups|roleassignments/)'){
            Assert-Condition ($batch.plan.options.siteAccess -and $ConfirmFileAccess -and (Get-Step 'new-team')) 'Keine Freigabe zur Anlage von Gruppen oder Websiterollen.'
        }
        Assert-Condition ($migration -or $Route -match '/(ensureuser|sitegroups|sitegroups\(\d+\)/users|breakroleinheritance\([^)]*\)|roleassignments/addroleassignment\([^)]*\)|ValidateUpdateListItem|AttachmentFiles/add\(.+\))$') 'SharePoint-Aktion nicht zugelassen.'
    }
    $uri=[uri]"$SiteUrl/_api$Route"
    $expectedRoot=if($migration){"$SiteUrl/_api/site/"}else{"$SiteUrl/_api/web"}
    Assert-Condition ($uri.AbsoluteUri.StartsWith($expectedRoot,[StringComparison]::Ordinal)) 'SharePoint-Routenwechsel.'
    $scope="https://$($uri.Host)/.default"
    for($i=0;;$i++){
        try{$token=Get-AppToken $scope}
        catch{throw 'Anmeldung: SharePoint-Zertifikat und SharePoint-API-Berechtigung überprüfen.'}
        $req=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($Method),$uri)
        $res=$null
        try{
            $ui.calls++
            $null=$req.Headers.TryAddWithoutValidation('User-Agent','NONISV|School|TeamsUmzug/3.0')
            $req.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$token)
            $null=$req.Headers.TryAddWithoutValidation('Accept','application/json;odata=nometadata')
            if($Body -is [byte[]]){$req.Content=[Net.Http.ByteArrayContent]::new($Body)}
            elseif($null -ne $Body){
                $req.Content=[Net.Http.StringContent]::new((ConvertTo-Data $Body),$utf8,'application/json')
                $req.Content.Headers.ContentType=[Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/json;odata=nometadata')
            }
            try{$res=$session.transport.SendAsync($req,[Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()}
            catch{throw 'Prüfung: SharePoint-Transport unterbrochen. Bei einem Schreibzugriff den Zielzustand prüfen.'}
            $status=[int]$res.StatusCode
            if($res.IsSuccessStatusCode){
                if($OutFile){
                    $stream=[IO.File]::Open($OutFile,'Create','Write','None')
                    try{$res.Content.CopyToAsync($stream).GetAwaiter().GetResult()|Out-Null}finally{$stream.Dispose()}
                    return
                }
                $raw=$res.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                if($raw){return ConvertFrom-Json -AsHashtable -DateKind String -InputObject $raw -NoEnumerate}
                return
            }
            if($i -lt 6 -and ($status -eq 429 -or ($Method -eq 'GET' -and $status -in 408,500,502,503,504 -and !($migration -and $status -eq 500)))){
                Start-Sleep -Seconds ([math]::Max([double]$res.Headers.RetryAfter.Delta.TotalSeconds,[math]::Pow(2,$i+1)))
                continue
            }
            $ex=[Exception]::new("Prüfung: SharePoint HTTP $status ($Method).")
            $ex.Data['Status']=$status
            throw $ex
        }finally{if($res){$res.Dispose()};$req.Dispose()}
    }
}
function Get-SPRows($SiteUrl,$Route){
    $visited=@{}
    while($Route){
        Assert-Condition (!$visited[$Route]) 'Zyklischer SharePoint-Verweis.'
        $visited[$Route]=$true
        $response=Invoke-SP $SiteUrl $Route
        Assert-Condition ($response.value -is [array]) 'SharePoint-Sammlung fehlt.'
        foreach($row in $response.value){$row}
        $next=$response.'odata.nextLink' ?? $response.'@odata.nextLink'
        if(!$next){break}
        Assert-Condition ($next.StartsWith("$SiteUrl/_api/web",[StringComparison]::Ordinal)) 'Unerwarteter SharePoint-Seitenwechsel.'
        $Route=$next.Substring("$SiteUrl/_api".Length)
    }
}
function Get-DriveSiteId($Node){
    $sp=$Node.sharepointIds
    if($sp.siteId -and $sp.webId){
        $web=([uri]($sp.siteUrl ?? $Node.webUrl)).Host
        return "$web,$($sp.siteId),$($sp.webId)"
    }
    $Node.parentReference.siteId
}
function Get-DriveSite([string]$DriveId){
    $ref=$cache.destDrives[$DriveId]
    if(!$ref){
        $folder=Invoke-Graph "/drives/$(ConvertTo-Segment $DriveId)/root?`$select=id,webUrl,sharepointIds,parentReference"
        $sid=Get-DriveSiteId $folder
        Assert-Condition $sid 'Zielwebsite des Kanals nicht feststellbar.'
        $ref=Invoke-Graph "/sites/$(ConvertTo-Segment $sid)"
        Assert-Condition ($ref.id -eq $sid) 'Website und Dokumentbibliothek passen nicht zusammen.'
        $cache.destDrives[$DriveId]=$ref
    }
    $ref
}
function Connect-SiteMapping($Data){
    $main=Invoke-Graph "/groups/$($job.team)/sites/root"
    Assert-Condition ($Data.mainSiteId -and $main.id) 'Hauptwebsite fehlt.'
    $cache.siteMap[$Data.mainSiteId]=$main
    foreach($d in $Data.storage){
        $s=$d.siteId
        $c=@($Data.channels|Where-Object {$_.files.parentReference.driveId -ceq $d.info.id})
        if(!$c.Count -or !$s){continue}
        foreach($sourceChannel in $c){
            $destDrive=$cache.channels[$sourceChannel.info.id].folder.parentReference.driveId
            $destSite=Get-DriveSite $destDrive
            if($cache.siteMap[$s]){Assert-Condition ($cache.siteMap[$s].id -eq $destSite.id) 'Eine Quelle verweist auf unterschiedliche Zielwebsites.'}
            if($sourceChannel.info.membershipType -ne 'standard'){
                Assert-Condition ($destSite.id -ne $main.id -and $s -ne $Data.mainSiteId) 'Separater Kanal verweist auf Hauptwebsite.'
            }
            $cache.siteMap[$s]=$destSite
        }
    }
    $targets=@{}
    foreach($src in $cache.siteMap.Keys){
        $mapped=$cache.siteMap[$src]
        Assert-Condition (!$targets[$mapped.id]) 'Zwei Quellwebsites haben dieselbe Zielwebsite.'
        $targets[$mapped.id]=$true
        if($batch.plan.options.sharePoint){$null=Register-SPSite $mapped}
        $from=@($Data.sites|Where-Object {$_.info.id -eq $src})[0]
        if($from){Register-Link $from.info.webUrl $mapped.webUrl}
    }
}
function Get-SPRef($DriveId,$ItemId){
    $node=Invoke-Graph "$(Get-FileRoute $DriveId $ItemId)?`$select=id,webUrl,sharepointIds,parentReference"
    $s=$node.sharepointIds
    $url=([string]$s.siteUrl).TrimEnd('/')
    $sid=Get-DriveSiteId $node
    Assert-Condition ($node.id -ceq $ItemId -and $sid -and $cache.spoRoots[$url] -eq $sid -and ($s.listId -as [guid]) -and $s.listItemId -match '^[1-9][0-9]*$') 'Element hat keinen geprüften SharePoint-Bezug.'
    @{site=$url;siteId=$sid;list=$s.listId;number=$s.listItemId;route="/web/lists(guid'$($s.listId)')/items($($s.listItemId))"}
}
function Get-SPAssociations($SiteUrl){
    $key="groups/$SiteUrl"
    if(!$cache.objects[$key]){
        $groups=@{}
        foreach($role in 'Owner','Member','Visitor'){
            $r=Invoke-SP $SiteUrl "/web/associated${role}Group?`$select=Id,Title,LoginName"
            if($r.Id){$groups["${role}s"]=$r}
        }
        $cache.objects[$key]=$groups
    }
    $cache.objects[$key]
}
function Get-SPRoleSet($Ref){
    $path="$($Ref.route)/RoleAssignments?`$expand=Member,RoleDefinitionBindings"
    foreach($assignment in Get-SPRows $Ref.site $path){
        $who=$assignment.Member
        foreach($level in $assignment.RoleDefinitionBindings){
            if($level.RoleTypeKind -eq 1){continue}
            [ordered]@{principal=[int]$who.Id;login=$who.LoginName;name=$who.Title;kind=[int]$who.PrincipalType
                roleId=[int]$level.Id;type=[int]$level.RoleTypeKind;label=$level.Name
                high=[string]$level.BasePermissions.High;low=[string]$level.BasePermissions.Low}
        }
    }
}
function Find-SPAccount([string]$Login,[string]$Usage){
    if($Login -notmatch '^i:0#\.f\|membership\|([^|]+@[^|]+)$'){return}
    $name=$Matches[1]
    $key="who/$($name.ToLowerInvariant())"
    if(!$cache.objects[$key]){
        $user=Invoke-Graph "/users/$(ConvertTo-Segment $name)?`$select=id,userPrincipalName,userType,displayName" -Allow404
        if(!$user.id -or $user.userPrincipalName -ne $name){return}
        $cache.objects[$key]=$user
    }
    $user=$cache.objects[$key]
    Add-Person $user.id $user.displayName $user.userPrincipalName $Usage
    $user.id
}
function Read-SPAccess($Ref,[switch]$ClassTemplate){
    $state=Invoke-SP $Ref.site "$($Ref.route)?`$select=HasUniqueRoleAssignments"
    Assert-Condition ($state.HasUniqueRoleAssignments -is [bool]) 'SharePoint liefert keinen Vererbungsstatus.'
    $details=[ordered]@{unique=$state.HasUniqueRoleAssignments;roles=@();supported=$true}
    if(!$details.unique){return $details}
    $groups=Get-SPAssociations $Ref.site
    $details.roles=@(Get-SPRoleSet $Ref)
    if(!$details.roles.Count){$details.supported=$false}
    foreach($r in $details.roles){
        if($r.kind -eq 1){$r.user=Find-SPAccount $r.login 'Dateirecht'}
        if($r.kind -eq 8){
            foreach($key in $groups.Keys){if($r.principal -eq $groups[$key].Id){$r.group=$key}}
            if(!$r.group){$r.custom=Get-GroupSpec $Ref.site $r.principal}
        }
        if($ClassTemplate -and $r.kind -eq 4 -and $r.login -match '^c:0o\.c\|federateddirectoryclaimprovider\|([a-f0-9-]+)(_o)?$' -and $Matches[1] -eq "$TeamId"){
            $r.classClaim=if($Matches[2]){'owner'}else{'team'}
        }
        if((!$r.user -and !$r.group -and !$r.custom.supported -and !$r.classClaim) -or $r.type -notin 0,2,3,4,5,6 -or !$r.high -or !$r.low){$details.supported=$false}
    }
    $details
}
function Get-SPUserLogin($SiteUrl,$UserId){
    if($UserId -notmatch '^[1-9][0-9]*$'){return}
    $key="login/$SiteUrl/$UserId"
    if(!$cache.objects.ContainsKey($key)){
        $user=Invoke-SP $SiteUrl "/web/siteusers/getbyid($UserId)?`$select=LoginName"
        $cache.objects[$key]=$user.LoginName
    }
    $cache.objects[$key]
}
function Get-SPItemInfo($Ref){
    $item=Invoke-SP $Ref.site "$($Ref.route)?`$select=AuthorId,EditorId,Created,Modified"
    [ordered]@{
        Author=@{LoginName=Get-SPUserLogin $Ref.site $item.AuthorId}
        Editor=@{LoginName=Get-SPUserLogin $Ref.site $item.EditorId}
        Created=$item.Created
        Modified=$item.Modified
    }
}
function Get-SPSourceItem($DriveId,$Entry,[switch]$ClassTemplate){
    $ref=Get-SPRef $DriveId $Entry.info.id
    $sp=Read-SPAccess $ref -ClassTemplate:$ClassTemplate
    $sp.siteId=$ref.siteId
    $sp.driveId=$DriveId
    $sp.itemId=$ref.number
    $sp.list=$ref.list
    $metadata=Get-SPItemInfo $ref
    $sp.original=$metadata
    $sp.author=Find-SPAccount $metadata.Author.LoginName 'Dateiautor'
    $sp.editor=Find-SPAccount $metadata.Editor.LoginName 'Dateibearbeiter'
    $sp
}
function Get-SPTargetPrincipal($SiteUrl,$UserId){
    $upn=(Get-TargetUser $UserId).userPrincipalName
    $key="principal/$SiteUrl/$UserId"
    if(!$cache.objects[$key]){
        $login="i:0#.f|membership|$upn"
        $record=Invoke-Step "ensure/$SiteUrl/$UserId" {
            $person=Invoke-SP $SiteUrl '/web/ensureuser' POST @{logonName=$login}
            Assert-Condition ($person.Id -and $person.LoginName -eq $login) 'SharePoint hat ein anderes Zielkonto aufgelöst.'
            @{id=$person.Id;name=$person.LoginName}
        }
        $cache.objects[$key]=$record
    }
    $cache.objects[$key]
}
function Get-SPEquivalents($Entry,$Ref){
    $levels=@(Get-SPRows $Ref.site '/web/roledefinitions')
    foreach($r in $Entry.sp.roles){
        $roleId=Get-EquivalentRole $r $levels
        $principal=Get-SPBinding $r $Ref.site -Provision
        Assert-Condition ($principal -gt 0) 'Zielprinzipal fehlt.'
        @{principal=[int]$principal;roleId=[int]$roleId}
    }
}
function Set-SavedAccess($Entry,$DriveId,$FileId,$SourceKey){
    Assert-Condition ($Entry.sp.unique -and $Entry.sp.supported -and $Entry.sp.roles.Count -and (Get-Step "file/$SourceKey").id -ceq $FileId) 'Unbekannte Rechte oder freigegebenes Objekt.'
    $ref=Get-SPRef $DriveId $FileId
    Assert-Condition ($ref.siteId -eq $cache.siteMap[$Entry.sp.siteId].id) 'Sonderrechte gehören zu einer anderen Zielwebsite.'
    $acl=@(Get-SPEquivalents $Entry $ref)
    if(!(Get-Step "isolated/$SourceKey")){
        $status=Invoke-SP $ref.site "$($ref.route)?`$select=HasUniqueRoleAssignments"
        Assert-Condition ($status.HasUniqueRoleAssignments -eq $false) 'Neu angelegtes Ziel enthält unerwartete Sonderrechte.'
        $node=Invoke-Graph (Get-FileRoute $DriveId $FileId)
        Assert-Condition ($node.size -eq 0 -and (!$node.folder -or !$node.folder.childCount)) 'Nur leere Objekte dürfen neue Einzelrechte erhalten.'
        $null=Invoke-Step "isolated/$SourceKey" {
            $null=Invoke-SP $ref.site "$($ref.route)/breakroleinheritance(copyRoleAssignments=false,clearSubscopes=false)" POST
            @{ok=$true}
        }
    }
    foreach($grant in $acl){
        $null=Invoke-Step "access/$SourceKey/$($grant.principal)/$($grant.roleId)" {
            $null=Invoke-SP $ref.site "$($ref.route)/roleassignments/addroleassignment(principalid=$($grant.principal),roledefid=$($grant.roleId))" POST
            @{ok=$true}
        }
    }
}
function Test-SavedAccess($Entry,$DriveId,$FileId){
    Assert-Condition ($Entry.sp.supported -and $Entry.sp.siteId) 'Kein vollständiger SharePoint-Rechtenachweis.'
    $ref=Get-SPRef $DriveId $FileId
    Assert-Condition ($ref.siteId -eq $cache.siteMap[$Entry.sp.siteId].id) 'Keine passende SharePoint-Website.'
    $current=Invoke-SP $ref.site "$($ref.route)?`$select=HasUniqueRoleAssignments"
    Assert-Condition ($current.HasUniqueRoleAssignments -is [bool] -and $current.HasUniqueRoleAssignments -eq $Entry.sp.unique) 'Vererbung weicht im Ziel ab.'
    if(!$Entry.sp.unique){return}
    Test-SPBindings $Entry.sp $ref
    Test-EffectiveScope $ref $Entry.sp.effective $Entry.path -Exact:([bool]$Entry.courseRoot)
}
function Test-SPBindings($Access,$Ref){
    Assert-Condition ($Access.unique -and $Access.supported -and $Access.roles.Count) 'Unvollständige Sonderrechte.'
    $given=@(Get-SPRoleSet $ref)
    $expected=@(foreach($a in $Access.roles){
        $who=if($a.user){"i:0#.f|membership|$((Get-TargetUser $a.user).userPrincipalName)"}
            elseif($a.classClaim -in 'team','owner'){
                $suffix=if($a.classClaim -eq 'owner'){'_o'}else{''}
                "c:0o.c|federateddirectoryclaimprovider|$($job.team)$suffix"
            }else{"group/$(Get-SPBinding $a $Ref.site)"}
        "$who/$($a.type)/$($a.high)/$($a.low)"
    })
    $actual=@(foreach($a in $given){
        $who=if($a.kind -eq 8){"group/$($a.principal)"}else{$a.login}
        "$who/$($a.type)/$($a.high)/$($a.low)"
    })
    Assert-Condition ((($expected|Sort-Object)-join '|') -eq (($actual|Sort-Object)-join '|')) 'SharePoint gewährt andere Rechte. Kein weiterer Datei-Upload.'
}
function Set-SavedMetadata($Entry,$DriveId,$FileId,$SourceKey,[switch]$Restore){
    $sp=$Entry.sp
    if(!$sp.author -or !$sp.editor){
        Add-Issue 'Metadaten' $Entry.path 'Mindestens ein Systemkonto oder früherer Autor ist nicht zugeordnet. Originaldaten im Archiv.'
        return
    }
    $ref=Get-SPRef $DriveId $FileId
    $op="metadata/$SourceKey/$($Entry.content.hash)"
    $missing=@('Author','Editor','Created','Modified')
    if($Restore){
        Assert-Condition ($Mode -eq 'Repair' -and $batch.repairId) 'Reparaturplan fehlt.'
        $missing=@(Get-MetadataDifferences $Entry (Get-SPItemInfo $ref))
        if(!$missing.Count){return}
        $op="restore-meta/$($batch.repairId)/$SourceKey"
    }
    $fields=@(foreach($field in 'Author','Editor'){
        if($field -notin $missing){continue}
        $account=Get-SPTargetPrincipal $ref.site ($sp[$field.ToLowerInvariant()])
        @{FieldName=$field;FieldValue=(ConvertTo-Data @(@{Key=$account.name}))}
    }
    foreach($field in 'Created','Modified'){
        if($field -notin $missing){continue}
        $value=[datetimeoffset]$sp.original.$field
        Assert-Condition $sp.original.$field 'Zeitstempel fehlt.'
        @{FieldName=$field;FieldValue=$value.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ',[cultureinfo]::InvariantCulture)}
    })
    $null=Invoke-Step $op {
        $ret=Invoke-SP $ref.site "$($ref.route)/ValidateUpdateListItem" POST @{formValues=$fields;bNewDocumentUpdate=$true}
        $failed=@($ret.value|Where-Object {$_.HasException -or $_.ErrorMessage})
        @{ok=($ret.value.Count -eq $fields.Count -and !$failed.Count);fields=@($failed.FieldName)}
    }
    Test-SavedMetadata $Entry $DriveId $FileId
}
function Test-SavedMetadata($Entry,$DriveId,$FileId){
    $sp=$Entry.sp
    if(!$sp.author -or !$sp.editor){Add-Gap 'Metadaten' $Entry.path 'Originalautor oder Bearbeiter nicht in Entra ID auflösbar.';return}
    $state=Get-SPItemInfo (Get-SPRef $DriveId $FileId)
    $delta=@(Get-MetadataDifferences $Entry $state)
    if($delta.Count){Add-Gap 'Metadaten' $Entry.path "SharePoint hat folgende Originalwerte nicht übernommen. $($delta -join ', ')"}
}
function Get-MetadataDifferences($Entry,$State){
    $sp=$Entry.sp
    foreach($field in 'Created','Modified'){
        if(!$state.$field -or ([datetimeoffset]$state.$field).ToUnixTimeSeconds() -ne ([datetimeoffset]$sp.original.$field).ToUnixTimeSeconds()){$field}
    }
    foreach($field in 'Author','Editor'){
        if($state.$field.LoginName -ne "i:0#.f|membership|$((Get-TargetUser ($sp[$field.ToLowerInvariant()])).userPrincipalName)"){$field}
    }
}
function Get-SPLibrary($DriveId){
    $key="library/$DriveId"
    if(!$cache.objects[$key]){
        $site=Get-DriveSite $DriveId
        $list=Invoke-Graph "/drives/$(ConvertTo-Segment $DriveId)/list?`$select=id,displayName"
        Assert-Condition ($list.id -as [guid]) 'SharePoint-Bibliothek ohne Listen-ID.'
        $cache.objects[$key]=@{site=(Register-SPSite $site);route="/web/lists(guid'$($list.id)')";id=$list.id}
    }
    $cache.objects[$key]
}
function Test-LibraryAccess($Original,[string]$DriveId){
    $library=Get-SPLibrary $DriveId
    $state=Invoke-SP $library.site "$($library.route)?`$select=HasUniqueRoleAssignments"
    Assert-Condition ($Original.sp.supported -and $state.HasUniqueRoleAssignments -is [bool] -and $state.HasUniqueRoleAssignments -eq $Original.sp.unique) 'Die Vererbung der Zielbibliothek weicht ab.'
    Test-EffectiveScope $library $Original.sp.effective $Original.label
    if($Original.sp.unique){
        Test-SPBindings $Original.sp $library
        if($Mode -eq 'Verify'){Confirm-SourceNotice 'Bibliotheksrechte' $Original.info.id 'Eigene Bibliotheksrollen und Zugriffsgruppen im Ziel bestätigt.'}
    }
}
function Test-ParentAccess($Entry,$DriveId,$ParentId){
    $k="checked/$DriveId/$ParentId"
    if($cache.objects[$k]){return}
    $original=$cache.libraries[$Entry.sp.driveId]
    Assert-Condition $original 'Keine passende Quellbibliothek.'
    Test-LibraryAccess $original $DriveId
    $folder=Invoke-Graph "/drives/$(ConvertTo-Segment $DriveId)/root?`$select=id"
    if($folder.id -cne $ParentId){
        $parent=$cache.byFile["$($Entry.sp.driveId)/$($Entry.parent)"]
        Assert-Condition ($parent -and !$parent.archiveOnly -and $parent.sp.supported) 'Quellordner ohne bestätigte Berechtigungen.'
        Test-SavedAccess $parent $DriveId $ParentId
    }
    $cache.objects[$k]=$true
}

# Websitezugriff ist unabhängig von der Teams-Mitgliedschaft. Auch Mitglieder der
# SharePoint-Gruppen erfassen, die über eine direkte Zuweisung am Web beteiligt sind.
function Get-SPWebAudience($Site,[switch]$Source){
    $url=Register-SPSite $Site
    $groups=Get-SPAssociations $url
    $grants=@(Get-SPRoleSet @{site=$url;route='/web'})
    Assert-Condition $grants.Count 'Keine lesbaren SharePoint-Websiterechte.'
    $members=@{}
    foreach($grant in $grants){
        $roleName='Direkt'
        $principals=if($grant.kind -eq 8){
            $roleName='Weitere Gruppe'
            foreach($key in $groups.Keys){if($grant.principal -eq $groups[$key].Id){$roleName=$key}}
            $gid=[int]$grant.principal
            Assert-Condition ($gid -gt 0) 'Unbekannte SharePoint-Gruppen-ID.'
            if(!$members.ContainsKey($gid)){
                $members[$gid]=@(Get-SPRows $url "/web/sitegroups($gid)/users?`$select=Id,Title,LoginName,PrincipalType")
            }
            $members[$gid]
        }else{@{LoginName=$grant.login;Title=$grant.name;PrincipalType=$grant.kind}}
        $people=@(foreach($person in $principals){
            $record=[ordered]@{kind=$person.PrincipalType;name=$person.Title;login=$person.LoginName}
            if($Source -and $person.PrincipalType -eq 1){$record.user=Find-SPAccount $person.LoginName 'Websiterechte'}
            $record
        })
        $record=[ordered]@{container=$roleName;name=$grant.name;role=$grant.label;type=$grant.type;high=$grant.high;low=$grant.low;people=$people}
        if($Source -and $roleName -eq 'Weitere Gruppe'){$record.custom=Get-GroupSpec $url $grant.principal}
        $record
    }
}
function Test-SPWebAudience($Data,[switch]$BeforeRestore){
    foreach($site in $Data.sites){
        $mapping=$cache.siteMap[$site.info.id]
        if(!$mapping){Add-Gap 'Website' $site.info.id 'Website außerhalb der zugeordneten Kanäle. Rechte manuell prüfen.';continue}
        $isMain=$site.info.id -eq $Data.mainSiteId
        $expected=if($isMain){$Data.members}else{
            $drives=@($Data.storage|Where-Object {$_.siteId -eq $site.info.id}|ForEach-Object {$_.info.id})
            $channelsHere=@($Data.channels|Where-Object {$_.files.parentReference.driveId -cin $drives})
            Assert-Condition ($channelsHere.Count -eq 1 -and $channelsHere[0].info.membershipType -in 'private','shared') 'Keine eindeutige Mitgliederliste für die Kanalwebsite.'
            $channelsHere[0].members
        }
        $allowed=@{}
        foreach($m in $expected){$allowed[(Get-TargetUser $m.userId).userPrincipalName]=$m}
        $sourceRoles=@{}
        $sourceUsers=@{}
        $sourceClaims=@{}
        $publicOnly=@{}
        foreach($grant in $site.webAccess){
            $signature=Get-WebRoleSignature $grant
            if(!$sourceRoles[$signature]){$publicOnly[$signature]=$isMain -and $Data.team.visibility -eq 'public' -and !(Get-Step 'visibility') -and !$Data.education}
            if(!$grant.people.Count -or @($grant.people|Where-Object {$_.user -or $_.login -notmatch 'spo-grid-all-users/|^c:0\(\.s\|true$'}).Count){$publicOnly[$signature]=$false}
            $sourceRoles[$signature]=$true
            if($grant.custom.supported -and !$BeforeRestore){
                $null=Get-CustomSPGroup (Register-SPSite $mapping) $grant.custom
            }
            foreach($p in $grant.people){
                if($p.user){$sourceUsers["$signature/$((Get-TargetUser $p.user).userPrincipalName)"]=$true}
                elseif($isMain -and $p.login -match '^c:0o\.c\|federateddirectoryclaimprovider\|([a-f0-9-]+)(_o)?$' -and $Matches[1] -eq $Data.sourceTeam){
                    $sourceClaims["$signature/team$($Matches[2])"]=$true
                }elseif($isMain -and $Data.team.visibility -eq 'public' -and $p.login -match 'spo-grid-all-users/|^c:0\(\.s\|true$'){
                    $kind=if($p.login -match 'spo-grid-all-users/'){'internal'}else{'everybody'}
                    $sourceClaims["$signature/$kind"]=$true
                }else{
                    Add-Gap 'Websitegruppe' $p.name 'Quellgruppe bzw. Dienstprinzipal prüfen. Keine automatische Übernahme von Website-Freigaben.'
                }
            }
        }
        $actual=@(Get-SPWebAudience $mapping)
        $seen=@{}
        $seenClaims=@{}
        foreach($grant in $actual){
            $signature=Get-WebRoleSignature $grant
            foreach($p in $grant.people){
                $login=$p.login
                if($login -match '^i:0#\.f\|membership\|([^|]+@[^|]+)$'){
                    $upn=$Matches[1]
                    $explicit=$sourceUsers["$signature/$upn"]
                    Assert-Condition ($allowed[$upn] -or ($explicit -and $isMain)) "Zusätzlicher persönlicher Websitezugriff im Ziel ($($mapping.id))."
                    $fromTeam=$isMain -and $allowed[$upn] -and ($sourceClaims["$signature/team"] -or ($sourceClaims["$signature/team_o"] -and $allowed[$upn].roles -contains 'owner'))
                    Assert-Condition ($explicit -or ($fromTeam -and $grant.container -in 'Members','Owners')) 'Zusätzliche direkte Websiterolle oder unzulässiges Gruppenmitglied im Ziel.'
                    if($grant.container -eq 'Owners' -or $grant.type -eq 5){
                        Assert-Condition ($allowed[$upn].roles -contains 'owner' -or $explicit) 'Nicht genehmigter Websitebesitzer im Ziel.'
                    }
                    $seen["$signature/$upn"]=$true
                }elseif($login -match '^c:0o\.c\|federateddirectoryclaimprovider\|([a-f0-9-]+)(_o)?$'){
                    Assert-Condition ($isMain -and $Matches[1] -eq $job.team) 'Anderes Team oder gesamte Gruppe auf geschützter Kanalwebsite.'
                    $roleKey="$signature/team$($Matches[2])"
                    Assert-Condition $sourceClaims[$roleKey] 'Andere Gruppenzuweisung auf der Website. Eigentümer und allgemeine Teamgruppe abgleichen.'
                    $seenClaims[$roleKey]=$true
                    if($grant.type -eq 5 -or $grant.container -eq 'Owners'){
                        Assert-Condition ($Matches[2] -eq '_o') 'Gesamtes Team mit unzulässigen Besitzerrechten.'
                    }
                }elseif($login -match 'spo-grid-all-users/|^c:0\(\.s\|true$'){
                    $kind=if($login -match 'spo-grid-all-users/'){'internal'}else{'everybody'}
                    Assert-Condition ($isMain -and $Mode -in 'Verify','Finalize' -and (Get-Step 'visibility') -and $Data.team.visibility -eq 'public' -and $sourceClaims["$signature/$kind"]) 'Organisationsweite Website-Freigabe im Ziel abweichend.'
                    $seenClaims["$signature/$kind"]=$true
                }else{
                    throw "Prüfung: Nicht auflösbare Zielgruppe auf Website $($mapping.id). Vor dem Upload zuordnen oder die beabsichtigte Website vorbereiten."
                }
                Assert-Condition $sourceRoles[$signature] 'Abweichende SharePoint-Rolle oder Rechtebitmaske auf der Website. Vor der Übernahme abgleichen.'
            }
        }
        if($BeforeRestore){continue}
        if($batch.plan.options.effective){
            $audience=$null
            if(!$isMain){
                $audience=@($expected.userId)
                if($channelsHere[0].info.membershipType -eq 'shared'){$audience+=@($channelsHere[0].allMembers.userId)}
            }
            Test-EffectiveScope @{site=Register-SPSite $mapping;route='/web'} $site.effective $mapping.id $audience
        }
        foreach($key in $sourceClaims.Keys){
            if(!$seenClaims[$key] -and $key -match '/(internal|everybody)$' -and !(Get-Step 'visibility') -and !$Data.education){
                Add-Gap 'Sichtbarkeit' $mapping.id 'Organisationsweite Quellfreigabe nach dem Öffnen des Teams noch einmal prüfen.' -AtFinalize
            }elseif(!$seenClaims[$key]){Add-Gap 'Websitegruppe' $mapping.id 'Quellgruppe mit diesen Rechten im Ziel nicht identisch vorhanden. Teamzuordnung und öffentliche Sichtbarkeit prüfen.'}
        }
        foreach($key in $sourceUsers.Keys){
            if(!$seen[$key]){Add-Gap 'Websitezugriff' $mapping.id 'Persönliche Quellzuweisung im Ziel nicht identisch vorhanden. Gruppenmitgliedschaft und effektiven Zugriff prüfen.'}
        }
        foreach($key in $sourceRoles.Keys){
            if($key -notin @($actual|ForEach-Object {Get-WebRoleSignature $_})){
                if($publicOnly[$key]){Add-Gap 'Sichtbarkeit' $mapping.id 'Rolle der organisationsweiten Freigabe nach Finalize erneut prüfen.' -AtFinalize}
                else{Add-Gap 'Websiterolle' $mapping.id 'SharePoint-Rolle im Ziel nicht identisch vorhanden.'}
            }
        }
    }
}
