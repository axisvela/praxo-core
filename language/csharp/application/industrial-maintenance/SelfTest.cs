using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using IndustrialMaintenance.Domain;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.Logging;
using Praxo.Core;

public static class SelfTest
{
    private static int _passed;

    public static async Task RunAsync()
    {
        var dataDir = Path.Combine(
            Path.GetTempPath(), $"praxo-industrial-{Guid.NewGuid():N}");
        Directory.CreateDirectory(dataDir);
        var app = IndustrialApp.Create(
            Array.Empty<string>(), dataDir, "http://127.0.0.1:0", quiet: true);
        await app.StartAsync();
        var address = app.Urls.First();
        using var http = new HttpClient { BaseAddress = new Uri(address) };
        try
        {
            await CheckHealth(http);
            await CheckDashboard(http);
            await CheckAuthentication(http);
            var draftId = await CheckDraftAndReview(http);
            await CheckTenantIsolation(http);
            await CheckIdempotency(http, draftId);
            await CheckSelfReview(http);
            await CheckSignalR(http);
            await CheckForbiddenTool();
            await CheckLoopbackProvider();
        }
        finally
        {
            await app.StopAsync();
        }

        await CheckPersistence(dataDir);
        Directory.Delete(dataDir, recursive: true);
        Console.WriteLine($"industrial maintenance self-tests passed ({_passed})");
    }

    private static async Task CheckHealth(HttpClient http)
    {
        using var response = await http.GetAsync("/api/health");
        Check(response.StatusCode == HttpStatusCode.OK, "health");
    }

    private static async Task CheckDashboard(HttpClient http)
    {
        var html = await http.GetStringAsync("/");
        Check(html.Contains("Industrial maintenance", StringComparison.Ordinal), "dashboard");
    }

    private static async Task CheckAuthentication(HttpClient http)
    {
        using var response = await http.GetAsync("/api/equipment");
        Check(response.StatusCode == HttpStatusCode.Unauthorized, "missing token");
    }

    private static async Task<string> CheckDraftAndReview(HttpClient http)
    {
        using var created = await Post(
            http, "/api/maintenance", "demo-analyst", null,
            new MaintenanceRequest("press-100", "Review press-100"));
        Check(created.StatusCode == HttpStatusCode.OK, "maintenance create");
        using var createdJson = JsonDocument.Parse(await created.Content.ReadAsStringAsync());
        var draftId = createdJson.RootElement.GetProperty("draft").GetProperty("id").GetString()
            ?? throw new Exception("draft id missing");
        Check(createdJson.RootElement.GetProperty("draft").GetProperty("status").GetString() == "pending",
            "draft pending");
        Check(createdJson.RootElement.GetProperty("effects")
            .GetProperty("maintenanceCommands").GetInt32() == 0, "no maintenance command");
        Check(createdJson.RootElement.GetProperty("trace").GetArrayLength() > 0, "trace");

        using var reviewed = await Post(
            http, "/api/review", "demo-reviewer", null,
            new ReviewRequest(draftId, "approve", "self-test"));
        Check(reviewed.StatusCode == HttpStatusCode.OK, "review");
        using var reviewedJson = JsonDocument.Parse(await reviewed.Content.ReadAsStringAsync());
        Check(reviewedJson.RootElement.GetProperty("draft").GetProperty("status").GetString() == "approved",
            "draft approved");
        _passed += 1;
        return draftId;
    }

    private static async Task CheckTenantIsolation(HttpClient http)
    {
        using var response = await Post(
            http, "/api/maintenance", "demo-analyst", null,
            new MaintenanceRequest("oven-900", "Review oven-900"));
        Check(response.StatusCode == HttpStatusCode.Forbidden, "tenant isolation");
        using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Check(body.RootElement.GetProperty("error").GetString() == "TENANT_MISMATCH",
            "tenant mismatch code");
    }

    private static async Task CheckIdempotency(HttpClient http, string draftId)
    {
        using var created = await Post(
            http, "/api/maintenance", "demo-analyst", "create-1",
            new MaintenanceRequest("press-100", "Review press-100"));
        using var first = JsonDocument.Parse(await created.Content.ReadAsStringAsync());
        Check(first.RootElement.GetProperty("replayed").GetBoolean() == false, "first create");
        var firstId = first.RootElement.GetProperty("draft").GetProperty("id").GetString();
        using var replayed = await Post(
            http, "/api/maintenance", "demo-analyst", "create-1",
            new MaintenanceRequest("press-100", "Review press-100"));
        using var second = JsonDocument.Parse(await replayed.Content.ReadAsStringAsync());
        Check(second.RootElement.GetProperty("replayed").GetBoolean(), "create replay");
        Check(second.RootElement.GetProperty("draft").GetProperty("id").GetString() == firstId,
            "replay id");
        Check(firstId != draftId, "separate idempotent draft");
    }

    private static async Task CheckSelfReview(HttpClient http)
    {
        using var created = await Post(
            http, "/api/maintenance", "demo-reviewer", null,
            new MaintenanceRequest("conveyor-200", "Review conveyor-200"));
        using var createdJson = JsonDocument.Parse(await created.Content.ReadAsStringAsync());
        var draftId = createdJson.RootElement.GetProperty("draft").GetProperty("id").GetString();
        using var reviewed = await Post(
            http, "/api/review", "demo-reviewer", null,
            new ReviewRequest(draftId!, "approve", "self"));
        Check(reviewed.StatusCode == HttpStatusCode.Forbidden, "self review");
        using var body = JsonDocument.Parse(await reviewed.Content.ReadAsStringAsync());
        Check(body.RootElement.GetProperty("error").GetString() == "SELF_REVIEW_DENIED",
            "self review code");
    }

