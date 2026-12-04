param([string]$BaseUrl = 'http://127.0.0.1:5191')
$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$manager = Connect-Demo manager
$client = Connect-Demo client
$master = Connect-Demo master
$otherMaster = Connect-Demo master2
$director = Connect-Demo director
$admin = Connect-Demo admin
$date = [DateTime]::UtcNow.AddDays(21).ToString('yyyy-MM-dd')
$team = @(Request GET '/team/masters' $manager $null)
$stylist = $team | Where-Object name -eq 'Елена Соколова' | Select-Object -First 1
$category = Request POST '/catalog/categories' $manager @{ name = "Расширенная проверка $([guid]::NewGuid())" } 201
$serviceForm = @{ categoryId=$category.id; name='Тест расписания'; price=80; durationMinutes=15; status='ACTIVE' }
$service = Request POST '/catalog/services' $manager $serviceForm 201
$original = @($stylist.serviceIds)
Request PUT "/team/masters/$($stylist.id)/services" $manager @{ serviceIds=@($original + $service.id) } 204
$shiftForm = @{ masterId=$stylist.id; date=$date; start='10:00:00'; end='13:00:00' }
$shift = Request POST '/team/schedules' $manager $shiftForm 201
Request POST '/team/schedules' $manager $shiftForm 409
$ownShifts = @(Request GET "/team/schedules?from=$date&to=$date" $master $null)
$others = @(Request GET "/team/schedules?from=$date&to=$date" $otherMaster $null)
if (!($ownShifts | Where-Object id -eq $shift.id) -or ($others | Where-Object id -eq $shift.id)) { throw 'Schedule ownership failed.' }
Request POST '/team/schedules' $client $shiftForm 403
Request POST '/team/schedules' $admin $shiftForm 403
$booking = Request POST '/appointments' $client @{ masterId=$stylist.id; date=$date; startTime='10:00:00'; serviceIds=@($service.id) } 201
Request DELETE "/team/schedules/$($shift.id)" $manager $null 409
Request PUT "/team/masters/$($stylist.id)/services" $manager @{ serviceIds=$original } 409
Request PATCH "/appointments/$($booking.id)/status" $client @{ status='CANCELLED' } 204
$shiftForm.start='11:00:00'
Request PUT "/team/schedules/$($shift.id)" $manager $shiftForm 204
Request DELETE "/team/schedules/$($shift.id)" $manager $null 204
Request PUT "/team/masters/$($stylist.id)/services" $manager @{ serviceIds=$original } 204
Request DELETE "/catalog/services/$($service.id)" $manager $null 409
$serviceForm.status='INACTIVE'
Request PUT "/catalog/services/$($service.id)" $manager $serviceForm | Out-Null
Request POST '/expenses' $manager @{ date=$date; amount=1.001; category='Invalid' } 400
Request POST '/expenses' $manager @{ date=$date; amount=1; category=('x'*151) } 400
Request GET "/reports/analytics?from=$date&to=2000-01-01" $director $null 400
Request GET "/team/schedules?from=2000-01-01&to=$date" $manager $null 400
$today = [DateTime]::UtcNow.ToString('yyyy-MM-dd')
$finance = Request GET "/reports/finance?from=$today&to=$today" $director $null
$report = Request GET "/reports/analytics?from=$today&to=$today" $director $null
if ($report.revenue -ne $finance.revenue -or $report.expenses -ne $finance.expenses -or $report.profit -ne $finance.profit) {
    throw 'Microservice report differs from financial source.'
}
Request GET "/reports/analytics?from=$today&to=$today" $manager $null 403
Request GET "/reports/analytics?from=$today&to=$today" $admin $null 403
$state = Request GET '/admin/database' $admin $null
if ($state.functions -lt 3 -or $state.procedures -lt 3 -or $state.triggers -lt 3) { throw 'Required SQL objects are missing.' }
Request POST '/admin/database/check' $admin $null | Out-Null
$state = Request GET '/admin/database' $admin $null
if (!$state.lastChecked) { throw 'Integrity check was not recorded.' }
Write-Output 'Extended checks passed: shifts CRUD, ownership, service assignments, conflict rollback, validation, analytics and integrity.'
