#requires -Version 7.5
$ErrorActionPreference='Stop'
foreach($unit in 'Graph','Serie','Links','Apps','Vergleich'){. "$PSScriptRoot/../Lib/$unit.ps1"}
$batch=@{links=[hashtable]::new([StringComparer]::Ordinal);plan=@{source='aaa';tenant='bbb'}}
$cache=New-Cache
$job=New-Job
$issues=[Collections.Generic.List[object]]::new()
function Assert-Link([string]$Source,[string]$Expected){
    $actual=Convert-Links $Source
    if($actual -cne $Expected){throw "$Source -> $actual (erwartet $Expected)"}
}
$origin='https://alt.sharepoint.com'
$old="$origin/sites/Kurs/Dokumente/Stoff%20A.xlsx"
$target='https://neu.sharepoint.com/sites/Kurs/Material.xlsx'
$file=@{info=@{webUrl=$old;sharepointIds=@{listItemUniqueId='12341234-1234-1234-1234-123412341234'}};path='/Stoff A.xlsx'}
Register-Document $file @{root=@{webUrl="$origin/sites/Kurs/Dokumente"}} $target
Assert-Link "$old`?web=1#Blatt" "$target#Blatt"
Assert-Link "$origin/:x:/r/sites/kurs/Dokumente/Stoff%20A.xlsx?csf=1&web=1&e=foobar" $target
Assert-Link "$origin/sites/Kurs/_layouts/15/Doc.aspx?sourcedoc=%7B12341234-1234-1234-1234-123412341234%7D&amp;action=default" $target
Assert-Link "$origin/sites/Kurs/Dokumente/Forms/AllItems.aspx?id=%2Fsites%2FKurs%2FDokumente%2FStoff%20A.xlsx" $target
Assert-Link "Daten ($old)." "Daten ($target)."
Assert-Link "<a href=`"$old`?web=1&amp;e=abc`">Hier</a>" "<a href=`"$target`">Hier</a>"
foreach($link in "$origin/sites/Kurs/Dokumente/Stoff%20A.xlsx?jump=1","$origin/sites/Kurs/_layouts/15/Doc.aspx?sourcedoc=anderes","$origin/sites/Kurs/Dokumente/Forms/AllItems.aspx?id=x&id=y",'https://falsch.sharepoint.com/sites/Kurs/Dokumente/Stoff%20A.xlsx','https://xxx@alt.sharepoint.com/sites/Kurs/Dokumente/Stoff%20A.xlsx','https://alt.sharepoint.com.fremd.example/sites/Kurs/Dokumente/Stoff%20A.xlsx'){
    Assert-Link $link $link
}
$channel='https://teams.microsoft.com/l/channel/19%3Aabc%40thread.tacv2/Alt?groupId=abc&tenantId=aaa'
Register-Link $channel 'https://teams.microsoft.com/l/channel/NeuerKanal/Neu?tenantId=bbb'
Assert-Link 'https://teams.cloud.microsoft/l/channel/19:abc@thread.tacv2/NeuerName' 'https://teams.microsoft.com/l/channel/NeuerKanal/Neu?tenantId=bbb'
Register-Link 'https://teams.microsoft.com/l/message/c1/777?tenantId=aaa' 'https://teams.microsoft.com/l/message/c2/888?tenantId=bbb'
Assert-Link 'https://teams.cloud.microsoft/l/message/c1/777?parentMessageId=333' 'https://teams.microsoft.com/l/message/c2/888?tenantId=bbb'
Register-PlanLink plan 'Plan1' 'Plan2'
Register-PlanLink task 'task1' 'task2'
Assert-Link 'https://planner.cloud.microsoft/webui/plan/Plan1/view/board/task/task1?tid=aaa' 'https://planner.cloud.microsoft/webui/plan/Plan2/view/board/task/task2?tid=bbb'
Register-Link $old 'https://ziel.sharepoint.com/anderer-Ordner'
Assert-Link $old $old
Test-SourceReferences $old 'Kollision'
Test-SourceReferences $target 'Ziel'
Assert-Condition ($job.gaps -eq 1) 'Nicht eindeutiger Link muss in der Prüfung offen bleiben.'
$config=@{entityId='Plan2';contentUrl='https://planner.cloud.microsoft/webui/plan/Plan2/view/board'}
Assert-Condition (Test-PlanReference $config Plan2) 'Eindeutiger Plan nicht erkannt.'
$config.websiteUrl='https://tasks.office.com/mehr?planId=Plan1'
Assert-Condition (!(Test-PlanReference $config Plan2)) 'Widersprüchliche Plan-IDs akzeptiert.'
$config.websiteUrl='https://planner.cloud.microsoft.invalid/plan/Plan2'
Assert-Condition (!(Test-PlanReference $config Plan2)) 'Falscher Host akzeptiert.'
Write-Host 'Verweise geprüft.'
