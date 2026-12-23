# Das Zielsystem besitzt das Kursnotizbuch. Es werden nur Abschnitte unter
# kontrollierten, bereits bestehenden Gruppen angeboten, keine neuen Personen.
function Get-NotebookPerson($Path,[switch]$Target){
    $identity=$null
    $pathKeys=[Collections.Generic.List[string]]::new()
    $ambiguous=$false
    $side=if($Target){'to'}else{'from'}
    if(!$batch.bookPeople){$batch.bookPeople=@{}}
    if(!$batch.bookPeople.ContainsKey($side)){
        $index=[hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        foreach($p in $batch.plan.users){
            $labels=if($Target){$p.upn,$p.name}else{$p.oldUpn,$p.oldName}
            foreach($label in $labels){
                if(!$label){continue}
                $key=$label.Trim().Normalize()
                if(!$index.ContainsKey($key)){$index[$key]=$p}
                elseif($index[$key].source -ne $p.source){$index[$key]=$null}
            }
        }
        $batch.bookPeople[$side]=$index
    }
    $index=$batch.bookPeople[$side]
    foreach($part in $Path){
        $label=([string]$part).Trim().Normalize()
        $person=$index[$label]
        if($index.ContainsKey($label) -and !$person){$ambiguous=$true}
        if($person){
            if($identity -and $identity.source -ne $person.source){$ambiguous=$true}
            $identity=$person
            $pathKeys.Add("account/$($identity.source)")
        }else{$pathKeys.Add("label/$label")}
    }
    @{person=$identity;ambiguous=$ambiguous;key=(ConvertTo-Data $pathKeys.ToArray())}
}
function Get-GroupPath($Names){
    if($Names.Count -gt 1){$Names[0..($Names.Count-2)]}
}
function New-SectionProposal($Book,$Source,$Region){
    $leaf=$Source.names[-1]
    $identity=Get-NotebookPerson @(Get-GroupPath $Source.names)
    $suggestion=[ordered]@{
        source=$Source.key;bookTitle=$Book.info.displayName;names=$Source.names;pages=$Source.part.pages.Count
        target='';reason='Kein eindeutiger Zielpfad';account=$identity.person.upn
    }
    if($identity.ambiguous){$suggestion.reason='Mehrdeutige Person. Identität vor Zuordnung klären.';return $suggestion}
    $proposals=@(foreach($option in $Region.targets){
        if($option.names[-1] -cne $leaf){continue}
        $candidate=Get-NotebookPerson @(Get-GroupPath $option.names) -Target
        if(!$candidate.ambiguous -and $candidate.key -ceq $identity.key){$option}
    })
    if($proposals.Count -gt 1){$proposals=@($proposals|Where-Object {$_.bookTitle -ceq $Book.info.displayName})}
    if($proposals.Count -eq 1){
        $suggestion.target=$proposals[0].id
        $suggestion.reason=if($identity.person){'Kontenzuordnung und Abschnitt stimmen'}else{'Gleicher Abschnittspfad'}
    }elseif(!$proposals.Count -and $Source.names.Count -gt 1){
        $groups=@(foreach($group in $Region.groups){
            $candidate=Get-NotebookPerson $group.names -Target
            if(!$candidate.ambiguous -and $candidate.key -ceq $identity.key -and $group.bookTitle -ceq $Book.info.displayName){$group}
        })
        if($groups.Count -eq 1 -and !@($Region.targets|Where-Object {$_.parent -ceq $groups[0].id -and $_.names[-1] -eq $leaf}).Count){
            $suggestion.target="new:$($groups[0].id)"
            $suggestion.reason='Neuen Abschnitt unter bestehender Gruppe anlegen'
        }
    }
    $suggestion
}
function Assert-SectionIdentity($SourcePath,$TargetPath){
    $src=Get-NotebookPerson @(Get-GroupPath $SourcePath)
    $dst=Get-NotebookPerson @(Get-GroupPath $TargetPath) -Target
    Assert-Condition (!$src.ambiguous -and !$dst.ambiguous) 'Mehrdeutige Person im Notizbuchpfad. Eindeutige Personenbezeichnung oder UPN erforderlich.'
    if($src.person -or $dst.person){
        Assert-Condition ($src.person.source -and $src.person.source -eq $dst.person.source) 'Notizabschnitt gehört zu einer anderen Person oder einem ungeschützten Bereich.'
    }
}
function Get-NewSectionSpec($Mapping,$Visible,$Groups,$Source,$Prefix,[string]$Token){
    $groupId=$Token.Substring(4)
    $planned=@($Mapping.groups|Where-Object {$_.id -ceq $groupId})
    $live=@($Groups|Where-Object {$_.id -ceq $groupId})
    Assert-Condition ($planned.Count -eq 1 -and $live.Count -eq 1 -and $planned[0].book -ceq $live[0].book -and
        (ConvertTo-Data $live[0].names) -ceq (ConvertTo-Data $planned[0].names)) 'Die freigegebene Zielgruppe hat sich geändert.'
    $parent=$live[0]
    $name=$Source.names[-1]
    Assert-Condition ($name -and $Source.names.Count -gt 1) 'Der neue Abschnitt muss bereits einer Gruppe angehören.'
    $names=@($parent.names)+@($name)
    Assert-SectionIdentity $Source.names $names
    $key="new-section/$($Source.key)"
    $prior=Get-Step $key
    $current=@($Visible|Where-Object {$_.parent -ceq $groupId -and $_.names[-1] -eq $name})
    if($prior){
        Assert-Condition ($current.Count -eq 1 -and $current[0].id -ceq $prior.id -and $prior.hash -ceq $batch.notebookHash -and $current[0].book -ceq $parent.book -and
            (ConvertTo-Data $current[0].names) -ceq (ConvertTo-Data $names)) 'Bereits angelegter Abschnitt oder Freigabe wurde geändert.'
        return $current[0]
    }
    Assert-Condition (!$current.Count) 'Seit der Freigabe ist ein gleichnamiger Abschnitt hinzugekommen.'
    @{create=$true;key=$key;parent=$groupId;name=$name;book=$parent.book;names=$names;url=$parent.url;pages=@()
        route="$Prefix/sectionGroups/$(ConvertTo-Segment $groupId)/sections"}
}
function New-ConfirmedSection($Spec,[string]$Prefix){
    $created=Invoke-Step $Spec.key {
        $fresh=Invoke-Graph $Spec.route POST @{displayName=$Spec.name}
        Assert-Condition ($fresh.id -and $fresh.displayName -ceq $Spec.name) 'OneNote hat einen anderen Abschnitt angelegt.'
        @{id=$fresh.id;hash=$batch.notebookHash}
    }
    $check=Wait-Graph {
        $options=@(Get-VisibleSections $Prefix|Where-Object {$_.id -ceq $created.id})
        if($options.Count -eq 1){$options[0]}
    } 'Neuer Notizabschnitt'
    Assert-Condition ($check.parent -ceq $Spec.parent -and $check.book -ceq $Spec.book -and !$check.pages.Count -and
        (ConvertTo-Data $check.names) -ceq (ConvertTo-Data $Spec.names)) 'Neuer Abschnitt liegt nicht leer im geprüften Bereich.'
    $check
}
function Test-NoteSequence($Pages,$Expected,$SectionKey){
    if($Expected.Count -lt 2){return}
    $selected=@($Pages|Where-Object {$_.id -cin $Expected}|Sort-Object order)
    if(@($selected|Where-Object {$null -eq $_.order}).Count -or ($selected.id -join '|') -cne ($Expected -join '|')){
        Add-Gap 'OneNote' $SectionKey 'Reihenfolge der Seiten im Ziel überprüfen.'
    }
}
function Get-NoteLinks([string]$Html){
    foreach($link in [regex]::Matches($Html,'(?i)<a\s+[^>]*?href=["'']([^"'']+)["'']')){
        [Net.WebUtility]::HtmlDecode($link.Groups[1].Value)
    }
}
