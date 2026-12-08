using IndustrialMaintenance.Components;
using IndustrialMaintenance.Domain;

if (args.Contains("--test"))
{
    await SelfTest.RunAsync();
    return;
}

var app = IndustrialApp.Create(args);
await app.RunAsync();

public partial class Program
{
}

public static class IndustrialApp
{
    public static WebApplication Create(
        string[] args,
        string? dataDir = null,
        string? url = null,
        bool quiet = false)
    {
        var builder = WebApplication.CreateBuilder(args);
        if (quiet)
        {
            builder.Logging.ClearProviders();
        }
        if (url is not null)
        {
            builder.WebHost.UseUrls(url);
        }
        dataDir ??= Environment.GetEnvironmentVariable("INDUSTRIAL_DATA_DIR")
            ?? Path.Combine(builder.Environment.ContentRootPath, "data");
        builder.Services.AddSingleton<IndustrialGateway>();
        builder.Services.AddSingleton(new MaintenanceStore(dataDir));
        builder.Services.AddSingleton<IdentityDirectory>();
        builder.Services.AddSingleton<MaintenanceService>();
        builder.Services.AddSignalR();
        builder.Services.AddHostedService<TelemetrySimulator>();
        builder.Services.AddRazorComponents().AddInteractiveServerComponents();
        var app = builder.Build();
        app.UseStaticFiles();
        app.UseAntiforgery();
        app.MapGet("/api/health", () => Results.Json(new { ok = true }));
        app.MapGet("/api/equipment", (
            HttpContext http,
            IndustrialGateway gateway,
            IdentityDirectory identities,
            string? id) =>
        {
            if (!identities.TryResolve(http, out var identity, out var failure))
            {
                return failure;
            }
            try
            {
                return Results.Json(id is null
                    ? gateway.List(identity.Tenant)
                    : gateway.Read(identity.Tenant, id));
            }
            catch (Exception error)
            {
                return Error(error);
            }
        });
        app.MapGet("/api/drafts", async (
            HttpContext http,
            MaintenanceService service,
            IdentityDirectory identities) =>
        {
            if (!identities.TryResolve(http, out var identity, out var failure))
            {
                return failure;
            }
            return Results.Json(await service.ListDraftsAsync(identity.Tenant));
        });
        app.MapPost("/api/maintenance", async (
            HttpContext http,
            MaintenanceRequest body,
            MaintenanceService service,
            IdentityDirectory identities) =>
        {
            if (!identities.TryResolve(http, out var identity, out var failure))
            {
                return failure;
            }
            try
            {
                var key = http.Request.Headers["Idempotency-Key"].FirstOrDefault();
                return Results.Json(await service.RunAsync(
                    identity, body.EquipmentId, body.Prompt, key));
            }
            catch (Exception error)
            {
                return Error(error);
            }
        });
        app.MapPost("/api/review", async (
            HttpContext http,
            ReviewRequest body,
            MaintenanceService service,
            IdentityDirectory identities) =>
        {
            if (!identities.TryResolve(http, out var identity, out var failure))
            {
                return failure;
            }
            try
            {
                var key = http.Request.Headers["Idempotency-Key"].FirstOrDefault();
                return Results.Json(await service.ReviewAsync(
                    identity, body.DraftId, body.Decision, body.Note, key));
            }
            catch (Exception error)
            {
                return Error(error);
            }
        });
        app.MapHub<TelemetryHub>("/hubs/telemetry");
        app.MapRazorComponents<App>().AddInteractiveServerRenderMode();
        return app;
    }

    private static IResult Error(Exception error) => error switch
    {
        AppException failure => Results.Json(
            new { error = failure.Code, message = failure.Message },
            statusCode: failure.Status),
        _ => Results.Json(
            new { error = "INTERNAL", message = "request failed" },
            statusCode: StatusCodes.Status500InternalServerError),
    };
}
