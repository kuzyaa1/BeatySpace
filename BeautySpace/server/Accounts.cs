using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

static class Accounts
{
    public static void Map(RouteGroupBuilder api)
    {
        var auth = api.MapGroup("/auth");
        ClientRegistration.Map(auth);
        auth.MapGet("/csrf", (HttpContext context, IAntiforgery antiforgery) =>
            Results.Ok(new { token = antiforgery.GetAndStoreTokens(context).RequestToken }));
        auth.MapPost("/login", Login).RequireRateLimiting("login");
        auth.MapGet("/me", async (ClaimsPrincipal user, SalonDb db, CancellationToken ct) =>
        {
            var role = user.FindFirstValue(ClaimTypes.Role);
            var permissions = await AdminData.PermissionsAsync(db, role, ct);
            return Results.Ok(new { login = user.Identity!.Name, role, permissions, archiveRead = permissions.Contains("ARCHIVE_READ") });
        }).RequireAuthorization();
        auth.MapPost("/logout", async (HttpContext context, SalonDb db, CancellationToken ct) =>
        {
            await AdminData.AuditAsync(db, UserId(context.User), "users", UserId(context.User), "LOGOUT", new { }, ct);
            await context.SignOutAsync();
            return Results.NoContent();
        }).RequireAuthorization();

    }

    public static int UserId(ClaimsPrincipal user) => int.Parse(user.FindFirstValue(ClaimTypes.NameIdentifier)!);

    public static async Task ValidateSession(CookieValidatePrincipalContext context)
    {
        if (!int.TryParse(context.Principal?.FindFirstValue(ClaimTypes.NameIdentifier), out var id))
        {
            context.RejectPrincipal();
            return;
        }
        var db = context.HttpContext.RequestServices.GetRequiredService<SalonDb>();
        var account = await db.Database.SqlQuery<AuthenticatedAccount>($"""
            SELECT u.user_id AS "Id", u.login AS "Login", r.role_code AS "Role",
                   u.password_hash AS "PasswordHash", u.session_version AS "SessionVersion"
            FROM Users u JOIN Roles r ON r.role_id = u.role_id
            WHERE u.user_id = {id} AND u.status = 'ACTIVE'
            """).SingleOrDefaultAsync(context.HttpContext.RequestAborted);
        if (account is null || SessionStamp(account) != context.Principal?.FindFirstValue("account_stamp"))
        {
            context.RejectPrincipal();
            await context.HttpContext.SignOutAsync();
        }
    }

    private static string SessionStamp(AuthenticatedAccount account) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes($"{account.Role}|{account.SessionVersion}|{account.PasswordHash}")));

    private static async Task<IResult> Login(LoginForm form, HttpContext context, SalonDb db,
        IPasswordHasher<AuthenticatedAccount> passwordHasher, CancellationToken ct)
    {
        var login = form.Login?.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(login) || string.IsNullOrEmpty(form.Password)
            || login.Length > 100 || form.Password.Length > 200)
            return Results.BadRequest(new { message = "Укажите корректный логин и пароль." });

        var account = await db.Database.SqlQuery<AuthenticatedAccount>($"""
            SELECT u.user_id AS "Id", u.login AS "Login", r.role_code AS "Role",
                   u.password_hash AS "PasswordHash", u.session_version AS "SessionVersion"
            FROM Users u JOIN Roles r ON r.role_id = u.role_id
            WHERE u.login = {login} AND u.status = 'ACTIVE'
            """).SingleOrDefaultAsync(ct);
        if (account is null || passwordHasher.VerifyHashedPassword(account, account.PasswordHash, form.Password)
            == PasswordVerificationResult.Failed)
        {
            await AdminData.AuditAsync(db, null, "users", 0, "LOGIN_FAILED", new { Login = login }, ct);
            return Results.Json(new { message = "Неверный логин или пароль." }, statusCode: 401);
        }

        var claims = new[]
        {
            new Claim(ClaimTypes.NameIdentifier, account.Id.ToString()),
            new Claim(ClaimTypes.Name, account.Login),
            new Claim(ClaimTypes.Role, account.Role),
            new Claim("account_stamp", SessionStamp(account))
        };
        await AdminData.AuditAsync(db, account.Id, "users", account.Id, "LOGIN", new { account.Role }, ct);
        await context.SignInAsync(new ClaimsPrincipal(new ClaimsIdentity(claims, CookieAuthenticationDefaults.AuthenticationScheme)));
        var permissions = await AdminData.PermissionsAsync(db, account.Role, ct);
        return Results.Ok(new { account.Login, account.Role, permissions, archiveRead = permissions.Contains("ARCHIVE_READ") });
    }

    public sealed record LoginForm(string? Login, string? Password);
    public sealed record AuthenticatedAccount(int Id, string Login, string Role, string PasswordHash, int SessionVersion);
}
