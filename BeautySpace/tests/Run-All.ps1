#requires -Version 7.0
param(
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')][string]$Database = ('BeautySpace_QA_' + (Get-Date -Format 'yyyyMMdd_HHmmss')),
    [string]$ServerInstance = '.\SQLEXPRESS',
    [int]$Port = 5191,
    [int]$AnalyticsPort = 5208,
    [switch]$Browser
)
$ErrorActionPreference = 'Stop'
if ($Database -in @('BeautySpace', 'BeautySpace_Course')) { throw 'Choose a fresh disposable test database.' }
$root = Split-Path $PSScriptRoot -Parent
$qa = Join-Path $root ".local/verification/$Database"
New-Item -ItemType Directory -Path $qa -Force | Out-Null
$coreUrl = "http://127.0.0.1:$Port"
$analyticsUrl = "http://127.0.0.1:$AnalyticsPort/"
$key = 'BeautySpaceVerificationServiceKey'
$core = $null
$script:analytics = $null
$stages = [Collections.Generic.List[object]]::new()
$summary = [ordered]@{ database=$Database; executedAt=[DateTimeOffset]::Now.ToString('o'); passed=$false; stages=$stages }
$envNames = @('ASPNETCORE_URLS','ConnectionStrings__BeautySpace','Analytics__BaseUrl','Analytics__AutoStart','Analytics__ApiKey','Admin__KeyDirectory')
$previous = @{}
foreach ($name in $envNames) { $previous[$name] = [Environment]::GetEnvironmentVariable($name) }

