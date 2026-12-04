using System.Diagnostics;
using System.Net.Http.Json;
using BeautySpace.Contracts;

sealed class AnalyticsClient(HttpClient http, IConfiguration configuration)
{
    public async Task<AnalyticsReport> Calculate(AnalyticsSnapshot data, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, "internal/reports");
        request.Headers.Add("X-Service-Key", configuration["Analytics:ApiKey"]);
        request.Content = JsonContent.Create(data);
        using var response = await http.SendAsync(request, ct);
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadFromJsonAsync<AnalyticsReport>(ct)
            ?? throw new HttpRequestException("Пустой ответ сервиса аналитики.");
    }
}

sealed class LocalAnalyticsProcess(IConfiguration configuration, IWebHostEnvironment environment,
    ILogger<LocalAnalyticsProcess> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        var root = Path.GetFullPath(Path.Combine(environment.ContentRootPath, ".."));
        var build = new DirectoryInfo(AppContext.BaseDirectory).Parent!.Name;
        var dll = Path.Combine(root, "analytics", "bin", build, "net9.0", "BeautySpace.Analytics.dll");
        if (!File.Exists(dll))
        {
            logger.LogError("Соберите проект BeautySpace.Analytics перед запуском ядра.");
            return;
        }
        using var check = new HttpClient { BaseAddress = new Uri(configuration["Analytics:BaseUrl"]!), Timeout = TimeSpan.FromSeconds(2) };
        try
        {
            using var response = await check.GetAsync("health", ct);
            if (response.IsSuccessStatusCode)
            {
                logger.LogInformation("Используется уже запущенный сервис аналитики.");
                return;
            }
        }
        catch (Exception error) when (error is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested) { }
        while (!ct.IsCancellationRequested)
        {
            var started = false;
            using var process = new Process();
            process.StartInfo = new ProcessStartInfo("dotnet")
            {
                WorkingDirectory = Path.Combine(root, "analytics"), UseShellExecute = false,
                CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true
            };
            process.StartInfo.ArgumentList.Add(dll);
            process.StartInfo.Environment["ASPNETCORE_URLS"] = configuration["Analytics:BaseUrl"];
            process.StartInfo.Environment["Analytics__ApiKey"] = configuration["Analytics:ApiKey"];
            process.StartInfo.Environment["Analytics__ParentProcessId"] = Environment.ProcessId.ToString();
            process.StartInfo.Environment["Analytics__ParentStartedTicks"] = Process.GetCurrentProcess().StartTime.ToUniversalTime().Ticks.ToString();
            process.OutputDataReceived += (_, data) => { if (data.Data is not null) logger.LogDebug("Analytics {Message}", data.Data); };
            process.ErrorDataReceived += (_, data) => { if (data.Data is not null) logger.LogWarning("Analytics {Message}", data.Data); };
            try
            {
                started = process.Start();
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();
                await process.WaitForExitAsync(ct);
                logger.LogWarning("Сервис аналитики остановлен, выполняется перезапуск.");
            }
            catch (Exception error) when (!ct.IsCancellationRequested)
            {
                logger.LogError(error, "Не удалось запустить сервис аналитики, запуск будет повторён.");
            }
            finally
            {
                if (started && !process.HasExited) process.Kill(entireProcessTree: true);
            }
            await Task.Delay(TimeSpan.FromSeconds(3), ct);
        }
    }
}
