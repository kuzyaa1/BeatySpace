using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

static class Catalog
{
    public static void Map(RouteGroupBuilder api)
    {
        var catalog = api.MapGroup("/catalog").RequireAuthorization(policy => policy.RequireRole("CLIENT", "MASTER", "MANAGER"));
        catalog.MapGet("/categories", async (SalonDb db, CancellationToken ct) =>
            await db.Categories.AsNoTracking().OrderBy(x => x.Name).ToListAsync(ct));
        catalog.MapGet("/services", async (ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            await db.Services.AsNoTracking().Where(x => user.IsInRole("MANAGER") || x.Status == "ACTIVE")
                .OrderBy(x => x.Name).ToListAsync(ct));
        catalog.MapGet("/masters", async (int? serviceId, SalonDb db, AdminCipher cipher, CancellationToken ct) =>
        {
            var selectedService = serviceId.GetValueOrDefault();
            var rows = await db.Database.SqlQuery<MasterItem>($"""
                SELECT m.master_id AS "Id", m.first_name AS "FirstName", m.last_name AS "LastName",
                       m.specialization AS "Specialization"
                FROM Masters m JOIN Users u ON u.user_id=m.user_id JOIN Roles r ON r.role_id=u.role_id
                WHERE m.status = 'ACTIVE' AND u.status='ACTIVE' AND r.role_code='MASTER'
                  AND ({selectedService} = 0 OR EXISTS (
                    SELECT 1 FROM MasterServices ms WHERE ms.master_id = m.master_id AND ms.service_id = {selectedService}
                  ))
                """).ToListAsync(ct);
            return rows.Select(row => new { row.Id, Name = cipher.DisplayName(row.FirstName, row.LastName, "masters"), row.Specialization })
                .OrderBy(row => row.Name).ToList();
        });
        catalog.MapGet("/availability", async (int masterId, int serviceId, DateOnly date, SalonDb db, CancellationToken ct) =>
        {
            var now = DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3));
            var today = DateOnly.FromDateTime(now.DateTime);
            var localTime = TimeOnly.FromDateTime(now.DateTime);
            var slots = await db.Database.SqlQuery<Slot>($"""
                SELECT CONVERT(char(5), candidate.start_at, 108) AS "Time"
                FROM Schedules sh
                JOIN Masters m ON m.master_id=sh.master_id AND m.status='ACTIVE'
                JOIN MasterServices ms ON ms.master_id = sh.master_id
                JOIN Services s ON s.service_id = ms.service_id
                CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) tens(n)
                CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) ones(n)
                CROSS APPLY (VALUES (
                    DATEADD(minute, 15 * (10 * tens.n + ones.n), CAST(sh.start_time AS datetime2))
                )) candidate(start_at)
                CROSS APPLY (VALUES (DATEADD(minute, s.duration_minutes, candidate.start_at))) slot(end_at)
                WHERE sh.master_id = {masterId} AND sh.work_date = {date} AND s.service_id = {serviceId}
                  AND s.status = 'ACTIVE' AND slot.end_at <= CAST(sh.end_time AS datetime2)
                  AND (sh.work_date > {today} OR (sh.work_date = {today} AND CONVERT(time(0), candidate.start_at) > {localTime}))
                  AND NOT EXISTS (
                    SELECT 1 FROM Appointments a
                    WHERE a.master_id = sh.master_id AND a.appointment_date = sh.work_date
                      AND a.status NOT IN ('CANCELLED', 'NO_SHOW')
                      AND CAST(a.start_time AS datetime2) < slot.end_at
                      AND candidate.start_at < CAST(a.end_time AS datetime2)
                  )
                ORDER BY candidate.start_at
                """).ToListAsync(ct);
            return slots.Select(x => x.Time);
        });

