#requires -Version 7.5
<#
.SYNOPSIS
Überträgt ausgewählte Microsoft-Teams aus einem Tenant in einen anderen.
.DESCRIPTION
Quelle nur lesend. Verarbeitet ausschließlich Teams, deren Gruppen und die zugehörigen
Dienste. Keine Benutzerpostfächer, privaten Chats oder persönlichen Laufwerke.
Lies vor dem ersten Online-Aufruf die ANLEITUNG.md. Vertrauliches Arbeitsverzeichnis wählen.
.EXAMPLE
./Teams.ps1 -Mode Demo -Path ./Probe -DemoTeams 3
.EXAMPLE
./Teams.ps1 -Mode Check -Path ./Probe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Demo','Inventory','Export','Check','Plan','Prepare','Import','Verify','Archive','NotebookPlan','Notebooks','Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Pages','RepairPlan','Repair','Finalize','Compare','Delta','Status')]
    [string]$Mode,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
    [guid]$TenantId, [guid]$ClientId, [guid[]]$TeamIds, [guid[]]$ExcludedSourceAccounts,
    [switch]$AllTeams,[string]$Destinations,
    [switch]$PromptForSecret,
    [string]$CertificatePath, [securestring]$CertificatePassword, [switch]$PortablePfx,
    [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,
    [guid]$NotesClientId, [string]$NotesAccount,
    [guid]$TeacherClientId, [string]$TeacherAccount,
    [switch]$TeacherByCourse,[hashtable]$CourseTeachers=@{},
    [string]$ArchiveDriveId, [string]$PreviousPath, [string]$PreviousHash, [string]$PreviousPlan,
    [switch]$SharePoint,[switch]$CheckSourceChanges,[switch]$CheckEffectiveAccess,[switch]$UseMigrationApi,[switch]$RestoreSiteAccess,[switch]$KeepMetadata,[switch]$CopySiteContent,
    [switch]$CopyNotes,[string[]]$AllowedAppIds,
    [switch]$Apply, [switch]$ConfirmRoster, [switch]$AcceptLimitations, [switch]$ConfirmFileAccess,
    [switch]$ConfirmArchiveAccess,[switch]$ConfirmPagePublication,[switch]$ConfirmRepair,[switch]$ConfirmVisibility,[switch]$ConfirmAcademicActions,[switch]$ConfirmWorkingCopies,
    [switch]$ConfirmNotebookAccess,[string]$NotebookHash,
    [switch]$SkipNotes,[switch]$SkipVersions,[switch]$Resume,[switch]$ContinueOnTeamError,
    [string]$ExpectedHash,[string]$ApprovedPlan,[string]$DeltaHash,[string]$RepairHash,
    [ValidateRange(1,120)][int]$WaitMinutes=15,
    [ValidateRange(1,100)][int]$DemoTeams=3,
    [ValidateSet('Auto','Dark','Light','Plain')][string]$Style='Auto',
    [switch]$NoProgress,[switch]$RequireGreen
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
# Das Öffnen und Archivieren setzt immer den aktuellen vollständigen Abgleich voraus.
if($Mode -eq 'Finalize'){$RequireGreen=$true}
$base='https://graph.microsoft.com/v1.0'
$utf8=[Text.UTF8Encoding]::new($false)
$empty=[guid]::Empty
$batchRoot=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
$runClock=[datetime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
$session=@{tenant="$TenantId";transport=$null;app=$null;public=$null;delegated=$false}
$writeModes=@('Prepare','Import','Delta','Archive','Notebooks','Publish','Work','Grades','Release','PrivateDrafts','WorkCopies','Pages','Repair','Finalize')
$academicModes=@('Publish','Work','Grades','Release','PrivateDrafts','WorkCopies')
$batch=@{results=[Collections.Generic.List[object]]::new();targets=@{};targetUsers=@{};links=[hashtable]::new([StringComparer]::Ordinal)
    claims=@{};refs=@{};hosted=[hashtable]::new([StringComparer]::Ordinal);mapping=@{};failed=0;notices=0;details=[Collections.Generic.List[object]]::new();writes=0;demo=($Mode -eq 'Demo')}
$job=@{errors=0}
foreach($unit in 'Graph','Links','Freigaben','Konsole','Excel','Quelle','Quellstand','Dienste','Kursmaterial','Rechte','Journal','Team','Planer','Inhalte','Rubriken','Karten','Verlauf','Bericht','Ampeln','Etappen','Abgleich',
    'SharePoint','Wirksam','Gruppen','Migrationspaket','Migrationstransport','Bibliotheken','Seiten','Nacharbeit','Versionen','Abschnitte','Notizoriginale','Notizrechte','Notizbuch','Arbeitskopien','Unterricht','Apps','Vergleich','Aenderungen','Serie','Steuerung'){
    . (Join-Path $PSScriptRoot "Lib/$unit.ps1")
}
$batchFile=Join-Path $batchRoot 'Serie.json'
$mappingFile=Join-Path $batchRoot 'Berechtigungen.xlsx'
$guard=$null
$failureText=''
Start-Overview
try{
    if($Mode -in 'Inventory','Demo','Export' -and !$Resume){
        Assert-Condition (!(Test-Path -LiteralPath $batchRoot)) 'Exportordner existiert schon. Zum Schutz der Daten einen neuen Pfad verwenden.'
        New-Folder $batchRoot
    }
    Assert-Condition ([IO.Directory]::Exists($batchRoot) -and !([IO.DirectoryInfo]$batchRoot).LinkTarget) 'Arbeitsordner fehlt oder ist verknüpft.'
    try{$guard=[IO.File]::Open((Join-Path $batchRoot 'Vorgang.lock'),'OpenOrCreate','ReadWrite','None')}
    catch{throw 'Prüfung: Exportordner belegt oder nicht beschreibbar. Keinen parallelen Lauf starten.'}
    Invoke-Batch
}catch{
    $failureText=Get-Failure $_
    if($PSBoundParameters.Verbose){Clear-Activity;Write-Verbose $_.ScriptStackTrace}
}finally{
    Clear-Activity
    try{
        if($session.transport){$session.transport.Dispose()}
        if($session.signer){$session.signer.Dispose()}
        if($session.loadedCert){$session.loadedCert.Dispose()}
        if($guard -and $Mode -ne 'Status'){Write-BatchReport $failureText}
    }catch{
        $batch.pendingStrict=$false
        $failureText=($failureText+' Abschlussbericht fehlgeschlagen. '+(Get-Failure $_)).Trim()
        if($PSBoundParameters.Verbose){Write-Verbose $_.ScriptStackTrace}
    }finally{if($guard){$guard.Dispose()}}
}
Complete-Overview $failureText
if($failureText){
    $exception=[InvalidOperationException]::new((ConvertTo-ConsoleText $failureText))
    $PSCmdlet.ThrowTerminatingError([Management.Automation.ErrorRecord]::new($exception,'Teams.Abbruch',[Management.Automation.ErrorCategory]::InvalidOperation,$null))
}
