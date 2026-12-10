param(
    [string]$BaseUrl = 'http://127.0.0.1:5189',
    [string]$ExpectedDatabase = 'BeautySpace_QA',
    [switch]$CheckSchedule
)

$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$admin = Connect-Demo 'admin'
$overview = Request GET '/admin/overview' $admin $null
if ($ExpectedDatabase -in @('BeautySpace', 'BeautySpace_Course') -or $overview.database -ne $ExpectedDatabase) {
    throw 'Admin smoke tests must run against the named disposable test database.'
}
$director = Connect-Demo 'director'
$client = Connect-Demo 'client'
$other = Connect-Demo 'client2'
$manager = Connect-Demo 'manager'

$zone = [TimeZoneInfo]::FindSystemTimeZoneById('Russian Standard Time')
$local = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::UtcNow, $zone)
$today = $local.ToString('yyyy-MM-dd')
$finance = "/reports/finance?from=$today&to=$today"
Request GET $finance $director $null 200 | Out-Null

$settings = Request GET '/admin/settings' $admin $null
$original = $settings | ConvertTo-Json | ConvertFrom-Json
$settings.archiveAfterDays = 1
Request PUT '/admin/settings' $admin $settings 204
Request POST '/admin/security/protect' $admin $null 404
if ($settings.PSObject.Properties.Name -contains 'encryptionAlgorithm') { throw 'Encryption must not be configurable.' }
$contacts = Request GET '/admin/security' $admin $null
if ($contacts.total -lt 19 -or $contacts.total -ne $contacts.protected) { throw 'Personal data is not all encrypted.' }
$publicMasters = @(Request GET '/catalog/masters' $client $null)
if (!($publicMasters | Where-Object name -eq 'Елена Соколова')) { throw 'Encrypted master name not available to the appointment UI.' }

$bookings = @(Request GET '/appointments' $manager $null)
$historical = $bookings | Where-Object { $_.status -eq 'COMPLETED' -and $_.date -lt $today } | Select-Object -First 1
if (!$historical) { throw 'Historical demo appointment not found.' }
$bill = @(Request GET '/invoices' $manager $null) | Where-Object appointmentId -eq $historical.id | Select-Object -First 1
if ($bill.balance -gt 0) {
    Request POST '/payments' $manager @{ invoiceId = $bill.id; amount = $bill.balance; method = 'CARD' } 204
}
$archiveRun = Request POST '/admin/archive' $admin $null
if ($archiveRun.count -lt 1) { throw 'Archive did not pick up the historical appointment.' }
Request GET '/archive' $client $null 403
$managerArchive = @(Request GET '/archive' $manager $null)
if (!($managerArchive | Where-Object { $_.appointment.id -eq $historical.id })) { throw 'Archived appointment missing.' }
if ((Request GET '/appointments' $client $null) | Where-Object id -eq $historical.id) { throw 'Archived appointment still in work list.' }
Request DELETE "/admin/archive/$($historical.id)" $admin $null 204
if (!((Request GET '/appointments' $client $null) | Where-Object id -eq $historical.id)) { throw 'Reopened appointment not visible.' }

$one = Request POST '/admin/backups' $admin $null
$two = Request POST '/admin/backups' $admin $null
Request POST "/admin/backups/$($one.id)/verify" $admin $null 204
Request POST "/admin/backups/$($one.id)/restore" $admin @{ confirmation = 'INVALID' } 400
$recovery = Request POST "/admin/backups/$($one.id)/restore" $admin @{ confirmation = 'ВОССТАНОВИТЬ' }
if ($recovery.database -notlike "$($ExpectedDatabase)_Recovery_*") { throw 'Restore returned an unexpected database name.' }
Request DELETE "/admin/backups/$($two.id)" $admin $null 409
Request DELETE "/admin/backups/$($one.id)" $admin $null 204
$rows = @(Request GET '/admin/backups' $admin $null)
if ($rows.id -contains $one.id -or $rows.id -notcontains $two.id) { throw 'Backup registry did not reflect deletion.' }

if ($CheckSchedule) {
    $settings.backupEnabled = $true
    $settings.backupHour = $local.Hour
    try {
        Request PUT '/admin/settings' $admin $settings 204
        $scheduled = $null
        for ($attempt = 0; $attempt -lt 15 -and !$scheduled; $attempt++) {
            Start-Sleep -Seconds 5
            $scheduled = @(Request GET '/admin/backups' $admin $null) | Where-Object isAutomatic | Select-Object -First 1
        }
        if (!$scheduled) { throw 'Scheduled backup did not run.' }
    } finally {
        Request PUT '/admin/settings' $admin $original 204
    }
} else {
    Request PUT '/admin/settings' $admin $original 204
}

$log = Request GET '/admin/audit?search=BACKUP_RESTORED' $admin $null
if (!($log.rows | Where-Object action -eq 'BACKUP_RESTORED')) { throw 'Backup restore not recorded in audit.' }
Write-Output "Admin checks passed: data protection, archive, backup, restore and audit. Recovery: $($recovery.database)"
