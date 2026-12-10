using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;

// Existing unprotected records are migrated before the website accepts requests.
sealed class PersonalDataProtection(IServiceScopeFactory scopes, ILogger<PersonalDataProtection> logger) : IHostedService
{
    public async Task StartAsync(CancellationToken ct)
    {
        await using var scope = scopes.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<SalonDb>();
        var ready = false;
        for (var attempt = 0; attempt < 30; attempt++)
        {
            if (await db.Database.CanConnectAsync(ct)) { ready = true; break; }
            await Task.Delay(TimeSpan.FromSeconds(1), ct);
        }
        if (!ready) throw new InvalidOperationException("Database unavailable during automatic data protection.");
        var cipher = scope.ServiceProvider.GetRequiredService<AdminCipher>();
        var count = await ProtectExistingAsync(db, cipher, ct);
        logger.LogInformation("Automatic personal data protection completed: {Count} fields", count);
    }

    public Task StopAsync(CancellationToken ct) => Task.CompletedTask;

    public const string ProtectedFieldsSql = """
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

    public static async Task<int> ProtectExistingAsync(SalonDb db, AdminCipher cipher, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:accounts", ct);
        var rows = await db.Database.SqlQueryRaw<ContactRow>($"SELECT * FROM ({ProtectedFieldsSql}) c WHERE c.[Value] NOT LIKE N'enc:v1:AES-256-GCM:%'").ToListAsync(ct);
        foreach (var row in rows)
        {
            var value = cipher.Seal(cipher.Open(row.Value, row.Field), row.Field);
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
        await db.Database.ExecuteSqlRawAsync("UPDATE admin.Settings SET encryption_algorithm='AES-256-GCM' WHERE setting_id=1", ct);
        if (rows.Count > 0)
            await AdminData.AuditAsync(db, null, "admin.security", 0, "CONTACTS_PROTECTED",
                new { Count = rows.Count, Algorithm = AdminCipher.DefaultAlgorithm }, ct);
        await tx.CommitAsync(ct);
        return rows.Count;
    }

    public sealed record ContactRow(int Id, string Value, string Field);
}
