#requires -Version 7.0
param([string]$BaseUrl='http://127.0.0.1:5191', [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')][string]$ExpectedDatabase='BeautySpace_QA', [string]$ServerInstance='.\SQLEXPRESS', [string]$SqlUser='')
$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$admin = Connect-Demo admin
$overview = Request GET '/admin/overview' $admin $null
if ($ExpectedDatabase -in @('BeautySpace', 'BeautySpace_Course') -or $overview.database -ne $ExpectedDatabase) { throw 'Use the named disposable database.' }
$anonymous = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
$prefix = 'signup_' + [guid]::NewGuid().ToString('N').Substring(0,12)
$form = @{ login=$prefix; firstName='Новый'; lastName='Клиент'; email='registration@example.test'; phone='+7 900 000-00-99'; password='SignupDemo123'; passwordConfirmation='SignupDemo123' }
$created = Request POST '/auth/register' $anonymous $form 201
if ($created.role -ne 'CLIENT' -or $created.login -ne $prefix) { throw 'Registration did not force CLIENT.' }
Request GET '/auth/me' $anonymous $null 401
Request POST '/auth/register' $anonymous $form 409
foreach ($role in @('MASTER','MANAGER','DIRECTOR','ADMIN')) {
    $forged = $form.Clone()
    $forged.login = $prefix + '_' + $role.ToLowerInvariant()
    $forged.role = $role
    Request POST '/auth/register' $anonymous $forged 400
}
foreach ($field in @('roleId','status')) {
    $forged = $form.Clone()
    $forged.login = $prefix + '_' + $field.ToLowerInvariant()
    $forged[$field] = '1'
    Request POST '/auth/register' $anonymous $forged 400
}
$invalid = @(
    @{field='passwordConfirmation'; value='Different123'},
    @{field='firstName'; value=' '},
    @{field='email'; value='invalid'},
    @{field='phone'; value='abc'},
    @{field='login'; value="' OR 1=1 --"},
    @{field='password'; value='short'}
)
foreach ($case in $invalid) {
    $body = $form.Clone()
    $body.login = $prefix + '_invalid'
    $body[$case.field] = $case.value
    Request POST '/auth/register' $anonymous $body 400
}
$newClient = Connect-Demo $prefix $form.password
if ((Request GET '/auth/me' $newClient $null).role -ne 'CLIENT') { throw 'New account has the wrong role.' }
if (@(Request GET '/appointments' $newClient $null).Count -or @(Request GET '/invoices' $newClient $null).Count) { throw 'New client sees existing client data.' }
Request GET '/admin/settings' $newClient $null 403
Request GET '/team/masters' $newClient $null 403
Request POST '/auth/register' $newClient $form 403
Request POST '/auth/register' $admin $form 403
$response = Invoke-WebRequest "$base/auth/register" -Method Post -ContentType application/json -Body ($form|ConvertTo-Json) -SkipHttpErrorCheck
if ($response.StatusCode -ne 400) { throw 'Registration without CSRF token was accepted.' }

$race = $form.Clone()
$race.login = $prefix + '_race'
$token = (Invoke-RestMethod "$base/auth/csrf" -WebSession $anonymous).token
$cookie = $anonymous.Cookies.GetCookieHeader([uri]$BaseUrl)
$url = "$base/auth/register"
$json = $race | ConvertTo-Json
$barrier = [Threading.Barrier]::new(2)
$attempts = 1..2 | ForEach-Object -Parallel {
    $start = $using:barrier
    if (!$start.SignalAndWait(10000)) { throw 'Registration workers did not start.' }
    (Invoke-WebRequest $using:url -Method Post -ContentType application/json -Body $using:json `
        -Headers @{ Cookie=$using:cookie; 'X-CSRF-TOKEN'=$using:token } -SkipHttpErrorCheck).StatusCode
} -ThrottleLimit 2
$barrier.Dispose()
if (@($attempts|Where-Object {$_ -eq 201}).Count -ne 1 -or @($attempts|Where-Object {$_ -eq 409}).Count -ne 1) { throw 'Concurrent duplicate registration failed.' }
$raceClient = Connect-Demo $race.login $race.password
Request GET '/appointments' $raceClient $null | Out-Null
$query = @"
SET NOCOUNT ON;
IF (SELECT COUNT(*) FROM Users u JOIN Roles r ON r.role_id=u.role_id WHERE u.login IN (N'$prefix',N'$($race.login)') AND r.role_code='CLIENT')<>2 THROW 52000,'Wrong registration role or count.',1;
IF (SELECT COUNT(*) FROM Clients c JOIN Users u ON u.user_id=c.user_id WHERE u.login IN (N'$prefix',N'$($race.login)'))<>2 THROW 52000,'Orphan account or duplicate profile.',1;
IF EXISTS(SELECT 1 FROM Masters m JOIN Users u ON u.user_id=m.user_id WHERE u.login LIKE N'$prefix%') THROW 52000,'Staff profile was created.',1;
IF (SELECT COUNT(*) FROM Users WHERE login LIKE N'$prefix%')<>2 THROW 52000,'Rejected registration left an account behind.',1;
IF EXISTS(SELECT 1 FROM Users u JOIN Clients c ON c.user_id=u.user_id WHERE u.login IN (N'$prefix',N'$($race.login)') AND (u.email NOT LIKE N'enc:v1:%' OR c.first_name NOT LIKE N'enc:v1:%' OR c.last_name NOT LIKE N'enc:v1:%' OR c.phone NOT LIKE N'enc:v1:%')) THROW 52000,'Registration personal data is plaintext.',1;
"@
$authentication = if($SqlUser) { @('-U',$SqlUser) } else { @('-E') }
& sqlcmd -S $ServerInstance @authentication -C -b -d $ExpectedDatabase -Q $query
if ($LASTEXITCODE) { throw 'Registration database assertions failed.' }
Write-Output 'Registration checks passed: CLIENT only, encrypted profile, validation, duplicates, concurrent rollback, session and access boundaries.'
