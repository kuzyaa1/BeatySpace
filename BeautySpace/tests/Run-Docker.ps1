param(
    [ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$ProjectName='beautyspace-qa',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')][string]$Database='BeautySpace_DockerQA',
    [int]$Port=5188,
    [int]$SqlPort=14331,
    [switch]$Browser
)
$ErrorActionPreference='Stop'
if($ProjectName -eq 'beautyspace' -or $Database -notmatch 'QA') { throw 'Use a separate disposable Docker QA project and database.' }
$root=Split-Path $PSScriptRoot -Parent
$output=Join-Path $root ".local/docker-tests/$ProjectName"
New-Item -ItemType Directory -Path $output -Force | Out-Null
$baseUrl="http://127.0.0.1:$Port"
$stages=[Collections.Generic.List[object]]::new()
$result=[ordered]@{passed=$false;database=$Database;project=$ProjectName;checkedAt=[DateTimeOffset]::Now.ToString('o');stages=$stages}
$oldPassword=$env:SQLCMDPASSWORD
$oldDesktop=$env:BEAUTYSPACE_DESKTOP_ONLY
$oldWebPort=$env:WEB_PORT
$oldSqlPort=$env:SQL_PORT
$oldDatabase=$env:BEAUTYSPACE_DATABASE
$oldEncoding=$OutputEncoding
function Stage([string]$Name,[scriptblock]$Body) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    try { & $Body; $stages.Add([pscustomobject]@{name=$Name;passed=$true;durationMs=[int]$timer.Elapsed.TotalMilliseconds}) }
    catch { $stages.Add([pscustomobject]@{name=$Name;passed=$false;error=$_.Exception.Message}); throw }
}
function Native([string]$Program,[string[]]$Arguments) {
    & $Program @Arguments
    if($LASTEXITCODE){throw "$Program returned $LASTEXITCODE"}
}
Push-Location -LiteralPath $root
Start-Transcript -Path (Join-Path $output 'run.log') | Out-Null
try {
    $envValues=@{}
    foreach($line in Get-Content .env){if($line -match '^([A-Z_]+)=(.*)$'){$envValues[$Matches[1]]=$Matches[2]}}
    $env:SQLCMDPASSWORD=$envValues.SQL_APP_PASSWORD
    $env:BEAUTYSPACE_DESKTOP_ONLY='1'
    $env:WEB_PORT=[string]$Port
    $env:SQL_PORT=[string]$SqlPort
    $env:BEAUTYSPACE_DATABASE=$Database
    $OutputEncoding=[Text.UTF8Encoding]::new($false)
    Stage 'SQL functions, triggers and rollback' {
        Native sqlcmd @('-S',"127.0.0.1,$SqlPort",'-U','beautyspace_app','-C','-b','-d',$Database,'-f','65001','-i','tests/sql-unit.sql')
    }
    Stage 'Client registration' { & ./tests/registration.ps1 -BaseUrl $baseUrl -ExpectedDatabase $Database -ServerInstance "127.0.0.1,$SqlPort" -SqlUser beautyspace_app }
    Stage 'Automatic encryption' { & ./tests/encryption.ps1 -BaseUrl $baseUrl -ExpectedDatabase $Database }
    Stage 'Business CRUD' { & ./tests/smoke.ps1 -BaseUrl $baseUrl }
    Stage 'Roles' { & ./tests/roles-smoke.ps1 -BaseUrl $baseUrl -ExpectedDatabase $Database }
    Stage 'Shifts and analytics' { & ./tests/extended.ps1 -BaseUrl $baseUrl }
    Stage 'Concurrent bookings' { & ./tests/concurrency.ps1 -BaseUrl $baseUrl -OutputFile (Join-Path $output 'concurrency.json') }
    Stage 'Native backups, restore, archive and encryption' { & ./tests/admin-smoke.ps1 -BaseUrl $baseUrl -ExpectedDatabase $Database -CheckSchedule }
    Stage 'Load' { & ./tests/load.ps1 -BaseUrl $baseUrl -OutputFile (Join-Path $output 'load.json') }
    Stage 'Persistence across container recreation' {
        $base="$baseUrl/api"
        . ./tests/http.ps1
        $admin=Connect-Demo admin
        $securityBefore=Request GET '/admin/security' $admin $null
        $copiesBefore=@(Request GET '/admin/backups' $admin $null)
        Native docker @('compose','--project-name',$ProjectName,'up','--detach','--force-recreate','--wait','--wait-timeout','240')
        $admin=Connect-Demo admin
        $securityAfter=Request GET '/admin/security' $admin $null
        $copiesAfter=@(Request GET '/admin/backups' $admin $null)
        if($securityAfter.protected -ne $securityBefore.protected -or $copiesAfter.Count -ne $copiesBefore.Count){throw 'Data or keys changed after recreation'}
        $client=Connect-Demo client
        Request GET '/appointments' $client $null | Out-Null
        Request POST ('/admin/backups/'+$copiesAfter[0].id+'/verify') $admin $null 204
    }
    if($Browser){
        Stage 'Desktop pages and CSV' { Native node @('tests/browser.cjs',$baseUrl,(Join-Path $output 'screenshots')) }
        Stage 'Desktop client signup' { Native node @('tests/registration-browser.cjs',$baseUrl,(Join-Path $output 'screenshots')) }
        Stage 'UI states' { Native node @('tests/design-states.cjs',$baseUrl,(Join-Path $output 'screenshots')) }
    }
    $result.passed=$true
} finally {
    $result | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $output 'results.json') -Encoding utf8
    Copy-Item (Join-Path $output 'results.json') (Join-Path $root 'docs/docker-results.json')
    $env:SQLCMDPASSWORD=$oldPassword
    $env:BEAUTYSPACE_DESKTOP_ONLY=$oldDesktop
    $env:WEB_PORT=$oldWebPort
    $env:SQL_PORT=$oldSqlPort
    $env:BEAUTYSPACE_DATABASE=$oldDatabase
    $OutputEncoding=$oldEncoding
    Stop-Transcript | Out-Null
    Pop-Location
}
