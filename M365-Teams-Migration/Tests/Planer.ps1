#requires -Version 7.5
$ErrorActionPreference='Stop'
$utf8=[Text.UTF8Encoding]::new($false)
foreach($unit in 'Graph','Serie','Links','Vergleich','Planer','Inhalte','Journal'){. "$PSScriptRoot/../Lib/$unit.ps1"}
$batch=@{links=[hashtable]::new([StringComparer]::Ordinal);targetUsers=@{alt=@{id='neu'}}}
$cache=New-Cache
$job=New-Job
$issues=[Collections.Generic.List[object]]::new()
$mode='Import'
$memory=@{}
$states=@{}
$stats=@{patches=0}
function Get-Step($Key){
    if($Key -match '^(task|bucket)/p/(.+)$'){return @{id=('ziel'+$Matches[2])}}
    $memory[$Key]
}
function Invoke-Step($Key,[scriptblock]$Action){
    if($memory[$Key]){return $memory[$Key]}
    $memory[$Key]=(& $Action) ?? @{ok=$true}
    $memory[$Key]
}
function Invoke-Graph($Route,$Method='GET',$Body,$Headers,[switch]$Allow404){
    $item=$states[$Route]
    if(!$item){throw "Unbekannte Route $Route"}
    if($Method -eq 'GET'){return $item}
    if($Mode -ne 'Import' -or $Method -ne 'PATCH' -or $Headers['If-Match'] -cne $item.'@odata.etag'){throw 'Ohne Planner-Freigabe oder ETag geschrieben.'}
    if($stats.stop -and $stats.patches -eq 1){throw 'Unterbrechung'}
    if($Body.orderHintsByAssignee){
        if(!$Body.orderHintsByAssignee.neu -or $Body.orderHintsByAssignee.alt){throw 'Planner-Person nicht zugeordnet.'}
        $value=$Body.orderHintsByAssignee.neu
        $item.orderHintsByAssignee.neu=$value.Substring(1,$value.Length-2).Insert(0,'!')
    }else{
        $value=$Body.orderHint
        $item.orderHint=$value.Substring(1,$value.Length-2).Insert(0,'!')
    }
    if($value -notmatch '^ .+!$'){throw 'Falsche Ordnungsformel.'}
    $stats.patches++
    $item.'@odata.etag'="e$($stats.patches)"
}
$source=@('Z','a','b')
$target=@('z','y','x')
$plan=@{info=@{id='p';title='Testplan'}}
$plan.buckets=@(foreach($i in 0..2){
    $states["/planner/buckets/zielb$i"]=@{id="zielb$i";orderHint=$target[$i];'@odata.etag'="b$i"}
    @{id="b$i";orderHint=$source[$i]}
})
$plan.tasks=@(foreach($i in 0..2){
    $states["/planner/tasks/zielt$i"]=@{id="zielt$i";orderHint=$target[$i];'@odata.etag'="t$i"}
    foreach($view in 'bucketTaskBoardFormat','progressTaskBoardFormat','assignedToTaskBoardFormat'){
        $states["/planner/tasks/t$i/$view"]=@{orderHint=$source[$i];orderHintsByAssignee=@{alt=$source[$i]}}
        $states["/planner/tasks/zielt$i/$view"]=@{orderHint=$target[$i];orderHintsByAssignee=@{neu=$target[$i]};'@odata.etag'="f$i"}
    }
    @{info=@{id="t$i";bucketId='b0';orderHint=$source[$i];percentComplete=0;assignments=@{alt=@{}}}}
})
Read-BoardFormats $plan.tasks
$stats.stop=$true
try{Sync-PlannerLayout $plan -Write;throw 'Abbruch blieb aus'}catch{if($_.Exception.Message -ne 'Unterbrechung'){throw}}
$stats.stop=$false
Sync-PlannerLayout $plan -Write
$written=$stats.patches
Sync-PlannerLayout $plan -Write
Assert-Condition ($written -eq 10 -and $stats.patches -eq $written -and !$issues.Count) 'Doppelte Sortierung oder fehlende Ansicht.'
$mode='Verify'
Sync-PlannerLayout $plan
Assert-Condition (!$job.gaps) 'Planner-Kontrolle unerwartet offen.'
$states['/planner/tasks/zielt1/progressTaskBoardFormat'].orderHint='~~~'
Sync-PlannerLayout $plan
Assert-Condition ($job.gaps -eq 1) 'Vertauschte Spalte nicht gefunden.'
$details=@{checklist=@{c1=@{orderHint='Z';title='A'};c2=@{orderHint='a';title='B'}};references=@{
    'https%3A//alt%2Eexample/b'=@{previewPriority='a';alias='B'}
    'https%3A//alt%2Eexample/a'=@{previewPriority='Z';alias='A'}
}}
$patch=Convert-TaskDetails $details -Write -Name 'A'
Assert-Condition ($patch.checklist.c1.orderHint -ceq ' !' -and $patch.checklist.c2.orderHint -ceq ' ! !' -and $patch.references['https%3A//alt%2Eexample/a'].previewPriority -ceq ' !') 'Reihenfolge der Detailfelder.'
$null=Convert-TaskDetails $details -Current $patch -Name 'A'
Assert-Condition ($job.gaps -eq 1) 'Normalisierte Reihenfolge nicht erkannt.'
$patch.checklist.c1.orderHint='z'
$null=Convert-TaskDetails $details -Current $patch -Name 'A'
Assert-Condition ($job.gaps -eq 2) 'Vertauschte Checkliste nicht erkannt.'
Write-Host 'Planner-Buckets, Liste, drei Boardansichten, Checklisten, Vorschau und Wiederaufnahme geprüft.'
