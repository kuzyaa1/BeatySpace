using System.Security.Cryptography;
using System.Text;
using BeautySpace.Analytics;
using BeautySpace.Contracts;

if (args is ["--healthcheck"])
{
    Environment.Exit(await ServiceHealthCheck.CheckAsync());
    return;
}

var builder = WebApplication.CreateBuilder(args);
var key = builder.Configuration["Analytics:ApiKey"]
    ?? throw new InvalidOperationException("Задайте Analytics__ApiKey для внутреннего API.");
builder.WebHost.ConfigureKestrel(options => options.Limits.MaxRequestBodySize = 2_000_000);
builder.Services.AddHostedService<ParentLifetime>();
var app = builder.Build();
app.MapGet("/health", () => Results.Ok(new { service = "beautyspace-analytics", status = "ok" }));
app.Use(async (context, next) =>
{
    if (context.Request.Path.StartsWithSegments("/internal") &&
        !CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.UTF8.GetBytes(key)),
            SHA256.HashData(Encoding.UTF8.GetBytes(context.Request.Headers["X-Service-Key"].ToString()))))
    {
        context.Response.StatusCode = 401;
        return;
    }
    await next(context);
});
app.MapPost("/internal/reports", (AnalyticsSnapshot data) =>
{
    if (data.From > data.To || data.To.DayNumber - data.From.DayNumber > 366 || data.Days is null
        || data.Visits is null || data.Services is null || data.Payments < 0
        || data.Days.Count > 367 || data.Visits.Count > 367 || data.Services.Count > 10000
        || data.Days.Select(day => day.Day).Distinct().Count() != data.Days.Count
        || data.Days.Any(day => day.Day < data.From || day.Day > data.To))
        return Results.BadRequest();
    return Results.Ok(ReportCalculator.Calculate(data));
});
app.Run();
