#requires -Version 7.0
param([string]$BaseUrl='http://127.0.0.1:5191', [string]$AnalyticsUrl='http://127.0.0.1:5208')
$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$client = Connect-Demo client
$response = Invoke-WebRequest "$base/auth/logout" -Method Post -WebSession $client -SkipHttpErrorCheck
if ($response.StatusCode -ne 400) { throw 'Mutation without CSRF token was accepted.' }
Request GET '/auth/me' $client $null | Out-Null
$response = Invoke-WebRequest "$AnalyticsUrl/internal/reports" -Method Post -ContentType application/json -Body '{}' -SkipHttpErrorCheck
if ($response.StatusCode -ne 401) { throw 'Internal analytics API allowed a request without service key.' }
Request POST '/auth/login' $client @{login="' OR 1=1 --";password='invalid'} 401
$response = Invoke-WebRequest "$base/appointments" -WebSession $client
if ($response.Headers['Cache-Control'] -notcontains 'no-store' -or $response.Headers['X-Content-Type-Options'] -notcontains 'nosniff') {
    throw 'Required response protection headers missing.'
}
$session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
$token = (Invoke-RestMethod "$base/auth/csrf" -WebSession $session).token
$limited = $false
for ($i=0; $i -lt 65; $i++) {
    $response = Invoke-WebRequest "$base/auth/login" -Method Post -WebSession $session -ContentType application/json `
        -Headers @{ 'X-CSRF-TOKEN'=$token } -Body '{"login":"security_probe","password":"invalid"}' -SkipHttpErrorCheck
    if ($response.StatusCode -eq 429) { $limited=$true; break }
    if ($response.StatusCode -ne 401) { throw 'Unexpected login error.' }
}
if (!$limited) { throw 'Login rate limit did not trigger.' }
Request GET '/appointments' $client $null | Out-Null
Write-Output 'Security checks passed: CSRF, service authentication, injection attempt, cache headers and login rate limit.'
