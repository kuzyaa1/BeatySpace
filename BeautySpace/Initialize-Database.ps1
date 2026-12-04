param(
    [string]$ServerInstance = '.\SQLEXPRESS',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')]
    [string]$Database = 'BeautySpace_Course'
)

$ErrorActionPreference = 'Stop'
$sqlcmd = (Get-Command sqlcmd.exe -ErrorAction Stop).Source
$common = @('-S', $ServerInstance, '-E', '-C', '-b', '-l', '10', '-f', '65001')
$exists = & $sqlcmd @common -d master -h -1 -W -Q "SET NOCOUNT ON; SELECT CASE WHEN DB_ID(N'$Database') IS NULL THEN 0 ELSE 1 END;"
if ($LASTEXITCODE -ne 0) { throw "Cannot connect to $ServerInstance." }

if (($exists -join '').Trim() -eq '1') {
    $ready = & $sqlcmd @common -d $Database -h -1 -W -Q "SET NOCOUNT ON; SELECT CASE WHEN OBJECT_ID(N'dbo.register_payment',N'P') IS NOT NULL AND OBJECT_ID(N'dbo.v_daily_finance',N'V') IS NOT NULL AND EXISTS(SELECT 1 FROM sys.tables WHERE name IN (N'users',N'Users') AND schema_id=SCHEMA_ID(N'dbo')) THEN 1 ELSE 0 END;"
    if ($LASTEXITCODE -ne 0 -or ($ready -join '').Trim() -ne '1') {
        throw "Database $Database already exists and is not recognized as a complete BeautySpace database."
    }
    & (Join-Path $PSScriptRoot 'Update-TableNames.ps1') -ServerInstance $ServerInstance -Database $Database
    $seedReady = & $sqlcmd @common -d $Database -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM Roles;"
    if ($LASTEXITCODE -ne 0 -or ($seedReady -join '').Trim() -ne '5') {
        throw "Database $Database exists but its seed data is incomplete."
    }
    & $sqlcmd @common -d $Database -i (Join-Path $PSScriptRoot 'db/05_admin.sql')
    if ($LASTEXITCODE -ne 0) { throw "Admin migration failed for database $Database." }
    & $sqlcmd @common -d $Database -i (Join-Path $PSScriptRoot 'db/06_account_passwords.sql')
    if ($LASTEXITCODE -ne 0) { throw "Account password migration failed for database $Database." }
    & $sqlcmd @common -d $Database -i (Join-Path $PSScriptRoot 'db/07_database_admin.sql')
    if ($LASTEXITCODE -ne 0) { throw "Database administrator migration failed for database $Database." }
    & $sqlcmd @common -d $Database -i (Join-Path $PSScriptRoot 'db/08_reporting.sql')
    if ($LASTEXITCODE -ne 0) { throw "Reporting migration failed for database $Database." }
    Write-Host "Using existing database $Database on $ServerInstance."
    return
}

& $sqlcmd @common -d master -Q "EXEC(N'CREATE DATABASE [$Database]');"
if ($LASTEXITCODE -ne 0) { throw "Cannot create $Database on $ServerInstance." }
$scripts = '01_schema.sql','02_logic.sql','03_seed.sql','04_verify.sql','05_admin.sql','06_account_passwords.sql','07_database_admin.sql','08_reporting.sql'
foreach ($script in $scripts) {
    & $sqlcmd @common -d $Database -i (Join-Path $PSScriptRoot "db/$script")
    if ($LASTEXITCODE -ne 0) { throw "$script failed for database $Database." }
}
Write-Host "Database $Database is ready on $ServerInstance."
