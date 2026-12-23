#requires -Version 7.5
# Echte HTTP-Pipeline, lokaler Antwortgeber. Diese Prüfung öffnet keine Verbindung.
$ErrorActionPreference='Stop'
$Mode='Export';$Apply=$false;$Style='Plain';$session=@{}
$WaitMinutes=1
$writeModes=@('Import')
$utf8=[Text.UTF8Encoding]::new($false)
$base='https://graph.microsoft.com/v1.0'
foreach($unit in 'Graph','Konsole','Team','Journal','Rechte'){. (Join-Path $PSScriptRoot "../Lib/$unit.ps1")}

function Assert-Throws([scriptblock]$Do,[string]$Pattern) {
    $fail=$null
    try{& $Do|Out-Null}catch{$fail=$_.Exception.Message}
    if(!$fail -or $fail -notmatch $Pattern){throw "Fehlende Sperre $Pattern Ergebnis $fail"}
    Write-Host "Erwartete Sperre erkannt · $Pattern"
}
foreach($unknown in @(
    @{roles=@('read');grantedToV2=@{user=@{displayName='Anna'}}},
    @{roles=@('read');link=@{scope='organization'}},
    @{roles=@('read');grantedToIdentitiesV2=@(@{user=@{id='ok'}},@{user=@{displayName='Anna'}})}
)){
    Assert-Condition (!(Get-AccessSignature @($unknown))) 'Unbestimmte oder geteilte Rechte akzeptiert.'
}
Assert-Condition ((Get-AccessSignature @(@{roles=@('read');grantedToV2=@{user=@{id='abc'}}})) -match '^[A-F0-9]{64}$') 'Benutzer-ID fehlt.'
function Get-GraphToken {return 'offline'}

Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Text;
public class OfflineGraph : HttpMessageHandler{
  public int sync=0; public long Bytes=0; public int Writes=0;
  protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct){
    var path=req.RequestUri.PathAndQuery;
    bool graph=req.RequestUri.Host=="graph.microsoft.com";
    if(graph!=(req.Headers.Authorization!=null)) throw new Exception("token leak");
    var response=new HttpResponseMessage(HttpStatusCode.OK);
    string json="{}";
    if(path=="/v1.0/page" && sync++==0){response.StatusCode=HttpStatusCode.TooManyRequests;response.Headers.RetryAfter=new System.Net.Http.Headers.RetryConditionHeaderValue(TimeSpan.Zero);}
    else if(path=="/v1.0/page")json="{\"value\":[{\"id\":\"1\"}],\"@odata.nextLink\":\"https://graph.microsoft.com/v1.0/end\"}";
    else if(path=="/v1.0/end")json="{\"value\":[{\"id\":\"2\"}]}";
    else if(path=="/v1.0/loop")json="{\"value\":[],\"@odata.nextLink\":\"https://graph.microsoft.com/v1.0/loop\"}";
    else if(path=="/v1.0/bad")json="{\"value\":[],\"@odata.nextLink\":\"https://graph.microsoft.com.evil.example/v1.0/path\"}";
    else if(path=="/v1.0/throw"){Writes++;response.StatusCode=HttpStatusCode.BadGateway;}
    else if(path=="/v1.0/blob"){response.StatusCode=HttpStatusCode.Found;response.Headers.Location=new Uri("https://example.sharepoint.com/bytes");}
    else if(path=="/bytes"){response.Content=new ByteArrayContent(new byte[]{1,2,3});return response;}
    else if(path.EndsWith("createUploadSession"))json="{\"uploadUrl\":\"https://school.sharepoint.com/up\"}";
    else if(path=="/up"){
       var chunk=await req.Content.ReadAsByteArrayAsync();
       var range=req.Content.Headers.ContentRange;
       if(range.From!=Bytes || range.To!=Bytes+chunk.Length-1 || (range.To<range.Length-1 && chunk.Length%327680!=0))throw new Exception("range");
       Bytes+=chunk.Length;
       json=Bytes==range.Length?"{\"name\":\"gross.bin\",\"id\":\"i\",\"size\":"+Bytes+"}":"{\"nextExpectedRanges\":[\""+Bytes+"-\"]}";
    }
    else if(path=="/v1.0/async"){response.StatusCode=HttpStatusCode.Accepted;response.Headers.Location=new Uri("/teams('id')/operations('op')", UriKind.Relative);return response;}
    else if(path.Contains("/operations(")){json="{\"status\":\"succeeded\",\"targetResourceId\":\"123\"}";}
    else {throw new Exception("Endpoint "+path);}
    response.Content=new StringContent(json,Encoding.UTF8,"application/json");
    return response;
  }
}
'@
$testClient=[OfflineGraph]::new()
$session.transport=[Net.Http.HttpClient]::new($testClient)
$x=@(Get-Collection '/page')
Assert-Condition ($x.Count -eq 2 -and $x[1].id -eq '2' -and $testClient.sync -eq 2) 'Retry/pagination'
Write-Host 'HTTP-Header, Wiederholung und Folgeseiten geprüft'
Assert-Throws {Get-Collection '/loop'} 'zyklisch'
Assert-Throws {Get-Collection '/bad'} 'Adresse'
Assert-Throws {Invoke-Graph '/chats/1/messages'} 'außerhalb'
Assert-Throws {Invoke-Graph '/edu/submit' POST} 'gesperrt'
Assert-Throws {Invoke-Graph 'https://other.invalid/up' -Transfer} 'Host'
$fileName=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')+'.test')
try{
$null=Invoke-Graph '/blob' -OutFile $fileName
Assert-Condition (([IO.FileInfo]$fileName).Length -eq 3) 'Redirect'
$Mode='Import';$Apply=$true
Assert-Throws {Invoke-Graph '/throw' POST @{} } '502'
Assert-Condition ($testClient.Writes -eq 1) 'Ambiguous write replayed'
Assert-Condition ((Resolve-Resource (New-AsyncResource '/async' @{a='ü'})) -ceq '123') 'Async'
[IO.File]::WriteAllBytes($fileName,[byte[]]::new(22MB+791))
$large=Send-DriveFile 'driver' 'folder' 'gross.bin' $fileName
Assert-Condition ($large.size -eq 22MB+791 -and $testClient.Bytes -eq $large.size) 'Upload failure'
Write-Host 'Große Datei, sichere Umleitung und asynchrone Aufträge geprüft'
}finally{
    $session.transport.Dispose()
    if([IO.File]::Exists($fileName)){[IO.File]::Delete($fileName)}
}
