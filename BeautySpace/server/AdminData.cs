using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

static class AdminData
{
    public static Task<AdminSettings> SettingsAsync(SalonDb db, CancellationToken ct) =>
        db.Database.SqlQuery<AdminSettings>($"""
            SELECT backup_enabled AS "BackupEnabled", backup_hour AS "BackupHour", retention_days AS "RetentionDays",
                   archive_enabled AS "ArchiveEnabled", archive_after_days AS "ArchiveAfterDays",
                   encryption_algorithm AS "EncryptionAlgorithm"
            FROM admin.Settings WHERE setting_id = 1
            """).SingleAsync(ct);

    public static Task<bool> AllowedAsync(SalonDb db, string? role, string permission, CancellationToken ct) =>
        db.Database.SqlQuery<bool>($"""
            SELECT CAST(CASE WHEN EXISTS (
                SELECT 1 FROM admin.RolePermissions p JOIN Roles r ON r.role_id = p.role_id
                WHERE r.role_code = {role} AND p.permission_code = {permission} AND p.enabled = 1
            ) THEN 1 ELSE 0 END AS bit) AS "Value"
            """).SingleAsync(ct);

    public static Task<List<string>> PermissionsAsync(SalonDb db, string? role, CancellationToken ct) =>
        db.Database.SqlQuery<string>($"""
            SELECT p.permission_code AS "Value"
            FROM admin.RolePermissions p JOIN Roles r ON r.role_id = p.role_id
            WHERE r.role_code = {role} AND p.enabled = 1
            ORDER BY p.permission_code
            """).ToListAsync(ct);

    public static RouteHandlerBuilder RequirePermission(this RouteHandlerBuilder route, string permission) =>
        route.AddEndpointFilter(async (context, next) =>
        {
            var http = context.HttpContext;
            var db = http.RequestServices.GetRequiredService<SalonDb>();
            var role = http.User.FindFirstValue(ClaimTypes.Role);
            if (!await AllowedAsync(db, role, permission, http.RequestAborted))
                return Results.Forbid();
            return await next(context);
        });

    public static async Task LockAsync(SalonDb db, string resource, CancellationToken ct)
    {
        var result = await db.CallAsync(
            "DECLARE @result int; EXEC @result = sys.sp_getapplock @Resource=@p0, @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=5000; SELECT @result;",
            ct, resource);
        if (result < 0)
            throw new AdminOperationException("Операция уже выполняется. Повторите попытку.");
    }

    public static Task AuditAsync(SalonDb db, int? actor, string entity, int id, string action, object detail, CancellationToken ct)
    {
        var payload = JsonSerializer.Serialize(detail);
        return db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type, new_value)
            VALUES ({actor}, {entity}, {id}, {action}, {payload})
            """, ct);
    }
}

sealed record AdminSettings(bool BackupEnabled, int BackupHour, int RetentionDays,
    bool ArchiveEnabled, int ArchiveAfterDays, string EncryptionAlgorithm);

sealed class AdminOperationException(string message) : Exception(message);
