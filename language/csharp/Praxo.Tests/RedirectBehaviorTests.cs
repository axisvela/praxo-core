using System.Net;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class RedirectBehaviorTests
{
    private const string DummyKey = "dummy-secret-key";
    private const string DummyHeader = "dummy-header-value";
    private static int _passed;

    public static int Run()
    {
        _passed = 0;
        TestProviderSameOriginRedirects();
        TestProviderCrossOriginRedirects();
        TestMcpSameOriginRedirects();
        TestMcpCrossOriginRedirects();
        TestFrameworkOwnedClientsRejectRedirects();
        return _passed;
    }

    private static void TestProviderSameOriginRedirects()
    {
        var redirects = new[]
        {
            (302, "Found"),
            (307, "Temporary Redirect"),
            (308, "Permanent Redirect"),
        };
        foreach (var (status, phrase) in redirects)
        {
            foreach (var provider in new[] { "openai", "anthropic", "gemini" })
            {
                using var server = new LoopbackHttpServer(request =>
                    request.Path == "/final"
                        ? new LoopbackResponse
                        {
                            Headers = { ["Content-Type"] = "application/json" },
                            Body = SuccessBody(provider),
                        }
                        : Redirect(status, phrase, "/final"));
                var handler = new SafeRedirectHandler();
                using var http = new HttpClient(handler);
                var response = GenerateProvider(provider, http, server.BaseUrl);
                Check(response.Message.Content == "redirect-ok",
                    $"{provider} {status} redirect content");
                var requests = server.Requests;
                Check(requests.Count == 2, $"{provider} {status} redirect count");
                Check(requests[0].Method == "POST" && requests[1].Method == "POST",
                    $"{provider} {status} redirect method");
                Check(requests[0].Path != "/final" && requests[1].Path == "/final",
                    $"{provider} {status} redirect path");
                Check(requests[0].Body.Length > 0 && requests[0].Body == requests[1].Body,
                    $"{provider} {status} redirect body");
                Check(ProviderHeader(provider, requests[1]) == DummyKey,
                    $"{provider} {status} redirect auth header");
                Check(handler.SendCount == 2, $"{provider} {status} handler sends");
            }
        }
    }

    private static void TestProviderCrossOriginRedirects()
    {
        var redirects = new[]
        {
            (302, "Found"),
            (307, "Temporary Redirect"),
        };
        foreach (var (status, phrase) in redirects)
        {
            foreach (var provider in new[] { "openai", "anthropic", "gemini" })
            {
                using var target = new LoopbackHttpServer(_ => new LoopbackResponse
                {
                    Headers = { ["Content-Type"] = "application/json" },
                    Body = SuccessBody(provider),
                });
                using var redirect = new LoopbackHttpServer(_ => Redirect(
                    status, phrase, target.BaseUrl + "/capture"));
                var handler = new SafeRedirectHandler();
                using var http = new HttpClient(handler);
                var error = Catch(() => GenerateProvider(provider, http, redirect.BaseUrl));
                Check(error.Code == "MODEL_HTTP"
                    && error.Message.Contains(status.ToString(), StringComparison.Ordinal),
                    $"{provider} {status} cross-origin rejected");
                Check(redirect.RequestCount == 1, $"{provider} {status} redirect source hit");
                Check(ProviderHeader(provider, redirect.Requests[0]) == DummyKey,
                    $"{provider} {status} first request carried dummy header");
                Check(target.RequestCount == 0,
                    $"{provider} {status} unauthorized target not called");
            }
        }
    }

    private static void TestMcpSameOriginRedirects()
    {
        foreach (var (status, phrase) in new[] { (302, "Found"), (307, "Temporary Redirect") })
        {
            using var server = new LoopbackHttpServer(request =>
                request.Path == "/final"
                    ? McpFinalResponse(request)
                    : Redirect(status, phrase, "/final"));
            var handler = new SafeRedirectHandler();
            using var http = new HttpClient(handler);
            using var transport = new McpStreamableHttpTransport(
                new McpStreamableHttpOptions
                {
                    Endpoint = server.BaseUrl + "/mcp",
                    HttpClient = http,
                    Headers = new Dictionary<string, string>
                    {
                        ["x-dummy"] = DummyHeader,
                    },
                });
            using var client = new McpClient(
                transport,
                TimeSpan.FromSeconds(5),
                "praxo-core",
                "0.6.0",
                "2025-03-26");
            client.Connect();
            var tools = client.ListTools();
            Check(tools.Count == 1 && tools[0].Name == "echo",
                $"mcp {status} redirect tools");
            var result = client.CallTool("echo", new JsonObject { ["text"] = "hi" });
            Check(result?.GetValue<string>() == "redirect-mcp-ok",
                $"mcp {status} redirect result");
            var requests = server.Requests;
            Check(requests.Count == 8, $"mcp {status} redirect count");
            for (var i = 0; i < requests.Count; i += 2)
            {
                Check(requests[i].Path == "/mcp" && requests[i + 1].Path == "/final",
                    $"mcp {status} redirect path {i}");
                Check(requests[i].Method == "POST" && requests[i + 1].Method == "POST",
                    $"mcp {status} redirect method {i}");
                Check(requests[i].Body.Length > 0
                    && requests[i].Body == requests[i + 1].Body,
                    $"mcp {status} redirect body {i}");
                Check(requests[i + 1].Header("x-dummy") == DummyHeader,
                    $"mcp {status} redirect custom header {i}");
            }
            Check(handler.SendCount == 8, $"mcp {status} redirect handler sends");
        }
    }

    private static void TestMcpCrossOriginRedirects()
    {
        foreach (var (status, phrase) in new[] { (302, "Found"), (307, "Temporary Redirect") })
        {
            using var target = new LoopbackHttpServer(_ => new LoopbackResponse());
            using var redirect = new LoopbackHttpServer(_ => Redirect(
                status, phrase, target.BaseUrl + "/final"));
            var handler = new SafeRedirectHandler();
            using var http = new HttpClient(handler);
            using var transport = new McpStreamableHttpTransport(
                new McpStreamableHttpOptions
                {
                    Endpoint = redirect.BaseUrl + "/mcp",
                    HttpClient = http,
                    Headers = new Dictionary<string, string>
                    {
                        ["x-dummy"] = DummyHeader,
                    },
                });
            using var client = new McpClient(
                transport,
                TimeSpan.FromSeconds(5),
                "praxo-core",
                "0.6.0",
                "2025-03-26");
            var error = Catch(() => client.Connect());
            Check(error.Code == "MCP_TRANSPORT"
                && error.Message.Contains(status.ToString(), StringComparison.Ordinal),
                $"mcp {status} cross-origin rejected");
            Check(redirect.RequestCount == 1, $"mcp {status} redirect source hit");
            Check(redirect.Requests[0].Header("x-dummy") == DummyHeader,
                $"mcp {status} first request carried dummy header");
            Check(target.RequestCount == 0,
                $"mcp {status} unauthorized target not called");
        }
    }

    private static void TestFrameworkOwnedClientsRejectRedirects()
    {
        var redirects = new[]
        {
            (302, "Found"),
            (307, "Temporary Redirect"),
            (308, "Permanent Redirect"),
        };
        foreach (var (status, phrase) in redirects)
        {
            foreach (var clientKind in new[] { "mcp", "harmovela", "otel" })
            {
                using var target = new LoopbackHttpServer(_ => new LoopbackResponse
                {
                    Headers = { ["Content-Type"] = "application/json" },
                    Body = "{}",
                });
                using var redirect = new LoopbackHttpServer(_ => Redirect(
                    status, phrase, target.BaseUrl + "/target"));
                var (code, message) = clientKind switch
                {
                    "mcp" => RunMcpDefault(redirect.BaseUrl),
                    "harmovela" => RunHarmovelaDefault(redirect.BaseUrl),
                    _ => RunOtelDefault(redirect.BaseUrl),
                };
                Check(message.Contains(status.ToString(), StringComparison.Ordinal),
                    $"{clientKind} {status} redirect status surfaced");
                Check(code is "MCP_TRANSPORT" or "HARMOVELA_HTTP" or "OTEL_HTTP",
                    $"{clientKind} {status} redirect error code");
                Check(redirect.RequestCount == 1, $"{clientKind} {status} source hit");
                Check(target.RequestCount == 0, $"{clientKind} {status} target not called");
            }
        }
    }

    private static (string Code, string Message) RunMcpDefault(string baseUrl)
    {
        using var transport = new McpStreamableHttpTransport(
            new McpStreamableHttpOptions
            {
                Endpoint = baseUrl + "/mcp",
            });
        using var client = new McpClient(
            transport,
            TimeSpan.FromSeconds(5),
            "praxo-core",
            "0.6.0",
            "2025-03-26");
        var error = Catch(() => client.Connect());
        return (error.Code, error.Message);
    }

    private static (string Code, string Message) RunHarmovelaDefault(string baseUrl)
    {
        var sink = new HarmovelaSink(new HarmovelaSinkOptions
        {
            BaseUrl = baseUrl,
            Timeout = TimeSpan.FromSeconds(5),
        });
        var error = Catch(() => sink.Emit(Event()));
        return (error.Code, error.Message);
    }

    private static (string Code, string Message) RunOtelDefault(string baseUrl)
    {
        var sink = new OtelSink(new OtelSinkOptions
        {
            Endpoint = baseUrl + "/traces",
            Timeout = TimeSpan.FromSeconds(5),
        });
        var error = Catch(() => sink.Emit(Event()));
        return (error.Code, error.Message);
    }

    private static Response GenerateProvider(
        string provider,
        HttpClient client,
        string baseUrl)
    {
        var request = new Request
        {
            Messages = new List<Message>
            {
                Message.Text(Roles.User, "hi"),
            },
        };
        return provider switch
        {
            "openai" => new OpenAiCompatibleModel(client, new OpenAiCompatibleOptions
            {
                ApiKey = DummyKey,
                Model = "test-model",
                BaseUrl = baseUrl,
                Timeout = TimeSpan.FromSeconds(5),
            }).Generate(request),
            "anthropic" => new AnthropicModel(client, new AnthropicOptions
            {
                ApiKey = DummyKey,
                Model = "test-model",
                BaseUrl = baseUrl,
                Timeout = TimeSpan.FromSeconds(5),
            }).Generate(request),
            _ => new GeminiModel(client, new GeminiOptions
            {
                ApiKey = DummyKey,
                Model = "test-model",
                BaseUrl = baseUrl,
                Timeout = TimeSpan.FromSeconds(5),
            }).Generate(request),
        };
    }

    private static string ProviderHeader(string provider, LoopbackRequest request)
        => provider switch
        {
            "openai" => request.Header("Authorization").Replace("Bearer ", "", StringComparison.Ordinal),
            "anthropic" => request.Header("x-api-key"),
            _ => request.Header("x-goog-api-key"),
        };

    private static string SuccessBody(string provider)
        => provider switch
        {
            "openai" => """{"choices":[{"message":{"content":"redirect-ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":1,"completion_tokens":2}}""",
            "anthropic" => """{"content":[{"type":"text","text":"redirect-ok"}],"stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":2}}""",
            _ => """{"candidates":[{"content":{"role":"model","parts":[{"text":"redirect-ok"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":1,"candidatesTokenCount":2}}""",
        };

    private static LoopbackResponse Redirect(int status, string phrase, string location)
    {
        var response = new LoopbackResponse
        {
            StatusCode = status,
            ReasonPhrase = phrase,
        };
        response.Headers["Location"] = location;
        return response;
    }

    private static LoopbackResponse McpFinalResponse(LoopbackRequest request)
    {
        var message = JsonNode.Parse(request.Body)!.AsObject();
        var method = message["method"]?.GetValue<string>() ?? "";
        if (method == "notifications/initialized")
        {
            return new LoopbackResponse
            {
                StatusCode = 202,
                ReasonPhrase = "Accepted",
            };
        }
        var result = method switch
        {
            "initialize" => new JsonObject
            {
                ["protocolVersion"] = "2025-03-26",
                ["capabilities"] = new JsonObject(),
                ["serverInfo"] = new JsonObject
                {
                    ["name"] = "redirect-mcp",
                    ["version"] = "1",
                },
            },
            "tools/list" => new JsonObject
            {
                ["tools"] = new JsonArray
                {
                    new JsonObject
                    {
                        ["name"] = "echo",
                        ["description"] = "Echo",
                        ["inputSchema"] = new JsonObject { ["type"] = "object" },
                    },
                },
            },
            "tools/call" => new JsonObject
            {
                ["content"] = new JsonArray
                {
                    new JsonObject
                    {
                        ["type"] = "text",
                        ["text"] = "redirect-mcp-ok",
                    },
                },
            },
            _ => new JsonObject(),
        };
        var response = new JsonObject
        {
            ["jsonrpc"] = "2.0",
            ["id"] = message["id"]?.DeepClone(),
            ["result"] = result,
        };
        var loopback = new LoopbackResponse
        {
            Headers = { ["Content-Type"] = "application/json" },
            Body = response.ToJsonString(),
        };
        return loopback;
    }

    private static Event Event()
    {
        var @event = new Event("tool.call", "s1")
            .WithRun("run-1")
            .WithData(new JsonObject { ["name"] = "echo" });
        @event.At = "2026-11-10T07:00:00Z";
        return @event;
    }

    private static PraxoException Catch(System.Action action)
    {
        try
        {
            action();
        }
        catch (PraxoException error)
        {
            return error;
        }
        throw new InvalidOperationException("expected PraxoException");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
        _passed++;
    }
}
