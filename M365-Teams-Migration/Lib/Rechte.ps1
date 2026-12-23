
# Ohne REST gilt der Kanal als kleinste Einheit. Mit REST werden prüfbare Einzelrechte abgebildet.
function Get-AccessSignature($Permissions) {
    $parts=@(foreach($permission in $Permissions){
        # Gleiche Anzeigenamen beweisen keine gleichen Identitäten. Linkrechte und
        # Einladungen lassen sich nicht durch die Kanalmitgliedschaft rekonstruieren.
        if(!$permission.roles -or $permission.link -or $permission.invitation){return ''}
        $role=@($permission.roles|Sort-Object) -join ','
        $principals=if($permission.grantedToV2){@($permission.grantedToV2)}
            elseif($permission.grantedToIdentitiesV2){$permission.grantedToIdentitiesV2}
            elseif($permission.grantedTo){@($permission.grantedTo)}
            else{$permission.grantedToIdentities}
        if(!$principals){return ''}
        foreach($principal in $principals){
            $identified=$false
            foreach($kind in 'user','siteUser','group','siteGroup','application'){
                $id=$principal.$kind.id ?? $principal.$kind.loginName
                if($id){ "$role/$kind/$id"; $identified=$true }
            }
            if(!$identified){return ''}
        }
    })
    if(!$parts.Count){return ''}
    Get-Fingerprint (($parts|Sort-Object -Unique) -join '|')
}
function Set-FileScope($Data){
    foreach($d in $Data.storage){
        $roots=@{}
        if($SharePoint){
            $library=Get-SPLibrary $d.info.id
            $d.listId=$library.id
            $d.sp=Read-SPAccess $library
            if($d.sp.unique){Add-Issue 'Bibliotheksrechte' $d.info.id "Eigene Bibliotheksrechte für $($d.label). Vor der Übernahme im Ziel einrichten."}
        }
        $privateItems=@{}
        $rootPerm=@(Get-Optional 'Bibliotheksrechte' $d.info.id {
            Get-Collection "/drives/$(ConvertTo-Segment $d.info.id)/items/$(ConvertTo-Segment $d.root.id)/permissions"
        })
        $d.rootPermissions=$rootPerm
        $rootAcl=Get-AccessSignature $rootPerm
        if($d.rootChannel){$roots[$d.rootChannel]=$rootAcl}
        foreach($item in $d.entries){
            $materials=$SharePoint -and $CheckEffectiveAccess -and (Test-CourseLocation $Data $d $item)
            if($SharePoint -and !$item.archiveOnly){
                $item.sp=Get-Optional 'SharePoint-Berechtigungen' $item.path {Get-SPSourceItem $d.info.id $item -ClassTemplate:$materials}
                if($item.sp){Assert-Condition ($item.sp.siteId -eq $d.siteId) 'Quellbibliothek und Element passen nicht zusammen.'}
            }
            if(!$item.channel -and !$SharePoint){continue}
            $acl=Get-AccessSignature $item.permissions
            if($item.isChannelRoot){$roots[$item.channel]=$acl}
            $reason=$null
            if($privateItems[$item.parent]){$reason='Übergeordneter Ordner wird nur archiviert.'}
            elseif($SharePoint -and $d.sp.unique -and !$d.sp.supported){$reason='Individuelle Rechte der gesamten Bibliothek.'}
            elseif($SharePoint -and (!$item.sp.supported -or @($item.permissions|Where-Object {$_.link -or $_.invitation}).Count)){$reason='Sondergruppe, Linkfreigabe, Einladung oder benutzerdefinierte Rechte.'}
            elseif($SharePoint -and $item.isChannelRoot -and $item.sp.unique){
                Add-Issue 'Kanalordnerrechte' "$($d.info.id)/$($item.info.id)" "Eigene Zugriffe vor der Übernahme im Ziel herstellen ($($item.path))."
            }
            elseif(!$SharePoint -and (!$acl -or !$roots[$item.channel])){$reason='Dateirechte nicht eindeutig lesbar.'}
            elseif(!$SharePoint -and $item.isChannelRoot -and (!$rootAcl -or $rootAcl -cne $acl)){$reason='Kanalordner hat abweichende Bibliotheksrechte.'}
            elseif(!$SharePoint -and $acl -cne $roots[$item.channel]){$reason='Rechte oder Freigaben weichen vom Kanal ab.'}
            elseif($materials -and $item.sp.unique){
                $item.courseRoot=$true
                Add-Issue 'Kursmaterialien' $item.path 'Die Originalinhalte werden im vorhandenen Zielordner geprüft. Name und Verwaltungsdaten des Systemordners bleiben erhalten.' Info
            }
            elseif($item.info.name -match '^(Student Work|Submitted Files|Working Files|Schülerarbeiten|Kursmaterialien|Klassenmaterialien|Class Materials|Class Files|Kursteilnehmeraufgaben|Abgegebene Dateien|Arbeitsdateien)$' -and $item.info.folder -and $Data.team.specialization -eq 'educationClass'){
                $reason='Geschützter Kursordner.'
            }
            if($reason){
                $item.archiveOnly=$true
                $privateItems[$item.info.id]=$true
                Add-Issue 'Datei nur im Archiv' $item.path "$reason Vor einer Freigabe gesondert prüfen."
            }
        }
    }
}
