param(
    [ValidateRange(1024,65535)][int]$Port = 5187,
    [ValidateRange(1024,65535)][int]$SqlPort = 14330,
    [ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$ProjectName = 'beautyspace',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')][string]$Database = 'BeautySpace_Docker',
    [switch]$NoBrowser
)
$ErrorActionPreference = 'Stop'
$docker = (Get-Command docker.exe -ErrorAction Stop).Source

function Native([string[]]$Arguments) {
    & $docker @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'Docker did not finish the operation. Check the message above.' }
}
function Secret([string]$Prefix) {
    $bytes = New-Object byte[] 32
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($bytes) } finally { $random.Dispose() }
    # sqlcmd -v treats trailing '=' as assignment syntax; use an unpadded URL-safe value.
    return $Prefix + [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
}

$previous = @{}
foreach($name in @('WEB_PORT','SQL_PORT','BEAUTYSPACE_DATABASE')) { $previous[$name] = [Environment]::GetEnvironmentVariable($name) }
Push-Location -LiteralPath $PSScriptRoot
try {
    $secretFile = Join-Path $PSScriptRoot '.env'
    if (!(Test-Path -LiteralPath $secretFile)) {
        $lines = @(
            ('SQL_SA_PASSWORD=' + (Secret 'Bs9!'))
            ('SQL_APP_PASSWORD=' + (Secret 'Ba9!'))
            ('ANALYTICS_API_KEY=' + (Secret ''))
        )
        [IO.File]::WriteAllLines($secretFile,$lines,[Text.UTF8Encoding]::new($false))
        Write-Host 'Created private local Docker credentials. Keep .env with your Docker data.'
    }
    $env:WEB_PORT = [string]$Port
    $env:SQL_PORT = [string]$SqlPort
    $env:BEAUTYSPACE_DATABASE = $Database
    $compose = @('compose','--project-name',$ProjectName)
    Native ($compose + @('config','--quiet'))
    & $docker info --format '{{.OSType}}' *> $null
    if ($LASTEXITCODE -ne 0) {
        Native @('desktop','start','--detach')
        $available = $false
        for($attempt=0; $attempt -lt 90; $attempt++) {
            & $docker info --format '{{.OSType}}' *> $null
            if($LASTEXITCODE -eq 0) { $available=$true; break }
            Start-Sleep -Milliseconds 500
        }
        if(!$available) { throw 'Open Docker Desktop, wait for the engine to be ready, and start again.' }
    }
    $os = (& $docker info --format '{{.OSType}}').Trim()
    if($os -ne 'linux') { throw 'Switch Docker Desktop to Linux containers first.' }
    Native ($compose + @('build'))

    # Only stop the exact native process previously started and recorded for this project.
    # Unknown processes and other sites are never stopped.
    if($Port -eq 5187 -and $ProjectName -eq 'beautyspace') {
        $record = Join-Path $PSScriptRoot '.local/course-api.pid'
        if(Test-Path -LiteralPath $record) {
            $file = Get-Item -LiteralPath $record
            $ownedId = [int](Get-Content -LiteralPath $record)
            $process = Get-CimInstance Win32_Process -Filter "ProcessId=$ownedId"
            if($process -and $process.Name -eq 'dotnet.exe' -and $process.CommandLine -match 'BeautySpace\.Api\.dll' -and
                [Math]::Abs(($process.CreationDate-$file.LastWriteTime).TotalSeconds) -lt 90) {
                Stop-Process -Id $ownedId
                Write-Host 'Switched the recorded native site to Docker. The Windows database is preserved.'
            }
        }
    }
    Native ($compose + @('up','--detach','--wait','--wait-timeout','240'))
    $url = "http://localhost:$Port/"
    if((Invoke-RestMethod ($url+'api/health') -TimeoutSec 10).status -ne 'ok') { throw 'The website could not connect to its Docker database.' }
    Write-Host "BeautySpace Docker: $url"
    Write-Host "SQL Server: localhost,$SqlPort   Database: $Database"
    Write-Host 'Stop with Stop-Docker.ps1. Database data, backups and encryption keys stay in Docker volumes.'
    if(!$NoBrowser) { Start-Process $url }
} finally {
    Pop-Location
    foreach($name in $previous.Keys) { [Environment]::SetEnvironmentVariable($name,$previous[$name]) }
}
