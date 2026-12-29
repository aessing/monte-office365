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

Write-Host 'Lehrkraft je Kurs, Sitzungswechsel, App-Anmeldung und Kanalverbund geprüft.'
