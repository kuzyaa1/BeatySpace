param(
    [string]$ServerInstance = '.\SQLEXPRESS',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')]
    [string]$Database = 'BeautySpace_Course'
)
$ErrorActionPreference = 'Stop'
$sqlcmd = (Get-Command sqlcmd.exe -ErrorAction Stop).Source
$common = @('-S',$ServerInstance,'-E','-C','-b','-l','10','-f','65001')
$names = Get-Content -Raw (Join-Path $PSScriptRoot 'db/table-names.json') | ConvertFrom-Json
$oldNames = @($names.domain.PSObject.Properties.Name) + @($names.administration.PSObject.Properties.Name)
$list = ($oldNames | ForEach-Object { "N'$_'" }) -join ','
$legacy = & $sqlcmd @common -d $Database -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.tables WHERE schema_id IN (SCHEMA_ID(N'dbo'),SCHEMA_ID(N'admin')) AND name COLLATE Latin1_General_100_BIN2 IN ($list);"
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect table names.' }
if (($legacy -join '').Trim() -eq '0') {
    Write-Host "Table names in $Database are already current."
    return
}
# One connection and one outer transaction keep renaming and SQL dependencies atomic.
# sqlcmd -b closes the connection on failure, rolling back the open transaction.
$parts = @("SET XACT_ABORT ON;`r`nBEGIN TRANSACTION;`r`nGO")
foreach ($name in @('09_table_names.sql','02_logic.sql','05_admin.sql','06_account_passwords.sql','07_database_admin.sql','08_reporting.sql')) {
    $parts += (Get-Content -Raw (Join-Path $PSScriptRoot "db/$name")) + "`r`nGO"
}
$parts += "COMMIT TRANSACTION;`r`nGO"
$local = Join-Path $PSScriptRoot '.local'
New-Item -ItemType Directory -Path $local -Force | Out-Null
$migration = Join-Path $local "table-names-$Database.sql"
$sql = [regex]::Replace(($parts -join "`r`n"), "\r\n|\r|\n", "`r`n")
[IO.File]::WriteAllText($migration,$sql,[Text.UTF8Encoding]::new($true))
& $sqlcmd @common -d $Database -i $migration
if ($LASTEXITCODE -ne 0) { throw "Table migration failed for $Database; its transaction was rolled back." }
Write-Host "Renamed tables and refreshed SQL dependencies in $Database."
