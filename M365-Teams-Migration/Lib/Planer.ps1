# Die Sortierzeichenfolgen sind nur innerhalb einer Liste vergleichbar.
# Bei Planner ist die Ordinalreihenfolge maßgeblich, nicht die Sprache des PCs.
function Get-OrdinalSequence($Rows,[string]$Property){
    $rank=[Collections.Generic.SortedDictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($part in $Rows){
        $hint=[string]$part.$Property
        if(!$hint -or $hint -match '[^\x20-\x7e]' -or $rank.ContainsKey($hint)){return}
        $rank.Add($hint,$part)
    }
    foreach($entry in $rank.Values){$entry}
}
function Read-BoardFormats($Tasks){
    if($Tasks.Count -lt 2){return}
    foreach($task in $Tasks){
        $uri="/planner/tasks/$(ConvertTo-Segment $task.info.id)"
        $formats=[ordered]@{}
        foreach($view in 'bucketTaskBoardFormat','progressTaskBoardFormat','assignedToTaskBoardFormat'){
            $result=Invoke-Graph "$uri/$view" -Allow404
            if($result){
                $formats[$view]=Select-Fields $result @('orderHint','orderHintsByAssignee','unassignedOrderHint')
            }
        }
        $task.layout=$formats
    }
}
function Add-BoardOrder($Lists,$Group,$SourceId,$TargetId,$Path,$Hint,$Field='orderHint',$User=''){
    if(!$Lists.Contains($Group)){$Lists[$Group]=[Collections.Generic.List[object]]::new()}
    Assert-Condition $TargetId 'Ziel-ID für Planner-Reihenfolge fehlt.'
    $Lists[$Group].Add(@{source=$SourceId;id=$TargetId;uri=$Path;original=$Hint;property=$Field;account=$User})
}
function Get-PlanOrders($Plan){
    $lists=[ordered]@{}
    $pidSource=$Plan.info.id
    foreach($bucket in $Plan.buckets){
        $destId=(Get-Step "bucket/$pidSource/$($bucket.id)").id
        Add-BoardOrder $lists 'Buckets' $bucket.id $destId "/planner/buckets/$(ConvertTo-Segment $destId)" $bucket.orderHint
    }
    foreach($t in $Plan.tasks){
        $src=$t.info
        $target=(Get-Step "task/$pidSource/$($src.id)").id
        $path="/planner/tasks/$(ConvertTo-Segment $target)"
        Add-BoardOrder $lists 'Aufgaben' $src.id $target $path $src.orderHint
        if(!$t.layout){continue}
        $progress=if($src.percentComplete -eq 100){'erledigt'}elseif($src.percentComplete -gt 0){'aktiv'}else{'offen'}
        Add-BoardOrder $lists "Bucket/$($src.bucketId)" $src.id $target "$path/bucketTaskBoardFormat" $t.layout.bucketTaskBoardFormat.orderHint
        Add-BoardOrder $lists "Fortschritt/$progress" $src.id $target "$path/progressTaskBoardFormat" $t.layout.progressTaskBoardFormat.orderHint
        $assignees=$t.layout.assignedToTaskBoardFormat
        $assigned=@($src.assignments.psbase.Keys|Where-Object {$_ -and $_ -notlike '@*'})
        if(!$assigned.Count){
            Add-BoardOrder $lists 'Ohne Person' $src.id $target "$path/assignedToTaskBoardFormat" $assignees.unassignedOrderHint 'unassignedOrderHint'
        }else{
            foreach($id in $assigned){
                $person=(Get-TargetUser $id).id
                $value=if($assignees.orderHintsByAssignee){$assignees.orderHintsByAssignee[$id]}
                Add-BoardOrder $lists "Person/$id" $src.id $target "$path/assignedToTaskBoardFormat" ($value ?? $assignees.unassignedOrderHint) 'orderHintsByAssignee' $person
            }
        }
    }
    $lists
}
function Read-PlannerOrder($Entry){
    $state=Invoke-Graph $Entry.uri
    $field=$Entry.property
    $value=$state.$field
    if($Entry.account){
        $specific=if($value){$value[$Entry.account]}
        $value=$specific ?? $state.unassignedOrderHint
    }
    if($field -eq 'orderHint' -and $Entry.uri -notmatch 'TaskBoardFormat$'){
        Assert-Condition ($state.id -ceq $Entry.id) 'Abweichende Planner-Objekt-ID.'
    }
    $Entry.current=$value
    $Entry.token=$state.'@odata.etag'
}
function Sync-PlannerLayout($Plan,[switch]$Write){
    $groups=Get-PlanOrders $Plan
    foreach($group in $groups.Keys){
        $rows=$groups[$group]
        if($rows.Count -lt 2){continue}
        $source=@(Get-OrdinalSequence $rows original)
        $key="planner-layout/$($Plan.info.id)/$group"
        if($source.Count -ne $rows.Count){
            Add-Gap 'Planner-Reihenfolge' $Plan.info.title "Keine eindeutige Quellreihenfolge für $group."
            continue
        }
        if($Write -and (Get-Step "$key/done")){continue}
        foreach($part in $source){Read-PlannerOrder $part}
        $now=@(Get-OrdinalSequence $rows current)
        if($now.Count -eq $source.Count -and ($source.id -join '|') -ceq ($now.id -join '|')){
            if($Write){$null=Invoke-Step "$key/done" {@{ok=$true}}}
            continue
        }
        if(!$Write -or $Mode -eq 'Delta' -or $now.Count -ne $rows.Count){
            Add-Gap 'Planner-Reihenfolge' $Plan.info.title "Anordnung in $group prüfen."
            continue
        }
        # Bei einem Nachtrag keine bestehende Liste neu sortieren.
        Assert-Condition ($Mode -eq 'Import' -and !(Get-Step 'content-complete')) 'Kein freigegebener Erstimport für die Planner-Anordnung.'
        $first=$now[0]
        for($i=$source.Count-1;$i -ge 0;$i--){
            $part=$source[$i]
            $placement="$key/item/$($part.source)"
            if(Get-Step $placement){continue}
            if($first.id -ceq $part.id){
                $null=Invoke-Step $placement {@{id=$part.id}}
                continue
            }
            Assert-Condition $part.token 'Versionskennung für die Planner-Sortierung fehlt.'
            $hint=" $($first.current)!"
            $payload=@{}
            if($part.account){$payload.orderHintsByAssignee=@{($part.account)=$hint}}
            else{$payload[$part.property]=$hint}
            $null=Invoke-Step $placement {
                Invoke-Graph $part.uri PATCH $payload -Headers @{'If-Match'=$part.token}
            }
            Read-PlannerOrder $part
            Assert-Condition ($part.current -and [string]::CompareOrdinal($part.current,$first.current) -lt 0) 'Planner bestätigt die gewünschte Reihenfolge noch nicht. Abgleich wiederholen.'
            $first=$part
        }
        $confirmed=@(Get-OrdinalSequence $source current)
        Assert-Condition (($confirmed.id -join '|') -ceq ($source.id -join '|')) 'Planner-Reihenfolge nicht bestätigt.'
        $null=Invoke-Step "$key/done" {@{ok=$true}}
    }
}
function Get-ListRanks($Details,[string]$Field){
    $items=@(foreach($name in $Details.psbase.Keys){
        if($name -and $name -notlike '@*'){@{id=$name;hint=$Details[$name].$Field}}
    })
    if($items.Count -gt 1){Get-OrdinalSequence $items hint}
}
function Set-DetailRanks($Details,$Payload,$Keys,[string]$Field,[switch]$Write,$Current,$Name){
    $order=@(Get-ListRanks $Details $Field)
    if($Keys.Count -lt 2){return}
    if($order.Count -ne $Keys.Count){Add-Gap 'Planner-Reihenfolge' $Name 'Reihenfolge der Checkliste oder Verweise nicht ermittelbar.';return}
    $hint=''
    $intended=@(foreach($part in $order){
        $targetKey=$Keys[$part.id]
        if($Write){
            $hint+=' !'
            $Payload[$targetKey][$Field]=$hint
        }
        $targetKey
    })
    if(!$Write){
        $actual=@(Get-ListRanks $Current $Field)
        if(($actual.id -join '|') -cne ($intended -join '|')){Add-Gap 'Planner-Reihenfolge' $Name "Reihenfolge der Einträge ($Field) im Ziel abweichend."}
    }
}
