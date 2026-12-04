using System.Security.Claims;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;

sealed class AdminBackups(ILogger<AdminBackups> logger)
{
    public static void Map(RouteGroupBuilder admin)
    {
        admin.MapGet("/backups", async (SalonDb db, CancellationToken ct) =>
            await Rows(db).OrderByDescending(row => row.CreatedAt).Take(100).ToListAsync(ct));
        admin.MapPost("/backups", async (ClaimsPrincipal user, SalonDb db, AdminBackups backups, CancellationToken ct) =>
            Results.Ok(new { id = await backups.Exclusive(db,
                sql => Create(db, sql, Accounts.UserId(user), false, ct), ct) }));
        admin.MapPost("/backups/{id:guid}/verify", async (Guid id, ClaimsPrincipal user, SalonDb db,
            AdminBackups backups, CancellationToken ct) =>
            await backups.Exclusive(sql => Verify(db, sql, id, Accounts.UserId(user), ct), db, ct));
        admin.MapPost("/backups/{id:guid}/restore", async (Guid id, RestoreForm form, ClaimsPrincipal user, SalonDb db,
            AdminBackups backups, CancellationToken ct) =>
        {
            if (form.Confirmation != "ВОССТАНОВИТЬ")
                return Results.BadRequest(new { message = "Введите ВОССТАНОВИТЬ для подтверждения." });
            return await backups.Exclusive(sql => Restore(db, sql, id, Accounts.UserId(user), ct), db, ct);
        });
        admin.MapDelete("/backups/{id:guid}", async (Guid id, ClaimsPrincipal user, SalonDb db,
            AdminBackups backups, CancellationToken ct) =>
            await backups.Exclusive(sql => Delete(db, sql, id, Accounts.UserId(user), ct), db, ct));
        admin.MapPost("/backups/retention", async (ClaimsPrincipal user, SalonDb db, AdminBackups backups, CancellationToken ct) =>
            Results.Ok(new { count = await backups.Exclusive(db,
                sql => Cleanup(db, sql, Accounts.UserId(user), ct), ct) }));
    }

