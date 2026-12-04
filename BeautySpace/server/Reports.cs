using BeautySpace.Contracts;
using Microsoft.EntityFrameworkCore;

static class Reports
{
    public static void Map(RouteGroupBuilder api)
    {
        api.MapGet("/reports/analytics", Build).RequireAuthorization(policy => policy.RequireRole("DIRECTOR"))
            .RequirePermission("FINANCE_READ");
    }

    private static async Task<IResult> Build(DateOnly from, DateOnly to, SalonDb db, AnalyticsClient analytics, CancellationToken ct)
    {
        if (!InputRules.Period(from, to)) return Results.BadRequest(new { message = "Выберите период до 366 дней." });
        await using var tx = await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.Serializable, ct);
        var days = await db.Database.SqlQuery<FinanceDay>($"""
            SELECT [day] AS "Day",revenue AS "Revenue",expenses AS "Expenses",profit AS "Profit"
            FROM dbo.fn_finance_period({from},{to})
            """).ToListAsync(ct);
        var visits = await db.Database.SqlQuery<VisitDay>($"""
            SELECT appointment_date AS "Day",COUNT(*) AS "Total",
                   SUM(CASE WHEN status='COMPLETED' THEN 1 ELSE 0 END) AS "Completed",
                   SUM(CASE WHEN status IN ('CANCELLED','NO_SHOW') THEN 1 ELSE 0 END) AS "Cancelled"
            FROM Appointments WHERE appointment_date BETWEEN {from} AND {to} GROUP BY appointment_date
            """).ToListAsync(ct);
        var services = await db.Database.SqlQuery<ServiceMetric>($"""
            SELECT s.service_id AS "Id",s.service_name AS "Name",COUNT(*) AS "Visits",SUM(CONVERT(decimal(28,2),x.price_at_booking)) AS "Amount"
            FROM AppointmentServices x JOIN Appointments a ON a.appointment_id=x.appointment_id
            JOIN Services s ON s.service_id=x.service_id
            WHERE a.status='COMPLETED' AND a.appointment_date BETWEEN {from} AND {to}
            GROUP BY s.service_id,s.service_name
            """).ToListAsync(ct);
        var payments = await db.Database.SqlQuery<int>($"""
            SELECT COUNT(*) AS "Value" FROM Payments WHERE status='COMPLETED'
              AND CONVERT(date,SWITCHOFFSET(payment_date,'+03:00')) BETWEEN {from} AND {to}
            """).SingleAsync(ct);
        var outstanding = await db.Database.SqlQuery<decimal>($"""
            SELECT COALESCE(SUM(dbo.fn_invoice_balance(invoice_id)),0) AS "Value" FROM Invoices
            WHERE CONVERT(date,SWITCHOFFSET(issued_at,'+03:00')) BETWEEN {from} AND {to}
            """).SingleAsync(ct);
        await tx.CommitAsync(ct);
        var report = await analytics.Calculate(new(from, to, days, visits, services, payments, outstanding), ct);
        return Results.Ok(report);
    }
}
