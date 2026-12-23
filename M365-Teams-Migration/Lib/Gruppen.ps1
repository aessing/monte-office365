# Nur eigene Gruppen mit expliziten Entra-Benutzern. Bei unbekannten Claims,
# Freigabelinks oder dynamischen Mitgliedern gibt es keine Erweiterung der Rechte.
function Get-GroupSpec([string]$SiteUrl,[int]$GroupId){
    $cacheKey="source-group/$SiteUrl/$GroupId"
    if($cache.objects[$cacheKey]){return $cache.objects[$cacheKey]}
    Assert-Condition ($GroupId -gt 0) 'Ungültige SharePoint-Gruppennummer.'
    $route="/web/sitegroups($GroupId)"
    $meta=Invoke-SP $SiteUrl "$route`?`$select=Id,Title,AllowMembersEditMembership,AllowRequestToJoinLeave,AutoAcceptRequestToJoinLeave,OnlyAllowMembersViewMembership"
    $supported=$meta.Id -eq $GroupId -and $meta.Title -and $meta.Title -notmatch '^(SharingLinks\.|Limited Access System Group|System\.|Everyone|Jeder|SharingLink)' -and
        $meta.AllowMembersEditMembership -eq $false -and $meta.AutoAcceptRequestToJoinLeave -eq $false
    $ids=@(foreach($member in Get-SPRows $SiteUrl "$route/users?`$select=Id,LoginName,PrincipalType"){
        if($member.PrincipalType -ne 1){$supported=$false;continue}
        $id=Find-SPAccount $member.LoginName 'SharePoint-Gruppe'
        if(!$id){$supported=$false}else{$id}
    })
    $spec=[ordered]@{id=$GroupId;name=$meta.Title;members=@($ids|Sort-Object -Unique)
        restricted=$meta.OnlyAllowMembersViewMembership;requests=$meta.AllowRequestToJoinLeave
        supported=[bool]($supported -and $ids.Count -gt 0 -and $null -ne $meta.OnlyAllowMembersViewMembership)}
    $cache.objects[$cacheKey]=$spec
    $spec
}
function Get-GroupLogins($Spec){
    foreach($userId in $Spec.members){
        $account=Get-TargetUser $userId
        Assert-Condition ($account.userPrincipalName -and $account.userType -eq 'Member') 'SharePoint-Gruppe enthält kein eindeutig internes Zielkonto.'
        "i:0#.f|membership|$($account.userPrincipalName.ToLowerInvariant())"
    }
}
function Get-GroupRoster([string]$SiteUrl,[int]$GroupId){
    foreach($m in Get-SPRows $SiteUrl "/web/sitegroups($GroupId)/users?`$select=Id,LoginName,PrincipalType"){
        Assert-Condition ($m.PrincipalType -eq 1 -and $m.LoginName -match '^i:0#\.f\|membership\|[^|]+@[^|]+$') 'Unerwarteter Gruppen- oder Dienstzugriff im Ziel.'
        $m.LoginName.ToLowerInvariant()
    }
}
function Get-CustomSPGroup([string]$SiteUrl,$Spec,[switch]$Provision){
    Assert-Condition ($Spec.supported -and $Spec.id -gt 0 -and $Spec.name) 'Nicht eindeutig übertragbare SharePoint-Gruppe.'
    $members=@(Get-GroupLogins $Spec)
    $step="sp-group/$SiteUrl/$($Spec.id)"
    $created=Get-Step $step
    $lookup='/web/sitegroups?$select=Id,Title,AllowMembersEditMembership,AllowRequestToJoinLeave,AutoAcceptRequestToJoinLeave,OnlyAllowMembersViewMembership'
    $found=@(Get-SPRows $SiteUrl $lookup|Where-Object {$_.Title -eq $Spec.name})
    $allow=$Provision -and $Mode -in 'Import','Delta' -and $batch.plan.options.siteAccess -and $ConfirmFileAccess -and (Get-Step 'new-team')
    if(!$found.Count -and !$created -and $allow){
        $created=Invoke-Step $step {
            $r=Invoke-SP $SiteUrl '/web/sitegroups' POST @{
                Title=$Spec.name;AllowMembersEditMembership=$false;AutoAcceptRequestToJoinLeave=$false
                OnlyAllowMembersViewMembership=[bool]$Spec.restricted;AllowRequestToJoinLeave=[bool]$Spec.requests
            }
            Assert-Condition ($r.Id -gt 0 -and $r.Title -ceq $Spec.name) 'Neue SharePoint-Gruppe nicht eindeutig bestätigt.'
            @{id=$r.Id}
        }
        $found=@(Wait-Graph {
            $present=@(Get-SPRows $SiteUrl $lookup|Where-Object {$_.Title -eq $Spec.name})
            if($present.Count){$present}
        } 'Eigene SharePoint-Gruppe')
    }
    Assert-Condition ($found.Count -eq 1 -and $found[0].Title -ceq $Spec.name) "Keine eindeutige SharePoint-Gruppe namens $($Spec.name)."
    $group=$found[0]
    $id=[int]$group.Id
    $defaults=Get-SPAssociations $SiteUrl
    Assert-Condition ($id -gt 0 -and $id -notin $defaults.Values.Id -and (!$created -or $created.id -eq $id)) 'Andere oder verwaltete Zielgruppe.'
    Assert-Condition ($group.AllowMembersEditMembership -eq $false -and $group.AutoAcceptRequestToJoinLeave -eq $false -and
        $group.OnlyAllowMembersViewMembership -eq $Spec.restricted -and $group.AllowRequestToJoinLeave -eq $Spec.requests) 'Regeln zur SharePoint-Gruppenmitgliedschaft weichen ab.'
    $current=@(Get-GroupRoster $SiteUrl $id)
    foreach($who in $current){Assert-Condition ($who -in $members) 'Zusätzliche Person in eigener SharePoint-Gruppe.'}
    if($allow -and $created -and !(Get-Step "$step/checked")){
        foreach($who in $members){
            if($who -in $current){continue}
            $null=Invoke-Step "$step/user/$who" {
                $null=Invoke-SP $SiteUrl "/web/sitegroups($id)/users" POST @{LoginName=$who}
                @{ok=$true}
            }
        }
        $current=@(Get-GroupRoster $SiteUrl $id)
    }
    Assert-SameList $members $current 'Die Gruppe hat nicht dieselben Personen wie die Quelle.'
    if($allow -and $created){$null=Invoke-Step "$step/checked" {@{id=$id}}}
    $id
}
function Get-SPBinding($Rule,[string]$SiteUrl,[switch]$Provision){
    if($Rule.custom){return Get-CustomSPGroup $SiteUrl $Rule.custom -Provision:$Provision}
    if($Rule.group){return (Get-SPAssociations $SiteUrl)[$Rule.group].Id}
    if($Rule.user -and $Provision){return (Get-SPTargetPrincipal $SiteUrl $Rule.user).id}
    throw 'Prüfung: Keine eindeutige SharePoint-Zuordnung.'
}
function Get-WebRoleSignature($Grant){
    $container=$Grant.container
    if($container -eq 'Weitere Gruppe'){$container+='/'+(Get-Fingerprint $Grant.name)}
    if($Grant.type -eq 0){$container+='/'+(Get-Fingerprint $Grant.role)}
    "$container/$($Grant.type)/$($Grant.high)/$($Grant.low)"
}
function Get-EquivalentRole($Rule,$Levels){
    $matched=@($Levels|Where-Object {
        $_.RoleTypeKind -eq $Rule.type -and [string]$_.BasePermissions.High -eq $Rule.high -and
        [string]$_.BasePermissions.Low -eq $Rule.low -and ($Rule.type -ne 0 -or $_.Name -ceq ($Rule.label ?? $Rule.role))
    })
    Assert-Condition ($matched.Count -eq 1 -and $matched[0].Id) 'Keine identische Berechtigungsstufe im Ziel.'
    [int]$matched[0].Id
}
function Restore-WebAudience($Data){
    if(!$batch.plan.options.siteAccess -or !(Get-Step 'new-team') -or (Get-Step 'content-complete')){return}
    Assert-Condition ($Mode -in 'Import','Delta' -and $ConfirmFileAccess) 'Websitezugriff wurde nicht freigegeben.'
    # Niemals Dienstgruppen, Kursbereiche oder Teams-verwaltete Kanalwebsites erweitern.
    foreach($site in $Data.sites){
        if($site.info.id -ne $Data.mainSiteId){continue}
        $target=$cache.siteMap[$site.info.id]
        $siteUrl=Register-SPSite $target
        $levels=$null
        $existing=$null
        foreach($role in $site.webAccess){
            if($role.type -notin 0,2,3,4,6 -or !$role.high -or !$role.low){continue}
            if($role.container -eq 'Weitere Gruppe' -and $role.custom.supported){
                $users=$role.custom.members
            }elseif($role.container -eq 'Direkt' -and $role.people.Count -eq 1 -and $role.people[0].user){
                $users=@($role.people[0].user)
            }else{continue}
            if(@($users|Where-Object {$_ -notin $Data.members.userId -or (Get-TargetUser $_).userType -ne 'Member'}).Count){continue}
            if(!$levels){
                $levels=@(Get-SPRows $siteUrl '/web/roledefinitions')
                $existing=@(Get-SPRoleSet @{site=$siteUrl;route='/web'})
            }
            $roleId=Get-EquivalentRole $role $levels
            $pidValue=if($role.custom){Get-CustomSPGroup $siteUrl $role.custom -Provision}else{(Get-SPTargetPrincipal $siteUrl $users[0]).id}
            if(@($existing|Where-Object {$_.principal -eq $pidValue -and $_.roleId -eq $roleId}).Count){continue}
            $null=Invoke-Step "web-grant/$siteUrl/$pidValue/$roleId" {
                $null=Invoke-SP $siteUrl "/web/roleassignments/addroleassignment(principalid=$pidValue,roledefid=$roleId)" POST
                @{ok=$true}
            }
            $check=@(Get-SPRoleSet @{site=$siteUrl;route='/web'}|Where-Object {$_.principal -eq $pidValue -and $_.roleId -eq $roleId})
            Assert-Condition ($check.Count -eq 1) 'Websiterolle nach der Zuweisung nicht lesbar.'
        }
    }
}
