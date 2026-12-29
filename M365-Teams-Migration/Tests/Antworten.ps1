
# Test fixture. No HTTP client, credentials or Microsoft session.
function Start-Authentication { $session.public='demo';if($TeacherClientId){$session.teacher='fixture'} }
function Get-GraphToken {return 'offline'}
function Wait-Graph([scriptblock]$Probe,[string]$Description){
    foreach($n in 1..3){$v=&$Probe;if($v){return $v}}
    throw "Prüfung: Zeitüberschreitung im Test bei $Description."
}
function Invoke-Transport {
    param([string]$Method,[uri]$Uri,$Body,[hashtable]$Headers,[string]$OutFile,[switch]$Transfer,[string]$ContentType)
    if($Transfer){Test-TransferUri $Uri}else{Test-GraphUri $Uri}
    $r=@{status=200;mime='text/plain';value=$null}
    $route=[uri]::UnescapeDataString($Uri.PathAndQuery.Replace('/v1.0',''))
    $p=$route.Split('?')[0]; $request="$Method $p"
    [IO.File]::AppendAllText((Join-Path $PSScriptRoot 'log.txt'),"$Mode $request`n")
    $src='aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa'
    $dst='bbbbbbbb-1111-4444-8111-bbbbbbbbbbbb'
    $altSource='cccccccc-1111-4444-8111-cccccccccccc'
    $altTarget='dddddddd-1111-4444-8111-dddddddddddd'
    $isSecond=$env:FIXTURE_SERIES -and ($p.Contains($altSource) -or $p.Contains($altTarget) -or ($Method -eq 'POST' -and $p -eq '/teams' -and $Body.displayName -eq 'Zweiter Kurs') -or $job.team -eq $altTarget)
    if($isSecond){$src=$altSource;$dst=$altTarget}
    $users=@(foreach($i in 0..2){
        $role=@(); if($i -eq 0){$role=@('owner')}
        $id=if($Mode -in 'Export','Inventory'){"11111111-2222-4333-8444-55555555555$i"}else{"31111111-2222-4333-8444-55555555555$i"}
        @{id=$id;userId=$id;userPrincipalName="person$i@$(if($Mode -in 'Export','Inventory'){'alt'}else{'neu'}).example";userType='Member';accountEnabled=$true;roles=$role;displayName="Beispiel $i"}
    })
    if($isSecond){$users[2].roles=@('owner')}
    if($session.grading -and $env:FIXTURE_SERIES -and $TeacherByCourse){
        $teacherId=if($isSecond){2}else{0}
        if($TeacherAccount -ne $users[$teacherId].userPrincipalName){throw 'Prüfung: Falsches Lehrkraftkonto im Kurs.'}
    }
    $channels=@(@{id='general';displayName='Allgemein';membershipType='standard'},@{id='19:projekt@thread.tacv2';displayName='Labor';membershipType='private'},@{id='weitere';displayName='Pädagogik';membershipType='standard'},@{id='shared';displayName='Austausch';membershipType='shared'})
    $isTarget=$Mode -notin 'Export','Inventory'
    $shareActive=$env:FIXTURE_SERIES -and (!$isTarget -or ($Mode -eq 'Verify' -and !$env:FIXTURE_SHARE_ABSENT))
    if($isSecond){$channels[3].id='own-shared'}
    $hostName=if($isTarget){'ziel.sharepoint.com'}else{'quelle.sharepoint.com'}
    $siteId="$hostName,123,main"
    $siteUrl="https://$hostName/sites/main"
    $team=if($isTarget){$dst}else{$src}
    $main=@{id=$team;displayName='Testkurs';visibility='hiddenMembership';specialization='educationClass';memberSettings=@{allowCreatePrivateChannels=$false}}
    if($isSecond){$main.displayName='Zweiter Kurs'}
    if($env:FIXTURE_ADMIN){$main.displayName='Schulbüro';$main.specialization='none';$main.visibility='private'}
    if($env:FIXTURE_PUBLIC -and (!$isTarget -or ($job.done -and (Get-Step 'visibility')))){$main.visibility='public'}
    $storeApp=@{id='99999999-1111-4444-8111-999999909933';displayName='Schulkalender';distributionMethod='store'}
    $first=$users[0].id;$second=$users[1].id
    $documentGuid='11112222-1111-4444-8111-999999909933'
    $webDav='https://new.sharepoint.com/sites/main/Kanal/Aufgabe.docx'
    $post=@{id='m1';createdDateTime='2025-01-01T10:00:00Z';messageType='message';from=@{user=$users[0]};body=@{contentType='html';content='<img src="https://graph.microsoft.com/v1.0/teams/t/channels/c/messages/abc/hostedContents/zz/$value"><p>Versuch</p><at id="0">Sam</at><attachment id="at"></attachment>'};attachments=@(@{id='at';contentType='reference';name='Info';contentUrl='https://old.sharepoint.com/doc'});mentions=@(@{id=0;mentionText='Sam';mentioned=@{user=$users[1]}});reactions=@(@{user=@{user=$users[1]};reactionType='like';createdDateTime='2025-01-02T00:00:00Z'})}
    $reply=@{id='m2';createdDateTime='2025-01-01T10:01:00Z';messageType='message';replyToId='m1';from=@{user=$users[1]};body=@{contentType='text';content='Antwort'}}
    if($env:FIXTURE_FEDERATED){
        $foreigner=@{id='61111111-2222-4333-8444-555555555555';userIdentityType='federatedUser';displayName='Fremde Person'}
        $post.from.user.tenantId="$TenantId"
        $post.from.user.userIdentityType='aadUser'
        if(!$isTarget){
            $post.body.content+='<at id="1">Fremde Person</at>'
            $post.mentions+=@(@{id=1;mentionText='Fremde Person';mentioned=@{user=$foreigner}})
            $post.reactions=@(@{user=@{user=$foreigner};reactionType='heart';createdDateTime='2025-01-03T00:00:00Z'})+$post.reactions
            $reply.from.user=$foreigner
            $foreignRoot=@{id='m5';createdDateTime='2025-01-09T10:01:00Z';messageType='message';body=@{contentType='text';content='Nur im Original'}
                from=@{user=@{id=$first;tenantId='77777777-1111-4333-8444-555555555555';userIdentityType='aadUser'}}}
        }else{$post.body.content+='Fremde Person'}
        if($env:FIXTURE_FOREIGN_TARGET -and $isTarget){$post.from.user.tenantId='77777777-1111-4333-8444-555555555555'}
    }
    if($env:FIXTURE_CARDS){
        $post.body.content+='<attachment id="header"></attachment><attachment id="code"></attachment>'
        $post.attachments+=@(@{id='header';contentType='application/vnd.microsoft.card.announcement';content='{"title":"Elternabend","color":"blue"}'},
            @{id='code';contentType='application/vnd.microsoft.card.codesnippet';content='{"language":"text","code":"ABC\n123"}'})
        if($env:FIXTURE_BAD_CARD -and $isTarget){$post.attachments[2].content='{"code":"ABC"}'}
        $reply.body.contentType='html'
        $reply.body.content='<attachment id="m1"></attachment><p>Antwort</p>'
        $quoted=if($env:FIXTURE_BAD_QUOTE -and $isTarget){$second}else{$first}
        $reply.attachments=@(@{id='m1';contentType='messageReference';content=ConvertTo-Data @{messageId='m1';messagePreview='Versuch'
            messageSender=@{user=@{displayName=$users[0].displayName;id=$quoted;userIdentityType='aadUser'}}}})
    }
    $replyNext=@{id='m3';createdDateTime='2025-01-02T10:01:00Z';messageType='message';replyToId='m1';from=@{user=$users[1]};body=@{contentType='text';content='Nachtrag'}}
    if($env:FIXTURE_EDIT -and !$isTarget){$reply.body.content='Bearbeitung'}
    $eduResource=@{id='R1';resource=@{'@odata.type'='#microsoft.graph.educationWordResource';fileUrl='https://graph.microsoft.com/v1.0/drives/main/items/doc';displayName='Aufgabe.docx'}}
    if(!$isTarget -and $env:FIXTURE_HIDDEN){$eduResource.resource.fileUrl='https://graph.microsoft.com/v1.0/drives/courseFiles/items/doc'}
    if(!$isTarget -and $env:FIXTURE_OUTSIDE){$eduResource.resource.fileUrl='https://graph.microsoft.com/v1.0/drives/outside/items/doc'}
    $task=@{id='task';bucketId='bucket';title='Versuch';percentComplete=50;assignments=@{$second=@{}}}
    $canRead=$isTarget -and $job.done
    $published=$canRead -and (Get-Step 'publish/a1')
    $submitted=$canRead -and (Get-Step 'submit/a1/s1')
    $released=$canRead -and (Get-Step 'release/a1/s1')
    $addedWork=$canRead -and (Get-Step 'work-add/a1/s1/R1')
    $assignment=@{id='a1';status=$(if(!$isTarget -or $published){'assigned'}else{'draft'});displayName='Lesen';assignTo=@{'@odata.type'='#microsoft.graph.educationAssignmentIndividualRecipient';recipients=@($second)};instructions=@{content='<script>never()</script>';contentType='text'};dueDateTime='2026-01-01T10:00:00Z';allowStudentsToAddResourcesToSubmission=$true;resourcesFolderUrl='https://graph.microsoft.com/v1.0/drives/main/items/edu'}
    $submission=@{id='s1';status=$(if($released -or (!$isTarget -and $env:FIXTURE_RETURN)){'returned'}elseif(!$isTarget -or $submitted){'submitted'}else{'working'});recipient=@{userId=$second};resourcesFolderUrl='https://graph.microsoft.com/v1.0/drives/main/items/kurs'}
    if($isTarget -and $env:FIXTURE_WRONG_STUDENT){$submission.recipient.userId=$users[2].id}
    $vals=@()
    $obj=$null
    if($Mode -in 'Export','Inventory','Plan','Verify','NotebookPlan','RepairPlan' -and $Method -ne 'GET'){throw 'Source mutation'}
    if($Method -ne 'GET' -and $Mode -in 'Verify','Plan'){throw 'Read-only mutation'}
    if($Method -ne 'GET' -and $env:FIXTURE_RESUME -and $Mode -eq 'Import'){throw "duplicate mutation $route"}
    switch -Regex ($request){
        '^GET /teams$' {if(!$isTarget -or $env:FIXTURE_COLLISION){$vals=@($main)
                if($env:FIXTURE_SERIES){$vals+=@(@{id=$altSource;displayName='Zweiter Kurs'})}
            };break}
        '^GET /users/(?:person(\d)@(?:neu|alt).example|[0-9-]+(\d))$' {$obj=$users[[int]($Matches[1] ?? $Matches[2])];break}
        '^POST /teams$' {
            $script:rosterDone=$false;$script:channelRoster=@{};$script:finished=$false;$script:started=$false
            if($env:FIXTURE_ADMIN){
                if($Body.'template@odata.bind' -notlike "*'standard'*" -or $Body.visibility -ne 'private'){throw 'wrong internal team configuration'}
            }elseif($Body.'template@odata.bind' -notlike '*educationClass*' -or $Body.ContainsKey('visibility')){throw 'wrong class config'}
            if($Body.members[0].'user@odata.bind' -notlike "*$first*"){throw 'wrong team owner'}
            $r.status=202;$r.location="/teams('$dst')/operations('op')";return $r}
        '^GET /teams\(.+\)/operations\(.+\)$' {$obj=@{status='succeeded';targetResourceId=$dst};break}
        '^GET /teams/[^/]+$' {$obj=$main;break}
        '^PATCH /groups/[^/]+$' {
            if(!$env:FIXTURE_PUBLIC -or $Body.visibility -ne 'Public' -or $Mode -ne 'Finalize'){throw 'Unzulässige Freigabe.'}
            $r.status=204;break
        }
        '^GET /groups/[^/]+$' {$obj=@{id=$team;displayName=$main.displayName;groupTypes=@('Unified')};break}
        '^GET /groups/[^/]+/photo' {$r.status=404;break}
        '^GET /teams/[^/]+/primaryChannel$' {$obj=$channels[0];break}
        '^GET /teams/[^/]+/members$' {
            $vals=$users
            if($isTarget -and $Mode -in 'Plan','Prepare','Import' -and !$Resume -and !$script:rosterDone){$vals=@($users[0])}
            break
        }
        '^GET /teams/[^/]+/(allChannels|channels)$' {
            $vals=$channels
            if($isSecond -and $shareActive -and $p.EndsWith('/allChannels')){$vals+=@(@{id='shared';displayName='Austausch';membershipType='shared'})}
            if($isTarget -and $Mode -in 'Plan','Prepare','Import' -and !$Resume -and !$script:rosterDone){$vals=@($channels[0])}
            break
        }
        '^GET /teams/[^/]+/channels/([^/]+)$' {
            $which=$Matches[1]
            $obj=$channels|Where-Object {$_.id -eq $which}
            if($Mode -eq 'Verify' -or $env:FIXTURE_RESUME -or $script:finished -or ($Mode -eq 'Delta' -and !$script:started)){$obj.migrationMode='completed'}
            elseif($script:started){$obj.migrationMode='inProgress'}
            $obj.createdDateTime='2026-01-01T00:00:00Z'
            break
        }
        '^GET /teams/[^/]+/channels/([^/]+)/(members|allMembers)$' {
            $c=$Matches[1];$vals=$users[0..1]
            if($c -eq 'shared' -and $p.EndsWith('/allMembers') -and $shareActive){$vals=$users}
            if($env:FIXTURE_UNPLANNED -and $p.EndsWith('/allMembers')){$vals+=@(@{userId='falsch'})}
            if($isTarget -and $Mode -in 'Plan','Prepare','Import' -and !$Resume -and !$script:channelRoster[$c]){$vals=@($users[0])}
            if($isTarget -and $env:FIXTURE_LEAK -and $c -like '19:*'){$vals=$users}
            break
        }
        '^GET /teams/[^/]+/channels/([^/]+)/filesFolder$' {
            $which=$Matches[1]
            $d=switch($which){'general'{'main'} 'weitere'{'main'} 'shared'{'dshared'} 'own-shared'{'dshared'} default {'priv'}}
            $fid=if($d -eq 'main'){$which}else{'root'}
            $obj=@{id=$fid;name=$which;parentReference=@{driveId=$d}}
            break
        }
        '^GET /teams/[^/]+/channels/general/tabs$' {
            if($env:FIXTURE_ADMIN){
                if(!$isTarget){$vals=@(@{id='note-link';displayName='Notizen';teamsApp=@{id='com.microsoft.teamspace.tab.web'};configuration=@{contentUrl="$siteUrl/notes"}})}
                elseif(Get-Step 'tab/general/note-link'){
                    $restored=Get-Step 'restored/tab/general/note-link/neuertab'
                    if(!$env:FIXTURE_MISSING_TAB -or $restored.id){
                        $url=if($env:FIXTURE_WRONG_URL){"$siteUrl/andere"}else{"$siteUrl/notes"}
                        $vals=@(@{id=($restored.id ?? 'neuertab');displayName='Notizen';teamsApp=@{id='com.microsoft.teamspace.tab.web'};configuration=@{contentUrl=$url;websiteUrl=$url}})
                    }
                }
            }
            break
        }
        '^POST /teams/[^/]+/channels/general/tabs$' {
            if(!$env:FIXTURE_ADMIN -or $Body.configuration.contentUrl -ne "$siteUrl/notes" -or $session.delegated){throw 'URL der Registerkarte nicht übernommen.'}
            $obj=@{id=$(if($Mode -eq 'Repair'){'repairedtab'}else{'neuertab'})};break
        }
        '^GET /teams/[^/]+/channels/shared/sharedWithTeams$' {
            if($shareActive){$vals=@(@{id=$(if($isTarget){$altTarget}else{$altSource});displayName='Zweiter Kurs';isHostTeam=$false})}
            break
        }
        '^GET /teams/[^/]+/channels/shared/sharedWithTeams/[^/]+/allowedMembers$' {
            $vals=$users
            if($isTarget -and $env:FIXTURE_SHARE_WRONG){$vals+=@(@{userId='falsch'})}
            break
        }
        '^GET /teams/[^/]+/installedApps$' {
            if($env:FIXTURE_EXTRA_APP -and $isTarget){$vals=@(@{id='new-app';teamsApp=$storeApp;teamsAppDefinition=@{version='1.0'}});break}
            if(!$env:FIXTURE_APP){break}
            if($isTarget){
                $restored=$false
                if($job.done){
                    foreach($id in $job.done.Keys){
                        if($job.done[$id].id -ceq 'installed-again'){$restored=$true}
                    }
                }
                if(!$job.done -or !(Get-Step "app/$($storeApp.id)") -or ($env:FIXTURE_MISSING_APP -and !$restored)){break}
            }
            $v=if($env:FIXTURE_NEW_APP){'3.0'}else{'2.0'}
            $vals=@(@{id='installed';teamsApp=$storeApp;teamsAppDefinition=@{version=$v}})
            break
        }
        '^GET /appCatalogs/teamsApps/[^/]+$' {
            if(!$env:FIXTURE_APP -or $p.Split('/')[-1] -ne $storeApp.id){throw 'Fremder Katalogeintrag.'}
            if($env:FIXTURE_ORG_APP){$storeApp.distributionMethod='organization'}
            $obj=$storeApp;break
        }
        '^POST /teams/[^/]+/installedApps$' {
            if(!$env:FIXTURE_APP -or $Body.Count -ne 1 -or $Body.'teamsApp@odata.bind' -cne "$base/appCatalogs/teamsApps/$($storeApp.id)"){throw 'Ungültige Installation.'}
            $obj=@{id=$(if($Mode -eq 'Repair'){'installed-again'}else{'installed'})};break
        }
        '^GET /teams/[^/]+/channels/[^/]+/(tabs|sharedWithTeams)$' {break}
        '^GET /teams/[^/]+/tags$' {$vals=@(@{id='tg1';tagType='standard';displayName='Team A'});break}
        '^GET /teams/[^/]+/tags/tg1/members$' {$vals=@($users[1]);break}
        '^GET /teams/[^/]+/channels/19:.+/messages$' {$vals=@($post);if($env:FIXTURE_FEDERATED -and !$isTarget){$vals+=@($foreignRoot)};break}
        '^GET /teams/[^/]+/channels/[^/]+/messages$' {break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/hostedContents$' {$vals=@(@{id='zz'});break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/hostedContents/zz/\$value$' {$r.mime='image/png';[IO.File]::WriteAllBytes($OutFile,[byte[]]@(1,2,3));if($isTarget -and $env:FIXTURE_BADIMAGE){[IO.File]::WriteAllBytes($OutFile,[byte[]]@(9,8,7))};break}
        '^GET /teams/[^/]+/channels/.+/messages/m5/replies$' {$vals=@(@{id='m6';messageType='message';replyToId='m5';from=@{user=$users[1]};body=@{contentType='text';content='Antwort nur im Original'};createdDateTime='2025-01-09T10:03:00Z'});break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/replies$' {if($env:FIXTURE_FEDERATED -and $isTarget){break};$vals=@($reply);if($env:FIXTURE_REPLY_CHANGE -and !$isTarget -and ++$script:replyReads -gt 1){$vals+=@($replyNext)};if($env:FIXTURE_NEWPOST){$vals+=@($replyNext)};break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/replies/m3$' {$obj=$replyNext;break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/replies/m2/hostedContents$' {break}
        '^GET /teams/[^/]+/channels/.+/messages/m1/replies/m2$' {$obj=$reply;break}
        '^GET /teams/[^/]+/channels/.+/messages/m1$' {
            if($isTarget){
                $post.body.content=$post.body.content.Replace('<attachment id="at"></attachment>',('<attachment id="'+$documentGuid+'"></attachment>'))
                $post.attachments[0]=@{id=$documentGuid;contentType='reference';contentUrl=$webDav;name='Aufgabe.docx'}
                if($env:FIXTURE_BAD_REFERENCE){$post.attachments[0].contentUrl+='x'}
                if($env:FIXTURE_BAD_REACTION){$post.reactions[0].createdDateTime='2025-01-03T00:00:00Z'}
            }
            if($isTarget -and $env:FIXTURE_BADTEXT){$post.body.content='<p>Falscher Inhalt</p>'}
            $obj=$post;break
        }
        '^GET /groups/[^/]+/drives$' {
            $vals=@(@{id='main';name='Dokumente';driveType='documentLibrary'})
            if($route -like '*driveType,system*'){$vals+=@(@{id='courseFiles';name='Kursunterlagen';driveType='documentLibrary';system=@{}})}
            break
        }
        '^GET /groups/[^/]+/sites/root$' {$obj=@{id=$siteId;webUrl=$siteUrl};break}
        '^GET /sites/([^/]+)$' {$obj=@{id=$Matches[1];webUrl="https://$hostName/sites/$($Matches[1].Split(',')[-1])"};break}
        '^GET /sites/[^/]+/drives$' {break}
        '^GET /sites/([^/]+)/(lists|pages/microsoft.graph.sitePage)$' {
            if($env:FIXTURE_SITE -and $Matches[1] -eq $siteId -and $isTarget -and $Matches[2] -eq 'lists'){
                $vals=@(@{id='99999999-3333-4444-8111-999999999922';displayName='Seiten';list=@{template='documentLibrary'};webUrl="$siteUrl/SitePages"})
            }
            if($env:FIXTURE_SITE -and $Matches[1] -eq $siteId -and !$isTarget){
                if($Matches[2] -eq 'lists'){
                    $vals=@(@{id='99999999-3333-4444-8111-999999999911';displayName='Bestand';list=@{template='genericList'};webUrl="$siteUrl/Lists/Bestand"},@{id='99999999-3333-4444-8111-999999999912';displayName='Seiten';list=@{template='documentLibrary'};webUrl="$siteUrl/SitePages"})
                }else{$vals=@(@{id='99999999-3333-4444-8111-999999999913'})}
            }
            break
        }
        '^GET /sites/[^/]+/lists/[^/]+/columns$' {$vals=@(@{name='Title';displayName='Titel';text=@{allowMultipleLines=$false}},@{name='Anzahl';displayName='Anzahl';number=@{decimalPlaces='none'}});break}
        '^GET /sites/[^/]+/lists/[^/]+/items$' {$vals=@(@{id='9';fields=@{Title='Möbel';Anzahl=5;Attachments=$true}});break}
        '^POST /sites/[^/]+/lists$' {
            if($Body.columns[0].name -ne 'Anzahl'){throw 'column'}
            $obj=@{id='99999999-3333-4444-8111-999999999921';webUrl="$siteUrl/Lists/Bestand"};break
        }
        '^POST /sites/[^/]+/lists/[^/]+/items$' {if($Body.fields.Anzahl -ne 5){throw 'row'};$obj=@{id='9'};break}
        '^GET /sites/[^/]+/pages/[^/]+/microsoft.graph.sitePage$' {
            $level=if(!$isTarget -or (Get-Step 'page-published/99999999-3333-4444-8111-999999999913')){'published'}else{'checkout'}
            $obj=@{name='Kurs.aspx';id=$(if($isTarget){'99999999-3333-4444-8111-999999999923'}else{'99999999-3333-4444-8111-999999999913'});webUrl="$siteUrl/SitePages/Kurs.aspx";title='Kurs';pageLayout='article';publishingState=@{level=$level};canvasLayout=@{horizontalSections=@(@{layout='oneColumn'})}}
            if($env:FIXTURE_PAGE_DRIFT -and $isTarget){$obj.canvasLayout.horizontalSections[0].layout='twoColumns'}
            break
        }
        '^POST /sites/[^/]+/pages$' {if($Body.canvasLayout.horizontalSections[0].layout -ne 'oneColumn'){throw 'page'};$obj=@{id='99999999-3333-4444-8111-999999999923';webUrl="$siteUrl/SitePages/Kurs.aspx"};break}
        '^POST /sites/[^/]+/pages/99999999-3333-4444-8111-999999999923/microsoft.graph.sitePage/publish$' {
            if($Mode -ne 'Pages' -or !$ConfirmPagePublication){throw 'unexpected page publish'}
            break
        }
        '^GET /drives/([^/]+)$' {$obj=@{id=$Matches[1];name=$Matches[1];driveType='documentLibrary'};break}
        '^GET /drives/([^/]+)/list$' {$obj=@{id='99999999-3333-4444-8111-999999999999'};break}
        '^GET /drives/([^/]+)/root$' {$obj=@{id='root';parentReference=@{siteId="$hostName,123,$($Matches[1])"}};break}
        '^GET /drives/main/items/root/children$' {
            $vals=@(@{id='general';name='Allgemein';folder=@{childCount=1}},@{id='weitere';folder=@{childCount=0};name='Pädagogik'})
            if($env:FIXTURE_FILE_CHANGE -and !$isTarget -and ++$script:folderReads -gt 1){$vals+=@(@{id='changed';name='Spät hinzugefügt';file=@{size=18};size=18})}
            if($isTarget -and $env:FIXTURE_EXTRA_ROOT){$vals+=@(@{id='neues';name='Eigene Inhalte';folder=@{childCount=0}})}
            if($env:FIXTURE_SITE -and !($isTarget -and $env:FIXTURE_MISSING_ROOT)){$vals+=@(@{id='extra';name='Extern.txt';file=@{mimeType='text/plain'};size=3;eTag='1'})}
            break
        }
        '^PUT /drives/main/items/root:/Extern.txt:/content$' {$obj=@{id='extra';name='Extern.txt';size=3};break}
        '^GET /drives/main/items/general/children$' {
            if($env:FIXTURE_COURSE -and !$env:FIXTURE_NO_FOLDER){
                $vals+=@(@{id='classroom';name=$(if($isTarget){'Kursmaterialien'}else{'Class Materials'});folder=@{childCount=1};parentReference=@{id='general';driveId='main'}})
            }
            if(!$isTarget -or $Mode -eq 'Verify'){$vals+=@(@{id='doc';name='Aufgabe.docx';file=@{mimeType='text/plain'};size=3;eTag='1';webUrl='https://old.sharepoint.com/doc'})}
            break
        }
        '^GET /drives/main/items/classroom/children$' {
            if(!$isTarget -or ($job.done -and (Get-Step 'file/main/lesson'))){
                $vals=@(@{id='lesson';name='Stoff.pdf';file=@{mimeType='application/pdf'};size=3;eTag='1'})
            }
            if($env:FIXTURE_FOREIGN_MATERIAL){$vals+=@(@{id='school-new';name='Eigene Datei'})}
            break
        }
        '^PUT /drives/main/items/classroom:/Stoff.pdf:/content$' {
            if(!$env:FIXTURE_COURSE -or !(Get-Step 'file/main/classroom')){throw 'Fremder Kursordner.'}
            $obj=@{id='lesson';name='Stoff.pdf';size=3};break
        }
        '^GET /drives/priv/items/root/children$' {$vals=@(@{id='sub';name='Experimente';folder=@{childCount=1}});break}
        '^GET /drives/priv/items/sub/children$' {$vals=@(@{id='priv1';name='Privat.txt';file=@{mimeType='text/plain'};size=3;eTag='1'});break}
        '^GET /drives/(main/items/weitere|dshared/items/root)/children$' {break}
        '^GET /drives/priv/items/sub/permissions$' {
            $name=if($env:FIXTURE_SPECIAL){'Andere Person'}else{'Beispiel 0'}
            $who=if($env:FIXTURE_SPECIAL){$users[1].id}elseif(!$env:FIXTURE_NOID){$users[0].id}
            $vals=@(@{roles=@('read');grantedToV2=@{user=@{displayName=$name;id=$who}}});break
        }
        '^GET /drives/[^/]+/items/[^/]+/permissions$' {$vals=@(@{roles=@('read');grantedToV2=@{user=@{displayName='Beispiel 0';id=$users[0].id}}});break}
        '^GET /drives/([^/]+)/items/([^/]+)$' {
            $driveName=$Matches[1];$n=$Matches[2]
            $obj=@{id=$n;webUrl="https://new.sharepoint.com/$n";eTag='1';size=3;name=(@{doc='Aufgabe.docx';sub='Experimente';priv1='Privat.txt'})[$n];parentReference=@{id=(@{doc='general';sub='root';priv1='sub'})[$n]}}
            if($n -eq 'studentWork'){
                $obj.name='Aufgabe.docx';$obj.parentReference.id='kurs'
                $obj.eTag=if($env:FIXTURE_DRAFT_TOUCH){'andere'}else{'stand1'}
                break
            }
            if($n -eq 'classroom'){$obj.name='Kursmaterialien';$obj.folder=@{childCount=1};$obj.parentReference=@{id='general';driveId='main'}}
            if($n -eq 'lesson'){$obj.name='Stoff.pdf';$obj.parentReference.id='classroom'}
            $itemNo=(@{general=1;weitere=2;doc=3;sub=4;priv1=5;extra=6;classroom=7;lesson=8})[$n]
            $obj.sharepointIds=@{siteUrl="https://$hostName/sites/$driveName";siteId='123';webId=$driveName;listId='99999999-3333-4444-8111-999999999999';listItemId=$itemNo}
            if($n -eq 'doc' -and $isTarget -and $route -match 'webDavUrl'){
                $obj.eTag='"{'+$documentGuid+'},2"'
                $obj.sharepointIds.listItemUniqueId=$documentGuid
                $obj.webDavUrl=$webDav
            }
            if($n -eq 'priv1' -and $isTarget -and $script:placeholder){$obj.name=$script:placeholder;$obj.size=0}
            if($n -eq 'extra'){$obj.name='Extern.txt';$obj.parentReference.id='root'}
            break
        }
        '^GET /drives/[^/]+/items/([^/]+)/versions$' {
            $vals=@(@{id='1.0';size=3})
            if($env:FIXTURE_HISTORY -and $Matches[1] -eq 'doc'){
                $vals=@(@{id='2.0';size=3},@{id='1.0';size=3})
                if($env:FIXTURE_EXTRAVERSION -and $isTarget){$vals=@(@{id='3.0';size=3})+$vals}
            }
            break
        }
        '^GET /drives/[^/]+/items/([^/]+)/(versions/[12].0/)?content$' {
            if($Matches[1] -eq 'workOriginal' -or ($Matches[1] -eq 'studentWork' -and (Get-Step 'work-revision/a1/s1/R1'))){
                $bytes=if($env:FIXTURE_BAD_WORK){[byte[]]@(3,5,8)}else{[byte[]]@(2,5,7)}
                [IO.File]::WriteAllBytes($OutFile,$bytes);break
            }
            if($Matches[1] -eq 'doc' -and $env:FIXTURE_HISTORY -and ($Matches[2] -eq 'versions/1.0/' -or $script:oldContent)){
                if($env:FIXTURE_BADVERSION -and $isTarget){[IO.File]::WriteAllBytes($OutFile,[byte[]]@(8,8,9));break}
                [IO.File]::WriteAllBytes($OutFile,[byte[]]@(7,8,9));break
            }
            if($Matches[1] -eq 'priv1' -and $isTarget -and $script:isEmpty){[IO.File]::WriteAllBytes($OutFile,[byte[]]@());break}
            if($Matches[1] -like 'arch*'){[IO.File]::Copy((Join-Path $PSScriptRoot $Matches[1]),$OutFile,$true)}
            else{[IO.File]::WriteAllBytes($OutFile,[byte[]]@(1,2,3))}
            break
        }
        '^GET /groups/[^/]+/planner/plans$' {if(!$isTarget -or $Mode -eq 'Verify'){$vals=@(@{id='plan';title='Plan'})};break}
        '^GET /planner/plans/plan$' {$obj=@{id='plan';title='Plan'};break}
        '^GET /planner/plans/plan/buckets$' {$vals=@(@{id='bucket';name='A'});break}
        '^GET /planner/plans/plan/tasks$' {$vals=@($task);break}
        '^GET /planner/plans/plan/details$' {$obj=@{'@odata.etag'='123';categoryDescriptions=@{category1='wichtige Hinweise'}};break}
        '^GET /planner/tasks/task/details$' {$obj=@{'@odata.etag'='2';description='Info';checklist=@{check=@{title='1';isChecked=$false}};references=@{$(if($isTarget){'https%3A//new%2Esharepoint%2Ecom/doc'}else{'https%3A//old%2Esharepoint%2Ecom/doc'})=@{alias='A'}}};break}
        '^GET /education/classes/[^/]+$' {$obj=$main;break}
        '^GET /education/classes/[^/]+/members$' {$vals=$users;break}
        '^GET /education/classes/[^/]+/teachers$' {$vals=if($isSecond){,@($users[2])}else{,@($users[0])};break}
        '^GET /education/classes/[^/]+/assignmentSettings/grading(Categories|Schemes)$' {break}
        '^GET /education/classes/[^/]+/assignment(Settings|Defaults)$' {$obj=@{id='settings'};break}
        '^GET /education/classes/[^/]+/(assignmentCategories|assignments/a1/categories)$' {$vals=@(@{id='category';displayName='Fach'});break}
        '^GET /education/classes/[^/]+/assignments$' {
            if(!$isTarget -or $Mode -eq 'Verify' -or $published){$vals=@($assignment)}
            break
        }
        '^GET /education/classes/[^/]+/assignments/a1$' {$obj=$assignment;break}
        '^POST /education/classes/[^/]+/assignments/a1/publish$' {
            if(!$session.grading -or $Mode -ne 'Publish'){throw 'no teacher'}
            $obj=$assignment;break
        }
        '^GET /education/classes/[^/]+/assignments/a1/resources$' {$vals=@($eduResource);break}
        '^GET /education/classes/[^/]+/assignments/a1/rubric$' {$obj=@{id='rub';displayName='Raster';levels=@(@{levelId=$(if($isTarget){'oneZ'}else{'one'});displayName='Gut'});qualities=@(@{qualityId=$(if($isTarget){'qualZ'}else{'qual'});criteria=@(@{description=@{content='gut';contentType='text'}})})};break}
        '^POST /education/me/rubrics$' {if($Body.levels[0].levelId -or $Body.qualities[0].criteria[0].description.content -ne 'gut'){throw 'rubric'};$obj=@{id='newrub'};break}
        '^POST /education/classes/[^/]+/assignmentCategories$' {$obj=@{id='newcat'};break}
        '^POST /education/classes/[^/]+/assignments/a1/categories/\$ref$' {if($Body.'@odata.id' -notlike '*newcat'){throw 'category link'};$r.status=204;return $r}
        '^PUT /education/classes/[^/]+/assignments/a1/rubric/\$ref$' {if($Body.'@odata.id' -notlike '*newrub'){throw 'rubric link'};$r.status=204;return $r}
        '^GET /education/classes/[^/]+/assignments/a1/submissions$' {if(!$isTarget -or $published){$vals=@($submission)};break}
        '^GET /education/classes/[^/]+/assignments/a1/submissions/s1$' {$obj=$submission;break}
        '^GET /education/classes/[^/]+/assignments/a1/submissions/s1/(resources|submittedResources)$' {
            if($env:FIXTURE_LATER_WORK -and $Matches[1] -eq 'resources'){
                $eduResource.resource.fileUrl=if($isTarget){'https://graph.microsoft.com/v1.0/drives/main/items/studentWork'}else{'https://graph.microsoft.com/v1.0/drives/main/items/workOriginal'}
            }
            if($isTarget -and $env:FIXTURE_SAME_FILE -and $Matches[1] -eq 'submittedResources'){$eduResource.resource.fileUrl='https://graph.microsoft.com/v1.0/drives/main/items/studentWork'}
            if(!$isTarget -or $submitted -or ($addedWork -and $Matches[1] -eq 'resources')){$vals=@($eduResource)}
            break
        }
        '^POST /education/classes/[^/]+/assignments/a1/submissions/s1/resources$' {
            $want=if($env:FIXTURE_LATER_WORK){'studentWork'}else{'doc'}
            if(!$session.grading -or $Body.resource.fileUrl -ne "https://graph.microsoft.com/v1.0/drives/main/items/$want"){throw 'bad student file'}
            $obj=$eduResource;break
        }
        '^POST /education/classes/[^/]+/assignments/a1/submissions/s1/(submit|return)$' {
            if(!$session.grading -or !$addedWork){throw 'bad status'}
            $obj=$submission;break
        }
        '^GET /education/classes/[^/]+/assignments/a1/submissions/s1/outcomes$' {
            $mark=@{id='p';'@odata.type'='#microsoft.graph.educationPointsOutcome';points=$null}
            $comment=@{id='fb';'@odata.type'='#microsoft.graph.educationFeedbackOutcome';feedback=$null}
            $grid=@{id='grid';'@odata.type'='#microsoft.graph.educationRubricOutcome';rubricQualitySelectedLevels=@();rubricQualityFeedback=@()}
            if(!$isTarget -or (Get-Step 'grade/a1/s1/Points')){$mark.points=@{points=0}}
            if(!$isTarget -or (Get-Step 'grade/a1/s1/Feedback')){$comment.feedback=@{text=@{content='gut';contentType='text'}}}
            if(!$isTarget -or (Get-Step 'grade/a1/s1/Rubric')){$grid.rubricQualitySelectedLevels=@(@{columnId=$(if($isTarget){'oneZ'}else{'one'});qualityId=$(if($isTarget){'qualZ'}else{'qual'})})}
            if($released -or (!$isTarget -and $env:FIXTURE_RETURN)){
                $mark.publishedPoints=$mark.points;$comment.publishedFeedback=$comment.feedback;$grid.publishedRubricQualitySelectedLevels=$grid.rubricQualitySelectedLevels
                if(!$isTarget -or (Get-Step 'private/a1/s1/Feedback')){$comment.feedback=@{text=@{content='Privat';contentType='text'}}}
                if(!$isTarget -or (Get-Step 'private/a1/s1/Points')){$mark.points=@{points=9}}
                if(!$isTarget -or (Get-Step 'private/a1/s1/Rubric')){$grid.rubricQualityFeedback=@(@{qualityId=$(if($isTarget){'qualZ'}else{'qual'});feedback=@{content='Entwurf';contentType='text'}})}
                if($isTarget -and $env:FIXTURE_DRAFT_DRIFT){$comment.feedback=@{text=@{content='geändert';contentType='text'}}}
                if($isTarget -and $env:FIXTURE_PUBLIC_DRIFT){$mark.publishedPoints=@{points=9}}
            }
            if($env:FIXTURE_SOURCE_GRADE -and !$isTarget -and ++$script:gradeReads -gt 1){$mark.points=@{points=17}}
            if($env:FIXTURE_GRADE_DRIFT -and $isTarget){$mark.points=@{points=20}}
            $vals=@($mark,$comment,$grid);break
        }
        '^PATCH /education/classes/[^/]+/assignments/a1/submissions/s1/outcomes/(p|fb|grid)$' {
            $gradeId=$Matches[1]
            if(!$session.grading -or (ConvertTo-Data $Body) -match 'published'){throw 'wrong published grade'}
            if($Mode -eq 'PrivateDrafts'){
                if(!$released){throw 'draft before release'}
                if(($gradeId -eq 'fb' -and $Body.feedback.text.content -cne 'Privat') -or
                   ($gradeId -eq 'p' -and $Body.points.points -ne 9) -or
                   ($gradeId -eq 'grid' -and $Body.rubricQualityFeedback[0].qualityId -cne 'qualZ')){throw 'wrong draft'}
                $obj=@{id=$gradeId};break
            }
            if($Mode -ne 'Grades' -or (ConvertTo-Data $Body) -match 'Privat|Entwurf'){throw 'wrong grade'}
            if($Matches[1] -eq 'p' -and ($null -eq $Body.points.points -or $Body.points.points -ne 0)){throw 'wrong points'}
            if($Matches[1] -eq 'grid' -and $Body.rubricQualitySelectedLevels[0].columnId -ne 'oneZ'){throw 'wrong level'}
            $obj=$Body;break
        }
        '^GET /education/classes/[^/]+/modules$' {if(!$isTarget -or $Mode -eq 'Verify'){$vals=@(@{id='mod';displayName='Modul';status='draft'})};break}
        '^GET /education/classes/[^/]+/modules/mod/resources$' {
            $vals=@(@{id='modres';resource=@{'@odata.type'='#microsoft.graph.educationChannelResource';displayName='Allgemein';url="https://graph.microsoft.com/v1.0/teams/$team/channels/general"}})
            break
        }
        '^POST /education/classes/[^/]+/modules/mod/resources$' {
            if($Body.resource.url -ne "https://graph.microsoft.com/v1.0/teams/$dst/channels/general"){throw 'module resource'}
            $obj=@{id='modres'};break
        }
        '^GET /sites/([^/]+)/onenote/notebooks$' {
            if($env:FIXTURE_ADMIN -and $isTarget -and !(Get-Step 'notebook/quelle.sharepoint.com,123,main/nb')){break}
            if($Matches[1] -eq $siteId){$vals=@(@{id='nb';displayName='Kurs';links=@{oneNoteWebUrl=@{href="$siteUrl/notes"};oneNoteClientUrl=@{href="onenote:$siteUrl/SiteAssets/Kurs/"}}})}
            break
        }
        '^GET /sites/[^/]+/onenote/notebooks/nb$' {
            $obj=@{id='nb';displayName='Kurs';links=@{oneNoteClientUrl=@{href="onenote:$siteUrl/SiteAssets/Kurs/"}}};break
        }
        '^GET /sites/[^/]+/onenote/sections/(s|work)$' {
            $sec=$Matches[1]
            $notePath=if($sec -eq 's'){'Wissen.one'}else{'Beispiel/Notizen.one'}
            $client="onenote:$siteUrl/SiteAssets/Kurs/$notePath"
            if($env:FIXTURE_WRONG_NOTE_SITE){$client='onenote:https://fremd.sharepoint.com/sites/main/SiteAssets/Kurs/Wissen.one'}
            $obj=@{id=$sec;parentNotebook=@{id='nb'};links=@{oneNoteClientUrl=@{href=$client}}}
            break
        }
        '^GET /sites/[^/]+/onenote/notebooks/nb/sections$' {
            $vals=@(@{id='s';displayName='Wissen';links=@{oneNoteClientUrl=@{href="onenote:$siteUrl/SiteAssets/Kurs/Wissen.one#section-id=abc"}}})
            break
        }
        '^GET /sites/[^/]+/onenote/notebooks/nb/sectionGroups$' {
            if($env:FIXTURE_PRIVATEBOOK){
                $vals=@(@{id=$(if($isTarget){'pupil'}else{'schueler'});displayName=$(if($isTarget -and $env:FIXTURE_CHANGED_GROUP){'person2@neu.example'}else{$users[1].userPrincipalName})})
            }
            break
        }
        '^GET /sites/[^/]+/onenote/sectionGroups/[^/]+/sectionGroups$' {break}
        '^GET /sites/[^/]+/onenote/sectionGroups/[^/]+/sections$' {
            if(!$isTarget -or (Get-Step 'new-section/notebook/quelle.sharepoint.com,123,main/nb/group/schueler/section/arbeit')){
                $vals=@(@{id=$(if($isTarget){'work'}else{'arbeit'});displayName='Mein Unterricht';links=@{oneNoteClientUrl=@{href="onenote:$siteUrl/SiteAssets/Kurs/Beispiel/Notizen.one"}}})
            }
            break
        }
        '^POST /sites/[^/]+/onenote/sectionGroups/pupil/sections$' {
            if($Mode -ne 'Notebooks' -or !$session.delegated -or $Body.displayName -cne 'Mein Unterricht'){throw 'wrong notebook'}
            $obj=@{id='work';displayName=$Body.displayName};break
        }
        '^GET /sites/[^/]+/onenote/sections/(work|arbeit)/pages$' {
            foreach($n in 1,2){
                if(!$isTarget -or (Get-Step "notebook/quelle.sharepoint.com,123,main/nb/group/schueler/section/arbeit/page/pp$n")){
                    $vals+=@(@{id="pp$n";title="Notiz $n";order=$(if($env:FIXTURE_BAD_ORDER -and $isTarget){3-$n}else{$n})})
                }
            }
            break
        }
        '^POST /sites/[^/]+/onenote/sections/work/pages$' {
            $name=if(Get-Step "notebook/quelle.sharepoint.com,123,main/nb/group/schueler/section/arbeit/page/pp1"){'pp2'}else{'pp1'}
            if($Mode -ne 'Notebooks' -or !$session.delegated){throw 'wrong section'}
            $obj=@{id=$name};break
        }
        '^GET /sites/[^/]+/onenote/sections/s/pages$' {
            if(!$isTarget){$vals=@(@{id='pg';title='Notiz'})}
            elseif(Get-Step "notebook/quelle.sharepoint.com,123,main/nb/section/s/page/pg"){$vals=@(@{id='page';title='Notiz'})}
            break
        }
        '^GET /sites/[^/]+/onenote/pages/(pg|page|pp1|pp2)/content$' {[IO.File]::WriteAllText($OutFile,'<html><body><img src="https://graph.microsoft.com/v1.0/sites/site/onenote/resources/image/$value"></body></html>');break}
        '^GET /sites/[^/]+/onenote/resources/image/\$value$' {[IO.File]::WriteAllBytes($OutFile,[byte[]]@(3,4,5));$r.mime='image/png';break}
        '^PATCH /teams/[^/]+$' {$obj=@{ok=$true};break}
        '^POST /teams/[^/]+/members$' {$script:rosterDone=$true;$obj=@{id='added'};break}
        '^POST /teams/[^/]+/channels$' {
            $obj=$channels|Where-Object {$_.displayName -eq $Body.displayName}
            if($obj.membershipType -ne $Body.membershipType){throw 'wrong kind'}
            if($obj.membershipType -ne 'standard' -and $Body.members[0].'user@odata.bind' -notlike "*$first*"){throw 'owner'}
            break
        }
        '^POST /teams/[^/]+/channels/([^/]+)/members$' {
            if($Body.'user@odata.bind' -notlike "*$second*"){throw 'private leak'}
            $script:channelRoster[$Matches[1]]=$true;$obj=@{id='added'};break
        }
        '^POST /teams/[^/]+/channels/[^/]+/startMigration$' {$script:finished=$false;$script:started=$true;$r.status=204;return $r}
        '^POST /teams/[^/]+/channels/[^/]+/completeMigration$' {$script:finished=$true;$r.status=204;return $r}
        '^POST /teams/[^/]+/channels/[^/]+/messages$' {
            if($Body.from.user.id -ne $first -or $Body.mentions[0].mentioned.user.id -ne $second -or $Body.hostedContents[0].contentBytes -ne 'AQID' -or $Body.body.content -notlike '*../hostedContents/1/*' -or $Body.body.content -notlike "*$documentGuid*" -or $Body.attachments[0].contentUrl -cne $webDav -or $Body.attachments[0].id -cne $documentGuid -or $Body.reactions[0].user.user.id -ne $second){throw 'incomplete post'}
            if($env:FIXTURE_FEDERATED -and ($Body.mentions.Count -ne 1 -or $Body.reactions.Count -ne 1 -or $Body.body.content -notlike '*Fremde Person' -or
                $Body.body.content -match '<at id="1">' -or $Body.reactions[0].reactionType -ne 'like')){throw 'Föderierte Rolle fälschlich zugeordnet.'}
            if($env:FIXTURE_CARDS -and ($Body.attachments.Count -ne 3 -or $Body.attachments[2].contentType -notlike '*.codesnippet' -or
                $Body.attachments[1].content -notmatch 'Elternabend')){throw 'Karten fehlen im Import.'}
            $obj=$post;break
        }
        '^POST /teams/[^/]+/channels/[^/]+/messages/m1/replies$' {
            if($env:FIXTURE_FEDERATED){throw 'Föderierte Antwort darf nicht übertragen werden.'}
            if($Mode -eq 'Delta'){
                if($Body.body.content -ne 'Nachtrag'){throw 'duplicate reply'}
                $obj=$replyNext
            }else{
                if($env:FIXTURE_CARDS -and ($Body.attachments[0].id -ne 'm1' -or $Body.attachments[0].content -notmatch $first)){throw 'Autor oder Zitat im Import falsch.'}
                $obj=$reply
            }
            break
        }
        '^POST /teams/[^/]+/tags$' {$obj=@{id='tg1'};break}
        '^POST /drives/priv/items/root/children$' {$obj=@{id='sub';folder=@{childCount=0}};break}
        '^POST /drives/archive/items/[^/]+/children$' {$obj=@{id='dest';folder=@{childCount=0}};break}
        '^PUT /drives/archive/items/dest:/(.+):/content$' {
            $name=$Matches[1];$aid='arch'+(Get-Fingerprint $name)
            [IO.File]::WriteAllBytes((Join-Path $PSScriptRoot $aid),$Body)
            $obj=@{id=$aid;size=$Body.Length;name=$name};break
        }
        '^PUT /drives/priv/items/sub:/(Transfer-.+):/content$' {
            if($Body.Length){throw 'protected file leak'}
            $script:placeholder=$Matches[1];$script:isEmpty=$true
            $obj=@{id='priv1';name=$script:placeholder;size=0};break
        }
        '^PATCH /drives/priv/items/priv1$' {
            if(!$script:granted -or !$Headers['If-Match']){throw 'protected name leak'}
            $script:placeholder=$null;$obj=@{id='priv1';name=$Body.name;size=0};break
        }
        '^PUT /drives/priv/items/priv1/content$' {
            if(!$script:granted -or !$Headers['If-Match'] -or $Body[0] -ne 1){throw 'missing protected ACL'}
            $script:isEmpty=$false;$obj=@{id='priv1';name='Privat.txt';size=3};break
        }
        '^PUT /drives/main/items/studentWork/content$' {
            if($Mode -ne 'WorkCopies' -or $session.grading -or !$ConfirmWorkingCopies -or $Headers['If-Match'] -cne 'stand1' -or $Body[0] -ne 2){throw 'wrong work copy'}
            $obj=@{id='studentWork';name='Aufgabe.docx';size=3};break
        }
        '^PUT /drives/main/items/doc/content$' {
            if(!$script:oldContent -or !$Headers['If-Match'] -or $Body[0] -ne 1){throw 'wrong revision'}
            $script:oldContent=$false;$obj=@{id='doc';name='Aufgabe.docx';size=3};break
        }
        '^PUT /drives/(main/items/(general|edu|kurs):/Aufgabe.docx|priv/items/sub:/Privat.txt):/content$' {
            if($env:FIXTURE_HISTORY -and $p -like '*/general:*'){
                if($Body[0] -ne 7){throw 'not oldest first'}
                $script:oldContent=$true
            }
            $filename=$p.Split('/')[-2].TrimEnd(':')
            $id=if($filename -eq 'Privat.txt'){'priv1'}elseif($env:FIXTURE_LATER_WORK -and $p -like '*/kurs:*'){'studentWork'}else{'doc'}
            $obj=@{id=$id;size=$Body.Length;name=$filename;webUrl="https://new.sharepoint.com/$id"};break
        }
        '^POST /planner/plans$' {$obj=@{id='plan'};break}
        '^POST /planner/buckets$' {$obj=@{id='bucket'};break}
        '^POST /planner/tasks$' {if(!$Body.assignments[$second]){throw 'assignment'};$obj=$task;break}
        '^PATCH /planner/[^/]+/[^/]+/details$' {if(!$Headers['If-Match']){throw 'etag'};$obj=@{ok=$true};break}
        '^POST /education/classes/[^/]+/assignments$' {if($Body.assignTo.recipients[0] -ne $second){throw 'recipient'};$obj=@{id='a1';status='draft'};break}
        '^POST /education/classes/[^/]+/assignments/a1/resources$' {$obj=@{id='newR'};break}
        '^POST /education/classes/[^/]+/modules$' {$obj=@{id='mod';status='draft'};break}
        '^POST /sites/[^/]+/onenote/notebooks$' {
            if(!$session.delegated -or !$env:FIXTURE_ADMIN){throw 'Kein geschütztes Buch automatisch anlegen.'}
            $obj=@{id='nb';displayName='Kurs';links=@{oneNoteWebUrl=@{href="$siteUrl/notes"};oneNoteClientUrl=@{href="onenote:$siteUrl/SiteAssets/Kurs/"}}};break}
        '^POST /sites/[^/]+/onenote/notebooks/nb/sections$' {$obj=@{id='s'};break}
        '^POST /sites/[^/]+/onenote/sections/s/pages$' {
            if($Body.ReadAsStringAsync().Result -notlike '*name:part1*'){throw 'multipart'}
            $obj=@{id='page'};break
        }
        default{throw "Prüfung: Testantwort fehlt für $request"}
    }
    if($null -eq $obj){$obj=@{value=$vals}}
    $r.value=ConvertFrom-Json -AsHashtable -DateKind String -InputObject (ConvertTo-Data $obj)
    $r
}
$script:channelRoster=@{}
function Invoke-SP {
    param([string]$SiteUrl,[string]$Route,[string]$Method='GET',$Body,[string]$OutFile)
    if($Method -ne 'GET' -and $Mode -notin 'Import','Delta','Repair'){throw 'SP write outside target'}
    if($Method -ne 'GET' -and $Mode -eq 'Repair' -and $Route -notmatch '/(ensureuser|ValidateUpdateListItem)$'){throw 'SP unexpected repair'}
    if(!$cache.spoRoots[$SiteUrl]){throw 'SP site unconfirmed'}
    if($Method -ne 'GET' -and $env:FIXTURE_RESUME){throw 'SP duplicate write'}
    $name=if($Mode -in 'Export','Inventory'){'alt'}else{'neu'}
    $login="i:0#.f|membership|person1@$name.example"
    $state=$Mode -in 'Export','Verify','RepairPlan','Repair','Delta' -or $env:FIXTURE_RESUME -or $script:isolated -or ($job.done -and (Get-Step 'isolated/priv/priv1'))
    $custom=$env:FIXTURE_GRUPPE -and $SiteUrl -like '*/priv'
    $groupMeta=@{Id=$(if($Mode -eq 'Export'){17}else{29});Title='Laboraufsicht';AllowMembersEditMembership=$false;AllowRequestToJoinLeave=$false;AutoAcceptRequestToJoinLeave=$false;OnlyAllowMembersViewMembership=$true}
    $material=$Route -match '/items\(7\)' -and $env:FIXTURE_COURSE
    if($material -and $Method -ne 'GET'){throw 'Systemordner darf nicht bearbeitet werden.'}
    $specific=$Route -match '/items\(5\)' -and $env:FIXTURE_ACL
    switch -Regex ($Route){
        'GetFileByServerRelativePath\(' {
            if($Method -ne 'GET' -or $SiteUrl -notlike '*/main'){throw 'wrong section access'}
            $filePath=if($Route -match 'Beispiel%2FNotizen.one'){'Beispiel/Notizen.one'}elseif($Route -match 'Kurs%2FWissen.one'){'Wissen.one'}else{throw 'Fremder Abschnitt'}
            return @{ServerRelativeUrl="/sites/main/SiteAssets/Kurs/$filePath";Exists=$true;UniqueId=$(if($filePath -like 'Beispiel*'){'20000000-2222-4444-8111-999999909933'}else{'20000000-2222-4444-8111-999999909955'})}
        }
        "GetFileById\('20000000-2222-4444-8111-9999999099(33|55)'\)/ListItemAllFields" {
            return @{Id=([int]$Matches[1]);ParentList=@{Id='55555555-2222-4444-8111-999999909977'}}
        }
        'GetFolderByServerRelativePath\(' {
            if($Mode -ne 'Export' -or $Method -ne 'GET' -or $SiteUrl -notlike '*/main'){throw 'wrong notebook access'}
            $pathName='/sites/main/SiteAssets/Kurs'
            $isGroup=$Route -match 'Kurs%2FBeispiel'
            if($isGroup){$pathName+='/Beispiel'}
            if($Route -match '/ListItemAllFields'){return @{HTML_x0020_File_x0020_Type='OneNote.Notebook'}}
            if($Route -match '\/Files\?'){
                $fileName=if($isGroup){'Notizen.one'}else{'Inhalt.onetoc2'}
                $tag='abc'
                if($env:FIXTURE_NOTE_EDIT -and $script:zipDownloaded){$tag='xyz'}
                $files=@(@{Name=$fileName;ServerRelativeUrl="$pathName/$fileName";Length='4';ETag=$tag;TimeLastModified='2024-01-02T03:04:05Z';UniqueId=$(if($isGroup){'20000000-2222-4444-8111-999999909933'}else{'20000000-2222-4444-8111-999999909944'})})
                if(!$isGroup){$files+=@(@{Name='Wissen.one';ServerRelativeUrl="$pathName/Wissen.one";Length='4';ETag=$tag;TimeLastModified='2024-01-02T03:04:05Z';UniqueId='20000000-2222-4444-8111-999999909955'})}
                return @{value=$files}
            }
            if($Route -match '\/Folders\?'){
                if($isGroup -or !$env:FIXTURE_PRIVATEBOOK){return @{value=@()}}
                return @{value=@(@{UniqueId='20111111-2222-4444-8111-999999909954';Name='Beispiel';ServerRelativeUrl="$pathName/Beispiel"})}
            }
            return @{ItemCount=$(if($isGroup){1}elseif($env:FIXTURE_PRIVATEBOOK){3}else{2});UniqueId='20111111-3333-4444-8111-999999909954';Name='Kurs';ServerRelativeUrl=$pathName}
        }
        "GetFileById\('20000000-2222-4444-8111-9999999099(33|44|55)'\)" {
            if($Mode -ne 'Export' -or !$OutFile){throw 'bad raw note'}
            [IO.File]::WriteAllBytes($OutFile,[byte[]]@(1,2,3,[int]$Matches[1]))
            $script:zipDownloaded=$true
            return
        }
        '/getUserEffectivePermissions\(@user\)' {
            $decoded=[uri]::UnescapeDataString($Route)
            if($Method -ne 'GET' -or $decoded -notmatch ("@user='i:0#\.f\|membership\|person([012])@$name\.example'$")){throw 'Wrong identity for GetUserEffectivePermissions'}
            $userNo=$Matches[1]
            $low=if($userNo -eq '0'){4294967295L}elseif($SiteUrl -match '/(priv|dshared)$' -and $userNo -eq '2'){0L}else{3L}
            $high=if($userNo -eq '0'){2147483647L}else{0L}
            if($Mode -ne 'Export'){
                if($env:FIXTURE_EXPANDED -and $SiteUrl -like '*/priv' -and $userNo -eq '2'){$low=1L}
                if($env:FIXTURE_EXPANDED_FILE -and $specific -and $userNo -eq '1'){$high=4L}
                if($env:FIXTURE_REDUCED -and $specific -and $userNo -eq '1'){$low=1L}
            }
            if($Route -match '/items\(33\)' -and $userNo -eq '2'){
                $low=if($Mode -ne 'Export' -and $env:FIXTURE_NOTE_LEAK){1L}else{0L}
            }
            if($material -and $userNo -ne '0'){
                $low=if($env:FIXTURE_STUDENT_WRITE){7L}elseif($env:FIXTURE_STUDENT_NONE){0L}else{1L}
            }
            if($env:FIXTURE_EMPTY_MASK){return @{Low='0'}}
            $result=@{Low="$low";High="$high"}
            if($Mode -eq 'Export'){return @{GetUserEffectivePermissions=$result}}
            return $result
        }
        '^/web/associated(Owner|Member|Visitor)Group\?' {
            $role=$Matches[1]
            return @{Id=(@{Owner=4;Member=5;Visitor=6})[$role];Title="${role}s"}
        }
        '^/web/sitegroups\(17\)\?' {return $groupMeta}
        '^/web/sitegroups\?' {
            if($custom -and ((Get-Step "sp-group/$SiteUrl/17") -or $env:FIXTURE_BAD_GROUP)){return @{value=@($groupMeta)}}
            return @{value=@()}
        }
        '^/web/sitegroups$' {
            if(!$custom -or $Body.Title -cne $groupMeta.Title -or $Method -ne 'POST' -or !$Body.OnlyAllowMembersViewMembership){throw 'bad group'}
            return $groupMeta
        }
        '^/web/sitegroups\((17|29)\)/users' {
            if($Method -eq 'POST'){
                if(!$custom -or $Matches[1] -ne '29' -or $Body.LoginName -ne $login){throw 'bad group add'}
                return @{Id=22}
            }
            $all=@()
            if($Mode -eq 'Export' -or (Get-Step "sp-group/$SiteUrl/17/user/$login")){$all+=@(@{PrincipalType=1;LoginName=$login})}
            if($Mode -ne 'Export' -and $env:FIXTURE_BAD_GROUP){$all+=@(@{PrincipalType=1;LoginName='i:0#.f|membership|person2@neu.example'})}
            return @{value=$all}
        }
        '/sitegroups\(5\)/users' {
            if($SiteUrl -like '*/main'){
                $tenantTeam=if($Mode -eq 'Export'){$snapshot.sourceTeam}else{$job.team}
                $claim="c:0o.c|federateddirectoryclaimprovider|$tenantTeam"
                if($env:FIXTURE_CLAIM_DRIFT -and $Mode -ne 'Export'){$claim+='_o'}
                return @{value=@(@{Id=75;Title='Gruppe';LoginName=$claim;PrincipalType=4})}
            }
            $roster=@(@{Id=22;Title='Beispiel 1';PrincipalType=1;LoginName=$login})
            if($SiteUrl -like '*/priv' -and $Mode -ne 'Export'){
                if($env:FIXTURE_SITE_EXTRA){$roster+=@(@{Id=95;Title='Beispiel 2';PrincipalType=1;LoginName='i:0#.f|membership|person2@neu.example'})}
                if($env:FIXTURE_SITE_TEAM){$roster+=@(@{Id=96;Title='Gesamtes Team';PrincipalType=4;LoginName="c:0o.c|federateddirectoryclaimprovider|$($job.team)"})}
            }
            return @{value=$roster}
        }
        '^/web/RoleAssignments\?' {
            $assignments=@(@{Member=@{Id=5;PrincipalType=8;Title='Mitglieder'};RoleDefinitionBindings=@(@{Name='Bearbeiten';Id=99;RoleTypeKind=6;BasePermissions=@{High='3';Low='4'}})})
            if($env:FIXTURE_GRUPPE -and $SiteUrl -like '*/main' -and ($Mode -eq 'Export' -or ((Get-Step "web-grant/$SiteUrl/22/33") -and !$env:FIXTURE_NO_DIRECT))){
                $assignments+=@(@{Member=@{Id=22;Title='Beispiel 1';PrincipalType=1;LoginName=$login};RoleDefinitionBindings=@(@{Name='Lesen';Id=33;RoleTypeKind=2;BasePermissions=@{High='1';Low='2'}})})
            }
            return @{value=$assignments}
        }
        '/ensureuser' {return @{Id=22;LoginName=$Body.logonName}}
        '/roledefinitions' {return @{value=@(@{Id=33;RoleTypeKind=2;BasePermissions=@{High='1';Low='2'}})}}
        '/RoleAssignments\?' {
            if($material){
                $grantedTeam=if($Mode -eq 'Export'){$snapshot.sourceTeam}else{$job.team}
                $readers="c:0o.c|federateddirectoryclaimprovider|$grantedTeam"
                if($env:FIXTURE_OTHER_CLASS){$readers+='_o'}
                return @{value=@(@{Member=@{Id=77;Title='Kurs';PrincipalType=4;LoginName=$readers};RoleDefinitionBindings=@(@{Name='Lesen';Id=33;RoleTypeKind=2;BasePermissions=@{High='0';Low='1'}})})}
            }
            $rights=@(@{Member=@{Id=22;Title='Beispiel 1';PrincipalType=1;LoginName=$login};RoleDefinitionBindings=@(@{Name='Lesen';Id=33;RoleTypeKind=2;BasePermissions=@{High='1';Low='2'}})})
            if($custom){
                $rights+=@(@{Member=@{Id=$groupMeta.Id;Title=$groupMeta.Title;PrincipalType=8};RoleDefinitionBindings=@(@{Name='Lesen';Id=33;RoleTypeKind=2;BasePermissions=@{High='1';Low='2'}})})
            }
            if($Mode -ne 'Export' -and $env:FIXTURE_ACL_DRIFT){$rights[0].Member.LoginName='falschePerson'}
            return @{value=$rights}
        }
        '/breakroleinheritance' {$script:isolated=$true;return}
        '/roleassignments/addroleassignment\(principalid=29,roledefid=33\)' {if(!$custom){throw 'unexpected grant'};return}
        '/roleassignments/addroleassignment\(principalid=22,roledefid=33\)' {$script:granted=$true;return}
        'ReadSecurity' {return @{ReadSecurity=1;WriteSecurity=1;EnableAttachments=$true}}
        'AttachmentFiles/getByFileName' {[IO.File]::WriteAllBytes($OutFile,[byte[]]@(1,8,7));return}
        'AttachmentFiles/add' {if($Body[1] -ne 8){throw 'attachment'};return}
        'AttachmentFiles$' {return @{value=@(@{FileName='Test.pdf'})}}
        'HasUniqueRoleAssignments' {return @{HasUniqueRoleAssignments=[bool](($specific -and $state) -or $material)}}
        '^/web/siteusers/getbyid\(22\)\?\$select=LoginName$' {return @{LoginName=$login}}
        '\?\$select=AuthorId,EditorId,Created,Modified$' {
            $modified='2024-02-01T10:00:00Z'
            if($env:FIXTURE_BAD_METADATA -and $Route -match '/items\(3\)' -and !(Get-Step "restore-meta/$($batch.repairId)/main/doc")){
                $modified=if($env:FIXTURE_CHANGED_METADATA){'2002-02-01T10:00:00Z'}else{'2001-02-01T10:00:00Z'}
            }
            return @{AuthorId=22;EditorId=22;Created='2023-02-01T10:00:00Z';Modified=$modified}
        }
        'ValidateUpdateListItem' {
            if($Mode -eq 'Repair'){
                if($Body.formValues.Count -ne 1 -or $Body.formValues[0].FieldName -cne 'Modified' -or $Body.formValues[0].FieldValue -cne '2024-02-01T10:00:00Z'){throw 'wrong metadata patch'}
                return @{value=$Body.formValues}
            }
            if($Body.formValues[0].FieldValue -notlike '*person1@neu.example*'){throw 'wrong author'}
            return @{value=$Body.formValues}
        }
        default{throw "Prüfung: Fehlende SharePoint-Testantwort $Route"}
    }
}
