using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

static class Operations
{
    public static void Map(RouteGroupBuilder api)
    {
        var booking = api.MapGroup("/appointments").RequireAuthorization(policy => policy.RequireRole("CLIENT", "MASTER", "MANAGER"));
        booking.MapGet("", ListAppointments).RequirePermission("BOOKING_READ");
        booking.MapPost("", CreateAppointment).RequireAuthorization(policy => policy.RequireRole("CLIENT", "MANAGER"))
            .RequirePermission("BOOKING_CREATE");
        booking.MapPatch("/{id:int}/status", ChangeStatus).RequirePermission("BOOKING_STATUS");

        api.MapGet("/invoices", ListInvoices).RequireAuthorization(policy => policy.RequireRole("CLIENT", "MANAGER"))
            .RequirePermission("INVOICE_READ");
        var manager = api.MapGroup("").RequireAuthorization(policy => policy.RequireRole("MANAGER"));
        manager.MapGet("/clients", async (SalonDb db, AdminCipher cipher, CancellationToken ct) =>
        {
            var rows = await db.Database.SqlQuery<ClientOption>($"""
                SELECT c.client_id AS "Id", c.first_name AS "FirstName", c.last_name AS "LastName"
                FROM Clients c JOIN Users u ON u.user_id=c.user_id JOIN Roles r ON r.role_id=u.role_id
                WHERE u.status='ACTIVE' AND r.role_code='CLIENT'
                """).ToListAsync(ct);
            return rows.Select(row => new { row.Id, Name = cipher.DisplayName(row.FirstName, row.LastName, "clients") })
                .OrderBy(row => row.Name).ToList();
        }).RequirePermission("BOOKING_CREATE");
        manager.MapPost("/invoices", IssueInvoice).RequirePermission("INVOICE_WRITE");
        manager.MapPost("/payments", RegisterPayment).RequirePermission("PAYMENT_WRITE");
        manager.MapPost("/expenses", RecordExpense).RequirePermission("EXPENSE_WRITE");

        api.MapGet("/reports/finance", Finance).RequireAuthorization(policy => policy.RequireRole("DIRECTOR"))
            .RequirePermission("FINANCE_READ");
    }

    private static async Task<IResult> ListAppointments(ClaimsPrincipal user, SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        var accountId = Accounts.UserId(user);
        var isManager = user.IsInRole("MANAGER");
        var isClient = user.IsInRole("CLIENT");
        var isMaster = user.IsInRole("MASTER");
        var rows = await db.Database.SqlQuery<AppointmentItem>($"""
            SELECT a.appointment_id AS "Id", c.first_name AS "ClientFirst", c.last_name AS "ClientLast",
                   m.first_name AS "MasterFirst", m.last_name AS "MasterLast",
                   a.appointment_date AS "Date", a.start_time AS "StartTime", a.end_time AS "EndTime",
                   a.status AS "Status", a.service_names AS "ServiceNames", a.total_price AS "TotalPrice"
            FROM dbo.v_appointment_details a
            JOIN Clients c ON c.client_id = a.client_id
            JOIN Masters m ON m.master_id = a.master_id
            WHERE ({isManager} = 1 OR ({isClient} = 1 AND c.user_id = {accountId})
                OR ({isMaster} = 1 AND m.user_id = {accountId}))
              AND NOT EXISTS (SELECT 1 FROM admin.ArchivedAppointments x
                WHERE x.appointment_id=a.appointment_id AND x.reopened_at IS NULL)
            ORDER BY a.appointment_date DESC, a.start_time DESC
            """).ToListAsync(ct);
        return Results.Ok(rows.Select(row => new
        {
            row.Id, row.Date, row.StartTime, row.EndTime, row.Status, row.ServiceNames, row.TotalPrice,
            ClientName = cipher.DisplayName(row.ClientFirst, row.ClientLast, "clients"),
            MasterName = cipher.DisplayName(row.MasterFirst, row.MasterLast, "masters")
        }).ToList());
    }

