param([string]$BaseUrl = 'http://127.0.0.1:5173')

$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
$zone = [TimeZoneInfo]::FindSystemTimeZoneById('Russian Standard Time')
$today = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::UtcNow, $zone)
$date = $today.AddDays(1).ToString('yyyy-MM-dd')
$today = $today.ToString('yyyy-MM-dd')

. (Join-Path $PSScriptRoot 'http.ps1')

$manager = Connect-Demo 'manager'
$client = Connect-Demo 'client'
$otherClient = Connect-Demo 'client2'
$master = Connect-Demo 'master'
$otherMaster = Connect-Demo 'master2'
$director = Connect-Demo 'director'
$admin = Connect-Demo 'admin'

$category = Request POST '/catalog/categories' $manager @{ name = "Тест $([guid]::NewGuid())" } 201
$newCategoryName = $category.name + ' обновлена'
Request PUT "/catalog/categories/$($category.id)" $manager @{ name = $newCategoryName } | Out-Null
$listedCategories = @(Request GET '/catalog/categories' $manager $null)
if (!($listedCategories | Where-Object { $_.id -eq $category.id -and $_.name -eq $newCategoryName })) {
    throw 'Category update did not persist.'
}
$serviceForm = @{ name = 'Пробная услуга'; categoryId = $category.id; price = 100; durationMinutes = 30; status = 'ACTIVE' }
$newService = Request POST '/catalog/services' $manager $serviceForm 201
$serviceForm.price = 120
$changedService = Request PUT "/catalog/services/$($newService.id)" $manager $serviceForm
if ($changedService.price -ne 120) { throw 'Service update did not persist.' }
Request DELETE "/catalog/services/$($newService.id)" $manager $null 204
Request DELETE "/catalog/categories/$($category.id)" $manager $null 204
Request POST '/catalog/categories' $director @{ name = 'Недоступно' } 403

$services = @(Request GET '/catalog/services' $client $null)
$masters = @(Request GET '/catalog/masters' $client $null)
$selected = $null
foreach ($candidate in $services) {
    $eligible = @(Request GET "/catalog/masters?serviceId=$($candidate.id)" $client $null)
    $stylist = $eligible | Where-Object { $_.name -eq 'Елена Соколова' } | Select-Object -First 1
    if ($stylist) { $selected = $candidate; break }
}
if (!$selected -or !$stylist -or $masters.Count -lt 2) { throw 'Seed catalogue missing.' }
$slots = @(Request GET "/catalog/availability?masterId=$($stylist.id)&serviceId=$($selected.id)&date=$date" $client $null)
if (!$slots.Count) { throw 'No slots available in the seeded shifts.' }
$form = @{ masterId = $stylist.id; date = $date; startTime = "$($slots[0]):00"; serviceIds = @($selected.id) }
$booking = Request POST '/appointments' $client $form 201
Request POST '/appointments' $client $form 409
Request PATCH "/appointments/$($booking.id)/status" $otherClient @{ status = 'CONFIRMED' } 404
Request PATCH "/appointments/$($booking.id)/status" $otherMaster @{ status = 'IN_PROGRESS' } 404
Request POST '/invoices' $manager @{ appointmentId = $booking.id } 409
Request PATCH "/appointments/$($booking.id)/status" $client @{ status = 'CONFIRMED' } 204
Request PATCH "/appointments/$($booking.id)/status" $master @{ status = 'IN_PROGRESS' } 204
Request PATCH "/appointments/$($booking.id)/status" $master @{ status = 'COMPLETED' } 204
$invoice = Request POST '/invoices' $manager @{ appointmentId = $booking.id } 201
Request POST '/invoices' $manager @{ appointmentId = $booking.id } 409
Request POST '/payments' $manager @{ invoiceId = $invoice.id; amount = ($selected.price + 1); method = 'CARD' } 409
$before = Request GET "/reports/finance?from=$today&to=$today" $director $null
Request POST '/payments' $manager @{ invoiceId = $invoice.id; amount = $selected.price; method = 'CARD' } 204
Request POST '/expenses' $manager @{ date = $today; amount = 100; category = 'Демонстрация' } 204
$after = Request GET "/reports/finance?from=$today&to=$today" $director $null
if ($after.revenue - $before.revenue -ne $selected.price -or $after.expenses - $before.expenses -ne 100) {
    throw 'Finance figures do not match the recorded payment and expense.'
}
$ownBills = @(Request GET '/invoices' $client $null)
$otherBills = @(Request GET '/invoices' $otherClient $null)
if (!($ownBills | Where-Object { $_.id -eq $invoice.id -and $_.balance -eq 0 }) -or
     ($otherBills | Where-Object { $_.id -eq $invoice.id })) { throw 'Invoice ownership or balance is incorrect.' }
Request GET '/invoices' $director $null 403
$overview = Request GET '/admin/overview' $admin $null
if ($overview.tables -ne 15) { throw 'Database overview is incomplete.' }
Write-Output 'API smoke test passed: CRUD, bookings, status history flow, invoice, payment, finances and role boundaries.'
