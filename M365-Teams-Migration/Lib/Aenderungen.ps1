# Das erste Paket bleibt unverändert. Eine Nachmigration bekommt ein eigenes Manifest,
# einen neuen freigegebenen Plan und ein neues Journal. Keine Löschungen im Ziel.
function Read-Baseline($Set){
    Assert-Condition ($PreviousPath -and $PreviousHash -match '^[a-f0-9]{64}$') 'Vorherigen Exportordner und getrennt gesicherte Export-ID angeben.'
    $folder=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PreviousPath)
    Assert-Condition ([IO.Directory]::Exists($folder) -and !([IO.DirectoryInfo]$folder).LinkTarget -and
        [IO.Path]::TrimEndingDirectorySeparator($folder) -ne [IO.Path]::TrimEndingDirectorySeparator($batchRoot)) 'Ungültiges früheres Paket.'
    $old=Read-Batch $folder $PreviousHash
    Assert-Condition ($old.sourceTenant -eq $Set.sourceTenant -and $old.demo -eq $Set.demo -and $old.exportId -ne $Set.exportId) 'Beide Serien müssen zum selben Quelltenant gehören und verschiedene Stände sein.'
    @{folder=$folder;set=$old}
}
function Copy-ExistingMappings($Set){
    $baseline=Read-Baseline $Set
    $workbook=Join-Path $baseline.folder 'Berechtigungen.xlsx'
    Assert-Condition ([IO.File]::Exists($workbook) -and !([IO.FileInfo]$workbook).LinkTarget) 'Bisherige Zuordnung fehlt.'
    $mapped=Read-Workbook $baseline.set $workbook -Partial
    foreach($user in $Set.people){
        if($mapped[$user.id]){$batch.prefill[$user.id]=$mapped[$user.id]}
    }
}
function ConvertTo-Comparable($Value){
    if($Value -is [Collections.IDictionary]){
        $out=[ordered]@{}
        $names=[string[]]@($Value.psbase.Keys)
        [array]::Sort($names,[StringComparer]::Ordinal)
        foreach($k in $names){
            if($k -match '^@(odata|microsoft\.graph)\.(context|downloadUrl|etag|nextlink)$'){continue}
            $out[$k]=ConvertTo-Comparable $Value[$k]
        }
        return $out
    }
    if($Value -is [array]){return ,@(foreach($v in $Value){ConvertTo-Comparable $v})}
    $Value
}
function Get-RecordHash($InputObject){Get-Fingerprint (ConvertTo-Data (ConvertTo-Comparable $InputObject))}
function Add-DiffRecord($Group,$Id,$Record,[bool]$Addable=$false,$Detail=$null){
    $key=Get-Fingerprint "$Group|$Id"
    Assert-Condition (!$index.ContainsKey($key)) "Doppelte Objekt-ID beim Vergleich ($Group)."
    $index[$key]=@{category=$Group;id=$Id;digest=Get-RecordHash $Record;add=$Addable;detail=$Detail}
}
function Get-ChangeIndex($Data){
    $index=@{}
    Add-DiffRecord 'Team' $Data.sourceTeam @{settings=Get-TeamSettings $Data.team;name=$Data.team.displayName;visibility=$Data.team.visibility;type=$Data.team.specialization;archived=$Data.team.isArchived;labels=$Data.group.assignedLabels;photo=$Data.photo.hash;incoming=$Data.incoming}
    Add-DiffRecord 'Teamrechte' $Data.sourceTeam (Get-RosterKey $Data.members)
    foreach($c in $Data.channels){
        $cid=$c.info.id
        Add-DiffRecord 'Kanal' $cid @{info=Select-Fields $c.info @('displayName','description','membershipType','layoutType','isArchived','moderationSettings');roster=Get-RosterKey $c.members;shared=@($c.sharedWith|Sort-Object id);everyone=Get-RosterKey $c.allMembers;partners=@(foreach($p in $c.allowedTeams|Sort-Object id){@{team=$p.id;users=Get-RosterKey $p.users}});root=$c.files.id}
        foreach($tab in $c.tabs){Add-DiffRecord 'Registerkarte' "$cid/$($tab.id)" @{name=$tab.displayName;app=$tab.teamsApp.id;config=$tab.configuration} $true}
        $last=0L
        foreach($post in Get-Posts $c|Sort-Object time,parent,key){
            $last=[math]::Max($last+1,[long]$post.time)
            $info=Select-Fields $post.entry.info @('messageType','body','subject','from','importance','createdDateTime','deletedDateTime','attachments','reactions','mentions')
            Add-DiffRecord 'Beitrag' $post.key @{stamp=$last;info=$info;media=@($post.entry.media|ForEach-Object {$_.blob.hash})} $true @{channel=$cid}
        }
        foreach($rootPost in $c.history){
            if($rootPost.archiveOnly){Add-DiffRecord 'Dienstnachricht' "$cid/$($rootPost.info.id)" $rootPost $true}
            else{foreach($r in $rootPost.replies){if($r.archiveOnly){Add-DiffRecord 'Dienstnachricht' "$cid/$($rootPost.info.id)/$($r.info.id)" $r $true}}}
        }
    }
    foreach($d in $Data.storage){
        $driveId=$d.info.id
        Add-DiffRecord 'Bibliothek' $driveId @{site=$d.siteId;name=$d.info.name;sp=$d.sp;permissions=Get-AccessSignature $d.rootPermissions}
        foreach($f in $d.entries){
            $key="$driveId/$($f.info.id)"
            $scope=Get-RecordHash @{name=$f.info.name;parent=$f.parent;channel=$f.channel;root=$f.isChannelRoot;archive=$f.archiveOnly;roles=$f.sp.roles;effective=$f.sp.effective;unique=$f.sp.unique;permissions=Get-AccessSignature $f.permissions}
            $versions=@(if($f.content){Get-FileTimeline $f|ForEach-Object {$_.hash}})
            $dataPoint=@{scope=$scope;hash=$f.content.hash;versions=$versions}
            $extra=@{scope=$scope;versions=$versions;folder=[bool]$f.info.folder}
            Add-DiffRecord 'Datei' $key $dataPoint ([bool]($f.channel -and !$f.archiveOnly -and !$f.isChannelRoot)) $extra
        }
    }
    foreach($p in $Data.plans){
        Add-DiffRecord 'Plan' $p.info.id @{name=$p.info.title;categories=$p.details.categoryDescriptions} $true
        foreach($b in $p.buckets){Add-DiffRecord 'Bucket' "$($p.info.id)/$($b.id)" @{name=$b.name;order=$b.orderHint} $true}
        foreach($t in $p.tasks){Add-DiffRecord 'Planner-Aufgabe' "$($p.info.id)/$($t.info.id)" $t $true}
    }
    foreach($tag in $Data.tags){Add-DiffRecord 'Tag' $tag.info.id @{name=$tag.info.displayName;members=@($tag.members.userId|Sort-Object)} $true}
    foreach($app in $Data.apps){Add-DiffRecord 'App' $app.id @{id=$app.teamsApp.id;version=$app.teamsAppDefinition.version} $true}
    if($Data.education){
        $edu=$Data.education
        Add-DiffRecord 'Kurs' $Data.sourceTeam @{teachers=@($edu.teachers.id|Sort-Object);students=@($edu.members.id|Sort-Object);settings=$edu.settings;defaults=$edu.defaults;categories=$edu.categories;grades=$edu.grades}
        foreach($a in $edu.assignments){Add-DiffRecord 'Schulaufgabe und Abgaben' $a.info.id $a $true}
        foreach($m in $edu.modules){Add-DiffRecord 'Kursmodul' $m.info.id $m $true}
    }
    foreach($b in $Data.notes){
        $key=Get-BookKey $b
        Add-DiffRecord 'Notizbuch' $key $b.info.displayName
        foreach($s in Get-SourceSections $b.tree $key){
            Add-DiffRecord 'Abschnitt' $s.key @{names=$s.names;access=$s.part.access}
            foreach($pg in $s.part.pages){Add-DiffRecord 'Notizseite' "$($s.key)/$($pg.info.id)" @{title=$pg.info.title;body=$pg.html.hash;files=@($pg.assets|ForEach-Object {$_.content.hash})} (!(Test-ProtectedBooks $Data))}
        }
    }
    foreach($site in $Data.sites){
        $web=@(foreach($r in $site.webAccess){foreach($p in $r.people){"$($r.container)/$($r.type)/$($r.high)/$($r.low)/$($p.login)"}})
        Add-DiffRecord 'Websiterechte' $site.info.id @{roles=@($web|Sort-Object);effective=$site.effective}
        foreach($l in $site.lists){Add-DiffRecord 'Liste' $l.info.id $l}
        foreach($p in $site.pages){Add-DiffRecord 'Seite' $p.id $p}
    }
    $index
}
function Get-TeamChanges($Before,$After){
    $oldIndex=Get-ChangeIndex $Before
    $newIndex=Get-ChangeIndex $After
    foreach($k in @($oldIndex.Keys)+@($newIndex.Keys)|Sort-Object -Unique){
        $old=$oldIndex[$k];$new=$newIndex[$k]
        if($old -and $old.digest -ceq $new.digest){continue}
        $entry=$new ?? $old
        $kind=if(!$new){'Entfernt'}elseif(!$old){'Neu'}else{'Geändert'}
        $approved=($kind -eq 'Neu' -and $new.add)
        if($kind -eq 'Geändert' -and $new.category -eq 'Datei' -and $new.add -and $old.detail.scope -ceq $new.detail.scope){
            $n=$old.detail.versions.Count
            if($n -and $new.detail.versions.Count -gt $n -and ($new.detail.versions[0..($n-1)] -join '|') -ceq ($old.detail.versions -join '|')){
                $approved=$true;$kind='Neue Version'
            }
        }
        [ordered]@{category=$entry.category;id=$entry.id;change=$kind;automatic=[bool]$approved;channel=$entry.detail.channel;before=$old.digest;after=$new.digest}
    }
}
function Compare-Series($Set){
    $baseline=Read-Baseline $Set
    $changes=[Collections.Generic.List[object]]::new()
    Assert-Condition ($Set.sharePoint -eq $baseline.set.sharePoint -and $Set.notes -eq $baseline.set.notes -and $Set.versions -eq $baseline.set.versions) 'Beide Exporte benötigen denselben Umfang.'
    $teams=@(Get-SelectedTeams $Set.teams)
    $ui.full=$teams.Count
    foreach($item in $teams){
        Set-ProgressStage 'Stände vergleichen' ($changes.Count+1) $teams.Count
        $oldItem=@($baseline.set.teams|Where-Object {$_.id -eq $item.id})
        $row=New-SummaryRow $item
        if(!$oldItem.Count){
            $diff=@(@{change='Neu';category='Team';id=$item.id;automatic=$false})
        }else{
            $before=Read-TeamData $oldItem[0] $baseline.folder
            $after=Read-TeamData $item
            $diff=@(Get-TeamChanges $before $after)
        }
        $row.notes=@($diff|Where-Object {!$_.automatic}).Count
        $row.target="$($diff.Count) Änderungen, $($row.notes) manuell"
        $row.report="Teams/$($item.id)/Unterschiede-$runClock.html"
        $html=New-Html $row.name 'Vergleich der Exporte'
        $null=$html.Append('</header><h2>Änderungen in der Quelle</h2><table><tr><th>Objektart</th><th>ID</th><th>Änderung</th><th>Schritt</th></tr>')
        foreach($d in $diff){
            $badge=if($d.automatic){'<span class="tag good">Nachtrag</span>'}else{'<span class="tag warn">Manuell prüfen</span>'}
            $null=$html.Append("<tr><td>$(ConvertTo-SafeText $d.category)</td><td>$(ConvertTo-SafeText $d.id)</td><td>$(ConvertTo-SafeText $d.change)</td><td>$badge</td></tr>")
        }
        $null=$html.Append('</table></main></body></html>')
        Save-Text (Join-Path $batchRoot $row.report) $html.ToString()
        $changes.Add([ordered]@{id=$item.id;entries=$diff})
        Add-BatchResult $row
    }
    $missing=@($baseline.set.teams|Where-Object {$_.id -notin $Set.teams.id -and (!$TeamIds.Count -or $_.id -in $TeamIds)}|ForEach-Object {$_.id})
    $data=[ordered]@{previous=$PreviousHash.ToUpperInvariant();current=$batch.hash;missing=$missing;teams=$changes.ToArray()}
    $content=ConvertTo-Data $data
    $batch.deltaHash=Get-Fingerprint $content
    Save-Text (Join-Path $batchRoot "Vergleich-$($batch.deltaHash).json") $content
    $batch.next="Änderungen prüfen. $($missing.Count) frühere Teams fehlen. Entfernte Objekte und Konflikte werden nie automatisch überschrieben oder gelöscht."
}
function Read-DeltaArtifacts($Set,$Items,$Options){
    Assert-Condition ($PreviousPlan -match '^[a-f0-9]{64}$' -and $DeltaHash -match '^[a-f0-9]{64}$' -and !$Destinations) 'Nachtrag erfordert Vergleich-ID und bisherige Plan-ID ohne neue Zielauswahl.'
    $baseline=Read-Baseline $Set
    $priorId=$PreviousPlan.ToUpperInvariant()
    $planFile=Join-Path $baseline.folder "Plan-$priorId.json"
    $compareFile=Join-Path $batchRoot "Vergleich-$($DeltaHash.ToUpperInvariant()).json"
    Assert-Condition (![IO.FileInfo]::new($compareFile).LinkTarget -and (Get-Digest $compareFile) -eq $DeltaHash) 'Vergleichsdatei fehlt oder wurde verändert.'
    Assert-Condition (![IO.FileInfo]::new($planFile).LinkTarget -and (Get-Digest $planFile) -eq $priorId) 'Bisheriger Plan ist ungültig.'
    $diff=Read-Data $compareFile
    $pl=Read-Data $planFile
    Assert-Condition ($pl.manifest -eq $PreviousHash -and $diff.previous -eq $PreviousHash -and $diff.current -eq $batch.hash -and !$diff.missing.Count) 'Nachtrag verweist auf eine andere Serie oder es fehlen bisherige Teams.'
    Assert-Condition ($pl.tenant -eq "$TenantId" -and $pl.client -eq "$ClientId" -and $pl.source -eq $Set.sourceTenant) 'Geänderter Zieltenant oder andere App beim Nachtrag.'
    Assert-Condition ((Get-RecordHash $pl.options) -ceq (Get-RecordHash $Options)) 'Beim Nachtrag müssen alle Importoptionen des bisherigen Plans erhalten bleiben.'
    $verification=Read-Data (Join-Path $baseline.folder "Pruefung-$priorId.json")
    Assert-Condition ($verification.technical -and $verification.plan -eq $priorId -and $verification.manifest -eq $PreviousHash) 'Erst den bisherigen Import mit Verify prüfen und alle technischen Abweichungen klären.'
    foreach($person in $pl.users){
        if($person.source -notin $batch.selected.id){continue}
        $now=Get-TargetUser $person.source
        Assert-Condition ($person.id -eq $now.id -and $person.upn -eq $now.userPrincipalName) 'Kontenzuordnung zum bisherigen Ziel geändert.'
    }
    $batch.deltaHash=$DeltaHash.ToUpperInvariant()
    $batch.baseline=$baseline
    $batch.previousTargets=@{}
    $batch.deltaEntries=@{}
    $batch.oldJournals=@{}
    $locked=[Collections.Generic.List[object]]::new()
    foreach($it in $Items){
        $prior=@($baseline.set.teams|Where-Object {$_.id -eq $it.id})[0]
        $sourcePlan=@($pl.teams|Where-Object {$_.source -eq $it.id})[0]
        $approved=@($diff.teams|Where-Object {$_.id -eq $it.id})[0]
        $check=@($verification.teams|Where-Object {$_.source -eq $it.id})[0]
        Assert-Condition ($prior -and $approved -and $sourcePlan.hash -ceq $prior.hash -and $check.target -and !$check.differences) 'Team fehlt im bisherigen verifizierten Plan.'
        $before=Read-TeamData $prior $baseline.folder
        $after=Read-TeamData $it
        $liveDiff=@(Get-TeamChanges $before $after)
        Assert-Condition ((Get-RecordHash $approved.entries) -ceq (Get-RecordHash $liveDiff)) 'Abweichung zwischen geprüftem Vergleich und Exporten.'
        Assert-Condition (!@($liveDiff|Where-Object {!$_.automatic}).Count) "Manueller Konflikt in $($it.name). Änderungen zuerst klären, kein automatisches Ersetzen."
        $root=Get-TeamDirectory $it.id $baseline.folder
        $journal=Join-Path $root 'Import.jsonl'
        Assert-Condition (![IO.FileInfo]::new($journal).LinkTarget -and (Get-Digest $journal) -ceq $check.journal) 'Früheres Journal nach Verify verändert. Zuerst neu prüfen.'
        $job=New-Job
        $Resume=$true
        Open-Journal 'Import' (Get-Fingerprint "$priorId|$($it.id)|$($prior.hash)")
        $id=(Get-Step 'team-id').id
        Assert-Condition ((Get-Step 'content-complete') -and $id -eq $check.target -and !(Get-Step 'archive-team') -and !(Get-Step 'visibility') -and !(Get-Step 'finalized')) 'Bisheriger Import nicht abgeschlossen oder bereits freigegeben.'
        $batch.previousTargets[$it.id]=@{name=$sourcePlan.name;id=$id;teacher=$sourcePlan.teacher}
        $batch.deltaEntries[$it.id]=$liveDiff
        $batch.oldJournals[$it.id]=$journal
        $batch.refs[$it.id]=$id
        $locked.Add([ordered]@{source=$it.id;target=$id;journal=$check.journal})
    }
    [ordered]@{manifest=$PreviousHash.ToUpperInvariant();plan=$priorId;comparison=$batch.deltaHash;sourceJournals=$locked.ToArray()}
}
function Initialize-Delta($Set,$Items){
    $actual=Read-DeltaArtifacts $Set $Items $batch.plan.options
    Assert-Condition ($batch.plan.delta -and (Get-RecordHash $actual) -ceq (Get-RecordHash $batch.plan.delta)) 'Nachtrag weicht vom freigegebenen Plan ab.'
    foreach($it in $Items){
        $root=Get-TeamDirectory $it.id
        $file=Join-Path $root 'Import.jsonl'
        if([IO.File]::Exists($file)){Assert-Condition $Resume 'Zum Fortsetzen -Resume verwenden.';continue}
        $record=@($actual.sourceJournals|Where-Object {$_.source -eq $it.id})[0]
        $oldFile=$batch.oldJournals[$it.id]
        Assert-Condition ((Get-Digest $oldFile) -ceq $record.journal) 'Vorheriges Journal während des Nachtrags geändert.'
        $skip=@{}
        $skip[(Get-Fingerprint 'content-complete')]=$true
        foreach($d in $batch.deltaEntries[$it.id]){
            if($d.category -eq 'Beitrag'){
                $skip[(Get-Fingerprint "start/$($d.channel)")]= $true
                $skip[(Get-Fingerprint "finish/$($d.channel)")]= $true
            }
        }
        $tmp="$file.$runClock.part"
        $writer=[IO.StreamWriter]::new($tmp,$false,$utf8)
        try{
            $writer.WriteLine((ConvertTo-Data @{binding=(Get-TeamBinding $it);prior=$record.journal}))
            foreach($line in [IO.File]::ReadLines($oldFile)){
                $step=ConvertFrom-Json -AsHashtable -DateKind String -InputObject $line
                if($step.state -eq 'done' -and !$skip[$step.key]){$writer.WriteLine($line)}
            }
        }finally{$writer.Dispose()}
        [IO.File]::Move($tmp,$file,$false)
    }
}
function Import-TeamDelta($Data,$Item){
    $approved=$batch.previousTargets[$Item.id]
    Assert-Condition ($job.team -eq $approved.id -and $job.team -eq $batch.targets[$Item.id].target) 'Falsches Ziel beim Nachtrag.'
    Assert-Audience $Data
    Import-TeamContents $Data
}