    private static async Task<IResult> CreateAppointment(
        BookingForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        var now = DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(3));
        if (form.MasterId <= 0 || form.ServiceIds is not { Length: > 0 and <= 10 }
            || form.ServiceIds.Any(id => id <= 0) || form.Date.ToDateTime(form.StartTime) <= now.DateTime)
            return Results.BadRequest(new { message = "Укажите мастера, услуги и время в будущем." });
        var accountId = Accounts.UserId(user);
        var clientId = user.IsInRole("CLIENT")
            ? await db.Database.SqlQuery<int>($"SELECT client_id AS \"Value\" FROM Clients WHERE user_id = {accountId}").SingleOrDefaultAsync(ct)
            : form.ClientId.GetValueOrDefault();
        if (clientId <= 0)
            return Results.BadRequest(new { message = "Укажите клиента." });
        var activeClient = await db.Database.SqlQuery<int>($"""
            SELECT COUNT(*) AS "Value" FROM Clients c JOIN Users u ON u.user_id=c.user_id
            JOIN Roles r ON r.role_id=u.role_id
            WHERE c.client_id={clientId} AND u.status='ACTIVE' AND r.role_code='CLIENT'
            """).SingleAsync(ct);
        if (activeClient == 0)
            return Results.BadRequest(new { message = "Выберите активного клиента." });
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var id = await db.CallAsync(
            "DECLARE @id int; EXEC dbo.create_appointment @p0, @p1, @p2, @p3, @p4, @id OUTPUT; SELECT @id;", ct,
            clientId, form.MasterId, form.Date.ToDateTime(TimeOnly.MinValue), form.StartTime.ToTimeSpan(),
            JsonSerializer.Serialize(form.ServiceIds));
        await AdminData.AuditAsync(db, accountId, "appointments", id, "BOOKING_CREATED", new { ClientId = clientId }, ct);
        await tx.CommitAsync(ct);
        return Results.Created("/api/appointments", new { id });
    }

    private static async Task<IResult> ChangeStatus(int id, StatusForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        var isClient = user.IsInRole("CLIENT") && form.Status is "CONFIRMED" or "CANCELLED";
        var isMaster = user.IsInRole("MASTER") && form.Status is "IN_PROGRESS" or "COMPLETED";
        var isManager = user.IsInRole("MANAGER") && form.Status is "CONFIRMED" or "CANCELLED" or "NO_SHOW";
        if (!isClient && !isMaster && !isManager)
            return Results.Forbid();
        var userId = Accounts.UserId(user);
        await using var transaction = await db.Database.BeginTransactionAsync(ct);
        var changed = await db.Database.ExecuteSqlInterpolatedAsync($"""
            UPDATE a SET status = {form.Status}
            FROM Appointments a
            WHERE a.appointment_id = {id} AND a.status <> {form.Status} AND (
                {isManager} = 1
                OR ({isClient} = 1 AND EXISTS (SELECT 1 FROM Clients c WHERE c.client_id = a.client_id AND c.user_id = {userId}))
                OR ({isMaster} = 1 AND EXISTS (SELECT 1 FROM Masters m WHERE m.master_id = a.master_id AND m.user_id = {userId}))
            )
            """, ct);
        if (changed == 0)
            return Results.NotFound();
        var payload = JsonSerializer.Serialize(new { status = form.Status });
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type, new_value)
            VALUES ({userId}, N'appointments', {id}, 'STATUS_CHANGED', {payload})
            """, ct);
        await transaction.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> ListInvoices(ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        var accountId = Accounts.UserId(user);
        var isManager = user.IsInRole("MANAGER");
        var rows = await db.Database.SqlQuery<InvoiceItem>($"""
            SELECT v.invoice_id AS "Id", v.invoice_number AS "Number", v.issued_at AS "IssuedAt",
                   v.appointment_id AS "AppointmentId", dbo.fn_booking_total(v.appointment_id) AS "Total", v.paid_amount AS "Paid", dbo.fn_invoice_balance(v.invoice_id) AS "Balance"
            FROM dbo.v_invoice_totals v JOIN Clients c ON c.client_id = v.client_id
            WHERE {isManager} = 1 OR c.user_id = {accountId}
            ORDER BY v.issued_at DESC
            """).ToListAsync(ct);
        return Results.Ok(rows);
    }

    private static async Task<IResult> IssueInvoice(InvoiceForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        if (form.AppointmentId <= 0)
            return Results.BadRequest(new { message = "Выберите завершённую запись." });
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var id = await db.CallAsync(
            "DECLARE @id int; EXEC dbo.issue_invoice @p0, @id OUTPUT; SELECT @id;", ct, form.AppointmentId);
        await AdminData.AuditAsync(db, Accounts.UserId(user), "invoices", id, "INVOICE_CREATED", new { form.AppointmentId }, ct);
        await tx.CommitAsync(ct);
        return Results.Created("/api/invoices", new { id });
    }

    private static async Task<IResult> RegisterPayment(PaymentForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        if (form.InvoiceId <= 0 || !InputRules.Money(form.Amount) || form.Method is not ("CASH" or "CARD" or "TRANSFER"))
            return Results.BadRequest(new { message = "Проверьте счёт, сумму и способ оплаты." });
        var accountId = Accounts.UserId(user);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"EXEC dbo.register_payment {form.InvoiceId}, {form.Amount}, {form.Method}, {accountId}", ct);
        return Results.NoContent();
    }

    private static async Task<IResult> RecordExpense(ExpenseForm form, ClaimsPrincipal user, SalonDb db, CancellationToken ct)
    {
        if (form.Date == default || !InputRules.Money(form.Amount)
            || string.IsNullOrWhiteSpace(form.Category) || form.Category.Trim().Length > 150 || form.Description?.Length > 2000)
            return Results.BadRequest(new { message = "Укажите дату, категорию и положительную сумму расхода." });
        var accountId = Accounts.UserId(user);
        await using var transaction = await db.Database.BeginTransactionAsync(ct);
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO Expenses (recorded_by_user_id, expense_date, amount, category, description)
            VALUES ({accountId}, {form.Date}, {form.Amount}, {form.Category.Trim()}, {form.Description?.Trim()});
            INSERT INTO AuditLogs (user_id, entity_name, entity_id, action_type)
            VALUES ({accountId}, N'expenses', CONVERT(int, SCOPE_IDENTITY()), 'CREATED');
            """, ct);
        await transaction.CommitAsync(ct);
        return Results.NoContent();
    }

    private static async Task<IResult> Finance(DateOnly from, DateOnly to, SalonDb db, CancellationToken ct)
    {
        if (!InputRules.Period(from, to))
            return Results.BadRequest(new { message = "Дата начала должна предшествовать дате окончания." });
        var days = await db.Database.SqlQuery<FinanceDay>($"""
            SELECT day AS "Day", revenue AS "Revenue", expenses AS "Expenses", profit AS "Profit"
            FROM dbo.fn_finance_period({from},{to}) ORDER BY day
            """).ToListAsync(ct);
        return Results.Ok(new { days, revenue = days.Sum(d => d.Revenue), expenses = days.Sum(d => d.Expenses), profit = days.Sum(d => d.Profit) });
    }

    public sealed record BookingForm(int? ClientId, int MasterId, DateOnly Date, TimeOnly StartTime, int[]? ServiceIds);
    public sealed record StatusForm(string Status);
    public sealed record InvoiceForm(int AppointmentId);
    public sealed record PaymentForm(int InvoiceId, decimal Amount, string Method);
    public sealed record ExpenseForm(DateOnly Date, decimal Amount, string? Category, string? Description);
    public sealed record ClientOption(int Id, string FirstName, string LastName);
    public sealed record AppointmentItem(int Id, string ClientFirst, string ClientLast, string MasterFirst, string MasterLast, DateOnly Date, TimeOnly StartTime,
        TimeOnly EndTime, string Status, string ServiceNames, decimal TotalPrice);
    public sealed record InvoiceItem(int Id, string Number, DateTimeOffset IssuedAt, int AppointmentId, decimal Total, decimal Paid, decimal Balance);
    public sealed record FinanceDay(DateOnly Day, decimal Revenue, decimal Expenses, decimal Profit);
}
