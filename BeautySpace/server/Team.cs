using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

static class Team
{
    public static void Map(RouteGroupBuilder api)
    {
        var team = api.MapGroup("/team").RequireAuthorization(policy => policy.RequireRole("MANAGER", "MASTER"));
        team.MapGet("/schedules", Schedules).RequirePermission("SCHEDULE_READ");
        var manager = team.MapGroup("").RequireAuthorization(policy => policy.RequireRole("MANAGER"));
        manager.MapPost("/schedules", (ShiftForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveShift(null, form, user, db, ct)).RequirePermission("SCHEDULE_WRITE");
        manager.MapPut("/schedules/{id:int}", (int id, ShiftForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveShift(id, form, user, db, ct)).RequirePermission("SCHEDULE_WRITE");
        manager.MapDelete("/schedules/{id:int}", DeleteShift).RequirePermission("SCHEDULE_WRITE");
        manager.MapGet("/masters", Masters).RequirePermission("CATALOG_WRITE");
        manager.MapPut("/masters/{id:int}/services", SaveServices).RequirePermission("CATALOG_WRITE");
        manager.MapGet("/expenses", async (DateOnly from, DateOnly to, SalonDb db, CancellationToken ct) =>
        {
            if (!InputRules.Period(from, to)) return Results.BadRequest(new { message = "Выберите период до 366 дней." });
            return Results.Ok(await db.Database.SqlQuery<ExpenseRow>($"""
                SELECT expense_id AS "Id",expense_date AS "Date",amount AS "Amount",category AS "Category",description AS "Description"
                FROM Expenses WHERE expense_date BETWEEN {from} AND {to} ORDER BY expense_date DESC,expense_id DESC
                """).ToListAsync(ct));
        }).RequirePermission("EXPENSE_WRITE");
    }

    private static async Task<IResult> Schedules(DateOnly from, DateOnly to, ClaimsPrincipal user,
        SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        if (!InputRules.Period(from, to)) return Results.BadRequest(new { message = "Выберите период до 366 дней." });
        var all = user.IsInRole("MANAGER");
        var actor = Accounts.UserId(user);
        var rows = await db.Database.SqlQuery<ShiftRow>($"""
            SELECT s.schedule_id AS "Id",s.master_id AS "MasterId",m.first_name AS "FirstName",m.last_name AS "LastName",
                   s.work_date AS "Date",s.start_time AS "Start",s.end_time AS "End"
            FROM Schedules s JOIN Masters m ON m.master_id=s.master_id
            WHERE s.work_date BETWEEN {from} AND {to} AND ({all}=1 OR m.user_id={actor})
            ORDER BY s.work_date,s.start_time,s.master_id
            """).ToListAsync(ct);
        return Results.Ok(rows.Select(row => new { row.Id, row.MasterId, row.Date, row.Start, row.End,
            Name = cipher.DisplayName(row.FirstName, row.LastName, "masters") }).ToList());
    }

    private static async Task<IResult> SaveShift(int? id, ShiftForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        var today = DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3)).DateTime);
        if (form.MasterId <= 0 || form.Date < today || form.Date > today.AddYears(1) || form.Start >= form.End
            || form.Start.Second != 0 || form.End.Second != 0)
            return Results.BadRequest(new { message = "Укажите мастера, будущую дату в пределах года и время окончания позже начала." });
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:schedules", ct);
        var active = await db.Database.SqlQuery<int>($"""
            SELECT COUNT(*) AS "Value" FROM Masters m JOIN Users u ON u.user_id=m.user_id
            JOIN Roles r ON r.role_id=u.role_id
            WHERE m.master_id={form.MasterId} AND m.status='ACTIVE' AND u.status='ACTIVE' AND r.role_code='MASTER'
            """).SingleAsync(ct);
        if (active == 0) return Results.BadRequest(new { message = "Выберите активного мастера." });
        int shiftId;
        if (id.HasValue)
        {
            var changed = await db.Database.ExecuteSqlInterpolatedAsync($"""
                UPDATE Schedules SET master_id={form.MasterId},work_date={form.Date},start_time={form.Start},end_time={form.End}
                WHERE schedule_id={id.Value} AND work_date>={today}
                """, ct);
            if (changed == 0) return Results.NotFound();
            shiftId = id.Value;
        }
        else
            shiftId = await db.CallAsync("""
                INSERT INTO Schedules (master_id,work_date,start_time,end_time) VALUES (@p0,@p1,@p2,@p3);
                SELECT CONVERT(int,SCOPE_IDENTITY());
                """, ct, form.MasterId, form.Date.ToDateTime(TimeOnly.MinValue), form.Start.ToTimeSpan(), form.End.ToTimeSpan());
        await AdminData.AuditAsync(db, Accounts.UserId(user), "schedules", shiftId, id.HasValue ? "UPDATED" : "CREATED", form, ct);
        await tx.CommitAsync(ct);
        return id.HasValue ? Results.NoContent() : Results.Created("/api/team/schedules", new { id = shiftId });
    }

    private static async Task<IResult> DeleteShift(int id, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        var today = DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3)).DateTime);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:schedules", ct);
        var count = await db.Database.ExecuteSqlInterpolatedAsync(
            $"DELETE FROM Schedules WHERE schedule_id={id} AND work_date>={today}", ct);
        if (count == 0) return Results.NotFound();
        await AdminData.AuditAsync(db, Accounts.UserId(user), "schedules", id, "DELETED", new { }, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> Masters(SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        var rows = await db.Database.SqlQuery<MasterRow>($"""
            SELECT m.master_id AS "Id",m.first_name AS "FirstName",m.last_name AS "LastName",m.specialization AS "Specialization"
            FROM Masters m JOIN Users u ON u.user_id=m.user_id JOIN Roles r ON r.role_id=u.role_id
            WHERE m.status='ACTIVE' AND u.status='ACTIVE' AND r.role_code='MASTER' ORDER BY m.master_id
            """).ToListAsync(ct);
        var links = await db.Database.SqlQuery<MasterService>($"""
            SELECT master_id AS "MasterId",service_id AS "ServiceId" FROM MasterServices
            """).ToListAsync(ct);
        return Results.Ok(rows.Select(row => new { row.Id, row.Specialization,
            Name = cipher.DisplayName(row.FirstName, row.LastName, "masters"),
            ServiceIds = links.Where(link => link.MasterId == row.Id).Select(link => link.ServiceId).ToList() }).ToList());
    }

    private static async Task<IResult> SaveServices(int id, ServicesForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        if (form.ServiceIds is null || form.ServiceIds.Length > 1000 || form.ServiceIds.Any(value => value <= 0)
            || form.ServiceIds.Distinct().Count() != form.ServiceIds.Length)
            return Results.BadRequest(new { message = "Укажите уникальный список услуг." });
        var json = JsonSerializer.Serialize(form.ServiceIds);
        await using var tx = await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.Serializable, ct);
        await AdminData.LockAsync(db, "beautyspace:master-services", ct);
        if (!await db.Database.SqlQuery<int>($"SELECT COUNT(*) AS \"Value\" FROM Masters WHERE master_id={id}").AnyAsync(value => value > 0, ct))
            return Results.NotFound();
        var invalid = await db.Database.SqlQuery<int>($"""
            SELECT COUNT(*) AS "Value" FROM OPENJSON({json}) j
            WHERE NOT EXISTS (SELECT 1 FROM Services s WHERE s.service_id=TRY_CONVERT(int,j.[value]))
            """).SingleAsync(ct);
        if (invalid != 0) return Results.BadRequest(new { message = "Услуга отсутствует в каталоге." });
        var used = await db.Database.SqlQuery<int>($"""
            SELECT COUNT(*) AS "Value" FROM Appointments a JOIN AppointmentServices x ON x.appointment_id=a.appointment_id
            WHERE a.master_id={id} AND a.status IN ('NEW','CONFIRMED','IN_PROGRESS')
              AND NOT EXISTS (SELECT 1 FROM OPENJSON({json}) j WHERE TRY_CONVERT(int,j.[value])=x.service_id)
            """).SingleAsync(ct);
        if (used != 0) return Results.Conflict(new { message = "На исключаемую услугу есть активные записи этого мастера." });
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            DELETE FROM MasterServices WHERE master_id={id};
            INSERT INTO MasterServices (master_id,service_id)
            SELECT {id},TRY_CONVERT(int,[value]) FROM OPENJSON({json});
            """, ct);
        await AdminData.AuditAsync(db, Accounts.UserId(user), "master_services", id, "UPDATED", form, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    public sealed record ShiftForm(int MasterId, DateOnly Date, TimeOnly Start, TimeOnly End);
    public sealed record ShiftRow(int Id, int MasterId, string FirstName, string LastName, DateOnly Date, TimeOnly Start, TimeOnly End);
    public sealed record MasterRow(int Id, string FirstName, string LastName, string Specialization);
    public sealed record MasterService(int MasterId, int ServiceId);
    public sealed record ServicesForm(int[]? ServiceIds);
    public sealed record ExpenseRow(int Id, DateOnly Date, decimal Amount, string Category, string? Description);
}
