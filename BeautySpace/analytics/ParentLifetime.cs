using System.Diagnostics;

// The optional local launcher ties its child process to the launching API instance.
// Standalone deployments leave these two settings unset.
sealed class ParentLifetime(IConfiguration configuration, IHostApplicationLifetime lifetime) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        var id = configuration.GetValue<int?>("Analytics:ParentProcessId");
        var started = configuration.GetValue<long?>("Analytics:ParentStartedTicks");
        if (!id.HasValue || !started.HasValue) return;
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
        while (await timer.WaitForNextTickAsync(ct))
        {
            try
            {
                using var parent = Process.GetProcessById(id.Value);
                if (!parent.HasExited && parent.StartTime.ToUniversalTime().Ticks == started.Value) continue;
            }
            catch (ArgumentException) { }
            lifetime.StopApplication();
            return;
        }
    }
}
