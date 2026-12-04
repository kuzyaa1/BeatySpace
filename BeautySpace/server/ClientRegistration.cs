using System.Net.Mail;
using System.Text.Json.Serialization;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;

static class ClientRegistration
{
    public static void Map(RouteGroupBuilder auth) =>
        auth.MapPost("/register", Register).RequireRateLimiting("registration");

    private static async Task<IResult> Register(RegistrationForm form, HttpContext context, SalonDb db,
        AdminCipher cipher, IPasswordHasher<Accounts.AuthenticatedAccount> hasher, CancellationToken ct)
    {
        if (context.User.Identity?.IsAuthenticated == true)
            return Results.Json(new { message = "Для регистрации нового клиента сначала выйдите из текущего аккаунта." }, statusCode: 403);

        var login = form.Login?.Trim().ToLowerInvariant() ?? "";
        var first = form.FirstName?.Trim() ?? "";
        var last = form.LastName?.Trim() ?? "";
        var email = form.Email?.Trim() ?? "";
        var phone = form.Phone?.Trim() ?? "";
        if (login.Length is < 3 or > 100 || !login.All(c => char.IsAsciiLetterOrDigit(c) || "._-".Contains(c)))
            return Results.BadRequest(new { message = "Логин должен содержать от 3 до 100 латинских букв, цифр или символов . _ -" });
        if (form.Password is null || form.Password.Length is < 8 or > 200 || string.IsNullOrWhiteSpace(form.Password))
            return Results.BadRequest(new { message = "Пароль должен содержать от 8 до 200 символов." });
        if (form.Password != form.PasswordConfirmation)
            return Results.BadRequest(new { message = "Пароль и подтверждение не совпадают." });
        if (first.Length is < 1 or > 100 || last.Length is < 1 or > 100 || first.Any(char.IsControl) || last.Any(char.IsControl))
            return Results.BadRequest(new { message = "Укажите имя и фамилию длиной до 100 символов." });
        if (email.Length > 254 || !MailAddress.TryCreate(email, out var address) || address.Address != email)
            return Results.BadRequest(new { message = "Укажите корректный адрес электронной почты." });
        if (phone.Length > 30 || phone.Count(char.IsAsciiDigit) is < 10 or > 15
            || !phone.All(c => char.IsAsciiDigit(c) || " +()-".Contains(c))
            || phone.Count(c => c == '+') > 1 || (phone.Contains('+') && !phone.StartsWith('+')))
            return Results.BadRequest(new { message = "Телефон должен содержать от 10 до 15 цифр. Допустимы + в начале, пробелы, скобки и дефисы." });

        var account = new Accounts.AuthenticatedAccount(0, login, "CLIENT", "", 0);
        var hash = hasher.HashPassword(account, form.Password);
        await using var tx = await db.Database.BeginTransactionAsync(ct);
        await AdminData.LockAsync(db, "beautyspace:accounts", ct);
        var settings = await AdminData.SettingsAsync(db, ct);
        var protectedEmail = cipher.Seal(email, settings.EncryptionAlgorithm, "users.email");
        var protectedFirst = cipher.Seal(first, settings.EncryptionAlgorithm, "clients.first_name");
        var protectedLast = cipher.Seal(last, settings.EncryptionAlgorithm, "clients.last_name");
        var protectedPhone = cipher.Seal(phone, settings.EncryptionAlgorithm, "clients.phone");
        try
        {
            var id = await db.CallAsync("""
                INSERT INTO Users (role_id,login,password_hash,email,status)
                SELECT role_id,@p0,@p1,@p2,'ACTIVE' FROM Roles WHERE role_code='CLIENT';
                SELECT CONVERT(int,SCOPE_IDENTITY());
                """, ct, login, hash, protectedEmail);
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                INSERT INTO Clients (user_id,first_name,last_name,phone)
                VALUES ({id},{protectedFirst},{protectedLast},{protectedPhone});
                """, ct);
            await AdminData.AuditAsync(db, id, "users", id, "CLIENT_REGISTERED", new { Role = "CLIENT" }, ct);
            await tx.CommitAsync(ct);
            return Results.Created("/api/auth/login", new { login, role = "CLIENT", message = "Регистрация завершена. Войдите с вашим логином и паролем." });
        }
        catch (SqlException error) when (error.Number is 2601 or 2627)
        {
            await tx.RollbackAsync(ct);
            return Results.Conflict(new { message = "Этот логин уже занят. Выберите другой." });
        }
    }

    [JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
    public sealed record RegistrationForm(string? Login, string? Password, string? PasswordConfirmation,
        string? FirstName, string? LastName, string? Email, string? Phone);
}