function Native([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}
function Stage([string]$Name, [scriptblock]$Action) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        & $Action
        $stages.Add([pscustomobject]@{ name=$Name; passed=$true; durationMs=[math]::Round($timer.Elapsed.TotalMilliseconds) })
    } catch {
        $stages.Add([pscustomobject]@{ name=$Name; passed=$false; error=$_.Exception.Message })
        throw
    }
}
function Wait-Url([string]$Url) {
    for ($attempt=0; $attempt -lt 40; $attempt++) {
        try { if ((Invoke-RestMethod $Url -TimeoutSec 2).status -eq 'ok') { return } } catch {}
        Start-Sleep -Milliseconds 250
    }
    throw "Service did not become ready: $Url"
}
function Start-Analytics {
    $priorUrl = $env:ASPNETCORE_URLS
    try {
        $env:ASPNETCORE_URLS = $analyticsUrl
        return Start-Process -FilePath (Get-Command dotnet).Source -ArgumentList 'bin/Debug/net9.0/BeautySpace.Analytics.dll' `
            -WorkingDirectory (Join-Path $root 'analytics') -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput (Join-Path $qa 'analytics.log') -RedirectStandardError (Join-Path $qa 'analytics-error.log')
    } finally { $env:ASPNETCORE_URLS = $priorUrl }
}

Start-Transcript -Path (Join-Path $qa 'run.log') | Out-Null
try {
    Push-Location -LiteralPath $root
    $existing = & sqlcmd -S $ServerInstance -E -C -b -d master -h -1 -W -Q "SET NOCOUNT ON; SELECT CASE WHEN DB_ID(N'$Database') IS NULL THEN 0 ELSE 1 END;"
    if ($LASTEXITCODE -ne 0 -or ($existing -join '').Trim() -ne '0') { throw 'Use a database name that does not exist yet.' }
    Stage 'Build' {
        Native dotnet @('build','BeautySpace.sln','--nologo')
        Push-Location web
        try { Native npm.cmd @('run','build') } finally { Pop-Location }
    }
    Stage 'Unit' { Native dotnet @('run','--project','tests/BeautySpace.UnitTests','--no-build') }
    Stage 'Database' { & ./Initialize-Database.ps1 -Database $Database -ServerInstance $ServerInstance }
    Stage 'SQL unit' { Native sqlcmd @('-S',$ServerInstance,'-E','-C','-b','-d',$Database,'-f','65001','-i','tests/sql-unit.sql') }
    $env:ConnectionStrings__BeautySpace = "Server=$ServerInstance;Database=$Database;Integrated Security=True;Encrypt=True;TrustServerCertificate=True"
    $env:ASPNETCORE_URLS = $coreUrl
    $env:Analytics__BaseUrl = $analyticsUrl
    $env:Analytics__AutoStart = 'false'
    $env:Analytics__ApiKey = $key
    $env:Admin__KeyDirectory = Join-Path $qa 'keys'
    $script:analytics = Start-Analytics
    Wait-Url ($analyticsUrl+'health')
    $core = Start-Process -FilePath (Get-Command dotnet).Source -ArgumentList 'bin/Debug/net9.0/BeautySpace.Api.dll' `
        -WorkingDirectory (Join-Path $root 'server') -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $qa 'api.log') -RedirectStandardError (Join-Path $qa 'api-error.log')
    Wait-Url "$coreUrl/api/health"
    Stage 'Client registration' { & ./tests/registration.ps1 -BaseUrl $coreUrl -ExpectedDatabase $Database -ServerInstance $ServerInstance }
    Stage 'Automatic encryption' { & ./tests/encryption.ps1 -BaseUrl $coreUrl -ExpectedDatabase $Database }
    Stage 'Business integration' { & ./tests/smoke.ps1 -BaseUrl $coreUrl }
    Stage 'RBAC' { & ./tests/roles-smoke.ps1 -BaseUrl $coreUrl -ExpectedDatabase $Database }
    Stage 'Schedules and analytics' { & ./tests/extended.ps1 -BaseUrl $coreUrl }
    Stage 'Concurrent booking' { & ./tests/concurrency.ps1 -BaseUrl $coreUrl -OutputFile (Join-Path $qa 'concurrency.json') }
    Stage 'Backup, restore and archive' { & ./tests/admin-smoke.ps1 -BaseUrl $coreUrl -ExpectedDatabase $Database -CheckSchedule }
    Stage 'Load' { & ./tests/load.ps1 -BaseUrl $coreUrl -OutputFile (Join-Path $qa 'load.json') }
    Stage 'Analytics outage and recovery' {
        $base = "$coreUrl/api"
        . ./tests/http.ps1
        $director = Connect-Demo director
        $client = Connect-Demo client
        Stop-Process -Id $script:analytics.Id
        $script:analytics.WaitForExit()
        $today = [DateTime]::UtcNow.ToString('yyyy-MM-dd')
        Request GET "/reports/analytics?from=$today&to=$today" $director $null 503
        Request GET '/health' $client $null | Out-Null
        Request GET '/appointments' $client $null | Out-Null
        $script:analytics = Start-Analytics
        Wait-Url ($analyticsUrl+'health')
        Request GET "/reports/analytics?from=$today&to=$today" $director $null | Out-Null
    }
    if ($Browser) {
        Stage 'Browser' { Native node @('tests/browser.cjs',$coreUrl,(Join-Path $qa 'screenshots')) }
        Stage 'Registration browser' { Native node @('tests/registration-browser.cjs',$coreUrl,(Join-Path $qa 'screenshots')) }
    }
    Stage 'Security' { & ./tests/security.ps1 -BaseUrl $coreUrl -AnalyticsUrl $analyticsUrl.TrimEnd('/') }
    $summary.passed = $true
    $summary.load = Get-Content (Join-Path $qa 'load.json') -Raw | ConvertFrom-Json
    Write-Output "All checks passed. Results: $qa"
} finally {
    if ($core -and !$core.HasExited) { Stop-Process -Id $core.Id }
    if ($script:analytics -and !$script:analytics.HasExited) { Stop-Process -Id $script:analytics.Id }
    $summary | ConvertTo-Json -Depth 6 | Set-Content -Encoding utf8 -LiteralPath (Join-Path $qa 'results.json')
    Copy-Item -LiteralPath (Join-Path $qa 'results.json') -Destination (Join-Path $root 'docs/test-results.json')
    foreach ($name in $envNames) { [Environment]::SetEnvironmentVariable($name,$previous[$name]) }
    Pop-Location
    Stop-Transcript | Out-Null
}
