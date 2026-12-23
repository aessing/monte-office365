#requires -Version 7.5
$ErrorActionPreference='Stop'
foreach($unit in 'Graph','Quelle'){. "$PSScriptRoot/../Lib/$unit.ps1"}
$tenant='10000000-0000-4000-8000-000000000001'
$localId='10000000-0000-4000-8000-000000000002'
foreach($kind in 'aadUser','onPremiseAadUser',''){
    $local=@{id=$localId;userIdentityType=$kind;tenantId=$tenant}
    Assert-Condition (Test-ChannelIdentity $local $tenant) 'Lokale Person im falschen Zustand.'
    $local.Remove('tenantId')
    Assert-Condition (Test-ChannelIdentity $local $tenant) 'Fehlendes optionales Tenantfeld nicht berücksichtigt.'
}
foreach($bad in @(
    @{id=$localId;userIdentityType='federatedUser';tenantId=$tenant},
    @{id=$localId;userIdentityType='anonymousGuest'},
    @{id=$localId;userIdentityType='unknownFutureValue'},
    @{id=$localId;userIdentityType='aadUser';tenantId='77777777-1111-4333-8444-555555555555'},
    @{id='ungültig'},@{id=[guid]::Empty.ToString()},@{}
)){
    Assert-Condition (!(Test-ChannelIdentity $bad $tenant)) 'Unzulässige Zuordnung eines Kanalbeitrags.'
}
$message=@{reactions=@(@{user=@{user=@{id=$localId;userIdentityType='federatedUser'}}})}
foreach($i in 1..251){
    $id='11111111-2222-4333-8444-{0:000000000000}' -f $i
    $message.reactions+=@(@{user=@{user=@{id=$id;userIdentityType='aadUser';tenantId=$tenant}};reactionType='like'})
}
$allowed=@(Get-SupportedReaction $message $tenant)
Assert-Condition ($allowed.Count -eq 250 -and $allowed[0].user.user.id -ceq $message.reactions[1].user.user.id -and
    $allowed[249].user.user.id -ceq $message.reactions[250].user.user.id -and $message.reactions.Count -eq 252) 'Reaktionslimit oder Originaldaten beschädigt.'
Write-Host 'Identitäten und Reaktionsgrenze geprüft.'
