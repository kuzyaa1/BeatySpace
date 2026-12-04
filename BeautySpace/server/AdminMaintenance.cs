sealed class AdminMaintenance(IServiceScopeFactory scopes, ILogger<AdminMaintenance> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMinutes(1));
        var nextArchive = DateTimeOffset.MinValue;
        do
        {
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<SalonDb>();
                var settings = await AdminData.SettingsAsync(db, stoppingToken);
                if (settings.BackupEnabled)
                {
                    var backups = scope.ServiceProvider.GetRequiredService<AdminBackups>();
                    await backups.RunSchedule(db, settings, stoppingToken);
                }
                if (settings.ArchiveEnabled && DateTimeOffset.UtcNow >= nextArchive)
                {
                    var cipher = scope.ServiceProvider.GetRequiredService<AdminCipher>();
                    await AdminArchive.RunAsync(db, cipher, null, stoppingToken);
                    nextArchive = DateTimeOffset.UtcNow.AddMinutes(15);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception error)
            {
                logger.LogError(error, "BeautySpace maintenance failed");
            }
        } while (await timer.WaitForNextTickAsync(stoppingToken));
    }
}
