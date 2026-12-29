#requires -Version 7.5
# Echte Manifeste, Verschlüsselung, Block-Upload und Wiederaufnahme mit lokaler Gegenstelle.
$ErrorActionPreference='Stop'
$Mode='Import';$Apply=$true;$ConfirmFileAccess=$true;$NoProgress=$true
$writeModes=@('Import');$WaitMinutes=1
$utf8=[Text.UTF8Encoding]::new($false)
foreach($unit in 'Graph','Konsole','Serie','Links','Quelle','Journal','SharePoint','Team','Migrationspaket','Migrationstransport','Versionen','Vergleich'){
    . "$PSScriptRoot/../Lib/$unit.ps1"
}
function Assert-Failure([scriptblock]$Task,[string]$Problem){
    $bad=$false
    try{&$Task|Out-Null}catch{if($_.Exception.Message -notmatch $Problem){throw};$bad=$true}
    if(!$bad){throw "Sperre fehlt bei $Problem"}
}
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Net;
using System.Linq;
using System.Net.Http;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
public class PackageTransport : HttpMessageHandler {
 public byte[] TestKey = RandomNumberGenerator.GetBytes(32);
 public Dictionary<string,byte[]> Decoded = new Dictionary<string,byte[]>();
 public HashSet<string> Snapshots = new HashSet<string>();
 public HashSet<string> IVs = new HashSet<string>();
 public int Blocks;
 public bool Redirect;
 private MemoryStream stream = new MemoryStream();
 protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct){
    var url = req.RequestUri;
    if(url.Host!="storage123.blob.core.windows.net" || req.Headers.Authorization!=null || req.Method!=HttpMethod.Put)
       throw new Exception("Unerwartete Übertragung");
    if(Redirect) return new HttpResponseMessage(HttpStatusCode.Redirect);
    var file = url.Segments.Last();
    var bytes = await req.Content.ReadAsByteArrayAsync();
    if(url.Query.Contains("comp=block&")){stream.Write(bytes,0,bytes.Length);Blocks++;}
    else if(url.Query.Contains("comp=blocklist")){
       string iv=req.Headers.GetValues("x-ms-meta-IV").Single();
       if(!IVs.Add(iv)||!Encoding.UTF8.GetString(bytes).Contains("<Latest>"))throw new Exception("IV oder Blockliste");
       using var aes=Aes.Create();
       aes.Key=TestKey;
       Decoded[file]=aes.DecryptCbc(stream.ToArray(),Convert.FromBase64String(iv));
       stream.SetLength(0);
    }
    else if(url.Query.Contains("comp=snapshot") && Decoded.ContainsKey(file))Snapshots.Add(file);
    else throw new Exception("Unerwartete Speicheraktion");
    return new HttpResponseMessage(HttpStatusCode.Created);
 }
}
'@
$handler=[PackageTransport]::new()
$session=@{tenant='neu';transport=[Net.Http.HttpClient]::new($handler)}
$batch=@{plan=@{options=@{sharePoint=$true;metadata=$true;nativeVersions=$true};tenant='neu'};targetUsers=@{
    'u1'=@{id='new1';displayName='A & B';userPrincipalName='person1@neu.example'}
    'u2'=@{id='new2';displayName='Süd';userPrincipalName='person2@neu.example'}
};links=@{}}
$cache=New-Cache;$job=New-Job
$issues=[Collections.Generic.List[object]]::new()
$root=Join-Path ([IO.Path]::GetTempPath()) "Versionsprobe-$([guid]::NewGuid().ToString('N'))"
$webId='10000000-1111-4444-8111-000000000001'
$listId='10000000-1111-4444-8111-000000000002'
$site='https://ziel.sharepoint.com/sites/Kurs'
$cache.siteMap['source']=@{id="ziel.sharepoint.com,abc,$webId";webUrl=$site}
$cache.spoRoots[$site]=$cache.siteMap['source'].id
$taskId='77777777-1111-4444-8111-000000000005'
$state=@{posts=0;temp='';renamed=$false;interrupted=$true;allow=$true}
$stamp='2024-06-22T13:15:00Z';$start='2024-06-21T11:35:00Z'
$testBlobs=@([byte[]]@(7,8,9),[byte[]]@(11,22,33))
function Invoke-Graph {
    param([string]$Route,[string]$Method='GET',$Body,[hashtable]$Headers,[string]$OutFile,[string]$ContentType,[switch]$Allow404)
    if($Method -eq 'GET' -and $Route -match '/items/P:/'){
        if(!$state.allow){return @{id='foreign'}}
        return
    }
    if($Method -eq 'PUT' -and $Route -match '/items/P:/(Transfer-[a-z0-9]+\.docx):/content'){
        Assert-Condition ($Headers['If-None-Match'] -eq '*' -and !$Body.Length -and !$state.temp) 'Falsche Reservierung.'
        $state.temp=$Matches[1]
        return @{id='F';name=$state.temp;eTag='initial';size=0}
    }
    if($Method -eq 'PATCH' -and $Route -eq '/drives/D/items/F'){
        Assert-Condition ($state.posts -eq 1 -and $Headers['If-Match'] -ceq 'uploaded' -and $Body.'@microsoft.graph.conflictBehavior' -eq 'fail') 'Ohne Beleg umbenannt.'
        $state.renamed=$true
        return @{id='F';name='Info.docx';parentReference=@{id='P'};webUrl="$site/Info.docx"}
    }
    if($Route -match '^/drives/D/items/F(\?.*)?$'){
        $tag=if($state.changed){'abweichend'}elseif($state.posts){'uploaded'}else{'initial'}
        return @{id='F';name=$state.temp;size=$(if($state.posts){3}else{0});eTag=$tag;file=@{};parentReference=@{id='P'}
            sharepointIds=@{siteId='abc';webId=$webId;listItemId=7;listId=$listId;siteUrl=$site}}
    }
    if($Route -match '/content$'){
        $index=if($Route -match '/versions/1.0/'){0}else{1}
        [IO.File]::WriteAllBytes($OutFile,$testBlobs[$index])
        return
    }
    throw "Unerwarteter Graph-Aufruf $Method"
}
function Get-Collection($Route){
    Assert-Condition ($Route -eq '/drives/D/items/F/versions') 'Unerwartete Sammlung.'
    @{id='2.0';lastModifiedBy=@{user=@{id='new2'}};lastModifiedDateTime=$stamp}
    @{id='1.0';lastModifiedBy=@{user=@{id='new1'}};lastModifiedDateTime=$start}
}
function Wait-Graph([scriptblock]$Probe,[string]$Description){
    $out=&$Probe
    Assert-Condition $out $Description
    $out
}
function Invoke-SP($SiteUrl,$Route,$Method='GET',$Body){
    Assert-Condition ($SiteUrl -ceq $site) 'Falsche Website.'
    $path='/sites/Kurs/Dokumente/Labor'
    switch -Regex ($Route){
        'HasUniqueRoleAssignments' {return @{HasUniqueRoleAssignments=$false}}
        'GUID,File' {return @{Id=7;GUID='10000000-1111-4444-8111-000000000003';File=@{Name=$state.temp;ServerRelativeUrl="$path/$($state.temp)";UniqueId='10000000-1111-4444-8111-000000000004';Length=0}}}
        'EnableVersioning' {return @{Id=$listId;EnableVersioning=$true;MajorVersionLimit=100;RootFolder=@{ServerRelativeUrl='/sites/Kurs/Dokumente'}}}
        'GetFolderByServerRelativePath' {return @{UniqueId='10000000-1111-4444-8111-000000000006';ServerRelativeUrl=$path}}
        '/site/ProvisionMigrationContainers' {
            return @{DataContainerUri='https://storage123.blob.core.windows.net/binaries?sig=NICHTLOGGEN';MetadataContainerUri='https://storage123.blob.core.windows.net/metadata?sig=NICHTLOGGEN';EncryptionKey=[Convert]::ToBase64String($handler.TestKey)}
        }
        '/site/CreateMigrationJobEncrypted' {
            Assert-Condition ($handler.Snapshots.Count -eq 10 -and $Body.gWebId -ceq $webId -and $Body.options.AES256CBCKey -ceq [Convert]::ToBase64String($handler.TestKey)) 'Fehlende Paketteile.'
            $state.posts++
            return @{value=$taskId}
        }
        '/site/GetMigrationJobProgress' {
            if($state.fail){return @{Logs=@(@{JobId=$taskId;Event='JobError'})}}
            if($state.interrupted){throw 'Unterbrechung nach Auftrag'}
            if($Route.EndsWith('nextToken=0)')){return @{Logs=@(@{JobId=$taskId;Event='JobStart'});NextToken=135}}
            return @{d=@{GetMigrationJobProgress=@{Logs=@{results=@((ConvertTo-Data @{JobId=$taskId;Event='JobEnd';TotalErrors=0;TotalWarnings=0}))}}}}
        }
        '/ensureuser' {return @{Id=3;LoginName=$Body.logonName}}
        '/ValidateUpdateListItem' {return @{value=$Body.formValues}}
        '^/web/siteusers/getbyid\((1|2)\)\?\$select=LoginName$' {return @{LoginName="i:0#.f|membership|person$($Matches[1])@neu.example"}}
        '\?\$select=AuthorId,EditorId,Created,Modified$' {return @{AuthorId=1;EditorId=2;Created=$start;Modified=$stamp}}
    }
    throw "Unbekannte Route $Route"
}
try{
    New-Folder $root
    New-Folder (Join-Path $root 'Daten')
    Open-Journal Import 'test'
    $entry=@{path='/Info.docx';info=@{name='Info.docx';file=@{};webUrl='https://alt.sharepoint.com/Info.docx'}
        sp=@{author='u1';editor='u2';unique=$false;supported=$true;siteId='source';original=@{Created=$start;Modified=$stamp}};versions=@()}
    foreach($n in 2,1){
        $testPath=Join-Path $root "$n.bin"
        [IO.File]::WriteAllBytes($testPath,$testBlobs[$n-1])
        $hash=Get-Digest $testPath
        [IO.File]::Move($testPath,(Get-BlobPath $hash))
        $entry.versions+=@(@{info=@{id="$n.0";lastModifiedDateTime=$(if($n -eq 2){$stamp}else{$start});lastModifiedBy=@{user=@{id="u$n"}}};content=@{hash=$hash;size=3}})
    }
    $entry.content=$entry.versions[0].content
    $timeline=@(Get-FileTimeline $entry)
    $state.allow=$false
    Assert-Failure {Copy-NativeHistory $entry $timeline D P Original @{}} 'Zieldatei bereits vorhanden'
    $state.allow=$true;$state.changed=$true
    Assert-Failure {Copy-NativeHistory $entry $timeline D P Original @{}} 'Reservierte leere Datei'
    $state.changed=$false
    Assert-Failure {Copy-NativeHistory $entry $timeline D P Original @{}} 'Unterbrechung nach Auftrag'
    $state.interrupted=$false;$state.fail=$true
    Assert-Failure {Copy-NativeHistory $entry $timeline D P Original @{}} 'SharePoint meldet Fehler'
    $state.fail=$false
    $Resume=$true
    $job=New-Job
    Open-Journal Import 'test'
    Copy-NativeHistory $entry $timeline D P Original @{}
    Copy-NativeHistory $entry $timeline D P Original @{}
    Assert-Condition ($state.renamed -and $state.posts -eq 1 -and !$issues.Count -and (Get-Step 'file/Original').meta.native) 'Auftrag fehlgeschlagen oder doppelt.'
    $journal=[IO.File]::ReadAllText($job.stateFile)
    if($journal.Contains('NICHTLOGGEN') -or $journal.Contains([Convert]::ToBase64String($handler.TestKey))){throw 'Zugangsdaten im Journal.'}
    $xml=[xml]$utf8.GetString($handler.Decoded['Manifest.xml'])
    $users=[xml]$utf8.GetString($handler.Decoded['UserGroupMap.xml'])
    $roots=[xml]$utf8.GetString($handler.Decoded['RootObjectMap.xml'])
    Assert-Condition ($roots.RootObjects.RootObject.ParentId -eq $webId -and $roots.RootObjects.RootObject.Id -eq $listId) 'Abweichende RootObject-Zuordnung.'
    $emptyMaps=@{'LookupListMap.xml'='LookupLists/lookuplistmap';'Requirements.xml'='Requirements/requirements';'ViewFormsList.xml'='ViewFormsList/viewformlist'}
    foreach($part in $emptyMaps.Keys){
        $node=([xml]$utf8.GetString($handler.Decoded[$part])).DocumentElement
        $expected=$emptyMaps[$part].Split('/')
        Assert-Condition (!$node.HasChildNodes -and $node.LocalName -ceq $expected[0] -and $node.NamespaceURI -ceq "urn:deployment-$($expected[1])-schema") 'Falsche XML-Wurzel.'
    }
    $file=$xml.SPObjects.SPObject[0].File
    Assert-Condition ($xml.SPObjects.SPObject[0].ObjectType -eq 'SPFile' -and $file.Version -ceq '2.0' -and $file.Versions.File.Version -ceq '1.0' -and
        $file.Name -ceq $state.temp -and $file.ModifiedBy -eq '2' -and $file.Versions.File.ModifiedBy -eq '1' -and
        $users.UserGroupMap.Users.User[0].Name -ceq 'A & B' -and $handler.Decoded[$file.FileValue][0] -eq 11 -and
        $handler.Decoded[$file.Versions.File.FileValue][0] -eq 7) 'Manifest oder historische Datei falsch.'
    $testContainer=Get-ContainerAddress 'https://storage123.blob.core.windows.net/test?sig=NICHTLOGGEN'
    $big=[IO.MemoryStream]::new([byte[]]::new(4MB+1))
    try{Send-EncryptedBlob $testContainer 'Probe.xml' $big $handler.TestKey}finally{$big.Dispose()}
    Assert-Condition ($handler.Decoded['Probe.xml'].Length -eq 4MB+1 -and $handler.Blocks -eq 12) 'Blockgrenze falsch.'
    $handler.Redirect=$true
    Assert-Failure {Send-StorageBlock $testContainer 'Probe.xml' snapshot ([byte[]]::new(0)) 0} 'HTTP 302'
    Assert-Failure {Get-ContainerAddress 'https://storage.example/bad?sig=token'} 'Speicher'
    Write-Host 'Native Versionen, XML, getrennte Container, Verschlüsselung, Status und Wiederaufnahme geprüft.'
}finally{
    $session.transport.Dispose()
    if([IO.Directory]::Exists($root) -and !([IO.DirectoryInfo]$root).LinkTarget -and [IO.Path]::GetFileName($root) -match '^Versionsprobe-[0-9a-f]{32}$'){
        [IO.Directory]::Delete($root,$true)
    }
}
