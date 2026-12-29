
function Add-Check([string]$SectionName,[string]$Scope,[string]$Test,[scriptblock]$Action) {
    $ui.checks++
    Show-Activity "Zielprüfung $($ui.checks)"
    $result='Geprüft'
    $previousSection=$job.checkSection
    $job.checkSection=$SectionName
    $initialGaps=$job.gaps
    try{
        $null=& $Action
        if($job.gaps -gt $initialGaps){$result='Nacharbeit'}
    }
    catch{
        $result='Abweichung'
        Add-Issue 'Zielprüfung' $Scope (Get-Failure $_) Fehler
    }
    finally{$job.checkSection=$previousSection}
    $ledger.Add([ordered]@{section=$SectionName;scope=$Scope;test=$Test;result=$result})
}
function Test-ChannelMessages($Channel,$Target){
    $order=@(Get-Posts $Channel|Sort-Object time,parent,key)
    if(!$order.Count){return}
    Initialize-QuoteMap $order
    $current=Invoke-Graph $Target.route
    Assert-Condition ($current.migrationMode -eq 'completed') 'Migration noch nicht abgeschlossen.'
    $last=0L
    foreach($post in $order){
        $dest=Get-Step $post.key
        Assert-Condition $dest.id 'Beitrags-ID fehlt im Journal.'
        $route="$($Target.route)/messages"
        if($post.parent){
            $parent=Get-Step "message/$($Channel.info.id)/$($post.parent)"
            $route+="/$(ConvertTo-Segment $parent.id)/replies"
        }
        $obj=Invoke-Graph "$route/$(ConvertTo-Segment $dest.id)"
        $expected=Get-TargetUser $post.entry.info.from.user.id
        $last=[math]::Max([long]$post.time,[long]($last+1))
        Assert-Condition ($obj.id -ceq $dest.id -and $obj.from.user.id -eq $expected.id -and ([datetimeoffset]$obj.createdDateTime).ToUnixTimeMilliseconds() -eq $last) "Beitrag fehlt oder Autor/Zeit weichen ab ($($post.key))."
        if($post.parent){Assert-Condition ($obj.replyToId -ceq $parent.id) 'Antwort steht unter falschem Beitrag.'}
        if($last -ne $post.time){Add-Gap 'Zeitkollision' $post.key "Historische Uhrzeit um $($last-$post.time) ms verschoben."}
        if($post.entry.info.lastEditedDateTime){Add-Gap 'Bearbeitungsverlauf' $post.key 'Letzter Inhalt übertragen. Änderungsverlauf und Bearbeitungszeit sind keine nativen Zielversionen.'}
        Test-SourceReferences $obj.body.content $post.key
        foreach($sourceAttachment in $post.entry.info.attachments){
            if(Test-PostCard $sourceAttachment){
                Test-ReturnedCard $post $sourceAttachment $obj
            }elseif($sourceAttachment.contentType -ne 'reference' -or !$sourceAttachment.contentUrl){
                Add-Gap 'Anlagenkarte' $post.key 'Karte als Hinweis im Ziel. Originaldatensatz und externe Anwendung prüfen.'
            }else{
                $converted=Convert-Links $sourceAttachment.contentUrl
                $ref=if($converted -cne $sourceAttachment.contentUrl){Get-PostAttachment $converted}
                $linked=@($obj.attachments|Where-Object {$_.contentType -eq 'reference' -and $_.id -eq $ref.id -and $_.contentUrl -ceq $ref.contentUrl -and $_.name -ceq $ref.name})
                if($ref.id -and $linked.Count -eq 1){
                    Assert-Condition ($obj.body.content -match ('<attachment\s+id=["'']'+[regex]::Escape($ref.id)+'["'']')) 'Dateianlage ohne Platzhalter im Beitrag.'
                }elseif($converted -ceq $sourceAttachment.contentUrl -or !([Net.WebUtility]::HtmlDecode($obj.body.content)).Contains($converted)){
                    Add-Gap 'Anlagenlink' $post.key 'Zieldatei oder Verweis nicht eindeutig bestätigt. Link im Ziel öffnen und Rechte prüfen.'
                }else{Add-Gap 'Anlagenlink' $post.key 'Datei als Link belegt. Native Anlage fehlt im Beitrag.'}
            }
        }
        foreach($key in 'importance','summary'){
            if($post.entry.info.$key -and $post.entry.info.$key -cne $obj.$key){Add-Gap 'Beitrag' $post.key "Die Eigenschaft $key stimmt nicht überein."}
        }
        if($post.entry.info.mentions.Count -ne $obj.mentions.Count){Add-Gap 'Erwähnungen' $post.key 'Mindestens eine Erwähnung bleibt normaler Text.'}
        $eligible=@(Get-SupportedReaction $post.entry.info $snapshot.sourceTenant)
        if($eligible.Count -ne $post.entry.info.reactions.Count){Add-Gap 'Reaktionen' $post.key 'Nicht übertragbare Reaktionen im Archiv prüfen.'}
        Assert-Condition ($obj.reactions.Count -eq $eligible.Count) 'Anzahl der übertragbaren Reaktionen abweichend.'
        Assert-Condition (Test-ChannelIdentity $obj.from.user $TenantId) 'Absender gehört nicht zum Zieltenant.'
        foreach($r in $obj.reactions){
            Assert-Condition (Test-ChannelIdentity $r.user.user $TenantId) 'Reaktion gehört nicht zum Zieltenant.'
        }
        foreach($mention in $obj.mentions){
            if($mention.mentioned.user){Assert-Condition (Test-ChannelIdentity $mention.mentioned.user $TenantId) 'Erwähnung gehört nicht zum Zieltenant.'}
        }
        Assert-Condition ($null -ne $obj.body.content -and $dest.textDigest -and (Get-PostTextDigest $obj) -ceq $dest.textDigest) "Text oder Betreff der Nachricht weicht ab ($($post.key))."
        if($dest.meta){
            $signature=Get-PostRelations $obj
            Assert-FieldsEqual (Select-Fields $dest.meta @('mentions','reactions','references','cards')) $signature 'Reaktionen, Dateianlagen oder Erwähnungen'
            if($dest.meta.links -cne $signature.links){Add-Gap 'Nachrichtenlink' $post.key 'Ziel enthält eine andere URL. Link und Dateizugriff prüfen.'}
        }
        if($post.entry.media.Count){
            $mediaPath="$route/$(ConvertTo-Segment $dest.id)/hostedContents"
            $media=@(Get-Collection $mediaPath)
            Assert-Condition ($media.Count -eq $post.entry.media.Count) 'Anzahl der eingebetteten Dateien weicht ab.'
            $expectedHashes=@($post.entry.media|ForEach-Object {$_.blob.hash}|Sort-Object)
            $actualHashes=@(foreach($resource in $media){
                $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.verify')
                try{
                    $null=Invoke-Graph "$mediaPath/$(ConvertTo-Segment $resource.id)/`$value" -OutFile $tmp
                    Get-Digest $tmp
                }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
            })
            Assert-Condition (($expectedHashes -join ',') -ceq (($actualHashes|Sort-Object) -join ',')) "Eingebettete Datei verändert ($($post.key))."
        }
    }
}
function Test-TeamImport($Data){
    $job.team=(Get-Step 'team-id').id
    Assert-Condition ($job.team -as [guid]) 'Zielteam noch nicht bereitgestellt.'
    $uri="/teams/$($job.team)"
    Add-Check 'Team und Kanäle' 'Team und Kanäle' 'Sichtbarkeit, Kanaltypen, Mitglieder und Besitzer einschließlich privater Kanäle' {
        Assert-Audience $Data
        $actual=@(Get-Collection "$uri/channels")
        Assert-Condition ($actual.Count -eq $Data.channels.Count) 'Kanalanzahl weicht ab.'
        foreach($ch in $Data.channels){
            $newId=$cache.channels[$ch.info.id].id
            $dest=@($actual|Where-Object {$_.id -ceq $newId})
            Assert-Condition ($dest.Count -eq 1 -and $dest[0].displayName -ceq $ch.info.displayName) "Kanalname abweichend ($($ch.info.id))."
        }
    }
    foreach($drive in $Data.storage){
        foreach($item in $drive.entries){
            if($item.isChannelRoot -or $item.archiveOnly){continue}
            if(!$item.channel -and !(Get-Step "drive/$($drive.info.id)")){continue}
            $key="$($drive.info.id)/$($item.info.id)"
            $fileTest=if($item.courseRoot){'Kursmaterialien, Kursmitglieder und Schreibschutz je Konto'}else{'Zielname, Ordnerzuordnung und SHA-256 bei Dateien'}
            Add-Check 'Dateien und Rechte' $item.path $fileTest {
                $saved=Get-Step "file/$key"
                Assert-Condition $saved.id 'Datei oder Ordner im Journal nicht vorhanden.'
                $targetFolder=if($item.channel){$cache.channels[$item.channel].folder}else{Get-Step "drive/$($drive.info.id)"}
                $d=$targetFolder.parentReference.driveId ?? $targetFolder.driveId
                $entry=Invoke-Graph "/drives/$(ConvertTo-Segment $d)/items/$(ConvertTo-Segment $saved.id)"
                $ch=@($Data.channels|Where-Object {$_.info.id -ceq $item.channel})[0]
                $expected=if(($item.channel -and $ch.files.id -ceq $item.parent) -or (!$item.channel -and $item.parent -ceq $drive.root.id)){$targetFolder.id}else{(Get-Step "file/$($drive.info.id)/$($item.parent)").id}
                if($item.courseRoot){
                    Assert-Condition ((Test-CourseLocation $Data $drive $item) -and $entry.folder -and !$entry.remoteItem -and $entry.id -ceq $saved.id -and
                        $saved.meta.courseRoot -and (Test-CourseName $entry.name) -and $entry.name -ceq $saved.name -and
                        $entry.parentReference.driveId -ceq $d -and $entry.parentReference.id -ceq $expected) 'Zuordnung der Kursmaterialien weicht ab.'
                    Assert-CourseAccess $Data $item $d $saved.id
                    return
                }
                Assert-Condition ($entry.name -ceq $item.info.name -and $entry.parentReference.id -ceq $expected) 'Ordner oder Name falsch.'
                Register-Document $item $drive $entry.webUrl $d $saved.id
                if($item.content){
                    Test-RemoteFile $d $saved.id $item.content.hash
                    Test-VersionHistory $item $d $saved.id
                    if($saved.meta.native -and $saved.meta.warnings){Add-Gap 'Migrationsauftrag' $item.path "SharePoint meldet $($saved.meta.warnings) Warnungen. Auftrags-ID $((Get-Step "native-job/$key").id) prüfen."}
                }
                if($batch.plan.options.sharePoint){Test-SavedAccess $item $d $saved.id}
                if($batch.plan.options.metadata){Test-SavedMetadata $item $d $saved.id}
            }
        }
    }
    foreach($ch in $Data.channels){
        Add-Check 'Kanalbeiträge' $ch.info.displayName 'Beitrags-IDs, Text, Betreff, Absender, Zeit, Antwortstruktur, Erwähnungen, Reaktionen mit Zeit, Anlagen und Bildprüfsummen' {
            Test-ChannelMessages $ch $cache.channels[$ch.info.id]
        }
    }
    foreach($p in $Data.plans){
        Add-Check 'Planner' $p.info.title 'Planner-Titel, Buckets, Aufgaben, Zuordnung, Fortschritt und Checklistenanzahl' {
            $pidTarget=(Get-Step "plan/$($p.info.id)").id
            $pp="/planner/plans/$(ConvertTo-Segment $pidTarget)"
            $current=Invoke-Graph $pp
            Assert-Condition ($current.title -ceq $p.info.title) 'Plantitel abweichend.'
            Assert-Condition (@(Get-Collection "$pp/buckets").Count -eq $p.buckets.Count) 'Anzahl der Buckets abweichend.'
            $entries=@(Get-Collection "$pp/tasks")
            Assert-Condition ($entries.Count -eq $p.tasks.Count) 'Aufgabenanzahl weicht ab.'
            foreach($t in $p.tasks){
                $tid=(Get-Step "task/$($p.info.id)/$($t.info.id)").id
                $dst=($entries|Where-Object {$_.id -ceq $tid})
                $expected=@(foreach($a in $t.info.assignments.psbase.Keys){(Get-TargetUser $a).id})
                Assert-Condition ($dst.id -and $dst.title -ceq $t.info.title -and $dst.percentComplete -eq $t.info.percentComplete -and (($dst.assignments.psbase.Keys|Sort-Object) -join ',') -ceq (($expected|Sort-Object) -join ',')) 'Planner-Aufgabe abweichend.'
                $details=Invoke-Graph "/planner/tasks/$(ConvertTo-Segment $tid)/details"
                Assert-Condition ([int]$details.checklist.psbase.Count -eq [int]$t.details.checklist.psbase.Count) 'Abweichende Checkliste.'
            }
        }
    }
    if($Data.education){Test-AcademicImport $Data}
}
function New-DemoData($Data) {
    $Data.demo=$true
    $Data.sourceTenant='10000000-0000-4000-8000-000000000001'
    $Data.sourceTeam='10000000-0000-4000-8000-000000000002'
    $Data.team=@{id=$Data.sourceTeam;displayName='Beispielkurs 7a';specialization='educationClass';visibility='private'}
    $Data.primaryId='19:allgemein@thread.tacv2'
    $names=@('Lea Beispiel','Kim Muster','Sam Test')
    foreach($i in 0..2){
        $id="20000000-0000-4000-8000-00000000000$i"
        $mail="person$i@quelle.example"
        $roles=@(); if($i -eq 0){$roles=@('owner')}
        $Data.members+=@(@{userId=$id;displayName=$names[$i];email=$mail;roles=$roles})
    }
    Add-Participants $Data.members 'Team'
    Add-Participants $Data.members[0..1] 'private'
    foreach($i in 0,1){
        $cid=@($Data.primaryId,'19:projekt@thread.tacv2')[$i]
        $c=@{info=@{id=$cid;displayName=@('Allgemein','Arbeitsgruppe')[$i];membershipType=@('standard','private')[$i]}
          members=$Data.members[0..(2-$i)];files=@{id="folder$i";parentReference=@{driveId="drive$i"}};history=@();tabs=@()}
        $Data.channels+=@($c)
        $Data.storage+=@(@{info=@{id="drive$i"};root=@{id="folder$i"};rootChannel=$cid;label=$c.info.displayName;entries=@()})
    }
    $bytes=$utf8.GetBytes('Beispiel für einen privaten Kanal.')
    $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
    [IO.File]::WriteAllBytes((Get-BlobPath $hash),$bytes)
    $cache.blobs[$hash]=$bytes.Length
    $Data.storage[1].entries=@(@{info=@{id='sample';file=@{mimeType='text/plain'};name='Versuch.txt'}
        permissions=@(@{roles=@('read');grantedToV2=@{user=@{displayName='Kim Muster'}}});parent='folder1';channel=$Data.channels[1].info.id
        path='/Versuch.txt';content=@{hash=$hash;size=$bytes.Length};versions=@()})
    $Data.channels[1].history=@(@{info=@{id='100';from=@{user=@{id=$Data.members[0].userId;displayName=$names[0]}}
        createdDateTime='2025-03-05T10:12:30Z';body=@{contentType='text';content='Versuchsaufbau im privaten Kanal.'}};replies=@()})
    Add-Issue 'Demo' 'Beispielkurs' 'Fiktive Daten. Online-Aktionen gesperrt.'
}
