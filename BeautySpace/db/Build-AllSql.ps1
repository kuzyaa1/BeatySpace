param(
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]{0,62}$')]
    [string]$Database = 'BeautySpace_Course',
    [string]$OutputFile = (Join-Path $PSScriptRoot 'BeautySpace_All.sql')
)
$ErrorActionPreference = 'Stop'
$header = @"
/* BeautySpace: вся база в одном файле для SQL Server Management Studio.
   Создаёт структуру, связи, функции, процедуры, триггеры и тестовые данные.
   Если база уже существует, создание пропускается: её данные сохраняются.
   Текущие рабочие данные перенесены отдельно полной резервной копией SQL Server.
   Открытие: Файл > Открыть > Файл. Выполнение всего файла: F5.
*/
USE [master];
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_ID(N'$Database') IS NOT NULL
BEGIN
    PRINT N'База $Database уже существует. Повторное создание пропущено, данные сохранены.';
END
ELSE
BEGIN
    EXEC(N'CREATE DATABASE [$Database]');
"@
$parts = [System.Collections.Generic.List[string]]::new()
$parts.Add($header)
foreach ($name in @('01_schema.sql','02_logic.sql','03_seed.sql','04_verify.sql','05_admin.sql','06_account_passwords.sql','07_database_admin.sql','08_reporting.sql')) {
    $parts.Add("`r`n-- ===== $name =====`r`n")
    $source = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot $name)
    $crossBatchTransaction = $name -in @('02_logic.sql','08_reporting.sql')
    if ($crossBatchTransaction) {
        $source = [regex]::Replace($source, '\ABEGIN TRANSACTION;\s*|\A(SET XACT_ABORT ON;\s*)BEGIN TRANSACTION;\s*', '$1')
        $source = [regex]::Replace($source, '(?is)COMMIT TRANSACTION;\s*(GO\s*)?\z', '')
        $parts.Add('    BEGIN TRANSACTION;')
    }
    foreach ($batch in [regex]::Split($source, '(?im)^\s*GO\s*(?:--[^\r\n]*)?\r?$')) {
        if ($batch.Trim()) {
            $escaped = $batch.Trim().Replace("'", "''")
            $parts.Add("    EXEC [$Database].sys.sp_executesql N'$escaped';`r`n")
        }
    }
    if ($crossBatchTransaction) { $parts.Add('    COMMIT TRANSACTION;') }
}
$parts.Add(@"
END;
GO
USE [$Database];
GO
SELECT DB_NAME() AS [База данных], s.name AS [Схема], t.name AS [Таблица],
       SUM(CASE WHEN p.index_id IN (0,1) THEN p.rows ELSE 0 END) AS [Строк]
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id=t.schema_id
JOIN sys.partitions p ON p.object_id=t.object_id
WHERE t.is_ms_shipped=0
GROUP BY s.name,t.name
ORDER BY s.name,t.name;
SELECT fk.name AS [Внешний ключ],
       OBJECT_SCHEMA_NAME(fk.parent_object_id)+N'.'+OBJECT_NAME(fk.parent_object_id) AS [Дочерняя таблица],
       OBJECT_SCHEMA_NAME(fk.referenced_object_id)+N'.'+OBJECT_NAME(fk.referenced_object_id) AS [Родительская таблица]
FROM sys.foreign_keys fk ORDER BY [Дочерняя таблица];
GO
"@)
$normalized = [regex]::Replace(($parts -join "`r`n"), "\r\n|\r|\n", "`r`n")
[System.IO.File]::WriteAllText($OutputFile, $normalized, [System.Text.UTF8Encoding]::new($true))
Write-Host "Created $OutputFile"