        var manager = catalog.MapGroup("").RequireAuthorization(policy => policy.RequireRole("MANAGER"));
        manager.MapPost("/categories", (CategoryForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveCategory(null, form, Accounts.UserId(user), db, ct)).RequirePermission("CATALOG_WRITE");
        manager.MapPut("/categories/{id:int}", (int id, CategoryForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveCategory(id, form, Accounts.UserId(user), db, ct)).RequirePermission("CATALOG_WRITE");
        manager.MapDelete("/categories/{id:int}", DeleteCategory).RequirePermission("CATALOG_WRITE");
        manager.MapPost("/services", (ServiceForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveService(null, form, Accounts.UserId(user), db, ct)).RequirePermission("CATALOG_WRITE");
        manager.MapPut("/services/{id:int}", (int id, ServiceForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
            SaveService(id, form, Accounts.UserId(user), db, ct)).RequirePermission("CATALOG_WRITE");
        manager.MapDelete("/services/{id:int}", DeleteService).RequirePermission("CATALOG_WRITE");
    }

    private static async Task<IResult> SaveCategory(int? id, CategoryForm form, int actor, SalonDb db, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(form.Name) || form.Name.Length > 150)
            return Results.BadRequest(new { message = "Укажите название категории длиной до 150 символов." });
        var row = id.HasValue ? await db.Categories.FindAsync([id.Value], ct) : new ServiceCategory();
        if (row is null)
            return Results.NotFound();
        row.Name = form.Name.Trim();
        row.Description = form.Description?.Trim();
        if (!id.HasValue)
            db.Categories.Add(row);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.SaveChangesAsync(ct);
        await AdminData.AuditAsync(db, actor, "service_categories", row.Id, id.HasValue ? "UPDATED" : "CREATED", new { row.Name }, ct);
        await tx.CommitAsync(ct);
        return id.HasValue ? Results.Ok(row) : Results.Created($"/api/catalog/categories#{row.Id}", row);
    }

    private static async Task<IResult> DeleteCategory(int id, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var deleted = await db.Categories.Where(x => x.Id == id).ExecuteDeleteAsync(ct);
        if (deleted == 0)
            return Results.NotFound();
        await AdminData.AuditAsync(db, Accounts.UserId(user), "service_categories", id, "DELETED", new { Id = id }, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> SaveService(int? id, ServiceForm form, int actor, SalonDb db, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(form.Name) || form.Name.Length > 150 || form.CategoryId <= 0
            || form.DurationMinutes is < 1 or > 720 || form.Price is < 0 or > 9999999999.99m
            || decimal.Round(form.Price, 2) != form.Price || form.Status is not ("ACTIVE" or "INACTIVE"))
            return Results.BadRequest(new { message = "Проверьте название, категорию, цену, длительность и статус услуги." });
        var row = id.HasValue ? await db.Services.FindAsync([id.Value], ct) : new SalonService();
        if (row is null)
            return Results.NotFound();
        row.Name = form.Name.Trim();
        row.CategoryId = form.CategoryId;
        row.Description = form.Description?.Trim();
        row.Price = form.Price;
        row.DurationMinutes = form.DurationMinutes;
        row.Status = form.Status;
        if (!id.HasValue)
            db.Services.Add(row);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await db.SaveChangesAsync(ct);
        await AdminData.AuditAsync(db, actor, "services", row.Id, id.HasValue ? "UPDATED" : "CREATED",
            new { row.Name, row.Price, row.Status }, ct);
        await tx.CommitAsync(ct);
        return id.HasValue ? Results.Ok(row) : Results.Created($"/api/catalog/services#{row.Id}", row);
    }

    private static async Task<IResult> DeleteService(int id, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var deleted = await db.Services.Where(x => x.Id == id).ExecuteDeleteAsync(ct);
        if (deleted == 0)
            return Results.NotFound();
        await AdminData.AuditAsync(db, Accounts.UserId(user), "services", id, "DELETED", new { Id = id }, ct);
        await tx.CommitAsync(ct);
        return Results.NoContent();
    }

    public sealed record CategoryForm(string? Name, string? Description);
    public sealed record ServiceForm(string? Name, int CategoryId, string? Description, decimal Price, int DurationMinutes, string Status);
    public sealed record MasterItem(int Id, string FirstName, string LastName, string Specialization);
    public sealed record Slot(string Time);
}
