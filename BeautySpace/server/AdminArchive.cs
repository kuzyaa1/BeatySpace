using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

static class AdminArchive
{
    public static void Map(RouteGroupBuilder api, RouteGroupBuilder admin)
    {
        admin.MapGet("/archive", Read);
        admin.MapPost("/archive", async (ClaimsPrincipal user, SalonDb db, AdminCipher cipher, CancellationToken ct) =>
            Results.Ok(new { count = await RunAsync(db, cipher, Accounts.UserId(user), ct) }));
        admin.MapDelete("/archive/{id:int}", Reopen);
        api.MapGet("/archive", Read).RequireAuthorization(policy => policy.RequireRole("CLIENT", "MASTER", "MANAGER"))
            .RequirePermission("ARCHIVE_READ");
    }

    public static async Task<int> RunAsync(SalonDb db, AdminCipher cipher, int? actor, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:archive", ct);
        var settings = await AdminData.SettingsAsync(db, ct);
        var localDate = DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3)).DateTime);
        var cutoff = localDate.AddDays(-settings.ArchiveAfterDays);
        var rows = await db.Database.SqlQuery<ArchiveSource>($"""
            SELECT TOP (200) a.appointment_id AS "Id", a.appointment_date AS "Date", a.status AS "Status",
                   c.first_name AS "ClientFirst", c.last_name AS "ClientLast",
                   m.first_name AS "MasterFirst", m.last_name AS "MasterLast", a.service_names AS "Services",
                   a.total_price AS "TotalPrice", h.created_at AS "CreatedAt"
            FROM dbo.v_appointment_details a
            JOIN Clients c ON c.client_id=a.client_id JOIN Masters m ON m.master_id=a.master_id
            CROSS APPLY (
                SELECT MIN(changed_at) AS created_at FROM AppointmentStatusHistory WHERE appointment_id=a.appointment_id
            ) h
            WHERE a.appointment_date <= {cutoff} AND (
                  a.status IN ('CANCELLED','NO_SHOW') OR
                  (a.status = 'COMPLETED' AND EXISTS (
                      SELECT 1 FROM dbo.v_invoice_totals v WHERE v.appointment_id=a.appointment_id AND v.balance=0
                  )))
              AND NOT EXISTS (SELECT 1 FROM admin.ArchivedAppointments x WHERE x.appointment_id=a.appointment_id)
            ORDER BY a.appointment_date, a.appointment_id
            """).ToListAsync(ct);
        foreach (var row in rows)
        {
            var contents = new ArchiveSnapshot(row.Id, row.Date, row.Status,
                cipher.DisplayName(row.ClientFirst, row.ClientLast, "clients"),
                cipher.DisplayName(row.MasterFirst, row.MasterLast, "masters"), row.Services, row.TotalPrice, row.CreatedAt);
            var snapshot = cipher.Seal(JsonSerializer.Serialize(contents), settings.EncryptionAlgorithm, "archive:" + row.Id);
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                INSERT INTO admin.ArchivedAppointments (appointment_id,payload) VALUES ({row.Id},{snapshot})
                """, ct);
        }
        if (rows.Count != 0)
            await AdminData.AuditAsync(db, actor, "admin.ArchivedAppointments", 0, "ARCHIVE_CREATED",
                new { Count = rows.Count, Cutoff = cutoff }, ct);
        await tx.CommitAsync(ct);
        return rows.Count;
    }

    private static async Task<IResult> Read(ClaimsPrincipal user, SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        var actor = Accounts.UserId(user);
        var all = user.IsInRole("ADMIN") || user.IsInRole("MANAGER");
        var client = user.IsInRole("CLIENT");
        var master = user.IsInRole("MASTER");
        var rows = await db.Database.SqlQuery<ArchiveRow>($"""
            SELECT TOP (100) x.appointment_id AS "Id", x.archived_at AS "ArchivedAt", x.payload AS "Payload"
            FROM admin.ArchivedAppointments x JOIN Appointments a ON a.appointment_id=x.appointment_id
            JOIN Clients c ON c.client_id=a.client_id JOIN Masters m ON m.master_id=a.master_id
            WHERE x.reopened_at IS NULL
              AND ({all}=1 OR ({client}=1 AND c.user_id={actor}) OR ({master}=1 AND m.user_id={actor}))
            ORDER BY x.archived_at DESC, x.appointment_id DESC
            """).ToListAsync(ct);
        return Results.Ok(rows.Select(row => new
        {
            row.ArchivedAt,
            appointment = JsonSerializer.Deserialize<ArchiveSnapshot>(cipher.Open(row.Payload, "archive:" + row.Id))
        }).ToList());
    }

    private static async Task<IResult> Reopen(int id, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:archive", ct);
        var count = await db.Database.ExecuteSqlInterpolatedAsync(
            $"UPDATE admin.ArchivedAppointments SET reopened_at=SYSUTCDATETIME() WHERE appointment_id={id} AND reopened_at IS NULL", ct);
        if (count == 0)
            return Results.NotFound();
        await AdminData.AuditAsync(db, Accounts.UserId(user), "admin.ArchivedAppointments", id, "ARCHIVE_REOPENED",
            new { AppointmentId = id }, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    public sealed record ArchiveSnapshot(int Id, DateOnly Date, string Status, string ClientName,
        string MasterName, string Services, decimal TotalPrice, DateTimeOffset CreatedAt);
    public sealed record ArchiveSource(int Id, DateOnly Date, string Status, string ClientFirst, string ClientLast,
        string MasterFirst, string MasterLast, string Services, decimal TotalPrice, DateTimeOffset CreatedAt);
    public sealed record ArchiveRow(int Id, DateTimeOffset ArchivedAt, string Payload);
}
