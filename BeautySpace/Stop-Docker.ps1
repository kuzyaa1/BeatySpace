param([ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$ProjectName = 'beautyspace')
$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath $PSScriptRoot
try {
    # stop, rather than down --volumes, deliberately keeps every database and key file.
    & docker compose --project-name $ProjectName stop
    if($LASTEXITCODE) { throw 'Docker could not stop the project.' }
    Write-Host 'BeautySpace is stopped. All data, backups and encryption keys are preserved.'
} finally { Pop-Location }
