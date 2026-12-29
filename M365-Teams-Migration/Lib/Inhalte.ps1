
function Import-Tags($Data) {
    $q="/teams/$($job.team)/tags"
    foreach($tag in $Data.tags){
        $old=$tag.info.id
        if($tag.info.tagType -and $tag.info.tagType -ne 'standard'){Add-Issue 'Tag' $old 'Automatischer Tag nur archiviert.';continue}
        $members=@(foreach($m in $tag.members){@{userId=(Get-TargetUser $m.userId).id}})
        $payload=Select-Fields $tag.info @('displayName','description')
        $payload.members=@($members|Select-Object -First 25)
        $new=Invoke-Step "tag/$old" {Invoke-Graph $q POST $payload}
        $cache.ids[$old]=$new.id
        foreach($extra in $members|Select-Object -Skip 25){
            $null=Invoke-Step "tag/$old/$($extra.userId)" {Invoke-Graph "$q/$(ConvertTo-Segment $new.id)/members" POST $extra}
        }
    }
}
function Set-PlannerDetails([string]$Uri,$Changes,[string]$Key){
    if(!$Changes.Count){return}
    $null=Invoke-Step $Key {
        $current=Invoke-Graph $Uri
        Assert-Condition $current.'@odata.etag' 'Planner-ETag fehlt.'
        Invoke-Graph $Uri PATCH $Changes -Headers @{'If-Match'=$current.'@odata.etag'}
    }
}
function Convert-TaskDetails($Details,[switch]$Write,$Current,$Name) {
    $patch=Select-Fields $Details @('description','previewType')
    if($patch.description){$patch.description=Convert-Links $patch.description}
    if($Details.checklist.psbase.Count){
        $patch.checklist=@{}
        $keys=[hashtable]::new([StringComparer]::Ordinal)
        foreach($key in $Details.checklist.psbase.Keys){
            if($key -match '^@'){continue}
            $cp=Select-Fields $Details.checklist[$key] @('title','isChecked')
            $cp['@odata.type']='#microsoft.graph.plannerChecklistItem'
            $patch.checklist[$key]=$cp
            $keys[$key]=$key
        }
        Set-DetailRanks $Details.checklist $patch.checklist $keys orderHint -Write:$Write -Current $Current.checklist -Name $Name
    }
    if($Details.references.psbase.Count){
        $patch.references=[hashtable]::new([StringComparer]::Ordinal)
        $keys=[hashtable]::new([StringComparer]::Ordinal)
        foreach($key in $Details.references.psbase.Keys){
            if($key -match '^@'){continue}
            $url=Convert-Links ([uri]::UnescapeDataString($key))
            $encoded=$url.Replace('%','%25').Replace('.','%2E').Replace(':','%3A').Replace('@','%40').Replace('#','%23')
            $ref=Select-Fields $Details.references[$key] @('alias','type')
            $ref['@odata.type']='#microsoft.graph.plannerExternalReference'
            Assert-Condition (!$patch.references.ContainsKey($encoded)) 'Mehrere Planner-Anlagen verweisen auf dieselbe Zieldatei.'
            $patch.references[$encoded]=$ref
            $keys[$key]=$encoded
        }
        Set-DetailRanks $Details.references $patch.references $keys previewPriority -Write:$Write -Current $Current.references -Name $Name
    }
    $patch
}
function Import-Plans($Data){
    foreach($p in $Data.plans){
        $old=$p.info.id
        $plan=Invoke-Step "plan/$old" {Invoke-Graph '/planner/plans' POST @{title=$p.info.title;container=@{url="$base/groups/$($job.team)"}}}
        $cache.ids[$old]=$plan.id
        Register-PlanLink plan $old $plan.id
        $categories=Select-Fields $p.details @('categoryDescriptions')
        Set-PlannerDetails "/planner/plans/$(ConvertTo-Segment $plan.id)/details" $categories "categories/$old"
        foreach($b in $p.buckets|Sort-Object orderHint -Descending){
            $bucket=Invoke-Step "bucket/$old/$($b.id)" {
                Invoke-Graph '/planner/buckets' POST @{name=$b.name;planId=$plan.id;orderHint=' !'}
            }
            $cache.ids[$b.id]=$bucket.id
        }
        foreach($t in $p.tasks|Sort-Object {$_.info.orderHint} -Descending){
            $src=$t.info
            $taskBody=Select-Fields $src @('title','startDateTime','dueDateTime','percentComplete','priority','appliedCategories')
            $taskBody.planId=$plan.id
            if($src.bucketId){
                $taskBody.bucketId=$cache.ids[$src.bucketId]
                Assert-Condition $taskBody.bucketId 'Planner-Bucket fehlt.'
            }
            if($src.assignments.psbase.Count){
                $taskBody.assignments=@{}
                foreach($id in $src.assignments.psbase.Keys){
                    if($id -notin $Data.members.userId){
                        Add-Issue 'Planner-Zuweisung' $src.id 'Person außerhalb des Teams. Zuweisung nur im Archiv.'
                        continue
                    }
                    $mapped=(Get-TargetUser $id).id
                    $taskBody.assignments[$mapped]=@{'@odata.type'='#microsoft.graph.plannerAssignment';orderHint=' !'}
                }
            }
            $task=Invoke-Step "task/$old/$($src.id)" {Invoke-Graph '/planner/tasks' POST $taskBody}
            $cache.ids[$src.id]=$task.id
            Register-PlanLink task $src.id $task.id
        }
    }
    # Erst alle Aufgaben-IDs auflösen, damit auch Verweise auf spätere Aufgaben stimmen.
    foreach($p in $Data.plans){
        $old=$p.info.id
        foreach($t in $p.tasks){
            $taskId=(Get-Step "task/$old/$($t.info.id)").id
            $changes=Convert-TaskDetails $t.details -Write -Name $t.info.title
            Set-PlannerDetails "/planner/tasks/$(ConvertTo-Segment $taskId)/details" $changes "details/$old/$($t.info.id)"
        }
        Sync-PlannerLayout $p -Write
    }
}
function Import-Materials([string]$Route,$Materials,[string]$Key,[switch]$Module){
    $folder=$null
    foreach($material in $Materials){
        $object=$material.info
        $r=$object.resource
        $part="$Key/$($object.id)"
        $newResource=Select-Fields $r @('@odata.type','displayName')
        if($material.content.hash){
            if(!$folder){
                $null=Invoke-Step "edu-folder/$Key" {
                    $settings=Invoke-Graph $Route
                    if(!$settings.resourcesFolderUrl){$null=Invoke-Graph "$Route/setUpResourcesFolder" POST}
                    @{ok=$true}
                }
                $folder=Wait-Graph {(Invoke-Graph $Route).resourcesFolderUrl} 'Materialordner'
                $ref=Get-EduAddress @{fileUrl=$folder}
                $drive=$ref.drive;$item=$ref.id
            }
            $file=Invoke-Step "edu-file/$part" {Send-DriveFile $drive $item $r.displayName (Get-BlobPath $material.content.hash)}
            Test-RemoteFile $drive $file.id $material.content.hash
            $url="$base/drives/$drive/items/$($file.id)"
            if($r.'@odata.type' -like '*educationFileResource' -or ($Module -and $r.'@odata.type' -match 'education(Word|Excel)Resource$')){
                $newResource.file=@{odataid=$url}
            }else{$newResource.fileUrl=$url}
        }elseif($r.'@odata.type' -like '*educationLinkResource' -and $r.link){
            $newResource.link=Convert-Links $r.link
        }elseif($Module -and $r.'@odata.type' -like '*educationChannelResource' -and $r.url -match '/teams/([^/]+)/channels/([^/?]+)'){
            $sourceId=[uri]::UnescapeDataString($Matches[2])
            $channel=$cache.channels[$sourceId]
            if($Matches[1] -ne $snapshot.sourceTeam -or !$channel -or $channel.kind -ne 'standard'){
                Add-Issue 'Modulverknüpfung' $part 'Fremder, privater oder geteilter Kanal. Verweis nur archiviert.'
                continue
            }
            $newResource.url="$base/teams/$($job.team)/channels/$($channel.id)"
        }elseif($Module -and $r.'@odata.type' -like '*educationLinkedAssignmentResource' -and $r.url -match '/assignments/([^/?]+)'){
            $aid=$cache.ids[$Matches[1]]
            if(!$aid){Add-Issue 'Modulverknüpfung' $part 'Verknüpfte Aufgabe fehlt. Nur Archiv.';continue}
            $newResource.url="$base/education/classes/$($job.team)/assignments/$aid"
        }else{
            Add-Issue 'Lernmaterial' $part 'Unbekannter Ressourcentyp, externer Inhalt oder unvollständiges Material. Nur Archiv.'
            continue
        }
        $request=@{resource=$newResource}
        if(!$Module -and $null -ne $object.distributeForStudentWork){$request.distributeForStudentWork=$object.distributeForStudentWork}
        $null=Invoke-Step "resource/$part" {Invoke-Graph "$Route/resources" POST $request}
    }
}
function Import-Education($Data){
    if(!$Data.education){return}
    $prefix="/education/classes/$($job.team)"
    foreach($a in $Data.education.assignments){
        $in=$a.info
        $request=Get-AssignmentRequest $a
        $new=Invoke-Step "assignment/$($in.id)" {
            $draft=Invoke-Graph "$prefix/assignments" POST $request
            Assert-Condition ($draft.status -eq 'draft') 'Aufgabe ist kein Entwurf.'
            $draft
        }
        $cache.ids[$in.id]=$new.id
        Register-Link $in.webUrl $new.webUrl
        Import-Materials "$prefix/assignments/$(ConvertTo-Segment $new.id)" $a.resources "assignment/$($in.id)"
    }
    foreach($mod in $Data.education.modules){
        $new=Invoke-Step "module/$($mod.info.id)" {
            $draft=Invoke-Graph "$prefix/modules" POST (Select-Fields $mod.info @('displayName','description'))
            Assert-Condition ($draft.id -and $draft.status -eq 'draft') 'Kursmodul ist kein Entwurf.'
            $draft
        }
        Import-Materials "$prefix/modules/$(ConvertTo-Segment $new.id)" $mod.resources "module/$($mod.info.id)" -Module
    }
}
