# Speichert zusätzlich zur Rollenmatrix die von SharePoint berechneten Rechte.
# Keine Anmeldungen im Namen der Personen. Fehlende Antwort ist niemals "kein Zugriff".
function Get-EffectiveMask($Ref,[string]$Upn){
    Assert-Condition ($Upn -match '^[^|\s@]+@[^|\s@]+$') 'Kein eindeutiger Benutzer für die effektiven Rechte.'
    $escaped=[uri]::EscapeDataString("i:0#.f|membership|"+$Upn.Replace("'","''"))
    $r=Invoke-SP $Ref.site "$($Ref.route)/getUserEffectivePermissions(@user)?@user='$escaped'"
    $bits=$r.GetUserEffectivePermissions ?? $r.value ?? $r
    foreach($part in 'High','Low'){
        Assert-Condition ([string]$bits.$part -match '^\d{1,10}$' -and [long]$bits.$part -le 4294967295L) 'Unvollständige effektive SharePoint-Rechte.'
    }
    [ordered]@{high=[long]$bits.High;low=[long]$bits.Low}
}
function Read-EffectiveScope($Ref,$Subjects){
    $rows=[ordered]@{}
    foreach($id in $Subjects|Sort-Object -Unique){
        $p=$cache.persons[$id]
        Assert-Condition ($p.type -and $p.upn) 'Ein Konto für die Rechteprüfung ist im Quellverzeichnis nicht auflösbar.'
        Show-Activity 'Wirksame SharePoint-Rechte' ($rows.Count+1) $Subjects.Count
        $rows[$id]=Get-EffectiveMask $Ref $p.upn
    }
    Assert-Condition $rows.Count 'Keine zu prüfenden Konten.'
    $rows
}
function Save-EffectiveScopes($Data){
    $accounts=@(foreach($member in $Data.members){$member.userId}
        foreach($c in $Data.channels){
            foreach($m in (@($c.members)+@($c.allMembers))){if($m.userId){$m.userId}}
        }
        foreach($s in $Data.sites){
            foreach($grant in $s.webAccess){foreach($p in $grant.people){if($p.user){$p.user}}}
        }
    )|Sort-Object -Unique
    foreach($site in $Data.sites){
        $ref=@{site=Register-SPSite $site.info;route='/web'}
        $site.effective=Read-EffectiveScope $ref $accounts
    }
    foreach($lib in $Data.storage){
        $ref=Get-SPLibrary $lib.info.id
        $named=@(foreach($grant in $lib.sp.roles){
            if($grant.user){$grant.user}
            if($grant.custom){$grant.custom.members}
        })
        $lib.sp.effective=Read-EffectiveScope $ref (@($accounts)+$named)
        foreach($entry in $lib.entries){
            if(!$entry.sp.unique -or $entry.archiveOnly){continue}
            $named=@(foreach($grant in $entry.sp.roles){
                if($grant.user){$grant.user}
                if($grant.custom){$grant.custom.members}
            })
            $ref=Get-SPRef $lib.info.id $entry.info.id
            $entry.sp.effective=Read-EffectiveScope $ref (@($accounts)+$named)
        }
    }
}
function Test-EffectiveScope($Ref,$Source,[string]$Label,$ChannelAudience=$null,[switch]$Exact){
    if(!$batch.plan.options.effective){return}
    Assert-Condition ($Source -is [Collections.IDictionary] -and $Source.psbase.Count -gt 0) "Kein Rechtevergleich für $Label vorhanden."
    $key="effective/$($Ref.site)/$($Ref.route)/$Exact"
    if($cache.objects[$key]){
        Assert-Condition ($cache.objects[$key] -ceq (Get-RecordHash $Source)) 'Zwei Quellobjekte für denselben Berechtigungsbereich.'
        return
    }
    foreach($id in $Source.psbase.Keys){
        $person=Get-TargetUser $id
        $before=$Source[$id]
        $now=Get-EffectiveMask $Ref $person.userPrincipalName
        $job.accessChecked++
        if($null -ne $ChannelAudience -and $id -notin $ChannelAudience){
            Assert-Condition (($now.low -band 1L) -eq 0) $(if($Exact){"Person außerhalb des erlaubten Kreises mit effektivem Lesezugriff ($Label, Quellkonto $id)."}else{"Person außerhalb des Kanals mit effektivem Lesezugriff ($Label, Quellkonto $id)."})
        }
        $extra=(($now.low -band $before.low) -ne $now.low -or ($now.high -band $before.high) -ne $now.high)
        Assert-Condition (!$extra) "Zusätzliche effektive SharePoint-Rechte ($Label, Quellkonto $id)."
        if($now.high -ne $before.high -or $now.low -ne $before.low){
            Assert-Condition (!$Exact) "Unvollständige effektive SharePoint-Rechte ($Label, Quellkonto $id)."
            Add-Gap 'Effektive Rechte' $Label "Weniger Rechte im Ziel für Quellkonto $id. Gruppen, Synchronisierung und Freigaben prüfen."
        }
    }
    $cache.objects[$key]=Get-RecordHash $Source
}
