# Die OneNote-Seiten-API liefert kein Abbild aller ursprünglichen Abschnittsdateien.
# Zusätzlich nur nachweislich zur Teamwebsite gehörende Notizbuchordner sichern.
function Get-BookFolderPath($Book,[string]$Site){
    $link=[string]$Book.info.links.oneNoteClientUrl.href
    if($link -notmatch '^onenote:https://'){return}
    $address=Get-WebUri $link.Substring(8)
    $baseAddress=[uri]$Site
    if(!$address -or $address.Host -ne $baseAddress.Host -or $address.Query -or $address.Fragment -or $address.AbsolutePath -match '%(2f|5c)'){return}
    $prefix=[uri]::UnescapeDataString($baseAddress.AbsolutePath.TrimEnd('/'))+'/'
    $folder=[uri]::UnescapeDataString($address.AbsolutePath.TrimEnd('/'))
    if(!$folder.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or $folder -match '(^|/)\.\.?(/|$)|[\\\x00-\x1f]'){return}
    if($folder.Substring($prefix.Length) -notmatch '^[^/]+/.+'){return}
    $folder
}
function Test-OriginalName([string]$Name){
    Assert-Condition ($Name -and $Name -notmatch '[\\/:*?"<>|\x00-\x1f]|[. ]$|^(con|prn|aux|nul|com\d|lpt\d)(\.|$)') 'Unzulässiger Dateiname im Notizbuch.'
}
function Get-OriginalFolderRoute([string]$Location){
    $escaped=[uri]::EscapeDataString($Location.Replace("'","''"))
    "/web/GetFolderByServerRelativePath(decodedUrl='$escaped')"
}
function Get-OriginalIndex([string]$Site,[string]$Location,[string]$Relative='',[int]$Depth=0){
    Assert-Condition ($Depth -lt 24) 'Zu viele Ebenen im ursprünglichen Notizbuch.'
    $route=Get-OriginalFolderRoute $Location
    $details=Invoke-SP $Site "$route`?`$select=UniqueId,ServerRelativeUrl,Name,ItemCount"
    Assert-Condition (($details.UniqueId -as [guid]) -and $details.ServerRelativeUrl -eq $Location) 'Notizbuch-Ordner konnte nicht sicher identifiziert werden.'
    if(!$Depth){
        $kind=Invoke-SP $Site "$route/ListItemAllFields?`$select=HTML_x0020_File_x0020_Type"
        Assert-Condition ($kind.HTML_x0020_File_x0020_Type -eq 'OneNote.Notebook') 'Keine Bestätigung des SharePoint-Notizbuchtyps.'
    }
    $files=@(Get-SPRows $Site "$route/Files?`$select=Name,Length,UniqueId,ETag,TimeLastModified,ServerRelativeUrl")
    $children=@(Get-SPRows $Site "$route/Folders?`$select=Name,UniqueId,ServerRelativeUrl")
    Assert-Condition ($null -ne $details.ItemCount -and $details.ItemCount -eq ($files.Count+$children.Count)) 'Die Zahl der Notizbuchdateien oder Ordner weicht ab.'
    foreach($part in $files|Sort-Object Name){
        Test-OriginalName $part.Name
        Assert-Condition ($part.Name -match '\.(one|onetoc2|onetemp)$' -and ($part.UniqueId -as [guid]) -and $part.ETag -and [string]$part.Length -match '^\d+$' -and
            $part.ServerRelativeUrl -eq "$Location/$($part.Name)") 'Unklarer oder fremder Inhalt im Notizbuchordner.'
        [ordered]@{path=$Relative+$part.Name;id=([guid]$part.UniqueId).ToString();size=[long]$part.Length;etag=$part.ETag;modified=$part.TimeLastModified}
    }
    foreach($child in $children|Sort-Object Name){
        Test-OriginalName $child.Name
        Assert-Condition (($child.UniqueId -as [guid]) -and $child.ServerRelativeUrl -eq "$Location/$($child.Name)") 'Abschnittsgruppe liegt außerhalb des Notizbuchs.'
        Get-OriginalIndex $Site $child.ServerRelativeUrl ($Relative+$child.Name+'/') ($Depth+1)
    }
}
function Test-NotebookZip([string]$Archive,$Sections){
    $zip=[IO.Compression.ZipFile]::OpenRead($Archive)
    try{
        Assert-Condition ($zip.Entries.Count -eq $Sections.Count) 'Unvollständiges Notizbucharchiv.'
        foreach($part in $Sections){
            $entry=$zip.GetEntry($part.path)
            Assert-Condition ($entry -and $entry.Length -eq $part.size) 'Notizbuchdatei fehlt oder hat eine andere Größe.'
            $stream=$entry.Open()
            try{$hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))}finally{$stream.Dispose()}
            Assert-Condition ($hash -ceq $part.hash) 'Inhalt einer gesicherten Notizbuchdatei weicht ab.'
        }
    }finally{$zip.Dispose()}
}
function Save-OriginalZip([string]$Site,[string]$Location){
    $parts=@(Get-OriginalIndex $Site $Location)
    $before=Get-RecordHash $parts
    Assert-Condition ($parts.Count -gt 0 -and $parts.path -match '\.onetoc2$') 'Kein Inhaltsverzeichnis des Notizbuchs vorhanden.'
    $temp=Join-Path $root ('Daten/'+[guid]::NewGuid().ToString('N')+'.part')
    $archive=$temp+'.zip'
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try{
        $zip=[IO.Compression.ZipFile]::Open($archive,'Create')
        try{
            foreach($part in $parts){
                Assert-Condition ($known.Add($part.path.Normalize())) 'Gleichnamige Originalabschnitte im selben Ordner.'
                Invoke-SP $Site "/web/GetFileById('$($part.id)')/`$value" -OutFile $temp
                Assert-Condition (([IO.FileInfo]$temp).Length -eq $part.size) 'Dateigröße im OneNote-Original abweichend.'
                $part.hash=Get-Digest $temp
                $stored=$zip.CreateEntry($part.path,[IO.Compression.CompressionLevel]::Fastest)
                $stored.LastWriteTime=if($part.modified -and ([datetimeoffset]$part.modified).Year -in 1980..2107){[datetimeoffset]$part.modified}else{[datetimeoffset]'1980-01-01T00:00:00Z'}
                $stream=$stored.Open()
                try{
                    $binary=[IO.File]::OpenRead($temp)
                    try{$binary.CopyTo($stream)}finally{$binary.Dispose()}
                }finally{$stream.Dispose()}
                [IO.File]::Delete($temp)
            }
        }finally{$zip.Dispose()}
        Assert-Condition ($before -ceq (Get-RecordHash @(Get-OriginalIndex $Site $Location))) 'Notizbuch während der Übertragung geändert. Quelle beruhigen und erneut exportieren.'
        Test-NotebookZip $archive $parts
        $digest=Get-Digest $archive
        $length=([IO.FileInfo]$archive).Length
        $target=Get-BlobPath $digest
        if(![IO.File]::Exists($target)){[IO.File]::Move($archive,$target)}
        $cache.blobs[$digest]=$length
        [ordered]@{path=$Location;files=$parts;content=@{hash=$digest;size=$length;mime='application/zip'}}
    }finally{foreach($pathToRemove in $temp,$archive){if([IO.File]::Exists($pathToRemove)){[IO.File]::Delete($pathToRemove)}}}
}
function Save-OriginalNotebooks($Data){
    foreach($book in $Data.notes){
        $site=@($Data.sites|Where-Object {$_.info.id -eq $book.siteId})[0].info
        $siteUrl=Register-SPSite $site
        $location=Get-BookFolderPath $book $siteUrl
        if(!$location){
            Add-Issue 'OneNote-Original' $book.info.displayName 'Kein sicherer Abschnittspfad auf der Teamwebsite. Nur die über Graph sichtbaren Seiten und Anlagen.'
            continue
        }
        try{
            $book.original=Save-OriginalZip $siteUrl $location
        }catch{
            Add-Issue 'OneNote-Original' $book.info.displayName "Zusätzliche Originalsicherung unvollständig. $(Get-Failure $_)"
        }
    }
}
