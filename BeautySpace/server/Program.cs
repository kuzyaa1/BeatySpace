using Microsoft.Data.SqlClient;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.FileProviders;
using System.Security.Cryptography;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.DataProtection;

if (args is ["--healthcheck"])
{
    Environment.Exit(await ServiceHealthCheck.CheckAsync("/api/health"));
    return;
}

var builder = WebApplication.CreateBuilder(args);
var connection = builder.Configuration.GetConnectionString("BeautySpace")
    ?? throw new InvalidOperationException("Задайте ConnectionStrings__BeautySpace.");

builder.Services.AddDbContext<SalonDb>(options => options.UseSqlServer(connection));
builder.Services.AddScoped<Microsoft.AspNetCore.Identity.IPasswordHasher<Accounts.AuthenticatedAccount>,
    Microsoft.AspNetCore.Identity.PasswordHasher<Accounts.AuthenticatedAccount>>();
var protection = builder.Services.AddDataProtection();
if (builder.Configuration["DataProtection:KeyDirectory"] is { Length: > 0 } keyDirectory)
{
    Directory.CreateDirectory(keyDirectory);
    protection.SetApplicationName("BeautySpace").PersistKeysToFileSystem(new DirectoryInfo(keyDirectory));
}
builder.Services.AddSingleton<AdminCipher>();
builder.Services.AddSingleton<AdminBackups>();
builder.Services.AddHostedService<PersonalDataProtection>();
builder.Services.AddHostedService<AdminMaintenance>();
builder.Services.AddHttpClient<AnalyticsClient>(client =>
{
    client.BaseAddress = new Uri(builder.Configuration["Analytics:BaseUrl"]!);
    client.Timeout = TimeSpan.FromSeconds(5);
});
if (builder.Configuration.GetValue<bool>("Analytics:AutoStart"))
    builder.Services.AddHostedService<LocalAnalyticsProcess>();
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = 429;
    options.AddPolicy("login", context => RateLimitPartition.GetFixedWindowLimiter(
        context.Connection.RemoteIpAddress?.ToString() ?? "local",
        _ => new FixedWindowRateLimiterOptions { PermitLimit = 60, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 }));
    options.AddPolicy("registration", context => RateLimitPartition.GetFixedWindowLimiter(
        context.Connection.RemoteIpAddress?.ToString() ?? "local",
        _ => new FixedWindowRateLimiterOptions { PermitLimit = 20, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 }));
});
builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme).AddCookie(options =>
{
    options.Cookie.Name = "beautyspace.session";
    options.Cookie.HttpOnly = true;
    options.Cookie.SameSite = SameSiteMode.Strict;
    options.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
    options.ExpireTimeSpan = TimeSpan.FromHours(8);
    options.SlidingExpiration = false;
    options.Events.OnValidatePrincipal = Accounts.ValidateSession;
    options.Events.OnRedirectToLogin = context =>
    {
        context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        return Task.CompletedTask;
    };
    options.Events.OnRedirectToAccessDenied = context =>
    {
        context.Response.StatusCode = StatusCodes.Status403Forbidden;
        return Task.CompletedTask;
    };
});
builder.Services.AddAuthorization();
builder.Services.AddAntiforgery(options => options.HeaderName = "X-CSRF-TOKEN");

var app = builder.Build();
var frontend = Path.Combine(app.Environment.ContentRootPath, "wwwroot");
if (!Directory.Exists(frontend))
    frontend = Path.GetFullPath(Path.Combine(app.Environment.ContentRootPath, "..", "web", "dist"));
if (Directory.Exists(frontend))
{
    var files = new PhysicalFileProvider(frontend);
    app.UseDefaultFiles(new DefaultFilesOptions { FileProvider = files });
    app.UseStaticFiles(new StaticFileOptions { FileProvider = files });
    app.Lifetime.ApplicationStopped.Register(files.Dispose);
}
app.Use(async (context, next) =>
{
    context.Response.Headers["X-Content-Type-Options"] = "nosniff";
    context.Response.Headers["X-Frame-Options"] = "DENY";
    context.Response.Headers["Referrer-Policy"] = "same-origin";
    if (context.Request.Path.StartsWithSegments("/api")) context.Response.Headers.CacheControl = "no-store";
    try
    {
        await next(context);
    }
    catch (Exception exception) when (DatabaseError(exception) is 1205 or 2601 or 2627 or 547 or 51000 or 51001 or 51002)
    {
        var detail = DatabaseError(exception) switch
        {
            51001 => "Это время уже занято.",
            51002 or 1205 => "Другая операция выполняется одновременно. Повторите запрос.",
            2601 or 2627 => "Такая запись уже существует.",
            547 => "Связанная запись отсутствует либо уже используется.",
            _ => "Операция нарушает правила записи, выставления счёта или оплаты."
        };
        await Results.Conflict(new { message = detail }).ExecuteAsync(context);
    }
    catch (AdminOperationException exception)
    {
        await Results.Conflict(new { message = exception.Message }).ExecuteAsync(context);
    }
    catch (CryptographicException exception)
    {
        app.Logger.LogError(exception, "BeautySpace could not open a protected field");
        await Results.Problem(statusCode: 503, detail: "Ключ защиты данных недоступен. Проверьте ключи приложения.").ExecuteAsync(context);
    }
    catch (Exception exception) when (exception is HttpRequestException or TaskCanceledException && !context.RequestAborted.IsCancellationRequested)
    {
        app.Logger.LogWarning(exception, "Сервис аналитики временно недоступен");
        await Results.Json(new { message = "Сервис аналитики временно недоступен. Записи и оплата продолжают работать. Повторите отчёт позже." }, statusCode: 503).ExecuteAsync(context);
    }
    catch (Exception exception) when (exception is SqlException || exception.InnerException is SqlException)
    {
        app.Logger.LogError(exception, "Ошибка доступа к базе данных");
        await Results.Json(new { message = "База данных временно недоступна. Повторите действие позже." }, statusCode: 503).ExecuteAsync(context);
    }
});
app.UseAuthentication();
app.UseAuthorization();
app.UseRateLimiter();
app.Use(async (context, next) =>
{
    if (context.Request.Path.StartsWithSegments("/api")
        && context.Request.Method is "POST" or "PUT" or "PATCH" or "DELETE")
    {
        try
        {
            await context.RequestServices.GetRequiredService<IAntiforgery>().ValidateRequestAsync(context);
        }
        catch (AntiforgeryValidationException)
        {
            await Results.BadRequest(new { message = "Обновите страницу и повторите действие." }).ExecuteAsync(context);
            return;
        }
    }
    await next(context);
});

var api = app.MapGroup("/api");
api.MapGet("/health", async (SalonDb db) => await db.Database.CanConnectAsync()
    ? Results.Ok(new { status = "ok" })
    : Results.StatusCode(503));
Accounts.Map(api);
AdminPanel.Map(api);
Catalog.Map(api);
Operations.Map(api);
Reports.Map(api);
Team.Map(api);
app.Run();

static int? DatabaseError(Exception error) => (error as SqlException ?? error.InnerException as SqlException)?.Number;
