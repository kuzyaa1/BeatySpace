param([string]$BaseUrl='http://127.0.0.1:5191', [string]$ExpectedDatabase='BeautySpace_QA')
$ErrorActionPreference='Stop'
$base="$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$admin=Connect-Demo admin
$overview=Request GET '/admin/overview' $admin $null
if($ExpectedDatabase -notmatch 'QA' -or $overview.database -ne $ExpectedDatabase) {
    throw 'Encryption registration checks require the named disposable QA database.'
}
$settings=Request GET '/admin/settings' $admin $null
if($settings.PSObject.Properties.Name -contains 'encryptionAlgorithm') {
    throw 'Encryption must not be a user-configurable setting.'
}
Request POST '/admin/security/protect' $admin $null 404
$before=Request GET '/admin/security' $admin $null
if($before.total -ne $before.protected) {throw 'Legacy personal fields were not protected automatically.'}
$anonymous=[Microsoft.PowerShell.Commands.WebRequestSession]::new()
$login='protection_'+[guid]::NewGuid().ToString('N').Substring(0,12)
$form=@{login=$login;password='Protect1234';passwordConfirmation='Protect1234';firstName='Тест';lastName='Защиты';email='protection@example.test';phone='+70000000088'}
Request POST '/auth/register' $anonymous $form 201 | Out-Null
$after=Request GET '/admin/security' $admin $null
if($after.total -ne $before.total+4 -or $after.protected -ne $after.total) {
    throw 'Registration did not encrypt all four personal fields before returning.'
}
$client=Connect-Demo $login $form.password
if((Request GET '/auth/me' $client $null).role -ne 'CLIENT') {throw 'Protected account cannot sign in.'}
Write-Output 'Encryption checks passed: automatic startup protection, immediate registration protection, no algorithm setting or manual encryption endpoint.'
