# Die SAS-URLs und der Schlüsselsatz bleiben im Speicher. Kein Bearer-Token an Azure.
function Get-ContainerAddress([string]$Url){
    $address=Get-WebUri $Url
    Assert-Condition ($address -and $address.Host -match '^[a-z0-9]{3,24}\.blob\.core\.windows\.net$' -and !$address.Fragment -and
        $address.AbsolutePath -match '^/[a-z0-9][a-z0-9-]{1,61}[a-z0-9]/?$' -and $address.Query -match '(^\?|&)sig=[^&]+' -and
        $address.Query -notmatch '(^\?|&)(comp|blockid|snapshot|versionid)=') 'Ungültiger von SharePoint bereitgestellter Speicher.'
    $address
}
function Send-StorageBlock([uri]$Container,[string]$Name,[string]$Command,[byte[]]$Bytes,[int]$Count,[hashtable]$Extra=@{}){
    Assert-Condition ($Apply -and $ConfirmFileAccess -and $Mode -in 'Import','Delta' -and $batch.plan.options.nativeVersions -and
        $session.tenant -eq $batch.plan.tenant -and $Name -cmatch '^([0-9]{8}\.dat|[A-Za-z]+\.xml)$' -and
        $Command -cmatch '^(block&blockid=[a-zA-Z0-9%]+|blocklist|snapshot)$') 'Übertragung in temporären SharePoint-Speicher nicht freigegeben.'
    $validated=Get-ContainerAddress $Container.AbsoluteUri
    $address=$validated.GetLeftPart([UriPartial]::Path).TrimEnd('/')+'/'+$Name+$validated.Query+'&comp='+$Command
    for($i=0;;$i++){
        $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Put,$address)
        $result=$null
        try{
            $ui.calls++
            $request.Content=[Net.Http.ByteArrayContent]::new($Bytes,0,$Count)
            $null=$request.Headers.TryAddWithoutValidation('x-ms-version','2023-11-03')
            $null=$request.Headers.TryAddWithoutValidation('x-ms-date',[DateTime]::UtcNow.ToString('R'))
            foreach($key in $Extra.Keys){$null=$request.Headers.TryAddWithoutValidation($key,[string]$Extra[$key])}
            try{$result=$session.transport.SendAsync($request).GetAwaiter().GetResult()}
            catch{throw 'Prüfung: Temporärer SharePoint-Speicher nicht erreichbar.'}
            $code=[int]$result.StatusCode
            if($code -eq 201){return}
            if($i -lt 5 -and $code -in 408,429,500,502,503,504){
                Start-Sleep -Seconds ([math]::Max([double]$result.Headers.RetryAfter.Delta.TotalSeconds,[math]::Pow(2,$i)))
                continue
            }
            throw "Prüfung: SharePoint-Paketspeicher HTTP $code."
        }finally{if($result){$result.Dispose()};$request.Dispose()}
    }
}
function Send-EncryptedBlob([uri]$Container,[string]$Name,[IO.Stream]$Source,[byte[]]$EncryptionKey){
    Assert-Condition ($EncryptionKey.Length -eq 32) 'Ungültige Schlüssellänge für das Migrationspaket.'
    $cipher=[Security.Cryptography.Aes]::Create()
    $stream=$null;$transform=$null
    try{
        $cipher.KeySize=256;$cipher.Mode='CBC';$cipher.Padding='PKCS7'
        $cipher.Key=$EncryptionKey
        $cipher.GenerateIV()
        $iv=[Convert]::ToBase64String($cipher.IV)
        $transform=$cipher.CreateEncryptor()
        $stream=[Security.Cryptography.CryptoStream]::new($Source,$transform,'Read',$true)
        $chunks=[Text.StringBuilder]::new('<BlockList>')
        $buffer=[byte[]]::new(4MB)
        $counter=0
        while($true){
            $size=0
            while($size -lt $buffer.Length){
                $read=$stream.Read($buffer,$size,$buffer.Length-$size)
                if(!$read){break}
                $size+=$read
            }
            if(!$size){break}
            $block=[Convert]::ToBase64String($utf8.GetBytes(('{0:00000000}' -f (++$counter))))
            Send-StorageBlock $Container $Name "block&blockid=$([uri]::EscapeDataString($block))" $buffer $size
            $null=$chunks.Append("<Latest>$block</Latest>")
            Show-Activity 'Verschlüsselte Dateiversionen'
        }
        $list=$utf8.GetBytes($chunks.Append('</BlockList>').ToString())
        Send-StorageBlock $Container $Name 'blocklist' $list $list.Length @{'x-ms-meta-IV'=$iv;'If-None-Match'='*'}
        Send-StorageBlock $Container $Name 'snapshot' ([byte[]]::new(0)) 0
    }finally{
        if($stream){$stream.Dispose()}
        if($transform){$transform.Dispose()}
        $cipher.Dispose()
    }
}
function Send-VersionManifest($Package,$Location,$Reserved,[string]$DriveId,[string]$ParentId){
    $submitted=$false
    $keyBytes=$null
    try{
        $result=Invoke-SP $Location.site '/site/ProvisionMigrationContainers' POST @{}
        $info=$result.d.ProvisionMigrationContainers ?? $result.ProvisionMigrationContainers ?? $result
        $data=Get-ContainerAddress $info.DataContainerUri
        $meta=Get-ContainerAddress $info.MetadataContainerUri
        Assert-Condition ($data.GetLeftPart([UriPartial]::Path) -ne $meta.GetLeftPart([UriPartial]::Path)) 'Inhalts- und Manifestcontainer müssen verschieden sein.'
        if($info.EncryptionKey -is [string]){$keyBytes=[Convert]::FromBase64String($info.EncryptionKey)}
        else{$keyBytes=[byte[]]$info.EncryptionKey}
        Assert-Condition ($keyBytes.Length -eq 32) 'SharePoint hat keinen gültigen Paketschlüssel geliefert.'
        foreach($file in $Package.files.Keys){
            $path=Get-BlobPath $Package.files[$file]
            Assert-Condition ((Get-Digest $path) -ceq $Package.files[$file]) 'Version während der Paketvorbereitung verändert.'
            $inputFile=[IO.File]::OpenRead($path)
            try{Send-EncryptedBlob $data $file $inputFile $keyBytes}finally{$inputFile.Dispose()}
        }
        foreach($file in $Package.xml.Keys){
            $body=[IO.MemoryStream]::new($utf8.GetBytes($Package.xml[$file].OuterXml),$false)
            try{Send-EncryptedBlob $meta $file $body $keyBytes}finally{$body.Dispose()}
        }
        # Vor dem einzigen, nicht wiederholbaren Schreibaufruf erneut auf fremde Änderungen prüfen.
        Assert-Reservation $DriveId $ParentId $Reserved
        $requestBody=@{options=@{AES256CBCKey=[Convert]::ToBase64String($keyBytes)};gWebId=$Location.webId
            azureContainerSourceUri=$data.AbsoluteUri;azureContainerManifestUri=$meta.AbsoluteUri}
        $submitted=$true
        $res=Invoke-SP $Location.site '/site/CreateMigrationJobEncrypted' POST $requestBody
        $id=($res.d.CreateMigrationJobEncrypted ?? $res.CreateMigrationJobEncrypted ?? $res.value ?? $res) -as [guid]
        Assert-Condition ($id -and $id -ne [guid]::Empty) 'SharePoint-Auftrag ohne gültige ID. Nicht erneut absenden.'
        @{id="$id";ref=$Reserved.id}
    }catch{
        if(!$submitted){$_.Exception.Data['NoJobSubmitted']=$true}
        throw
    }finally{
        if($keyBytes){[array]::Clear($keyBytes,0,$keyBytes.Length)}
        $requestBody=$null;$info=$null;$result=$null
    }
}
function Wait-VersionJob([string]$SiteUrl,[guid]$JobId){
    $cursor='0';$warnings=0
    $deadline=[datetime]::UtcNow.AddMinutes($WaitMinutes)
    while([datetime]::UtcNow -lt $deadline){
        Show-Activity 'SharePoint verarbeitet die Versionen'
        $response=Invoke-SP $SiteUrl "/site/GetMigrationJobProgress(jobId='$JobId',nextToken=$cursor)"
        $progress=$response.d.GetMigrationJobProgress ?? $response.GetMigrationJobProgress ?? $response
        $logs=$progress.Logs.results ?? $progress.Logs
        Assert-Condition ($null -ne $logs) 'Der SharePoint-Auftrag lieferte keinen lesbaren Fortschritt.'
        foreach($row in $logs){
            $progressEvent=if($row -is [string]){ConvertFrom-Json -AsHashtable -DateKind String -InputObject $row}else{$row}
            Assert-Condition ($progressEvent.JobId -eq "$JobId" -and $progressEvent.Event) 'Unerwartete Auftrags-ID in der Statusantwort.'
            if($progressEvent.Event -in 'JobError','JobFailed','JobCancelled','JobFatalError' -or [int]$progressEvent.TotalErrors -gt 0){
                throw "Prüfung: SharePoint meldet Fehler in Auftrag $JobId. Keine erneute Einreichung."
            }
            if($progressEvent.Event -eq 'JobWarning'){$warnings++}
            if($progressEvent.Event -eq 'JobEnd'){
                Assert-Condition ($null -ne $progressEvent.TotalErrors -and [int]$progressEvent.TotalErrors -eq 0) 'Keine bestätigte Fertigstellung des Versionsauftrags.'
                return @{id="$JobId";meta=@{warnings=[math]::Max([int]$warnings,[int]$progressEvent.TotalWarnings)}}
            }
        }
        $next=[string]$progress.NextToken
        if($next){
            Assert-Condition ($next -match '^\d{1,20}$') 'Ungültiger Fortschrittszeiger von SharePoint.'
            if($cursor -ne $next){$cursor=$next;continue}
        }
        Start-Sleep -Seconds 5
    }
    throw "Prüfung: Auftrag $JobId läuft noch. Mit -Resume den Status weiter prüfen."
}
