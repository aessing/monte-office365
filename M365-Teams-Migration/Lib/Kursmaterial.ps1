# Das Kursmaterial gehört in den von Teams verwalteten, schreibgeschützten
# Ordner des Primärkanals. Seine Rollen, Metadaten und sein Name bleiben bestehen.
function Test-CourseName([string]$Name){
    $Name -in 'Kursmaterialien','Klassenmaterialien','Class Materials'
}
function Test-CourseLocation($Data,$Library,$Entry){
    if($Data.team.specialization -ne 'educationClass' -or !$Entry.info.folder -or
        !(Test-CourseName $Entry.info.name) -or $Entry.channel -cne $Data.primaryId -or $Entry.isChannelRoot){return $false}
    $primary=@($Data.channels|Where-Object {$_.info.id -ceq $Data.primaryId})
    $primary.Count -eq 1 -and $primary[0].info.membershipType -eq 'standard' -and
        $primary[0].files.parentReference.driveId -ceq $Library.info.id -and
        $Entry.parent -ceq $primary[0].files.id
}
function Assert-CourseFolder($Folders,[string]$DriveId,[string]$ParentId){
    $folder=$Folders[0]
    Assert-Condition ($Folders.Count -eq 1 -and $folder.id -and $folder.folder -and !$folder.remoteItem -and !$folder.deleted -and
        !$folder.package -and (Test-CourseName $folder.name) -and $folder.parentReference.id -ceq $ParentId -and
        $folder.parentReference.driveId -ceq $DriveId) 'Geschützter Kursmaterialordner fehlt oder ist nicht eindeutig. In Teams bereitstellen und erneut prüfen.'
}
function Assert-CourseBlank($Folder,[string]$DriveId){
    Assert-Condition (!@(Get-Collection "$(Get-FileRoute $DriveId $Folder.id)/children").Count) 'Kursmaterialordner im Ziel ist bereits gefüllt. Keine Zusammenführung.'
}
function Assert-CourseAccess($Data,$Entry,$DriveId,$FolderId){
    Assert-Condition ($Data.education.teachers.Count -and $Data.education.members.Count -and
        $batch.plan.options.sharePoint -and $batch.plan.options.effective -and
        $Entry.sp.unique -and $Entry.sp.supported -and $Entry.sp.effective) 'Kein vollständiger Nachweis für schreibgeschützte Kursmaterialien.'
    Assert-ClassMembers $Data.education "/education/classes/$($job.team)"
    # SharePoint PermissionKind ist 1-basiert. Für Schüler nur Lesen zulassen,
    # insbesondere kein Bearbeiten, Löschen, Freigeben oder Verwalten von Listen.
    $writeBits=2L+4L+8L+16L+128L+256L+2048L+262144L+8388608L+33554432L+1073741824L
    foreach($id in @($Data.education.members.id)+@($Data.members.userId)|Sort-Object -Unique){
        $bits=$Entry.sp.effective[$id]
        Assert-Condition ($bits -and ($bits.low -band 1L)) 'Unklarer Lesezugriff auf die Kursmaterialien in der Quelle.'
        if($id -notin $Data.education.teachers.id){
            Assert-Condition (($bits.low -band $writeBits) -eq 0) 'Schüler haben in der Quelle erweiterte Rechte auf Kursmaterialien. Zielordner nicht ändern.'
        }
    }
    # Vergleicht Rollen sowie die effektive Maske in beiden Richtungen.
    Test-SavedAccess $Entry $DriveId $FolderId
}
function Connect-CourseFolder($Data,$Library,$Entry,[string]$DriveId,[string]$ParentId,[string]$Key){
    Assert-Condition (Test-CourseLocation $Data $Library $Entry) 'Kursmaterialien außerhalb des Primärkanals.'
    $aliases=@($Library.entries|Where-Object {$_.parent -ceq $Entry.parent -and (Test-CourseName $_.info.name)})
    Assert-Condition ($aliases.Count -eq 1) 'Mehrdeutige Kursmaterialordner im Quellkanal.'
    Test-ParentAccess $Entry $DriveId $ParentId
    $existing=@(Get-Collection "$(Get-FileRoute $DriveId $ParentId)/children"|Where-Object {Test-CourseName $_.name})
    Assert-CourseFolder $existing $DriveId $ParentId
    $folder=$existing[0]
    Assert-CourseAccess $Data $Entry $DriveId $folder.id
    $prior=Get-Step "file/$Key"
    if(!$prior){Assert-CourseBlank $folder $DriveId}
    $saved=Invoke-Step "file/$Key" {
        @{id=$folder.id;name=$folder.name;webUrl=$folder.webUrl;driveId=$DriveId;meta=@{courseRoot=$true;parent=$ParentId}}
    }
    Assert-Condition ($saved.meta.courseRoot -and $saved.id -ceq $folder.id -and $saved.name -ceq $folder.name -and
        $saved.driveId -ceq $DriveId -and $saved.meta.parent -ceq $ParentId) 'Zielordner für Kursmaterialien wurde ausgetauscht.'
    $cache.items[$Key]=$saved
    Register-Document $Entry $Library $folder.webUrl $DriveId $folder.id
}
