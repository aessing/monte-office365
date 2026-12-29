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
Write-Host 'Lehrkraft je Kurs, Sitzungswechsel und Kanalverbund geprüft.'
