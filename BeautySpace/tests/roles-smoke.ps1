param(
    [string]$BaseUrl = 'http://127.0.0.1:5191',
    [string]$ExpectedDatabase = 'BeautySpace_RolesQA'
)

$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$admin = Connect-Demo 'admin'
$overview = Request GET '/admin/overview' $admin $null
if ($ExpectedDatabase -in @('BeautySpace', 'BeautySpace_Course') -or $overview.database -ne $ExpectedDatabase) {
    throw 'Role checks must use the named disposable test database.'
}
$today = [DateTime]::UtcNow.ToString('yyyy-MM-dd')
$checks = @(
    @{ path = '/appointments'; roles = @('CLIENT', 'MASTER', 'MANAGER') },
    @{ path = '/invoices'; roles = @('CLIENT', 'MANAGER') },
    @{ path = '/clients'; roles = @('MANAGER') },
    @{ path = "/reports/finance?from=$today&to=$today"; roles = @('DIRECTOR') },
    @{ path = '/admin/backups'; roles = @('ADMIN') },
    @{ path = '/admin/security'; roles = @('ADMIN') },
    @{ path = '/admin/settings'; roles = @('ADMIN') },
    @{ path = '/admin/audit'; roles = @('ADMIN') },
    @{ path = '/catalog/services'; roles = @('CLIENT', 'MASTER', 'MANAGER') },
    @{ path = '/archive'; roles = @('MANAGER') }
)
$accounts = @('client', 'client2', 'master', 'master2', 'manager', 'director', 'admin')
$sessions = @{}
foreach ($login in $accounts) {
    $session = Connect-Demo $login
    $sessions[$login] = $session
    $me = Request GET '/auth/me' $session $null
    if ($me.login -ne $login -or $null -eq $me.permissions) { throw 'Account permissions missing.' }
    foreach ($check in $checks) {
        $expected = if ($check.roles -contains $me.role) { 200 } else { 403 }
        Request GET $check.path $session $null $expected | Out-Null
    }
    Request POST '/auth/login' $session @{ login = $login; password = 'DemoPass2026!' } 401
}

# Confirmation belongs only to the manager, even when bypassing the interface.
foreach ($login in @('client', 'client2', 'master', 'master2', 'director', 'admin')) {
    Request PATCH '/appointments/2147483647/status' $sessions[$login] @{ status = 'CONFIRMED' } 403
}
Request PATCH '/appointments/2147483647/status' $sessions.manager @{ status = 'CONFIRMED' } 404
# A password belonging to a different account must fail, including for the same role.
Request POST '/auth/login' $sessions.client @{ login = 'client2'; password = 'Client123' } 401
Request POST '/auth/login' $sessions.master @{ login = 'master2'; password = 'Master123' } 401
foreach ($login in $accounts) {
    Request GET '/admin/users' $sessions[$login] $null 404
    Request GET '/admin/roles' $sessions[$login] $null 404
    Request GET '/admin/permissions' $sessions[$login] $null 404
    Request POST '/admin/users' $sessions[$login] @{} 404
    Request PUT '/admin/users/1' $sessions[$login] @{ role = 'ADMIN'; status = 'DISABLED' } 404
    Request PUT '/admin/permissions/CLIENT/BOOKING_READ' $sessions[$login] @{ enabled = $false } 404
}
foreach ($login in @('client', 'client2', 'master', 'master2', 'director', 'admin')) {
    Request POST '/invoices' $sessions[$login] @{ appointmentId = 1 } 403
    Request POST '/payments' $sessions[$login] @{ invoiceId = 1; amount = 1; method = 'CARD' } 403
    Request POST '/expenses' $sessions[$login] @{ date = $today; amount = 1; category = 'Forbidden' } 403
    Request POST '/catalog/categories' $sessions[$login] @{ name = 'Forbidden' } 403
}

$anonymous = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
Request GET '/appointments' $anonymous $null 401
Request GET '/admin/settings' $anonymous $null 401
Write-Output 'Role checks passed: seven passwords, role matrix, forbidden writes and removed account/permission management endpoints.'
