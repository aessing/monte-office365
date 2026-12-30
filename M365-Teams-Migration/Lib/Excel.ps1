
# Arbeitsmappe. Jede Person erscheint genau einmal im Kontenblatt.
function Get-Role($Member){
    if(!$Member){return 'Kein Teamzugriff'}
    if($Member.roles -contains 'owner'){return 'Besitzer'}
    if($Member.roles -contains 'guest'){return 'Gast'}
    return 'Mitglied'
}
function Get-FileRows($Data) {
    $personLookup=@{}
    foreach($p in $Data.people){$personLookup[$p.id]=$p}
    foreach($book in $Data.notes){
        foreach($part in Get-SourceSections $book.tree (Get-BookKey $book)){
            $scope=$part.part.access
            $path=$part.names -join ' / '
            $zone="OneNote · $($book.info.displayName)"
            if(!$scope.effective){
                ,@($zone,$path,'Nicht ermittelt','','Abschnitt',$part.part.info.id,'Zugriff prüfen')
                continue
            }
            foreach($id in $scope.effective.psbase.Keys|Sort-Object){
                $bits=$scope.effective[$id]
                if(!($bits.low -band 1L)){continue}
                $role=if($bits.low -band 4L){'Lesen und Bearbeiten'}else{'Lesen'}
                ,@($zone,$path,($personLookup[$id].upn ?? $id),$role,'Wirksame Rechte',$scope.file,'Abschnitt prüfen')
            }
        }
    }
    foreach($site in $Data.sites){
        foreach($grant in $site.webAccess){
            foreach($person in $grant.people){
                ,@($site.info.webUrl,'/',($person.name ?? $person.login),$grant.role,"Website · $($grant.container)",($person.user ?? $person.login),'Zugriff prüfen')
            }
        }
    }
    foreach($drive in $Data.storage){
        $rootRecord=@{info=$drive.root;path='/';sp=$drive.sp;permissions=$drive.rootPermissions;isLibrary=$true}
        foreach($item in (@($rootRecord)+@($drive.entries))){
            $transfer=if($item.isLibrary){'Bibliotheksrechte'}elseif($item.archiveOnly){'Nur Archiv'}elseif($item.isChannelRoot){'Kanalordner'}elseif($item.sp.unique){'Eigene Rechte'}elseif(!$item.channel){'Website prüfen'}else{'Kanalrechte'}
            foreach($assignment in $item.sp.roles){
                ,@($drive.label,$item.path,($assignment.name ?? $assignment.login),$assignment.label,'SharePoint-Einzelrecht',$item.info.id,$transfer)
                foreach($userId in $assignment.custom.members){
                    $sourceUser=$personLookup[$userId]
                    ,@($drive.label,$item.path,($sourceUser.upn ?? $userId),$assignment.label,"Gruppe · $($assignment.custom.name)",$item.info.id,$transfer)
                }
            }
            if(!$item.permissions.Count){,@($drive.label,$item.path,'Nicht ermittelt','','',$item.info.id,$transfer)}
            foreach($perm in $item.permissions){
                $names=foreach($who in @($perm.grantedToV2)+@($perm.grantedToIdentitiesV2)+@($perm.grantedTo)){
                    if($who){$who.user.displayName ?? $who.siteUser.displayName ?? $who.group.displayName ?? $who.siteGroup.displayName ?? $who.application.displayName}
                }
                ,@($drive.label,$item.path,(@($names|Sort-Object -Unique) -join ', '),($perm.roles -join ', '),($perm.link.scope ?? 'Objekt'),$item.info.id,$transfer)
            }
        }
    }
}
function Read-ZipXml($Zip,[string]$Name){
    $item=$Zip.GetEntry($Name)
    Assert-Condition ($item -and $item.Length -lt 200MB) "Excel-Eintrag fehlt oder ist zu groß ($Name)."
    $inputStream=$item.Open()
    $xml=[xml]::new()
    $xml.XmlResolver=$null
    $cfg=[Xml.XmlReaderSettings]::new()
    $cfg.DtdProcessing='Prohibit'; $cfg.MaxCharactersInDocument=200MB
    $reader=[Xml.XmlReader]::Create($inputStream,$cfg)
    try{$xml.Load($reader)}finally{$reader.Dispose();$inputStream.Dispose()}
    $xml
}
function Write-TemplateSheet($Writer,$Doc,$Data,[int]$SheetIndex){
    $sheetRows=$Doc.DocumentElement.sheetData
    $sample=$sheetRows.row[1]
    $styles=@($sample.c | ForEach-Object {$_.s})
    $null=$sheetRows.ReplaceChild($Doc.CreateComment('rows'),$sample)
    $outer=$Doc.OuterXml
    $at=$outer.IndexOf('<!--rows-->',[StringComparison]::Ordinal)
    Assert-Condition ($at -ge 0) 'Falsche Excel-Vorlage.'
    $Writer.Write($outer.Substring(0,$at))
    $num=1
    Get-BookRows $Data $SheetIndex|ForEach-Object {
        $record=$_
        $num++
        if($num -gt 1048576){throw 'Prüfung: Zu viele Excel-Zeilen. Daten liegen im JSON-Export.'}
        $height=26
        foreach($v in $record){$height=[math]::Min(390,[math]::Max([int]$height,16*[int][math]::Ceiling(([string]$v).Length/30)))}
        $Writer.Write("<x:row r=`"$num`" ht=`"$height`" customHeight=`"1`">")
        for($i=0;$i -lt $styles.Count;$i++){
            $ref=[string][char](65+$i)+$num
            $val=([string]$record[$i]) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]',' '
            $val=$val -replace '_(?=x[0-9A-Fa-f]{4}_)','_x005F_'
            $safe=[Security.SecurityElement]::Escape($val)
            $Writer.Write("<x:c r=`"$ref`" s=`"$($styles[$i])`" t=`"inlineStr`"><x:is><x:t xml:space=`"preserve`">$safe</x:t></x:is></x:c>")
        }
        $Writer.Write('</x:row>')
    }
    if($num -eq 1){$Writer.Write($sample.OuterXml); $num=2}
    $Writer.Write($outer.Substring($at+'<!--rows-->'.Length))
    return ([string][char](64+$styles.Count)+$num)
}
function New-Workbook($Data,[string]$File){
    $src=[IO.Compression.ZipFile]::OpenRead((Join-Path $PSScriptRoot '../Zuordnung.xlsx'))
    $dest=[IO.Compression.ZipFile]::Open($File,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $sizes=@{}
        foreach($ent in $src.Entries|Sort-Object @{Expression={$_.FullName -like 'xl/tables/*'}},FullName){
            $n=$ent.FullName
            $os=$dest.CreateEntry($n).Open()
            try {
                if($n -match '^xl/worksheets/sheet([1-7])\.xml$'){
                    $idx=$Matches[1]
                    $writer=[IO.StreamWriter]::new($os,$utf8)
                    try{$sizes[$idx]=Write-TemplateSheet $writer (Read-ZipXml $src $n) $Data ([int]$idx)}finally{$writer.Dispose()}
                }elseif($n -match '^xl/tables/table([1-7])\.xml$'){
                    $end=$sizes[$Matches[1]]
                    $doc=Read-ZipXml $src $n
                    $doc.DocumentElement.SetAttribute('ref',"A1:$end")
                    $doc.DocumentElement.autoFilter.SetAttribute('ref',"A1:$end")
                    $doc.Save($os)
                }else{
                    $is=$ent.Open()
                    try{$is.CopyTo($os)}finally{$is.Dispose()}
                }
            }finally{$os.Dispose()}
        }
    }finally{$dest.Dispose();$src.Dispose()}
}
function Read-Workbook($Data,[string]$File,[switch]$Partial,[string[]]$Excluded) {
    $book=[IO.Compression.ZipFile]::OpenRead($File)
    try {
        $sheet=(Read-ZipXml $book 'xl/workbook.xml').DocumentElement.sheets.sheet | Where-Object name -eq 'Konten'
        Assert-Condition ($null -ne $sheet) 'Kontenblatt fehlt.'
        $rid=$sheet.GetAttribute('id','http://schemas.openxmlformats.org/officeDocument/2006/relationships')
        $rel=(Read-ZipXml $book 'xl/_rels/workbook.xml.rels').DocumentElement.Relationship | Where-Object Id -eq $rid
        $target=$rel.Target -replace '^/?xl/',''
        Assert-Condition ($target -match '^worksheets/sheet[0-9]+\.xml$') 'Excel-Verknüpfung ungeeignet.'
        $ss=[Collections.Generic.List[string]]::new()
        if($book.GetEntry('xl/sharedStrings.xml')){
            foreach($si in (Read-ZipXml $book 'xl/sharedStrings.xml').DocumentElement.si){$ss.Add($si.InnerText)}
        }
        $doc=Read-ZipXml $book "xl/$target"
        Assert-Condition ($doc.DocumentElement.sheetData.row[0].r -eq '1') 'Kopfzeile fehlt.'
        $expected=@{}; $map=@{}; $used=@{}
        foreach($row in Get-AccountRows $Data){$expected[$row[4]]=$row}
        foreach($line in $doc.DocumentElement.sheetData.row){
            $cells=@{}
            foreach($cell in $line.c){
                $col=$cell.r -replace '\d',''
                if($col -notin 'A','B','C','D','E','F','G'){continue}
                Assert-Condition (!$cell.SelectSingleNode('./*[local-name()="f"]') -and !$cells.ContainsKey($col)) "Formel oder doppelte Zelle $($cell.r)."
                $value=switch($cell.t){
                    'inlineStr' {$cell.is.InnerText}
                    's' {$ss[[int]$cell.v]}
                    'e' {throw "Prüfung: Excel-Fehler in $($cell.r)."}
                    default {$cell.v}
                }
                $cells[$col]=([string]$value) -replace '_x005F_(?=x[0-9A-Fa-f]{4}_)','_'
            }
            if($line.r -eq '1'){
                Assert-Condition ($cells.C -ceq 'UPN Ziel' -and $cells.E -ceq 'Quell-ID') 'Spalten wurden verändert.'
                continue
            }
            if(!($cells.Values -join '').Trim()){continue}
            $key=$cells.E
            $want=$expected[$key]
            Assert-Condition ($want -and !$map.ContainsKey($key)) "Unbekannte oder doppelte Quell-ID in Zeile $($line.r)."
            foreach($i in 0,1,3,4,5,6){
                Assert-Condition ($cells[[string][char](65+$i)] -ceq [string]$want[$i]) "Unveränderliche Daten in Zeile $($line.r) stimmen nicht mit dem Export überein."
            }
            $upn=([string]$cells.C).Trim()
            if($key -in $Excluded){
                Assert-Condition (!$upn) "Ausgeschlossenes Quellkonto: C$($line.r) muss leer sein."
                $map[$key]=''
                continue
            }
            if(!$upn -and $Partial){$map[$key]='';continue}
            Assert-Condition ($upn -match '^[^\s@/\\?*<>"=:;,]{1,128}@[a-z0-9][a-z0-9.-]*\.[a-z0-9-]+$') "Ziel-UPN fehlt oder ist ungültig in C$($line.r)."
            Assert-Condition (!$used.ContainsKey($upn)) "Doppelter Ziel-UPN in C$($line.r)."
            $used[$upn]=$true; $map[$key]=$upn
        }
        Assert-Condition ($map.Count -eq $expected.Count -and $map.Count -gt 0) 'Mindestens eine Person fehlt.'
        $map
    }finally{$book.Dispose()}
}

function Get-AccountRows($Data){
    foreach($person in $Data.people | Sort-Object {$_.name},{$_.id}){
        $uses=($person.usage -replace '^private$','Privatkanal' -replace '^shared$','Geteilter Kanal') -join ', '
        ,@($person.name,$person.upn,($batch.prefill[$person.id] ?? ''),[string]$person.countTeams,$person.id,$uses,$Data.exportId)
    }
}
function Get-BookRows($Data,[int]$Index){
    if($Index -eq 1){Get-AccountRows $Data;return}
    foreach($item in $Data.teams){
        $n=$item.counts
        $name=$item.name
        if($Index -eq 2){
            ,@($name,$item.type,$n.Teammitglieder,$n.Kanäle,$n.Privat,$n.Geteilt,$n.Dateien,($n.Beiträge+$n.Antworten),$item.id)
        }elseif($Index -eq 6){
            ,@($name,$n.Pläne,$n.PlannerAufgaben,$n.Notizbücher,$n.Seiten,$n.Schulaufgaben,$n.Abgabeobjekte,$n.Bewertungsobjekte,$n.Versionseinträge,$n.NurArchiv)
        }else{
            $d=Read-TeamData $item
            switch($Index){
                3{
                    foreach($m in $d.members){
                        $u=$batch.identities[$m.userId]
                        ,@($name,$u.name,$u.upn,(Get-Role $m),$m.userId,$item.id)
                    }
                }
                4{
                    foreach($c in $d.channels){
                        $kind=@{standard='Standard';private='Privat';shared='Geteilt'}[$c.info.membershipType]
                        foreach($m in $c.members){
                            $u=$batch.identities[$m.userId]
                            $role=if($kind -eq 'Standard'){'Über Team'}else{Get-Role $m}
                            ,@($name,$c.info.displayName,$kind,$u.name,$u.upn,$role,$m.userId,$c.info.id)
                        }
                        if($kind -eq 'Geteilt'){
                            foreach($m in $c.allMembers){
                                if($m.userId -in $c.members.userId){continue}
                                $u=$batch.identities[$m.userId]
                                ,@($name,$c.info.displayName,$kind,$u.name,$u.upn,'Über Partnerteam',$m.userId,$c.info.id)
                            }
                        }
                    }
                }
                5{
                    foreach($r in Get-FileRows $d){,(@($name)+$r)}
                }
                7{
                    foreach($c in $d.channels){
                        foreach($partner in $c.sharedWith){
                            if($partner.id -ne $d.sourceTeam){,@($name,$c.info.displayName,'Ausgehend',$partner.displayName,$partner.id,$partner.tenantId,$c.info.id)}
                        }
                    }
                    foreach($foreign in $d.incoming){,@($name,$foreign.displayName,'Eingehend','Host-Team prüfen','',$foreign.tenantId,$foreign.id)}
                }
            }
        }
    }
}
