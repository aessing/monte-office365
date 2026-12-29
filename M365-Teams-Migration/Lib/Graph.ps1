function New-Folder([string]$Directory) {
    $null=[IO.Directory]::CreateDirectory($Directory)
    if(-not $IsWindows){[IO.File]::SetUnixFileMode($Directory,[IO.UnixFileMode]448)}
}
function Save-Text([string]$File,[string]$Text) {
    $tmp=$File+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    [IO.File]::WriteAllText($tmp,$Text,$utf8)
    [IO.File]::Move($tmp,$File,$true)
}
function ConvertTo-Data($Object) { ConvertTo-Json -InputObject $Object -Depth 100 -Compress -WarningAction Stop }
function Read-Data([string]$File) { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($File)) -AsHashtable -DateKind String -NoEnumerate }
function Get-Digest([string]$File) { (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash }
function Get-Fingerprint([string]$Text) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($Text))) }
function ConvertTo-Segment([string]$Value) {
    if([string]::IsNullOrWhiteSpace($Value) -or $Value -in '.','..' -or $Value -match '[\x00-\x1f]'){throw 'Ungültiges URL-Segment.'}
    [uri]::EscapeDataString($Value)
}
function Select-Fields($Object,[string[]]$Names) {
    $out=[ordered]@{}
    foreach($key in $Names){if($null -ne $Object.$key){$out[$key]=$Object.$key}}
    $out
}
function Add-Issue([string]$Area,[string]$Object,[string]$Message,[ValidateSet('Hinweis','Fehler','Info')][string]$Level='Hinweis') {
    $notice=[ordered]@{level=$Level;area=$Area;object=$Object;message=$Message}
    if($job.checkSection){$notice.section=$job.checkSection}
    $issues.Add($notice)
    if($Level -eq 'Fehler'){$job.errors++}
}
function Get-Failure($Record) {
    $msg=$Record.Exception.Message
    if($msg -match '^Graph HTTP |^Graph-Transport|^Prüfung:|^Ziel:|^Anmeldung:'){return $msg}
    return "Fehler in Zeile $($Record.InvocationInfo.ScriptLineNumber) ($($Record.Exception.GetType().Name))."
}
function Get-Optional([string]$Area,[string]$Object,[scriptblock]$Action,[switch]$NotFoundOK) {
    try { & $Action } catch {
        if($NotFoundOK -and $_.Exception.Data['Status'] -eq 404){return}
        Add-Issue $Area $Object (Get-Failure $_) Fehler
    }
}
function Assert-Condition($Condition,[string]$Message) { if(-not $Condition){throw "Prüfung: $Message"} }
function Initialize-PortablePfx {
    if('Schulteam.PortablePfx' -as [type]){return}
    $refs=@(Get-ChildItem -LiteralPath (Join-Path $PSHOME 'ref') -Filter '*.dll'|ForEach-Object {$_.FullName})
    $refs+=@([Security.Cryptography.Pkcs.Pkcs12Info].Assembly.Location,[Microsoft.Identity.Client.AssertionRequestOptions].Assembly.Location)
    Add-Type -LiteralPath (Join-Path $PSScriptRoot 'PortablePfx.cs') -ReferencedAssemblies $refs -ErrorAction Stop
}
function Start-Authentication {
    Assert-Condition ($TenantId -and $TenantId -ne $empty) 'TenantId fehlt.'
    # Microsofts MSAL-Client aus dem installierten Graph-Paket. Keine Token auf der Platte.
    if(-not ('Microsoft.Identity.Client.PublicClientApplicationBuilder' -as [type])){
        $mods=@(Get-Module -ListAvailable Microsoft.Graph.Authentication | Sort-Object Version -Descending)
        $mod=($mods|Where-Object {$_.Version.ToString() -eq '2.42.0'}|Select-Object -First 1) ?? ($mods|Select-Object -First 1)
        Assert-Condition $mod 'Microsoft.Graph.Authentication fehlt. Installationshinweis in ANLEITUNG.md.'
        $dep=Join-Path $mod.ModuleBase 'Dependencies'
        foreach($lib in 'Microsoft.IdentityModel.Abstractions.dll','Core/Microsoft.Identity.Client.dll'){
            $dll=Join-Path $dep $lib
            Assert-Condition (Test-Path -LiteralPath $dll) 'Unbekannter MSAL-Paketaufbau. Siehe ANLEITUNG.md.'
            Add-Type -LiteralPath $dll
        }
    }
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    $session.transport=[Net.Http.HttpClient]::new($handler)
    $session.transport.Timeout=[timespan]::FromMinutes(15)
    $authority="https://login.microsoftonline.com/$TenantId"
    if($Mode -notin 'Check','Demo','Status','Compare'){
        Assert-Condition ($ClientId -and $ClientId -ne $empty) 'ClientId fehlt.'
        Assert-Condition (@($Certificate,$CertificatePath,$PromptForSecret|Where-Object {$_}).Count -eq 1) 'Genau eine Anmeldemethode angeben.'
        Assert-Condition (!$PortablePfx -or $CertificatePath) 'PortablePfx nur mit einem PFX-Pfad verwenden.'
        $cert=$Certificate
        if($CertificatePath){
            Clear-Activity
            if($null -eq $CertificatePassword){$CertificatePassword=Read-Host 'Passwort der PFX-Datei' -AsSecureString}
            $pfx=(Resolve-Path -LiteralPath $CertificatePath).ProviderPath
            if($PortablePfx){
                Initialize-PortablePfx
                try{$session.signer=[Schulteam.PortablePfx]::new($pfx,$CertificatePassword,$TenantId,$ClientId)}
                catch{throw 'Anmeldung: PFX-Datei prüfen. Der portable Modus benötigt ein gültiges Zertifikat mit einem kennwortgeschützten RSA-Schlüssel ab 2048 Bit.'}
            }else{
                try{
                    $cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new(
                        $pfx,$CertificatePassword,[Security.Cryptography.X509Certificates.X509KeyStorageFlags]::DefaultKeySet)
                }catch{throw 'Anmeldung: PFX-Datei, Kennwort und Zertifikatsspeicher prüfen. Bei fehlendem macOS-Schlüsselbund kann -PortablePfx verwendet werden.'}
                $session.loadedCert=$cert
            }
        }
        $builder=[Microsoft.Identity.Client.ConfidentialClientApplicationBuilder]::Create("$ClientId").WithAuthority($authority)
        if($session.signer){
            $session.app=$builder.WithClientAssertion($session.signer.Callback).Build()
        }elseif($PromptForSecret){
            Clear-Activity
            $secret=Read-Host 'App-Geheimnis für diesen Lauf' -AsSecureString
            try {
                Assert-Condition ($secret.Length -gt 0) 'App-Geheimnis fehlt.'
                $session.app=$builder.WithClientSecret([Net.NetworkCredential]::new('',$secret).Password).Build()
            } finally {$secret.Dispose()}
        }else{
            Assert-Condition ($cert.HasPrivateKey -and $cert.NotAfter -gt [datetime]::Now -and $cert.NotBefore -le [datetime]::Now) 'Gültiges Zertifikat mit privatem Schlüssel erforderlich.'
            $session.app=$builder.WithCertificate($cert).Build()
        }
    }
    if($TeacherClientId -and $TeacherClientId -ne $empty){
        $session.teacher=[Microsoft.Identity.Client.PublicClientApplicationBuilder]::Create("$TeacherClientId").WithAuthority($authority).WithRedirectUri('http://localhost').Build()
    }
    if($NotesClientId -and $NotesClientId -ne $empty){
        $session.public=[Microsoft.Identity.Client.PublicClientApplicationBuilder]::Create("$NotesClientId").WithAuthority($authority).WithRedirectUri('http://localhost').Build()
    }
}
function Get-AppToken([string]$Scope) {
    # MSAL kann bei App-Anmeldungen die Mandanten-ID im Ergebnis auslassen.
    $request=$session.app.AcquireTokenForClient([string[]]@($Scope)).WithTenantId("$TenantId")
    $auth=$request.ExecuteAsync().GetAwaiter().GetResult()
    Assert-Condition (!$auth.TenantId -or $auth.TenantId -eq "$TenantId") 'Falscher Mandant.'
    Assert-Condition ($auth.AccessToken) 'Zugriffstoken fehlt.'
    $auth.AccessToken
}
function Get-GraphToken {
    try {
        if($session.grading){
            $scopes=[string[]]@(if($Mode -in 'Export','Verify'){'https://graph.microsoft.com/EduAssignments.Read'}
                else{'https://graph.microsoft.com/EduAssignments.ReadWrite';'https://graph.microsoft.com/EduCurricula.ReadWrite'})
            if(!$TeacherAccount){throw 'Kein Lehrkraftkonto'}
            if(!$session.teacherLogins){$session.teacherLogins=@{}}
            $login=$session.teacherLogins[$TeacherAccount]
            if($login){
                $auth=$session.teacher.AcquireTokenSilent($scopes,$login).ExecuteAsync().GetAwaiter().GetResult()
            }else{
                Clear-Activity
                Write-Value 'Lehrkraft' "$TeacherAccount · Im Browser anmelden" brand
                $auth=$session.teacher.AcquireTokenInteractive($scopes).WithLoginHint($TeacherAccount).ExecuteAsync().GetAwaiter().GetResult()
            }
            if($auth.Account.Username -ne $TeacherAccount -or $auth.TenantId -ne "$TenantId"){throw 'Falsche Lehrkraft oder falscher Tenant'}
            $session.teacherLogins[$TeacherAccount]=$auth.Account
        }elseif($session.delegated){
            $scopes=[string[]]@($(if($Mode -in 'Export','NotebookPlan','Verify'){'https://graph.microsoft.com/Notes.Read.All'}else{'https://graph.microsoft.com/Notes.ReadWrite.All'}))
            if($session.account){ $auth=$session.public.AcquireTokenSilent($scopes,$session.account).ExecuteAsync().GetAwaiter().GetResult() }
            else {
                Show-Activity 'OneNote im Browser anmelden' -Now
                $request=$session.public.AcquireTokenInteractive($scopes)
                if($NotesAccount){$request=$request.WithLoginHint($NotesAccount)}
                $auth=$request.ExecuteAsync().GetAwaiter().GetResult()
                if($NotesAccount -and $auth.Account.Username -ne $NotesAccount){throw 'Falsches Konto'}
                $session.account=$auth.Account
            }
        } else {
            return Get-AppToken 'https://graph.microsoft.com/.default'
        }
        if($auth.TenantId -ne "$TenantId"){throw 'Falscher Mandant'}
        $auth.AccessToken
    } catch {throw 'Anmeldung: Tenant, App, Zertifikat, Konto oder Zustimmung prüfen.'}
}
function Test-GraphUri([uri]$Uri) {
    if(-not ($Uri.IsAbsoluteUri -and $Uri.Scheme -eq 'https' -and $Uri.IsDefaultPort -and !$Uri.UserInfo -and $Uri.Host -eq 'graph.microsoft.com' -and $Uri.AbsolutePath -cmatch '^/v1\.0/' -and !$Uri.Fragment)){throw 'Prüfung: Unerwartete Graph-Adresse.'}
    if([uri]::UnescapeDataString($Uri.AbsolutePath) -match '/chats(?:/|$)|/getAllMessages|/sendMail|/mailFolders|/users/[^/]+/drive(s)?(?:/|$)|/me/drive(s)?(?:/|$)'){throw 'Prüfung: Endpunkt außerhalb des Auftrags.'}
}
function Test-TransferUri([uri]$Uri) {
    Assert-Condition ($Uri.Scheme -eq 'https' -and $Uri.IsDefaultPort -and !$Uri.UserInfo -and $Uri.Host -match '\.(sharepoint\.com|1drv\.com|sharepointonline\.com|onedrive\.com)$') 'Nicht freigegebener Host für Dateitransfer.'
}
function Invoke-Transport {
    param([string]$Method,[uri]$Uri,$Body,[hashtable]$Headers,[string]$OutFile,[switch]$Transfer,[string]$ContentType)
    if($Transfer){Test-TransferUri $Uri}else{Test-GraphUri $Uri}
    $req=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($Method),$Uri)
    $res=$null
    try {
        if(!$Transfer){
            $req.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',(Get-GraphToken))
            $null=$req.Headers.TryAddWithoutValidation('Prefer','include-unknown-enum-members')
        }
        if($null -ne $Body){
            if($Body -is [byte[]]){$req.Content=[Net.Http.ByteArrayContent]::new($Body)}
            elseif($Body -is [Net.Http.HttpContent]){$req.Content=$Body}
            else {$req.Content=[Net.Http.StringContent]::new((ConvertTo-Data $Body),$utf8,'application/json')}
            if($ContentType){$req.Content.Headers.ContentType=[Net.Http.Headers.MediaTypeHeaderValue]::Parse($ContentType)}
        }
        foreach($h in $Headers.Keys){
            if($h -eq 'Content-Range'){$null=$req.Content.Headers.TryAddWithoutValidation($h,[string]$Headers[$h])}
            else{$null=$req.Headers.TryAddWithoutValidation($h,[string]$Headers[$h])}
        }
        $res=$session.transport.SendAsync($req,[Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        $info=@{status=[int]$res.StatusCode; location=[string]$res.Headers.Location; retry=$res.Headers.RetryAfter.Delta.TotalSeconds
            mime=[string]$res.Content.Headers.ContentType.MediaType; value=$null; code=''; trace=''}
        if($res.Headers.Contains('request-id')){$info.trace=($res.Headers.GetValues('request-id')|Select-Object -First 1)}
        if($res.IsSuccessStatusCode -and $OutFile){
            $stream=[IO.File]::Open($OutFile,'Create','Write','None')
            try{$res.Content.CopyToAsync($stream).GetAwaiter().GetResult()|Out-Null}finally{$stream.Dispose()}
        } elseif($info.status -notin 301,302,303,307,308,204){
            $raw=$res.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if($raw -and $res.IsSuccessStatusCode){$info.value=ConvertFrom-Json -InputObject $raw -AsHashtable -DateKind String -NoEnumerate}
            elseif($raw -match '"code"\s*:\s*"([\w.:-]{1,100})"'){$info.code=$Matches[1]}
        }
        $info
    } catch {
        if($_.Exception.Message -like 'Anmeldung:*'){throw}
        throw "Graph-Transport für $Method fehlgeschlagen ($($_.Exception.GetType().Name))."
    } finally {if($res){$res.Dispose()}; $req.Dispose()}
}
function Invoke-Graph {
    param([string]$Route,[string]$Method='GET',$Body=$null,[hashtable]$Headers=@{},[string]$OutFile,
          [switch]$Transfer,[string]$ContentType,[switch]$Allow404,[switch]$Full)
    if($Method -ne 'GET' -and (!$Apply -or $Mode -notin $writeModes)){throw 'Prüfung: Schreibzugriff gesperrt.'}
    if($Mode -eq 'Repair' -and $Method -ne 'GET'){
        Assert-Condition ($ConfirmRepair -and $batch.repairId -and $Method -eq 'POST' -and !$Transfer -and
            $Route -match '^/teams/[0-9a-f-]+/(installedApps|channels/[^/?]+/tabs)$') 'Beim Reparieren nur bestätigte App- und Registerkartenanlagen zulässig.'
    }
    if($Mode -eq 'Prepare' -and $Method -ne 'GET'){
        $permitted=(!$Transfer -and (
            ($Method -eq 'POST' -and $Route -match '^/teams(?:/[a-f0-9-]+/(?:members|channels(?:/[^/?]+/members)?))?$') -or
            ($Method -eq 'PATCH' -and $Route -match '^/teams/[a-f0-9-]+(?:/channels/[^/?]+)?$') -or
            ($Method -eq 'PUT' -and $Route -match '^/teams/[a-f0-9-]+/photo/\$value$')
        ))
        Assert-Condition $permitted 'Im Vorbereitungsschritt ist nur das Anlegen der Teamstruktur freigegeben.'
    }
    if($session.grading -and $Route -notmatch '^(https://graph.microsoft.com/v1\.0)?/education/(me/rubrics|classes/[0-9a-f-]+/)'){throw 'Prüfung: Route außerhalb der Rechte für die Lehrkraft.'}
    if($Method -ne 'GET' -and !$Transfer){
        Assert-Condition ($Method -in 'POST','PUT','PATCH') 'HTTP-Methode außerhalb des Auftrags.'
        if($Route -match '/education/.+/(publish|return|submit|reassign|excuse)$'){
            $required=@{publish='Publish';submit='Work';return='Release';reassign='Release';excuse='Release'}[$Matches[1]]
            Assert-Condition ($Mode -eq $required -and $ConfirmAcademicActions -and $session.grading) 'Schulaktion nicht freigegeben.'
        }
        if($Route -match '/microsoft\.graph\.sitePage/publish$'){Assert-Condition ($Mode -eq 'Pages' -and $ConfirmPagePublication) 'Seitenfreigabe gesperrt.'}
        if($Route -match '/(archive|unarchive)$'){Assert-Condition ($Mode -eq 'Finalize') 'Archivstatus nicht freigegeben.'}
    }
    if($session.delegated -and $Route -notmatch '/onenote/'){throw 'Prüfung: Falsche Anmeldung für diese Route.'}
    if($Route.StartsWith('/')){$Route=$base+$Route}
    $redirects=0
    if($ui){$ui.calls++; Show-Activity}
    for($i=0;;$i++){
        try {$r=Invoke-Transport -Method $Method -Uri $Route -Body $Body -Headers $Headers -OutFile $OutFile -Transfer:$Transfer -ContentType $ContentType}
        catch {
            if($Method -ne 'GET' -or $i -ge 3 -or $_.Exception.Message -notlike 'Graph-Transport*'){throw}
            Start-Sleep -Seconds ([math]::Pow(2,$i)); continue
        }
        if($r.status -in 301,302,303,307,308 -and $OutFile -and $Method -eq 'GET' -and $redirects++ -lt 4){
            $Route=$r.location; $Transfer=$true; $Headers=@{}; continue
        }
        if($r.status -eq 404 -and $Allow404){return}
        if($r.status -ge 200 -and $r.status -lt 300){
            if($Full){return $r}
            if($OutFile){return $r.mime}
            return $r.value
        }
        if($i -lt 7 -and $Body -isnot [Net.Http.HttpContent] -and ($r.status -eq 429 -or ($Method -eq 'GET' -and $r.status -in 408,500,502,503,504))){
            $pause=[math]::Max([double]$r.retry,[math]::Min(60,[math]::Pow(2,$i)+1))
            Show-Activity "Graph HTTP $($r.status) · $pause s Pause" -Now
            Start-Sleep -Seconds $pause
            Show-Activity '' -Now
            continue
        }
        $e=[Exception]::new("Graph HTTP $($r.status) $Method $($r.code) [Request-ID $($r.trace)]")
        $e.Data['Status']=$r.status
        throw $e
    }
}
function Get-Collection([string]$Route) {
    $visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while($Route){
        Assert-Condition ($visited.Add($Route)) 'Zyklischer Seitenverweis.'
        $page=Invoke-Graph $Route
        Assert-Condition ($page -is [Collections.IDictionary] -and $page.Contains('value') -and $page.value -is [array]) 'Liste fehlt in der Graph-Antwort.'
        foreach($entry in $page.value){$entry}
        $Route=$page.'@odata.nextLink'
    }
}
function Wait-Graph([scriptblock]$Probe,[string]$Description) {
    $end=[datetime]::UtcNow.AddMinutes($WaitMinutes)
    do{
        try{$found=& $Probe; if($found){return $found}}
        catch {if($_.Exception.Data['Status'] -notin 404,409,423,503){throw}}
        Show-Activity "Warte auf $Description" -Now
        Start-Sleep -Seconds 5
    }while([datetime]::UtcNow -lt $end)
    throw "Ziel: Zeitlimit für $Description."
}
