using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class ProviderErrorBodyTests
{
    private static int _passed;

    public static int Run()
    {
        _passed = 0;
        TestErrorBodyLimit();
        TestSmallErrorBody();
        TestLargeSuccessBody();
        return _passed;
    }

    private static void TestErrorBodyLimit()
    {
        var huge = "prefix-" + new string('x', 100_000) + "-tail-marker";
        foreach (var provider in new[] { "openai", "anthropic", "gemini" })
        {
            var handler = new ResponseHandler(() => new HttpResponseMessage(
                HttpStatusCode.InternalServerError)
            {
                Content = new StringContent(huge, Encoding.UTF8, "text/plain"),
            });
            using var client = new HttpClient(handler);
            var generate = Catch(() => Generate(provider, client));
            Check(generate.Code == "MODEL_HTTP", $"{provider} error code");
            Check(generate.Message.Contains("500", StringComparison.Ordinal),
                $"{provider} error status");
            Check(generate.Message.Contains("exceeds 64 KiB diagnostic limit",
                StringComparison.Ordinal), $"{provider} error limit marker");
            Check(!generate.Message.Contains("prefix-", StringComparison.Ordinal)
                && !generate.Message.Contains("tail-marker", StringComparison.Ordinal),
                $"{provider} error body not inlined");
            Check(generate.Message.Length < 512, $"{provider} error bounded");
            var stream = Catch(() => GenerateStream(provider, client));
            Check(stream.Code == "MODEL_HTTP", $"{provider} stream error code");
            Check(stream.Message.Contains("500", StringComparison.Ordinal)
                && stream.Message.Length < 512, $"{provider} stream error bounded");
        }
        using var exact = new ByteArrayContent(
            Encoding.UTF8.GetBytes(new string('a', HttpResponseLimits.ErrorBytes)));
        Check(HttpResponseLimits.ReadErrorBody(exact, CancellationToken.None).Length
            == HttpResponseLimits.ErrorBytes, "error body exact limit");
        using var over = new ByteArrayContent(
            Encoding.UTF8.GetBytes(new string('a', HttpResponseLimits.ErrorBytes + 1)));
        Check(HttpResponseLimits.ReadErrorBody(over, CancellationToken.None)
            .Contains("exceeds 64 KiB diagnostic limit", StringComparison.Ordinal),
            "error body one byte over limit");
    }

    private static void TestSmallErrorBody()
    {
        foreach (var provider in new[] { "openai", "anthropic", "gemini" })
        {
            var handler = new ResponseHandler(() => new HttpResponseMessage(
                HttpStatusCode.BadGateway)
            {
                Content = new StringContent("upstream bad", Encoding.UTF8, "text/plain"),
            });
            using var client = new HttpClient(handler);
            var error = Catch(() => Generate(provider, client));
            Check(error.Code == "MODEL_HTTP"
                && error.Message.Contains("502", StringComparison.Ordinal)
                && error.Message.Contains("upstream bad", StringComparison.Ordinal),
                $"{provider} small error body included");
        }
    }

    private static void TestLargeSuccessBody()
    {
        var content = new string('s', 100_000);
        foreach (var provider in new[] { "openai", "anthropic", "gemini" })
        {
            var body = SuccessBody(provider, content);
            Check(Encoding.UTF8.GetByteCount(body) > HttpResponseLimits.ErrorBytes
                && Encoding.UTF8.GetByteCount(body) < HttpResponseLimits.DefaultBytes,
                $"{provider} large success body size");
            var handler = new ResponseHandler(() => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(body, Encoding.UTF8, "application/json"),
            });
            using var client = new HttpClient(handler);
            var response = Generate(provider, client);
            Check(response.Message.Content == content, $"{provider} large success content");
        }
    }

    private static string SuccessBody(string provider, string content)
        => provider switch
        {
            "openai" => new JsonObject
            {
                ["choices"] = new JsonArray(new JsonObject
                {
                    ["message"] = new JsonObject { ["content"] = content },
                    ["finish_reason"] = "stop",
                }),
            }.ToJsonString(),
            "anthropic" => new JsonObject
            {
                ["content"] = new JsonArray(new JsonObject
                {
                    ["type"] = "text",
                    ["text"] = content,
                }),
                ["stop_reason"] = "end_turn",
            }.ToJsonString(),
            _ => new JsonObject
            {
                ["candidates"] = new JsonArray(new JsonObject
                {
                    ["content"] = new JsonObject
                    {
                        ["role"] = "model",
                        ["parts"] = new JsonArray(new JsonObject { ["text"] = content }),
                    },
                    ["finishReason"] = "STOP",
                }),
            }.ToJsonString(),
        };

    private static Response Generate(string provider, HttpClient client)
        => provider switch
        {
            "openai" => new OpenAiCompatibleModel(client, new OpenAiCompatibleOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).Generate(Request()),
            "anthropic" => new AnthropicModel(client, new AnthropicOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).Generate(Request()),
            _ => new GeminiModel(client, new GeminiOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).Generate(Request()),
        };

    private static Response GenerateStream(string provider, HttpClient client)
        => provider switch
        {
            "openai" => new OpenAiCompatibleModel(client, new OpenAiCompatibleOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).GenerateStream(Request(), _ => { }),
            "anthropic" => new AnthropicModel(client, new AnthropicOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).GenerateStream(Request(), _ => { }),
            _ => new GeminiModel(client, new GeminiOptions
            {
                ApiKey = "k",
                Model = "m",
                BaseUrl = "http://localhost",
            }).GenerateStream(Request(), _ => { }),
        };

    private static Request Request()
        => new()
        {
            Messages = new List<Message>
            {
                Message.Text(Roles.User, "hi"),
            },
        };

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

    private sealed class ResponseHandler : HttpMessageHandler
    {
        private readonly Func<HttpResponseMessage> _respond;

        public ResponseHandler(Func<HttpResponseMessage> respond)
        {
            _respond = respond;
        }

        protected override HttpResponseMessage Send(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
            => _respond();

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
            => Task.FromResult(_respond());
    }
}
