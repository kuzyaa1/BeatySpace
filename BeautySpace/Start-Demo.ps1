param(
    [string]$ServerInstance = '.\SQLEXPRESS',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')]
    [string]$Database = 'BeautySpace_Course',
    [int]$Port = 5187,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
if ($CheckOnly -and $Database -in @('BeautySpace', 'BeautySpace_Course')) {
    throw 'Use -Database BeautySpace_QA for checks. The smoke test creates demo records.'
}
if ($ServerInstance -notmatch '^[A-Za-z0-9_.(),:\\-]+$') {
    throw 'Invalid SQL Server instance name.'
}

$local = Join-Path $PSScriptRoot '.local'
$server = Join-Path $PSScriptRoot 'server'
$web = Join-Path $PSScriptRoot 'web'
$url = "http://127.0.0.1:$Port"
$api = $null
$previousConnection = $env:ConnectionStrings__BeautySpace
$previousUrls = $env:ASPNETCORE_URLS

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program returned $LASTEXITCODE" }
}

try {
    & (Join-Path $PSScriptRoot 'Initialize-Database.ps1') -ServerInstance $ServerInstance -Database $Database
    [void](New-Item -ItemType Directory -Path $local -Force)
    $dotnet = (Get-Command dotnet.exe -ErrorAction Stop).Source
    $npm = (Get-Command npm.cmd -ErrorAction Stop).Source
    Push-Location -LiteralPath $web
    try {
        if (!(Test-Path -LiteralPath 'node_modules/vite/bin/vite.js')) { Invoke-Checked $npm @('ci') }
        Invoke-Checked $npm @('run', 'build')
    } finally { Pop-Location }
    Invoke-Checked $dotnet @('build', (Join-Path $server 'BeautySpace.Api.csproj'))

    $env:ConnectionStrings__BeautySpace = "Server=$ServerInstance;Database=$Database;Integrated Security=True;Encrypt=True;TrustServerCertificate=True"
    $env:ASPNETCORE_URLS = $url
    $dll = Join-Path $server 'bin/Debug/net9.0/BeautySpace.Api.dll'
    $api = Start-Process -FilePath $dotnet -ArgumentList ('"' + $dll + '"') -WorkingDirectory $server -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $local 'api.log') -RedirectStandardError (Join-Path $local 'api-error.log')
    $ready = $false
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        if ($api.HasExited) { break }
        try {
            if ((Invoke-RestMethod "$url/api/health" -TimeoutSec 2).status -eq 'ok') {
                $page = Invoke-WebRequest "$url/" -UseBasicParsing -TimeoutSec 2
                if ($page.Content -match 'BeautySpace' -and $page.Content -match '/assets/') { $ready = $true; break }
            }
        } catch {}
        Start-Sleep -Milliseconds 500
    }
    if (!$ready) { throw "Demo failed to start. See the logs in $local" }
    if ($CheckOnly) {
        & (Join-Path $PSScriptRoot 'tests/smoke.ps1') -BaseUrl $url
        return
    }
    Write-Host "BeautySpace: $url   (Ctrl+C stops the website)"
    Start-Process $url
    while (!$api.HasExited) { Start-Sleep -Seconds 1 }
} finally {
    if ($null -ne $api -and !$api.HasExited) { Stop-Process -Id $api.Id -ErrorAction SilentlyContinue }
    $env:ConnectionStrings__BeautySpace = $previousConnection
    $env:ASPNETCORE_URLS = $previousUrls
}
