# Die App-Installation ist von den Daten des jeweiligen Anbieters getrennt.
function Get-InstalledApps {
    Get-Collection "/teams/$($job.team)/installedApps?`$expand=teamsApp,teamsAppDefinition"
}
function Get-AppIdentity($App){$App.externalId ?? $App.id}
function Import-Apps($Data,[switch]$Restore){
    if(!$Data.apps.Count){return}
    $installed=@(Get-InstalledApps)
    foreach($entry in $Data.apps){
        $app=$entry.teamsApp
        $identity=Get-AppIdentity $app
        if(!$identity){Add-Issue 'App' $entry.id 'App ohne Katalog-ID.';continue}
        $exists=@($installed|Where-Object {(Get-AppIdentity $_.teamsApp) -ceq $identity})
        if($exists.Count -eq 1){$cache.ids[$app.id]=$exists[0].teamsApp.id;continue}
        if($identity -cnotin $batch.plan.options.apps){
            Add-Issue 'App' $app.displayName "Im Ziel nicht vorhanden. Installation für die ID $identity im Plan genehmigen oder im Ziel bereitstellen."
            continue
        }
        if($app.externalId){
            Assert-Condition ($app.externalId -as [guid]) 'Ungültige externe App-ID.'
            $matchesInCatalog=@(Get-Collection "/appCatalogs/teamsApps?`$filter=externalId%20eq%20'$($app.externalId)'")
            Assert-Condition ($matchesInCatalog.Count -eq 1 -and $matchesInCatalog[0].externalId -eq $app.externalId) 'Keine eindeutige App im Zielkatalog.'
            $catalog=$matchesInCatalog[0]
        }else{
            $catalog=Invoke-Graph "/appCatalogs/teamsApps/$(ConvertTo-Segment $app.id)"
            Assert-Condition ($catalog.id -ceq $app.id -and $app.distributionMethod -eq 'store' -and $catalog.distributionMethod -eq 'store') 'App hat keine tenantübergreifend prüfbare Store-ID.'
        }
        $cache.ids[$app.id]=$catalog.id
        # Keine zusätzliche Zustimmung zu ressourcenspezifischen Berechtigungen.
        $step=if($Restore){"restored-app/$($batch.repairId)/$identity"}else{"app/$identity"}
        $null=Invoke-Step $step {
            Invoke-Graph "/teams/$($job.team)/installedApps" POST @{'teamsApp@odata.bind'="$base/appCatalogs/teamsApps/$(ConvertTo-Segment $catalog.id)"}
        }
        $null=Wait-Graph {@(Get-InstalledApps|Where-Object {$_.teamsApp.id -ceq $catalog.id}).Count -eq 1} 'App-Installation'
    }
}
function Find-TabFile($Data,$Config){
    $matchesFound=@(foreach($d in $Data.storage){
        foreach($f in $d.entries){
            if(!$f.info.file -or !$f.channel -or $f.archiveOnly){continue}
            $oldid=$f.info.sharepointIds.listItemUniqueId
            $orig=([uri]::UnescapeDataString([string]$f.info.webUrl))
            if(!$oldid -and $orig -match '(?i)[?&]sourcedoc=\{?([0-9a-f-]{36})'){$oldid=$Matches[1]}
            $path=([uri]::UnescapeDataString([string]$Config.contentUrl)).Split('?')[0]
            $sourcePath=([uri]::UnescapeDataString([string]$f.info.parentReference.path)) -replace '^.*?:',''
            if(($oldid -and $oldid -eq ([string]$Config.entityId).Trim('{}')) -or ($path -and ($path -eq $orig -or ($sourcePath -and $path.EndsWith("$sourcePath/$($f.info.name)",[StringComparison]::OrdinalIgnoreCase))))){
                $saved=Get-Step "file/$($d.info.id)/$($f.info.id)"
                if(!$saved.id){continue}
                $did=$cache.channels[$f.channel].folder.parentReference.driveId
                $file=Invoke-Graph "/drives/$(ConvertTo-Segment $did)/items/$(ConvertTo-Segment $saved.id)?`$select=id,sharepointIds,parentReference,name"
                $parent=Invoke-Graph "/drives/$(ConvertTo-Segment $did)/items/$(ConvertTo-Segment $file.parentReference.id)?`$select=id,webUrl"
                if($file.sharepointIds.listItemUniqueId -and $parent.webUrl){
                    @{entityId=$file.sharepointIds.listItemUniqueId;contentUrl=$parent.webUrl.TrimEnd('/')+'/'+[uri]::EscapeDataString($file.name);websiteUrl=$null;removeUrl=$null}
                }
            }
        }
    })
    if($matchesFound.Count -eq 1){$matchesFound[0]}
}
function Get-TabProposal($Data,$Tab){
    Initialize-Links
    $web='com.microsoft.teamspace.tab.web'
    $library='com.microsoft.teamspace.tab.files.sharepoint'
    $app=$Tab.teamsApp.id
    $src=$Tab.configuration
    if($app -eq 'com.microsoft.teamspace.tab.conversations' -or ($app -eq $library -and !$src.contentUrl)){
        return @{builtin=$true;app=$app}
    }
    $cfg=$null
    $external=$false
    $fallback=$false
    if($app -match '^com\.microsoft\.teamspace\.tab\.(?:file\.staticviewer\.)?(word|excel|powerpoint|pdf)$'){
        $app="com.microsoft.teamspace.tab.file.staticviewer.$($Matches[1])"
        $cfg=Find-TabFile $Data $src
    }elseif($app -eq $library){
        $link=Convert-Links $src.contentUrl
        if($link -and $link -cne $src.contentUrl){$cfg=@{entityId='';contentUrl=$link;websiteUrl=$null;removeUrl=$null}}
    }else{
        $url=[string]($src.websiteUrl ?? $src.contentUrl)
        $link=Convert-Links $url
        if($app -eq 'com.microsoft.teamspace.tab.planner'){
            $candidate=@(Get-TabPlans $Data $src)
            if($candidate.Count -eq 1){$link="https://planner.cloud.microsoft/webui/plan/$($candidate[0].target)/view/board?tid=$($batch.plan.tenant)"}
        }
        $uri=Get-WebUri $link
        $external=$link -ceq $url
        if($uri -and ($app -eq $web -or !$external) -and !$batch.sourceHosts[$uri.Host] -and !$batch.ambiguous["full/$url"]){
            $fallback=$app -ne $web
            $app=$web
            $cfg=@{entityId=$null;contentUrl=$link;websiteUrl=$link;removeUrl=$null}
        }
    }
    if($cfg){@{app=$app;config=$cfg;external=$external;fallback=$fallback}}
}
function Get-TabPlans($Data,$Configuration){
    foreach($p in $Data.plans){
        $id=$p.info.id
        if(!$id -or !$cache.ids[$id]){continue}
        if(Test-PlanReference $Configuration $id){@{original=$id;target=$cache.ids[$id]}}
    }
}
function Test-PlanReference($Configuration,[string]$Id){
    if(!$Id){return $false}
    $confirmed=$Configuration.entityId -ceq $Id
    foreach($url in $Configuration.contentUrl,$Configuration.websiteUrl){
        if(!$url){continue}
        $uri=Get-WebUri $url
        if(!$uri -or $uri.Host -notin 'planner.cloud.microsoft','tasks.office.com','planner.microsoft.com','tasks.teams.microsoft.com'){return $false}
        $parts=[regex]::Matches([uri]::UnescapeDataString($url),'(?i)(?:/plan/|[?&#]planid=)([^&#/?]+)')
        foreach($part in $parts){
            if($part.Groups[1].Value -cne $Id){return $false}
            $confirmed=$true
        }
    }
    $confirmed
}
function Test-NativeConnection($Data,$Original,$Current){
    if(!$Current -or $Current.displayName -cne $Original.displayName -or $Current.teamsApp.id -ne $Original.teamsApp.id){return $false}
    $app=$Original.teamsApp.id
    if($app -eq 'com.microsoft.teamspace.tab.planner'){
        $plans=@(Get-TabPlans $Data $Original.configuration)
        return $plans.Count -eq 1 -and (Test-PlanReference $Current.configuration $plans[0].target)
    }
    if($app -in '0d820ecd-def2-4297-adad-78056cde7c78','2a527703-1f6f-4559-a332-d8a7d288cd88'){
        foreach($url in $Original.configuration.websiteUrl,$Original.configuration.contentUrl){
            $resolved=Convert-Links $url
            if($resolved -and $resolved -cne $url -and $resolved -cin $Current.configuration.websiteUrl,$Current.configuration.contentUrl){return $true}
        }
    }
    $false
}
function Test-TabMatch($Tab,$Proposal){
    if(!$Proposal.config -or $Tab.teamsApp.id -cne $Proposal.app){return $false}
    foreach($key in 'contentUrl','websiteUrl','entityId','removeUrl'){
        if([string]$Tab.configuration[$key] -cne [string]$Proposal.config[$key]){return $false}
    }
    $true
}
function Add-TargetTab($Route,$Tab,$Proposal){
    $app=$Proposal.app
    Assert-Condition ($app -match '^com\.microsoft\.teamspace\.tab\.(web|file\.staticviewer\.(word|excel|powerpoint|pdf)|files\.sharepoint)$' -and (Get-WebUri $Proposal.config.contentUrl)) 'Unzulässige Registerkartenkonfiguration.'
    $created=Invoke-Graph "$Route/tabs" POST @{displayName=$Tab.displayName;'teamsApp@odata.bind'="$base/appCatalogs/teamsApps/$(ConvertTo-Segment $app)";configuration=$Proposal.config}
    Assert-Condition $created.id 'Registerkarte ohne Ziel-ID.'
    @{id=$created.id;ref=$app;uri=$Proposal.config.contentUrl;hash=Get-RecordHash $Proposal.config}
}
function Import-Tabs($Data,[switch]$OnlyMappedNotes){
    foreach($ch in $Data.channels){
        $route=$cache.channels[$ch.info.id].route
        if(!$ch.tabs.Count){continue}
        $existing=@(Get-Collection "$route/tabs?`$expand=teamsApp")
        foreach($tab in $ch.tabs){
            $key="tab/$($ch.info.id)/$($tab.id)"
            if(Get-Step $key){continue}
            if($OnlyMappedNotes){
                $stored=[string]($tab.configuration.websiteUrl ?? $tab.configuration.contentUrl)
                if(!$stored -or !$cache.notes.ContainsKey($stored)){continue}
            }
            $proposal=Get-TabProposal $Data $tab
            if($proposal.builtin){continue}
            if(!$proposal.config){
                Add-Issue 'Registerkarte' $tab.displayName 'Keine eindeutige Zielkonfiguration. App im Ziel verbinden.'
                continue
            }
            if($proposal.fallback){Add-Issue 'Registerkarte' $tab.displayName 'Verlinkung als Website. Native App-Konfiguration im Ziel prüfen.'}
            if($proposal.external){Add-Issue 'Registerkarte' $tab.displayName 'Externe URL unverändert. Zielberechtigungen prüfen.'}
            $named=@($existing|Where-Object {$_.displayName -ceq $tab.displayName})
            if($named.Count -and ($named.Count -ne 1 -or !(Test-TabMatch $named[0] $proposal))){
                Add-Issue 'Registerkarte' $tab.displayName 'Gleichnamige Zielkarte mit anderer Konfiguration. Keine Änderung.'
                continue
            }
            $created=Invoke-Step $key {
                if($named.Count){@{id=$named[0].id;ref=$proposal.app;uri=$proposal.config.contentUrl;hash=Get-RecordHash $proposal.config}}
                else{Add-TargetTab $route $tab $proposal}
            }
            if(!$named.Count){$existing+=@(@{id=$created.id;displayName=$tab.displayName;teamsApp=@{id=$proposal.app};configuration=$proposal.config})}
        }
    }
}
function Test-AppContent($Data){
    Add-Check 'Apps und Registerkarten' 'Apps' 'App-Identitäten, Versionen und zusätzliche Ziel-Apps' {
        $available=@(Get-InstalledApps)
        $expected=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($src in $Data.apps){
            $key=Get-AppIdentity $src.teamsApp
            Assert-Condition ($key -and $expected.Add($key)) 'App-Identität fehlt oder ist mehrfach vorhanden.'
            $match=@($available|Where-Object {(Get-AppIdentity $_.teamsApp) -ceq $key})
            Assert-Condition ($match.Count -eq 1) "App fehlt ($key)."
            if($src.teamsAppDefinition.version -ne $match[0].teamsAppDefinition.version){Add-Gap 'Apps' $key 'Andere App-Version im Ziel.'}
        }
        foreach($a in $available){
            if(!$expected.Contains((Get-AppIdentity $a.teamsApp))){Add-Gap 'Apps' $a.teamsApp.displayName 'Zusätzliche App im Ziel.'}
        }
    }
    foreach($ch in $Data.channels){
        Add-Check 'Apps und Registerkarten' $ch.info.displayName 'Registerkarten, App-IDs, Zielobjekte und Links' {
            $tabs=@(Get-Collection "$($cache.channels[$ch.info.id].route)/tabs?`$expand=teamsApp")
            $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach($t in $ch.tabs){
                $key="tab/$($ch.info.id)/$($t.id)"
                $saved=Get-TabEvidence $key
                $proposal=Get-TabProposal $Data $t
                $named=@($tabs|Where-Object {$_.displayName -ceq $t.displayName})
                $native=@($named|Where-Object {Test-NativeConnection $Data $t $_})
                if($native.Count -eq 1){$actual=$native}
                elseif($proposal.builtin){$actual=@($named|Where-Object {$_.teamsApp.id -ceq $t.teamsApp.id})}
                elseif($saved.id){
                    $actual=@($named|Where-Object {$_.id -ceq $saved.id})
                    Assert-Condition ($actual.Count -eq 1) 'Gespeicherte Zielregisterkarte fehlt. RepairPlan prüfen.'
                    Assert-Condition ((Test-TabMatch $actual[0] $proposal) -and $saved.ref -ceq $proposal.app -and $saved.uri -ceq $proposal.config.contentUrl) 'Konfiguration einer Zielregisterkarte weicht ab.'
                }else{
                    $actual=@($named|Where-Object {Test-TabMatch $_ $proposal})
                }
                if($actual.Count -ne 1){
                    Add-Gap 'Registerkarte' $t.displayName 'Fehlt oder die native Verknüpfung ist nicht belegt. RepairPlan prüfen.'
                    continue
                }
                Assert-Condition ($actual[0].id -and $seen.Add($actual[0].id)) 'Registerkarte mehrfach zugeordnet.'
                Test-ContentReferences $actual[0].configuration $t.displayName
                if(!$native.Count -and $proposal.fallback){Add-Gap 'Registerkarte' $t.displayName 'Link als Webseite bestätigt. Für die native Ansicht die ursprüngliche App mit dem Zielobjekt verbinden.'}
                if($proposal.external){Add-Gap 'Registerkarte' $t.displayName 'Unveränderte externe URL. Zugriffsrechte der Anwendung gesondert prüfen.'}
            }
            foreach($additional in $tabs){
                if(!$seen.Contains($additional.id)){Add-Gap 'Weitere Registerkarte' $additional.displayName 'Zusätzliche oder nicht eindeutig zuordenbare Registerkarte im Ziel.'}
            }
        }
    }
}
