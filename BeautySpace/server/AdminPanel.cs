using System.Security.Claims;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;

static class AdminPanel
{
    public static void Map(RouteGroupBuilder api)
    {
        var admin = api.MapGroup("/admin").RequireAuthorization(policy => policy.RequireRole("ADMIN"));
        AdminArchive.Map(api, admin);
        AdminBackups.Map(admin);
        admin.MapGet("/overview", async (SalonDb db, CancellationToken ct) =>
            await db.Database.SqlQuery<OverviewRow>($"""
                SELECT DB_NAME() AS "Database", CAST(SERVERPROPERTY('Edition') AS nvarchar(128)) AS "Edition",
                       (SELECT COUNT(*) FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo')) AS "Tables",
                       (SELECT COUNT(*) FROM admin.Backups WHERE deleted_at IS NULL) AS "Backups",
                       (SELECT COUNT(*) FROM admin.ArchivedAppointments WHERE reopened_at IS NULL) AS "Archived"
                """).SingleAsync(ct));
        admin.MapGet("/settings", AdminData.SettingsAsync);
        admin.MapPut("/settings", SaveSettings);
        admin.MapGet("/audit", Audit);
        admin.MapGet("/security", ContactCounts);
        admin.MapPost("/security/protect", ProtectContacts);
        admin.MapGet("/database", async (SalonDb db, CancellationToken ct) =>
            await db.Database.SqlQuery<DatabaseState>($"""
                SELECT CAST(DATABASEPROPERTYEX(DB_NAME(),'Status') AS nvarchar(40)) AS "State",
                    CAST((SELECT SUM(CONVERT(bigint,size))*8.0/1024 FROM sys.database_files) AS decimal(18,2)) AS "SizeMb",
                    (SELECT COUNT(*) FROM sys.procedures WHERE schema_id=SCHEMA_ID(N'dbo')) AS "Procedures",
                    (SELECT COUNT(*) FROM sys.objects WHERE schema_id=SCHEMA_ID(N'dbo') AND type IN ('FN','IF','TF')) AS "Functions",
                    (SELECT COUNT(*) FROM sys.triggers WHERE parent_class=1 AND is_ms_shipped=0) AS "Triggers",
                    (SELECT MAX(event_date) FROM AuditLogs WHERE action_type='DB_INTEGRITY_CHECKED') AS "LastChecked"
                """).SingleAsync(ct));
        admin.MapPost("/database/check", async (ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
        {
            var timeout = db.Database.GetCommandTimeout();
            try
            {
                db.Database.SetCommandTimeout(120);
                await db.Database.ExecuteSqlRawAsync("DBCC CHECKDB WITH NO_INFOMSGS, ALL_ERRORMSGS;", ct);
            }
            finally { db.Database.SetCommandTimeout(timeout); }
            await AdminData.AuditAsync(db, Accounts.UserId(user), "database", 0, "DB_INTEGRITY_CHECKED", new { Passed = true }, ct);
            return Results.Ok(new { message = "Проверка DBCC CHECKDB завершена. Ошибок целостности не обнаружено." });
        });
    }

    private static async Task<IResult> SaveSettings(AdminSettings form, ClaimsPrincipal actor, SalonDb db, CancellationToken ct)
    {
        if (form.BackupHour is < 0 or > 23 || form.RetentionDays is < 1 or > 365
            || form.ArchiveAfterDays is < 1 or > 3650 || !AdminCipher.IsSupported(form.EncryptionAlgorithm))
            return Results.BadRequest(new { message = "Проверьте час запуска, сроки хранения и алгоритм защиты." });
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE admin.Settings SET backup_enabled={form.BackupEnabled}, backup_hour={form.BackupHour},
                retention_days={form.RetentionDays}, archive_enabled={form.ArchiveEnabled},
                archive_after_days={form.ArchiveAfterDays}, encryption_algorithm={form.EncryptionAlgorithm}
            WHERE setting_id=1
            """, ct);
        await AdminData.AuditAsync(db, Accounts.UserId(actor), "admin.Settings", 1, "SETTINGS_UPDATED", form, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> Audit(string? search, int? page, SalonDb db, CancellationToken ct)
    {
        var filter = search?.Trim() ?? "";
        var offset = (Math.Clamp(page ?? 1, 1, 10000) - 1) * 50;
        var rows = await db.Database.SqlQuery<AuditRow>($"""
            SELECT a.audit_id AS "Id", a.event_date AS "EventDate", COALESCE(u.login, N'Система') AS "Actor",
                   a.entity_name AS "Entity", a.entity_id AS "EntityId", a.action_type AS "Action",
                   a.old_value AS "OldValue", a.new_value AS "NewValue"
            FROM AuditLogs a LEFT JOIN Users u ON u.user_id = a.user_id
            WHERE {filter} = N'' OR CHARINDEX({filter}, COALESCE(u.login, N'Система')) > 0
                  OR CHARINDEX({filter}, a.entity_name) > 0 OR CHARINDEX({filter}, a.action_type) > 0
            ORDER BY a.audit_id DESC OFFSET {offset} ROWS FETCH NEXT 51 ROWS ONLY
            """).ToListAsync(ct);
        return Results.Ok(new { rows = rows.Take(50), hasMore = rows.Count > 50 });
    }

    private const string ProtectedFieldsSql = """
        SELECT user_id AS "Id", email AS "Value", N'users.email' AS "Field" FROM Users
        UNION ALL
        SELECT c.client_id, v.[value], CONCAT(N'clients.', v.field)
        FROM Clients c CROSS APPLY (VALUES
            (N'phone', c.phone), (N'first_name', c.first_name), (N'last_name', c.last_name), (N'middle_name', c.middle_name)
        ) v(field, [value]) WHERE v.[value] IS NOT NULL
        UNION ALL
        SELECT m.master_id, v.[value], CONCAT(N'masters.', v.field)
        FROM Masters m CROSS APPLY (VALUES
            (N'phone', m.phone), (N'first_name', m.first_name), (N'last_name', m.last_name), (N'middle_name', m.middle_name)
        ) v(field, [value]) WHERE v.[value] IS NOT NULL
        """;

    private static Task<SecurityCounts> ContactCounts(SalonDb db, CancellationToken ct) =>
        db.Database.SqlQueryRaw<SecurityCounts>($"""
            SELECT COUNT(*) AS "Total", COALESCE(SUM(CASE WHEN c.[Value] LIKE N'enc:v1:%' THEN 1 ELSE 0 END),0) AS "Protected"
            FROM ({ProtectedFieldsSql}) c
            """).SingleAsync(ct);

    private static async Task<IResult> ProtectContacts(ClaimsPrincipal actor, SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:accounts", ct);
        var settings = await AdminData.SettingsAsync(db, ct);
        var rows = await db.Database.SqlQueryRaw<ContactRow>(ProtectedFieldsSql).ToListAsync(ct);
        foreach (var row in rows)
        {
            var value = cipher.Seal(cipher.Open(row.Value, row.Field), settings.EncryptionAlgorithm, row.Field);
            var update = row.Field switch
            {
                "users.email" => "UPDATE Users SET email=@value WHERE user_id=@id",
                "clients.phone" => "UPDATE Clients SET phone=@value WHERE client_id=@id",
                "clients.first_name" => "UPDATE Clients SET first_name=@value WHERE client_id=@id",
                "clients.last_name" => "UPDATE Clients SET last_name=@value WHERE client_id=@id",
                "clients.middle_name" => "UPDATE Clients SET middle_name=@value WHERE client_id=@id",
                "masters.phone" => "UPDATE Masters SET phone=@value WHERE master_id=@id",
                "masters.first_name" => "UPDATE Masters SET first_name=@value WHERE master_id=@id",
                "masters.last_name" => "UPDATE Masters SET last_name=@value WHERE master_id=@id",
                "masters.middle_name" => "UPDATE Masters SET middle_name=@value WHERE master_id=@id",
                _ => throw new InvalidOperationException("Unexpected protected field.")
            };
            await db.Database.ExecuteSqlRawAsync(update,
                new object[] { new SqlParameter("@value", value), new SqlParameter("@id", row.Id) }, ct);
        }
        await AdminData.AuditAsync(db, Accounts.UserId(actor), "admin.security", 0, "CONTACTS_PROTECTED",
            new { Count = rows.Count, settings.EncryptionAlgorithm }, ct);
        await tx.CommitAsync(ct);
        return Results.Ok(new { count = rows.Count });
    }

    public sealed record OverviewRow(string Database, string Edition, int Tables, int Backups, int Archived);
    public sealed record AuditRow(int Id, DateTimeOffset EventDate, string Actor, string Entity, int EntityId,
        string Action, string? OldValue, string? NewValue);
    public sealed record SecurityCounts(int Total, int Protected);
    public sealed record ContactRow(int Id, string Value, string Field);
    public sealed record DatabaseState(string State, decimal SizeMb, int Procedures, int Functions, int Triggers, DateTimeOffset? LastChecked);
}
