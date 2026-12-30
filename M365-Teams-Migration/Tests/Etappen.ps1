#requires -Version 7.5
$ErrorActionPreference='Stop'
foreach($lib in 'Etappen','Graph','Konsole'){. "$PSScriptRoot/../Lib/$lib.ps1"}
$TeacherAccount=''
$CourseTeachers=@{}
$one='eins@schule.example'
$two='zwei@schule.example'
function Test-Block([scriptblock]$Action,[string]$Expected){
    $reason=$null
    try{$null=& $Action}catch{$reason=$_.Exception.Message}
    Assert-Condition ($reason -and $reason -match $Expected) "Fehlende Sperre $Expected"
}
Test-Block {Get-CourseTeacher 'A' @($one,$two)} 'eindeutig'
$CourseTeachers['A']=$one
Assert-Condition ((Get-CourseTeacher 'A' @($one,$two)) -ceq $one) 'Falsche Person trotz Auswahl.'
Test-Block {Get-CourseTeacher 'A' @($two)} 'gehört nicht'
$teachers=@($one,$two)
$rows=@(@{id='A';course=$true;teachers=$teachers;partners=@('B','D');shared=@('x')},
        @{id='B';course=$false;partners=@('C');incoming=@('x');shared=@('y')},
        @{id='C';course=$true;teachers=@($two);incoming=@('y');partners=@('A')},
        @{id='F';course=$false})
$groups=@(Get-StageGroups $rows)
Assert-Condition ($groups.Count -eq 2 -and $groups[0].selection.Count -eq 3 -and $groups[0].commonTeachers.Count -eq 1 -and $groups[0].commonTeachers[0] -eq $two -and
    $groups[0].outside.Count -eq 1 -and $groups[0].outside[0] -eq 'D') 'Fehlerhafte Zusammenfassung zusammenhängender Kurse.'
$Mode='Grades'
$TenantId='Nur-Test'
$ui=@{widths=84;rich=$false}
$teacher=[pscustomobject]@{chosen='';count=0;wrong=$false;wrongTenant=$false}
$teacher|Add-Member ScriptMethod AcquireTokenInteractive {param($scopes)
    $this.count++
    $this
}
$teacher|Add-Member ScriptMethod WithLoginHint {param($name)
    $this.chosen=$name
    $this
}
$teacher|Add-Member ScriptMethod AcquireTokenSilent {param($scopes,$account)
    $this.chosen=$account.Username
    $this
}
$teacher|Add-Member ScriptMethod ExecuteAsync {
    $id=if($this.wrongTenant){'Anderer Tenant'}else{'Nur-Test'}
    $name=if($this.wrong){'falsch@schule.example'}else{$this.chosen}
    [Threading.Tasks.Task]::FromResult([object]@{Account=@{Username=$name};TenantId=$id;AccessToken=$name})
}
$session=@{grading=$true;teacher=$teacher}
foreach($TeacherAccount in $one,$two,$one,$two){
    Assert-Condition ((Get-GraphToken) -ceq $TeacherAccount) 'Anmeldung einem anderen Kurs zugewiesen.'
}
Assert-Condition ($teacher.count -eq 2 -and $session.teacherLogins.Count -eq 2) 'Sitzungen nicht getrennt.'
$teacher.wrong=$true
Test-Block {Get-GraphToken} 'Anmeldung'
$teacher.wrong=$false
$teacher.wrongTenant=$true
Test-Block {Get-GraphToken} 'Anmeldung'
$teacher.wrongTenant=$false
$teacher|Add-Member ScriptMethod ExecuteAsync {
    [Threading.Tasks.Task]::FromResult([object]@{Account=@{Username=$this.chosen};TenantId=$null;AccessToken='offline'})
} -Force
Test-Block {Get-GraphToken} 'Anmeldung'

