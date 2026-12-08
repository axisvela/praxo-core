using Microsoft.AspNetCore.SignalR;

namespace IndustrialMaintenance.Domain;

public sealed class TelemetrySimulator : BackgroundService
{
    private readonly IHubContext<TelemetryHub> _hub;
    private readonly IndustrialGateway _gateway;

    public TelemetrySimulator(IHubContext<TelemetryHub> hub, IndustrialGateway gateway)
    {
        _hub = hub;
        _gateway = gateway;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
        while (await timer.WaitForNextTickAsync(stoppingToken))
        {
            await _hub.Clients.All.SendAsync("tick", _gateway.Tick(), stoppingToken);
        }
    }
}