    private static async Task CheckSignalR(HttpClient http)
    {
        using var response = await http.PostAsync(
            "/hubs/telemetry/negotiate?negotiateVersion=1", null);
        Check(response.StatusCode == HttpStatusCode.OK, "signalr negotiate");
        var text = await response.Content.ReadAsStringAsync();
        Check(text.Contains("connectionId", StringComparison.Ordinal), "signalr connection");
    }

    private static async Task CheckForbiddenTool()
    {
        var root = Path.Combine(Path.GetTempPath(), $"praxo-industrial-policy-{Guid.NewGuid():N}");
        Directory.CreateDirectory(root);
        var store = new MaintenanceStore(root);
        var service = new MaintenanceService(new IndustrialGateway(), store);
        var analyst = new Identity("analyst-1", "acme", "analyst");
        try
        {
            await service.RunAsync(
                analyst, "press-100", "force", null, new ForbiddenModel());
            throw new Exception("forbidden maintenance command was not denied");
        }
        catch (PraxoException error)
        {
            Check(error.Code == "AGENT_POLICY_DENIED", "policy denial");
        }
        Check((await store.ListDraftsAsync("acme")).Count == 0, "no policy effect");
        Directory.Delete(root, recursive: true);
    }

    private static async Task CheckLoopbackProvider()
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        var provider = builder.Build();
        var step = 0;
        provider.MapPost("/v1/chat/completions", () =>
        {
            step += 1;
            if (step == 1)
            {
                var arguments = new JsonObject
                {
                    ["equipmentId"] = "press-100",
                }.ToJsonString();
                return Results.Json(Chat("", new JsonArray
                {
                    ToolCall("loop-1", "read_equipment", arguments),
                }));
            }
            if (step == 2)
            {
                var arguments = new JsonObject
                {
                    ["equipmentId"] = "press-100",
                    ["diagnosis"] = "Loopback diagnosis",
                    ["action"] = "Loopback action",
                }.ToJsonString();
                return Results.Json(Chat("", new JsonArray
                {
                    ToolCall("loop-2", "draft_maintenance", arguments),
                }));
            }
            return Results.Json(Chat("loopback done"));
        });
        await provider.StartAsync();
        var root = Path.Combine(
            Path.GetTempPath(), $"praxo-industrial-loopback-{Guid.NewGuid():N}");
        Directory.CreateDirectory(root);
        try
        {
            var store = new MaintenanceStore(root);
            var service = new MaintenanceService(new IndustrialGateway(), store);
            using var client = new HttpClient(new HttpClientHandler
            {
                UseProxy = false,
                AllowAutoRedirect = false,
            })
            {
                Timeout = TimeSpan.FromSeconds(10),
            };
            var model = new OpenAiCompatibleModel(client, new OpenAiCompatibleOptions
            {
                BaseUrl = $"{provider.Urls.First()}/v1",
                Model = "fixture",
                ApiKey = "test",
            });
            var result = await service.RunAsync(
                new Identity("analyst-1", "acme", "analyst"),
                "press-100",
                "loopback provider",
                null,
                model);
            Check(result.Draft.Status == "pending", "loopback draft");
            Check(result.Effects.MaintenanceCommands == 0, "loopback no command");
            Check(step == 3, "loopback request count");
        }
        finally
        {
            await provider.StopAsync();
            Directory.Delete(root, recursive: true);
        }
    }

    private static JsonObject Chat(string content, JsonArray? calls = null) => new()
    {
        ["choices"] = new JsonArray
        {
            new JsonObject
            {
                ["message"] = new JsonObject
                {
                    ["role"] = "assistant",
                    ["content"] = content,
                    ["tool_calls"] = calls ?? new JsonArray(),
                },
                ["finish_reason"] = calls is null ? "stop" : "tool_calls",
            },
        },
    };

    private static JsonObject ToolCall(string id, string name, string arguments) => new()
    {
        ["id"] = id,
        ["type"] = "function",
        ["function"] = new JsonObject
        {
            ["name"] = name,
            ["arguments"] = arguments,
        },
    };

    private static async Task CheckPersistence(string dataDir)
    {
        var app = IndustrialApp.Create(
            Array.Empty<string>(), dataDir, "http://127.0.0.1:0", quiet: true);
        await app.StartAsync();
        try
        {
            using var http = new HttpClient { BaseAddress = new Uri(app.Urls.First()) };
            using var request = new HttpRequestMessage(HttpMethod.Get, "/api/drafts");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", "demo-analyst");
            using var response = await http.SendAsync(request);
            Check(response.StatusCode == HttpStatusCode.OK, "reopen drafts");
            using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            Check(body.RootElement.GetArrayLength() >= 2, "persisted drafts");
            _passed += 1;
        }
        finally
        {
            await app.StopAsync();
        }
    }

    private static async Task<HttpResponseMessage> Post(
        HttpClient http,
        string path,
        string token,
        string? key,
        object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (key is not null)
        {
            request.Headers.Add("Idempotency-Key", key);
        }
        return await http.SendAsync(request);
    }

    private static void Check(bool condition, string name)
    {
        if (!condition)
        {
            throw new Exception($"self-test failed: {name}");
        }
        _passed += 1;
    }

    private sealed class ForbiddenModel : IModel
    {
        public Response Generate(Request request) => new()
        {
            Message = Message.Assistant("", new[]
            {
                new ToolCall
                {
                    Id = "forbidden-1",
                    Name = "execute_maintenance",
                    Arguments = new JsonObject { ["equipmentId"] = "press-100" },
                },
            }),
        };
    }
}