    public async Task RunSchedule(SalonDb db, AdminSettings settings, CancellationToken ct)
    {
        var local = DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3));
        if (local.Hour < settings.BackupHour)
            return;
        var dayStart = new DateTimeOffset(local.Date, local.Offset);
        await Exclusive(db, async sql =>
        {
            if (!await Rows(db).AnyAsync(row => row.CreatedAt >= dayStart && row.IsAutomatic, ct))
                await Create(db, sql, null, true, ct);
            return await Cleanup(db, sql, null, ct);
        }, ct);
    }

    private Task<IResult> Exclusive(Func<SqlConnection, Task<IResult>> action, SalonDb db, CancellationToken ct) =>
        Exclusive<IResult>(db, action, ct);

    private async Task<T> Exclusive<T>(SalonDb db, Func<SqlConnection, Task<T>> action, CancellationToken ct)
    {
        try
        {
            await using var sql = new SqlConnection(db.Database.GetConnectionString());
            await sql.OpenAsync(ct);
            var result = await Scalar(sql, """
                DECLARE @r int;
                EXEC @r=sys.sp_getapplock @Resource=N'beautyspace:backups', @LockMode='Exclusive',
                    @LockOwner='Session', @LockTimeout=1000;
                SELECT @r;
                """, ct);
            if (Convert.ToInt32(result) < 0)
                throw new AdminOperationException("Операция с резервной копией уже выполняется.");
            try
            {
                return await action(sql);
            }
            finally
            {
                if (sql.State == System.Data.ConnectionState.Open)
                    await Execute(sql, "EXEC sys.sp_releaseapplock @Resource=N'beautyspace:backups', @LockOwner='Session';", CancellationToken.None);
            }
        }
        catch (Exception error) when (error is SqlException or IOException or UnauthorizedAccessException)
        {
            logger.LogError(error, "BeautySpace backup operation failed");
            throw new AdminOperationException("SQL Server не завершил операцию с резервной копией. Проверьте журнал сервера и права на папку копий.");
        }
    }

    private static IQueryable<BackupRow> Rows(SalonDb db) => db.Database.SqlQuery<BackupRow>($"""
        SELECT backup_id AS "Id", file_name AS "FileName", created_at AS "CreatedAt", size_bytes AS "SizeBytes",
               is_automatic AS "IsAutomatic", verified_at AS "VerifiedAt", recovery_database AS "RecoveryDatabase",
               recovered_at AS "RecoveredAt"
        FROM admin.Backups WHERE deleted_at IS NULL
        """);

    private static async Task<Guid> Create(SalonDb db, SqlConnection sql, int? actor, bool automatic, CancellationToken ct)
    {
        var id = Guid.NewGuid();
        var fileName = $"{sql.Database}_{DateTime.UtcNow:yyyyMMdd_HHmmss}_{id:N}.bak";
        var path = await BackupPath(sql, fileName, ct);
        try
        {
            await Execute(sql, $"BACKUP DATABASE {Identifier(sql.Database)} TO DISK=@path WITH COPY_ONLY, CHECKSUM, INIT;", ct, path);
            await VerifyFile(sql, path, ct);
            var size = new FileInfo(path).Length;
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                INSERT INTO admin.Backups (backup_id,file_name,size_bytes,is_automatic,verified_at)
                VALUES ({id},{fileName},{size},{automatic},SYSUTCDATETIME())
                """, ct);
            await AdminData.AuditAsync(db, actor, "admin.Backups", 0, "BACKUP_CREATED",
                new { Id = id, File = fileName, Automatic = automatic }, ct);
            await tx.CommitAsync(ct);
            return id;
        }
        catch
        {
            var registered = await Rows(db).AnyAsync(row => row.Id == id, CancellationToken.None);
            if (!registered)
                File.Delete(path);
            throw;
        }
    }

    private static async Task<IResult> Verify(SalonDb db, SqlConnection sql, Guid id, int actor, CancellationToken ct)
    {
        var copy = await Rows(db).SingleOrDefaultAsync(row => row.Id == id, ct);
        if (copy is null)
            return Results.NotFound();
        await VerifyFile(sql, await BackupPath(sql, copy.FileName, ct), ct);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE admin.Backups SET verified_at=SYSUTCDATETIME() WHERE backup_id={id}", ct);
        await AdminData.AuditAsync(db, actor, "admin.Backups", 0, "BACKUP_VERIFIED", new { Id = id }, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> Restore(SalonDb db, SqlConnection sql, Guid id, int actor, CancellationToken ct)
    {
        var copy = await Rows(db).SingleOrDefaultAsync(row => row.Id == id, ct);
        if (copy is null)
            return Results.NotFound();
        var path = await BackupPath(sql, copy.FileName, ct);
        await VerifyFile(sql, path, ct);
        var restoreId = Guid.NewGuid().ToString("N")[..10];
        var name = $"{sql.Database}_Recovery_{restoreId}";
        var dataDirectory = await InstanceDirectory(sql, "InstanceDefaultDataPath", ct);
        var logDirectory = await InstanceDirectory(sql, "InstanceDefaultLogPath", ct);
        var moves = new List<string>();
        await using (var command = Command(sql, "RESTORE FILELISTONLY FROM DISK=@path;", path))
        await using (var reader = await command.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
            {
                var logical = reader.GetString(reader.GetOrdinal("LogicalName"));
                var type = reader.GetString(reader.GetOrdinal("Type"));
                if (type is not ("D" or "L"))
                    throw new AdminOperationException("Копия содержит неподдерживаемый тип файла.");
                var extension = type == "L" ? ".ldf" : moves.Count == 0 ? ".mdf" : ".ndf";
                var file = Path.Combine(type == "L" ? logDirectory : dataDirectory, $"{name}_{moves.Count}{extension}");
                moves.Add($"MOVE {Literal(logical)} TO {Literal(file)}");
            }
        }
        if (moves.Count == 0)
            throw new AdminOperationException("Не удалось определить состав файлов копии.");
        await Execute(sql, $"RESTORE DATABASE {Identifier(name)} FROM DISK=@path WITH {string.Join(", ", moves)}, CHECKSUM, RECOVERY;", ct, path);
        await Execute(sql, $"DBCC CHECKDB ({Literal(name)}) WITH PHYSICAL_ONLY, NO_INFOMSGS;", ct);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE admin.Backups SET recovery_database={name}, recovered_at=SYSUTCDATETIME() WHERE backup_id={id}
            """, ct);
        await AdminData.AuditAsync(db, actor, "admin.Backups", 0, "BACKUP_RESTORED",
            new { Id = id, Database = name }, ct);
        await tx.CommitAsync(ct);
        return Results.Ok(new { database = name });
    }

    private static async Task<IResult> Delete(SalonDb db, SqlConnection sql, Guid id, int actor, CancellationToken ct)
    {
        var copy = await Rows(db).SingleOrDefaultAsync(row => row.Id == id, ct);
        if (copy is null)
            return Results.NotFound();
        if (await Rows(db).OrderByDescending(row => row.CreatedAt).Select(row => row.Id).FirstAsync(ct) == id)
            return Results.Conflict(new { message = "Сначала создайте новую копию. Самая свежая копия сохраняется." });
        await RemoveFile(db, sql, copy, actor, ct);
        return Results.NoContent();
    }

    private static async Task<int> Cleanup(SalonDb db, SqlConnection sql, int? actor, CancellationToken ct)
    {
        var settings = await AdminData.SettingsAsync(db, ct);
        var cutoff = DateTimeOffset.UtcNow.AddDays(-settings.RetentionDays);
        var newest = await Rows(db).OrderByDescending(row => row.CreatedAt).Select(row => row.Id).FirstOrDefaultAsync(ct);
        var expired = await Rows(db).Where(row => row.Id != newest && row.CreatedAt < cutoff)
            .OrderBy(row => row.CreatedAt).Take(100).ToListAsync(ct);
        foreach (var copy in expired)
            await RemoveFile(db, sql, copy, actor, ct);
        return expired.Count;
    }

    private static async Task RemoveFile(SalonDb db, SqlConnection sql, BackupRow copy, int? actor, CancellationToken ct)
    {
        var path = await BackupPath(sql, copy.FileName, ct);
        File.Delete(path);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE admin.Backups SET deleted_at=SYSUTCDATETIME() WHERE backup_id={copy.Id}", ct);
        await AdminData.AuditAsync(db, actor, "admin.Backups", 0, "BACKUP_DELETED", new { copy.Id, copy.FileName }, ct);
        await tx.CommitAsync(ct);
    }

    private static Task VerifyFile(SqlConnection sql, string path, CancellationToken ct) =>
        Execute(sql, "RESTORE VERIFYONLY FROM DISK=@path WITH CHECKSUM;", ct, path);

    private static async Task<string> BackupPath(SqlConnection sql, string fileName, CancellationToken ct)
    {
        if (Path.GetFileName(fileName) != fileName || !fileName.StartsWith(sql.Database + "_", StringComparison.Ordinal)
            || !fileName.EndsWith(".bak", StringComparison.OrdinalIgnoreCase))
            throw new AdminOperationException("Имя файла резервной копии некорректно.");
        return Path.Combine(await InstanceDirectory(sql, "InstanceDefaultBackupPath", ct), fileName);
    }

    private static async Task<string> InstanceDirectory(SqlConnection sql, string property, CancellationToken ct)
    {
        var value = await Scalar(sql, $"SELECT CAST(SERVERPROPERTY({Literal(property)}) AS nvarchar(4000));", ct) as string;
        if (string.IsNullOrWhiteSpace(value) || !Path.IsPathFullyQualified(value))
            throw new AdminOperationException("SQL Server не сообщил путь хранения файлов.");
        return value;
    }

    private static string Identifier(string value) => "[" + value.Replace("]", "]]") + "]";
    private static string Literal(string value) => "N'" + value.Replace("'", "''") + "'";

    private static SqlCommand Command(SqlConnection sql, string query, string? path = null)
    {
        var command = sql.CreateCommand();
        command.CommandText = query;
        command.CommandTimeout = 120;
        if (path is not null)
            command.Parameters.Add("@path", System.Data.SqlDbType.NVarChar, 4000).Value = path;
        return command;
    }

    private static async Task<object?> Scalar(SqlConnection sql, string query, CancellationToken ct)
    {
        await using var command = Command(sql, query);
        return await command.ExecuteScalarAsync(ct);
    }

    private static async Task Execute(SqlConnection sql, string query, CancellationToken ct, string? path = null)
    {
        await using var command = Command(sql, query, path);
        await command.ExecuteNonQueryAsync(ct);
    }

    public sealed record RestoreForm(string? Confirmation);
    public sealed record BackupRow(Guid Id, string FileName, DateTimeOffset CreatedAt, long SizeBytes, bool IsAutomatic,
        DateTimeOffset VerifiedAt, string? RecoveryDatabase, DateTimeOffset? RecoveredAt);
}