$TenantId='aaaaaaaa-1111-4444-8111-aaaaaaaaaaaa'
$app=[pscustomobject]@{tenant='';scope='';result=@{TenantId=$null;AccessToken='offline'}}
$app|Add-Member ScriptMethod AcquireTokenForClient {param($scopes)
    $this.scope=$scopes[0]
    $this
}
$app|Add-Member ScriptMethod WithTenantId {param($id)
    $this.tenant=$id
    $this
}
$app|Add-Member ScriptMethod ExecuteAsync {
    [Threading.Tasks.Task]::FromResult([object]$this.result)
}
$session=@{app=$app}
Assert-Condition ((Get-GraphToken) -ceq 'offline') 'App-Token ohne Mandanten-ID muss verwendbar sein.'
Assert-Condition ($app.tenant -eq $TenantId -and $app.scope -ceq 'https://graph.microsoft.com/.default') 'App-Anfrage muss an den Mandanten und Graph gebunden sein.'
$sharePointScope='https://schule.sharepoint.com/.default'
Assert-Condition ((Get-AppToken $sharePointScope) -ceq 'offline' -and $app.scope -ceq $sharePointScope -and $app.tenant -eq $TenantId) 'SharePoint-Anfrage muss an den Mandanten und die Website gebunden sein.'
$app.result.TenantId=$TenantId
Assert-Condition ((Get-GraphToken) -ceq 'offline') 'App-Token mit passender Mandanten-ID muss verwendbar sein.'
$app.result.TenantId='bbbbbbbb-1111-4444-8111-bbbbbbbbbbbb'
Test-Block {Get-GraphToken} 'Anmeldung'
Test-Block {Get-AppToken $sharePointScope} 'Falscher Mandant'
$app.result.TenantId=$null
$app.result.AccessToken=''
Test-Block {Get-AppToken $sharePointScope} 'Zugriffstoken fehlt'

foreach($lib in 'Serie','Verlauf'){. "$PSScriptRoot/../Lib/$lib.ps1"}
$when='2025-03-05T10:14:30Z'
$remaining=@{id='remaining';usage=@('Team')}
$owner=@{id='owner';usage=@('Team')}
$author=@{id='author';usage=@('Beitrag')}
$oldThread=@{info=@{id='1';createdDateTime=$when;from=@{user=@{id='author'}}};replies=@(@{info=@{id='2';createdDateTime=$when;from=@{user=@{id='remaining'}}}})}
$otherThread=@{info=@{id='3';createdDateTime=$when;from=@{user=@{id='remaining'}}};replies=@(@{info=@{id='4';createdDateTime=$when;from=@{user=@{id='author'}}}})}
$members=@(@{userId='remaining';roles=@('owner')},@{userId='owner';roles=@('owner')})
$team=@{
    sourceTeam='test';team=@{specialization='none';visibility='private'};people=@($remaining,$owner,$author);members=$members
    channels=@(@{info=@{id='main';membershipType='standard'};members=$members;history=@($oldThread,$otherThread)})
    sites=@(@{effective=@{remaining=@{};owner=@{}}});issues=@()
}
Test-Block {Set-SourceAccountExclusions $team @('remaining','owner')} 'Teambesitzer'
$owner.usage+=@('Dateiautor')
Test-Block {Set-SourceAccountExclusions $team @('owner','author')} 'andere Inhalte'
$owner.usage=@('Team')
Set-SourceAccountExclusions $team @('owner','author')
$posts=@(Get-Posts $team.channels[0])
Assert-Condition ($team.members.Count -eq 1 -and $team.members[0].userId -eq 'remaining' -and $team.people.Count -eq 1 -and
    $team.channels[0].members.Count -eq 1 -and $team.sites[0].effective.Count -eq 1) 'Ausgeschlossene Konten wirken noch auf Zielrechte.'
Assert-Condition ($posts.Count -eq 1 -and $posts[0].entry.info.id -eq '3' -and $team.issues[0].message -match 'Archiv: 3\.') 'Beiträge mit ausgeschlossenen Autoren werden falsch übernommen.'

Write-Host 'Lehrkraft je Kurs, App-Anmeldung, Kanalverbund und Kontenausschlüsse geprüft.'
