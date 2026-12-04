#requires -Version 7.0
param([string]$BaseUrl='http://127.0.0.1:5191', [string]$OutputFile='')
$ErrorActionPreference='Stop'
$base="$($BaseUrl.TrimEnd('/'))/api"
. (Join-Path $PSScriptRoot 'http.ps1')
$client=Connect-Demo client
$date=[DateTime]::UtcNow.AddDays(2).ToString('yyyy-MM-dd')
$services=@(Request GET '/catalog/services' $client $null)
$service=$services[0]
$masters=@(Request GET "/catalog/masters?serviceId=$($service.id)" $client $null)
$master=$masters[0]
$slots=@(Request GET "/catalog/availability?masterId=$($master.id)&serviceId=$($service.id)&date=$date" $client $null)
if(!$slots.Count){throw 'No free slot for the concurrency test.'}
$body=@{masterId=$master.id;date=$date;startTime="$($slots[0]):00";serviceIds=@($service.id)}|ConvertTo-Json
$cookie=$client.Cookies.GetCookieHeader([uri]$BaseUrl)
$csrf=(Invoke-RestMethod "$base/auth/csrf" -WebSession $client).token
$url="$base/appointments"
$barrier=[Threading.Barrier]::new(6)
$results=1..6|ForEach-Object -Parallel {
    $start=$using:barrier
    if(!$start.SignalAndWait(10000)){throw 'Concurrent workers did not become ready.'}
    $response=Invoke-WebRequest $using:url -Method Post -ContentType application/json -Body $using:body `
        -Headers @{Cookie=$using:cookie;'X-CSRF-TOKEN'=$using:csrf} -SkipHttpErrorCheck
    [pscustomobject]@{status=[int]$response.StatusCode;body=$response.Content}
} -ThrottleLimit 6
$barrier.Dispose()
$created=@($results|Where-Object status -eq 201)
$conflicts=@($results|Where-Object status -eq 409)
if($created.Count -ne 1 -or $conflicts.Count -ne 5){throw 'Concurrent booking produced an unexpected outcome.'}
$id=($created[0].body|ConvertFrom-Json).id
Request PATCH "/appointments/$id/status" $client @{status='CANCELLED'} 204
$summary=@{requests=6;created=$created.Count;conflicts=$conflicts.Count;passed=$true}
if($OutputFile){$summary|ConvertTo-Json|Set-Content -Encoding utf8 -LiteralPath $OutputFile}
Write-Output 'Concurrency check passed: one booking created and five conflicting requests rejected.'
