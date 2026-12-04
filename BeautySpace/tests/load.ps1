#requires -Version 7.0
param([string]$BaseUrl = 'http://127.0.0.1:5191', [string]$OutputFile = '', [int]$Requests = 120, [int]$Concurrency = 6)
$ErrorActionPreference = 'Stop'
$base = "$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$client = Connect-Demo client
$cookie = $client.Cookies.GetCookieHeader([uri]$BaseUrl)
$url = "$base/catalog/services"
$timer = [Diagnostics.Stopwatch]::StartNew()
$results = 1..$Requests | ForEach-Object -Parallel {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        $response = Invoke-WebRequest $using:url -Headers @{ Cookie=$using:cookie } -TimeoutSec 15 -SkipHttpErrorCheck
        [pscustomobject]@{ status=[int]$response.StatusCode; elapsed=$watch.Elapsed.TotalMilliseconds }
    } catch {
        [pscustomobject]@{ status=0; elapsed=$watch.Elapsed.TotalMilliseconds }
    }
} -ThrottleLimit $Concurrency
$timer.Stop()
$latencies = @($results.elapsed | Sort-Object)
$summary = [ordered]@{
    requests=$Requests; concurrency=$Concurrency; passed=@($results | Where-Object status -eq 200).Count
    durationSeconds=[math]::Round($timer.Elapsed.TotalSeconds,3)
    requestsPerSecond=[math]::Round($Requests/$timer.Elapsed.TotalSeconds,2)
    p50ms=[math]::Round($latencies[[math]::Ceiling(.50*$Requests)-1],2)
    p95ms=[math]::Round($latencies[[math]::Ceiling(.95*$Requests)-1],2)
    maxMs=[math]::Round($latencies[-1],2)
}
if ($OutputFile) { $summary | ConvertTo-Json | Set-Content -Encoding utf8 -LiteralPath $OutputFile }
Write-Output ($summary | ConvertTo-Json -Compress)
if ($summary.passed -ne $Requests -or $summary.p95ms -gt 2000) { throw 'Load test acceptance threshold failed.' }
