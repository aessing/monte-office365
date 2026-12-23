
function Get-SourcePlans {
    foreach($p in Get-Collection "/groups/$TeamId/planner/plans"){
        $uri="/planner/plans/$(ConvertTo-Segment $p.id)"
        $details=Get-Optional 'Plandetails' $p.id {Invoke-Graph "$uri/details"}
        $buckets=@(Get-Optional 'Planner-Buckets' $p.id {Get-Collection "$uri/buckets"})
        $tasks=@(Get-Optional 'Planner-Aufgaben' $p.id {
            foreach($task in Get-Collection "$uri/tasks"){
                if($task.assignments){
                    foreach($id in $task.assignments.psbase.Keys){Add-Person $id '' '' 'Planner'}
                }
                $td=Get-Optional 'Aufgabendetails' $task.id {Invoke-Graph "/planner/tasks/$(ConvertTo-Segment $task.id)/details"}
                if($task.conversationThreadId){Add-Issue 'Planner' $task.id 'Unterhaltung im Gruppenpostfach separat erhalten.'}
                @{info=$task;details=$td}
            }
        })
        $null=Get-Optional 'Planner-Ansichten' $p.id {Read-BoardFormats $tasks}
        @{info=$p;details=$details;buckets=$buckets;tasks=$tasks}
    }
}
function Get-CourseDriveIds([string]$Group){
    Assert-Condition ($Group -as [guid]) 'Kurs-ID fehlt.'
    # Das system-Feld bezieht die versteckten Bibliotheken der Klasse ein.
    # Andere Systeminhalte werden nicht als allgemeine Dateien übertragen.
    $key="course-libraries/$Group"
    if(!$cache.objects[$key]){
        $cache.objects[$key]=@(Get-Collection "/groups/$Group/drives?`$select=id,driveType,system"|Where-Object {$_.driveType -eq 'documentLibrary'}|ForEach-Object {$_.id})
    }
    $cache.objects[$key]
}
function Get-EduBinary($Resource){
    $fileUrl=$Resource.fileUrl ?? $Resource.file.odataid ?? $Resource.file.'@odata.id'
    if(!$fileUrl){return}
    $uri=[uri]$fileUrl
    if($uri.Host -ne 'graph.microsoft.com' -or $uri.AbsolutePath -notmatch '^/(?:v1\.0|beta)/drives/([^/]+)/items/([^/]+)/?$'){
        Add-Issue 'Lernmaterial' $Resource.displayName 'Keine unterstützte Graph-Datei. Verweis archiviert.' Fehler
        return
    }
    $driveId=[uri]::UnescapeDataString($Matches[1]); $fileId=[uri]::UnescapeDataString($Matches[2])
    if($cache.byFile["$driveId/$fileId"].content){return $cache.byFile["$driveId/$fileId"].content}
    $pathPart="/drives/$(ConvertTo-Segment $driveId)/items/$(ConvertTo-Segment $fileId)"
    # Kein Zugriff auf fremde Laufwerke über nutzergesteuerte URLs.
    if($driveId -cnotin @($snapshot.storage|ForEach-Object {$_.info.id}) -and $driveId -cnotin @(Get-CourseDriveIds $snapshot.sourceTeam)){
        Add-Issue 'Lernmaterial' $Resource.displayName 'Außerhalb der Teambibliotheken. Nur Verweis gesichert.' Fehler
        return
    }
    $blob=Get-Optional 'Lernmaterial' $Resource.displayName {Save-Blob "$pathPart/content"}
    if($CheckSourceChanges -and $blob.hash){
        $saved=$cache.courseFiles[$pathPart]
        Assert-Condition (!$saved -or $saved.hash -ceq $blob.hash) 'Inhalt einer Kursdatei während des Exports geändert.'
        $cache.courseFiles[$pathPart]=@{drive=$driveId;id=$fileId;hash=$blob.hash}
    }
    $blob
}
function Get-EduMaterials([string]$Uri){
    foreach($res in Get-Collection $Uri){
        @{info=$res;content=(Get-EduBinary $res.resource)}
    }
}
function Get-EducationData($Data) {
    $q="/education/classes/$TeamId"
    $class=Invoke-Graph $q
    $teacherList=@(Get-Optional 'Lehrkräfte' "$TeamId" {Get-Collection "$q/teachers"})
    $roster=@(Get-Optional 'Kursmitglieder' "$TeamId" {Get-Collection "$q/members"})
    foreach($who in $teacherList+$roster){Add-Person $who.id $who.displayName $who.userPrincipalName 'Kurs'}
    $assignments=@(Get-Optional 'Schulaufgaben' "$TeamId" {
        foreach($a in Get-Collection "$q/assignments"){
            $url="$q/assignments/$(ConvertTo-Segment $a.id)"
            foreach($id in $a.assignTo.recipients){Add-Person $id '' '' 'Aufgabe'}
            $mat=@(Get-Optional 'Aufgabenmaterial' $a.id {Get-EduMaterials "$url/resources"})
            $rubric=Get-Optional 'Bewertungsraster' $a.id {Invoke-Graph "$url/rubric" -Allow404}
            $categories=@(Get-Optional 'Aufgabenkategorien' $a.id {Get-Collection "$url/categories"})
            $subs=@(if($a.status -notin 'draft','scheduled'){
                Get-Optional 'Abgaben' $a.id {
                    foreach($s in Get-Collection "$url/submissions"){
                        Add-Person $s.recipient.userId '' '' 'Abgabe'
                        $sub="$url/submissions/$(ConvertTo-Segment $s.id)"
                        $work=@(Get-Optional 'Bearbeitungen' $s.id {Get-EduMaterials "$sub/resources"})
                        $submitted=@(Get-Optional 'Abgabedateien' $s.id {Get-EduMaterials "$sub/submittedResources"})
                        $outcomes=@(Get-Optional 'Noten und Feedback' $s.id {
                            foreach($o in Get-Collection "$sub/outcomes"){@{info=$o;content=(Get-EduBinary $o.feedbackResource)}}
                        })
                        @{info=$s;work=$work;submitted=$submitted;outcomes=$outcomes}
                    }
                }
            })
            @{info=$a;resources=$mat;categories=$categories;rubric=$rubric;submissions=$subs}
        }
    })
    $modules=@(Get-Optional 'Kursmodule' "$TeamId" {
        foreach($mod in Get-Collection "$q/modules"){
            $resources=@(Get-Optional 'Modulmaterial' $mod.id {Get-EduMaterials "$q/modules/$(ConvertTo-Segment $mod.id)/resources"})
            @{info=$mod;resources=$resources}
        }
    })
    $defaults=Get-Optional 'Aufgabenvorgaben' "$TeamId" {Invoke-Graph "$q/assignmentDefaults" -Allow404}
    $settings=Get-Optional 'Kurseinstellungen' "$TeamId" {Invoke-Graph "$q/assignmentSettings" -Allow404}
    $categories=@(Get-Optional 'Kategorien' "$TeamId" {Get-Collection "$q/assignmentCategories"})
    if($TeacherByCourse){
        $TeacherAccount=Get-CourseTeacher $TeamId @($teacherList|ForEach-Object {$_.userPrincipalName})
    }
    $gradeCatalog=Get-GradeCatalog $q $assignments $teacherList
    Add-Issue 'Kurs' "$TeamId" 'Zuerst Entwürfe. Für Veröffentlichung, Abgaben, Bewertungen und Rückgabe die Fachschritte als Lehrkraft prüfen. Historische Vorgänge bleiben im Archiv.' Info
    [ordered]@{class=$class;teachers=$teacherList;members=$roster;assignments=$assignments;modules=$modules;settings=$settings;defaults=$defaults;categories=$categories;grades=$gradeCatalog}
}
function Get-PageBundle($Page,[string]$NotebookBase){
    $html=Save-Blob "$NotebookBase/pages/$(ConvertTo-Segment $Page.id)/content?includeIDs=true"
    $text=[IO.File]::ReadAllText((Get-BlobPath $html.hash))
    $assets=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new()
    foreach($m in [regex]::Matches($text,'(?i)(?:src|data|data-fullres-src)\s*=\s*["'']([^"'']+)["'']')){
        $src=[Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
        if(!$seen.Add($src)){continue}
        if($src -match '(?i)/onenote/resources/([^/?#]+)/\$value'){
            $resource=[uri]::UnescapeDataString($Matches[1])
            $bin=Get-Optional 'OneNote-Anlage' $Page.id {Save-Blob "$NotebookBase/resources/$(ConvertTo-Segment $resource)/`$value"}
            $assets.Add(@{url=$src;content=$bin})
        }else{Add-Issue 'OneNote' $Page.id 'Externe Ressource nur als Verweis.'}
    }
    @{info=$Page;html=$html;assets=$assets.ToArray()}
}
function Get-NoteTree([string]$BasePath,[string]$Parent,[int]$Depth=0) {
    Assert-Condition ($Depth -lt 24) 'OneNote-Hierarchie zu tief.'
    $sections=@(Get-Optional 'OneNote-Abschnitte' $Parent {
        foreach($s in Get-Collection "$Parent/sections"){
            $pages=@(Get-Optional 'OneNote-Seiten' $s.id {
                foreach($pg in Get-Collection "$BasePath/sections/$(ConvertTo-Segment $s.id)/pages?pagelevel=true"){
                    Get-Optional 'OneNote-Inhalt' $pg.id {Get-PageBundle $pg $BasePath}
                }
            })
            @{info=$s;pages=$pages}
        }
    })
    $groups=@(Get-Optional 'OneNote-Abschnittsgruppen' $Parent {
        foreach($g in Get-Collection "$Parent/sectionGroups"){
            @{info=$g;tree=(Get-NoteTree $BasePath "$BasePath/sectionGroups/$(ConvertTo-Segment $g.id)" ($Depth+1))}
        }
    })
    @{sections=$sections;groups=$groups}
}
function Get-SourceNotebooks($Data){
    if($SkipNotes){Add-Issue 'OneNote' "$TeamId" 'Auf Anforderung ausgelassen.';return}
    Assert-Condition $session.public 'NotesClientId für delegierten Export fehlt.'
    $session.delegated=$true
    try {
        $null=Get-GraphToken
        foreach($site in $Data.sites){
            $prefix="/sites/$(ConvertTo-Segment $site.info.id)/onenote"
            Get-Optional 'Notizbücher' $site.info.id {
                foreach($b in Get-Collection "$prefix/notebooks"){
                    $tree=Get-NoteTree $prefix "$prefix/notebooks/$(ConvertTo-Segment $b.id)"
                    @{siteId=$site.info.id;info=$b;tree=$tree}
                }
            }
        }
        Add-Issue 'OneNote' "$TeamId" 'Nur für das angemeldete Konto sichtbare Seiten. Kursbereiche, Berechtigungen, Freihand und interne Verknüpfungen separat prüfen.' Info
    }finally{$session.delegated=$false}
}
function New-Snapshot {
    [ordered]@{format=1;exportId=[guid]::NewGuid().ToString();sourceTenant="$TenantId";sourceTeam="$TeamId"
        started=[datetime]::UtcNow.ToString('o');demo=$false;members=@();channels=@();storage=@();sites=@();people=@()
        plans=@();education=$null;notes=@();tags=@();apps=@();issues=@();blobs=@{}}
}
function Export-TeamData($Data) {
    $q="/teams/$TeamId"
    $Data.team=Invoke-Graph $q
    Assert-Condition $Data.team.specialization 'Graph liefert keinen Teamtyp. Kursstatus nicht eindeutig.'
    Assert-Condition ($Data.team.id -eq "$TeamId") 'Quellteam-ID stimmt nicht.'
    $Data.primaryId=(Invoke-Graph "$q/primaryChannel").id
    $Data.members=@(Get-Collection "$q/members")
    Add-Participants $Data.members 'Team'
    $Data.group=Get-Optional 'Gruppe' "$TeamId" {Invoke-Graph "/groups/$TeamId`?`$select=id,displayName,description,visibility,groupTypes,classification,assignedLabels,resourceProvisioningOptions,mailNickname"}
    $Data.photo=Get-Optional 'Teambild' "$TeamId" {Save-Blob "/groups/$TeamId/photo/`$value"} -NotFoundOK
    $Data.apps=@(Get-Optional 'Apps' "$TeamId" {Get-Collection "$q/installedApps?`$expand=teamsApp,teamsAppDefinition"})
    $Data.tags=@(Get-Optional 'Tags' "$TeamId" {
        foreach($tag in Get-Collection "$q/tags"){
            $tm=@(Get-Collection "$q/tags/$(ConvertTo-Segment $tag.id)/members")
            foreach($o in $tm){Add-Person $o.userId $o.displayName '' 'Tag'}
            @{info=$tag;members=$tm}
        }
    })
    $Data.channels=@(Get-SourceChannels $Data)
    $Data.storage=@(Get-Optional 'SharePoint' "$TeamId" {Get-Storage $Data})
    Set-FileScope $Data
    $Data.plans=@(Get-Optional 'Planner' "$TeamId" {Get-SourcePlans})
    if($Data.team.specialization -eq 'educationClass'){
        $Data.education=Get-Optional 'Kursdaten' "$TeamId" {Get-EducationData $Data}
    }
    if($SkipVersions){Add-Issue 'Versionen' "$TeamId" 'Auf Anforderung ausgelassen.'}
    $uIndex=0
    foreach($person in $cache.persons.Values){
        Show-Activity 'Quellkonten' (++$uIndex) $cache.persons.Count
        $user=Get-Optional 'Benutzer' $person.id {Invoke-Graph "/users/$(ConvertTo-Segment $person.id)?`$select=id,userPrincipalName,displayName,userType" -Allow404}
        if($user){$person.name=$user.displayName; $person.upn=$user.userPrincipalName; $person.type=$user.userType}
        else {Add-Issue 'Identität' $person.id 'Quellkonto nicht auflösbar. Identität vor Zuordnung klären.'}
    }
    if($CheckEffectiveAccess){
        $null=Get-Optional 'Effektive Rechte' "$TeamId" {Save-EffectiveScopes $Data}
    }
    Show-Activity 'OneNote' -Now
    $Data.notes=@(Get-Optional 'OneNote' "$TeamId" {Get-SourceNotebooks $Data})
    if($SharePoint -and $Data.notes.Count){Save-OriginalNotebooks $Data}
    if($CheckEffectiveAccess -and $Data.notes.Count -and !$job.errors){$null=Get-Optional 'Notizrechte' "$TeamId" {Save-SectionAccess $Data}}
    if($CheckSourceChanges -and !$job.errors){$null=Get-Optional 'Quellvergleich' "$TeamId" {Test-SourceChanges $Data}}
    # Nachkontrolle, damit eine während des Exports geänderte Mitgliedschaft auffällt.
    $null=Get-Optional 'Abschlusskontrolle' "$TeamId" {
        Assert-Condition ((Get-RosterKey $Data.members) -ceq (Get-RosterKey @(Get-Collection "$q/members"))) 'Teamrechte während des Exports geändert.'
        $ids=@(Get-Collection "$q/channels"|ForEach-Object {$_.id}|Sort-Object)
        Assert-Condition (($ids -join '|') -ceq (@($Data.channels|ForEach-Object {$_.info.id}|Sort-Object) -join '|')) 'Kanäle während des Exports geändert.'
        foreach($ch in $Data.channels){
            if($ch.info.membershipType -ne 'standard'){
                $current=@(Get-Collection "$q/channels/$(ConvertTo-Segment $ch.info.id)/members")
                Assert-Condition ((Get-RosterKey $current) -ceq (Get-RosterKey $ch.members)) "Kanalrechte geändert ($($ch.info.id))."
            }
        }
    }
    Add-Issue 'Umfang' "$TeamId" 'Änderungen während des Exports können fehlen. Apps, Sonderrechte, Versionen und Einstellungen mit der Quelle vergleichen.' Info
}
