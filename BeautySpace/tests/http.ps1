function Connect-Demo([string]$Login, [string]$Password) {
    if (!$Password) {
        $passwords = @{
            client = 'Client123'
            client2 = 'Client234'
            master = 'Master123'
            master2 = 'Master234'
            manager = 'Manager123'
            director = 'Director123'
            admin = 'Admin123'
        }
        $Password = $passwords[$Login]
        if (!$Password) { throw 'Provide the password for this account.' }
    }
    $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
    $token = (Invoke-RestMethod "$base/auth/csrf" -WebSession $session).token
    $body = @{ login = $Login; password = $Password } | ConvertTo-Json
    $null = Invoke-RestMethod "$base/auth/login" -Method Post -WebSession $session -ContentType 'application/json' -Headers @{ 'X-CSRF-TOKEN' = $token } -Body $body
    return $session
}

function Request([string]$Method, [string]$Path, $Session, $Body, [int]$Expected = 200) {
    $params = @{ Uri = "$base$Path"; Method = $Method; WebSession = $Session; UseBasicParsing = $true }
    if ($Method -ne 'GET') {
        $token = (Invoke-RestMethod "$base/auth/csrf" -WebSession $Session).token
        $params.Headers = @{ 'X-CSRF-TOKEN' = $token }
    }
    if ($null -ne $Body) {
        $params.ContentType = 'application/json; charset=utf-8'
        $params.Body = ConvertTo-Json -InputObject $Body -Depth 4
    }
    try {
        $response = Invoke-WebRequest @params
    } catch {
        if ($null -eq $_.Exception.Response) { throw }
        if ([int]$_.Exception.Response.StatusCode -ne $Expected) { throw }
        return
    }
    if ([int]$response.StatusCode -ne $Expected) { throw "Expected $Expected for $Method $Path" }
    if ($response.Content) { return $response.Content | ConvertFrom-Json }
}
