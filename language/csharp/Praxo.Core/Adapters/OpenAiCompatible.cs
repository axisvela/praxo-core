using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core;

public sealed class OpenAiCompatibleOptions
{
    public string BaseUrl { get; set; } = "https://api.openai.com/v1";

    public string ApiKey { get; set; } = "";

    public string Model { get; set; } = "";

    public TimeSpan Timeout { get; set; } = TimeSpan.FromSeconds(60);
}

public sealed class OpenAiCompatibleModel : IModel, IStreamingModel
{
    private readonly HttpClient _client;
    private readonly OpenAiCompatibleOptions _options;

    public OpenAiCompatibleModel(HttpClient client, OpenAiCompatibleOptions options)
    {
        HttpHeaderValidation.RequireValue(options.ApiKey, "MODEL_CONFIG");
        _client = client;
        _options = options;
    }

    public Response Generate(Request request)
    {
        Validate();
        var body = BuildBody(request, false);
        using var message = new HttpRequestMessage(HttpMethod.Post, Endpoint());
        if (!string.IsNullOrEmpty(_options.ApiKey))
        {
            message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _options.ApiKey);
        }
        message.Content = new StringContent(Json.Stringify(body), Encoding.UTF8, "application/json");
        using var timeout = new CancellationTokenSource(_options.Timeout);
        using var response = _client.Send(message, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
        if (!response.IsSuccessStatusCode)
        {
            var error = HttpResponseLimits.ReadErrorBody(
                response.Content, timeout.Token);
            throw new PraxoException(
                "MODEL_HTTP",
                $"openai-compatible: {(int)response.StatusCode}: {error}");
        }
        var raw = HttpResponseLimits.ReadBody(
            response.Content, HttpResponseLimits.DefaultBytes,
            timeout.Token, "openai-compatible");
        return ParseResponse(Json.Parse(raw));
    }

    public Response GenerateStream(Request request, Action<string> onDelta)
    {
        Validate();
        var body = BuildBody(request, true);
        using var message = new HttpRequestMessage(HttpMethod.Post, Endpoint());
        if (!string.IsNullOrEmpty(_options.ApiKey))
        {
            message.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _options.ApiKey);
        }
        message.Content = new StringContent(Json.Stringify(body), Encoding.UTF8, "application/json");
        using var timeout = new CancellationTokenSource(_options.Timeout);
        using var response = _client.Send(message, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
        if (!response.IsSuccessStatusCode)
        {
            var error = HttpResponseLimits.ReadErrorBody(
                response.Content, timeout.Token);
            throw new PraxoException(
                "MODEL_HTTP",
                $"openai-compatible: {(int)response.StatusCode}: {error}");
        }
        using var stream = response.Content.ReadAsStream(timeout.Token);
        using var reader = new StreamReader(stream);
        var content = new StringBuilder();
        var pendingCalls = new SortedDictionary<int, (string? Id, string? Name, StringBuilder Args)>();
        string? finishReason = null;
        var done = false;
        long received = 0;
        while (true)
        {
            string? line;
            try
            {
                line = BoundedLineReader.ReadLineAsync(
                    reader, BoundedLineReader.DefaultLimit, timeout.Token)
                    .GetAwaiter().GetResult();
            }
            catch (OperationCanceledException)
            {
                throw new PraxoException(
                    "MODEL_STREAM",
                    "openai-compatible: stream timed out");
            }
            if (line == null)
            {
                break;
            }
            HttpResponseLimits.AddStreamLine(
                ref received, line.Length, "openai-compatible");
            if (!line.StartsWith("data: ", StringComparison.Ordinal))
            {
                continue;
            }
            var data = line[6..].Trim();
            if (data == "[DONE]")
            {
                done = true;
                break;
            }
            JsonNode? chunk;
            try
            {
                chunk = Json.Parse(data);
            }
            catch (Exception)
            {
                throw new PraxoException(
                    "MODEL_STREAM",
                    "openai-compatible: invalid stream chunk");
            }
            var choice = Json.Get(chunk, "choices")?[0];
            finishReason = Json.GetString(choice, "finish_reason") ?? finishReason;
            var deltaNode = Json.Get(choice, "delta");
            var delta = Json.GetString(deltaNode, "content");
            if (!string.IsNullOrEmpty(delta))
            {
                content.Append(delta);
                onDelta(delta);
            }
            foreach (var toolDelta in Json.Array(Json.Get(deltaNode, "tool_calls")))
            {
                var rawIndex = Json.GetNumber(toolDelta, "index", pendingCalls.Count);
                if (!double.IsFinite(rawIndex) || rawIndex < 0 || rawIndex >= 64
                    || Math.Floor(rawIndex) != rawIndex)
                {
                    throw new PraxoException(
                        "PROVIDER_JSON",
                        "openai-compatible: invalid tool call index");
                }
                var index = (int)rawIndex;
                if (!pendingCalls.TryGetValue(index, out var acc))
                {
                    acc = (null, null, new StringBuilder());
                }
                var function = Json.Get(toolDelta, "function");
                acc = (
                    Json.GetString(toolDelta, "id") ?? acc.Id,
                    Json.GetString(function, "name") ?? acc.Name,
                    acc.Args.Append(Json.GetString(function, "arguments") ?? ""));
                pendingCalls[index] = acc;
            }
        }
        if (!done && finishReason == null)
        {
            throw new PraxoException(
                "MODEL_STREAM",
                "openai-compatible: stream ended before completion");
        }
        var calls = new List<ToolCall>();
        foreach (var acc in pendingCalls.Values)
        {
            var arguments = acc.Args.ToString();
            calls.Add(new ToolCall
            {
                Id = acc.Id ?? "",
                Name = acc.Name ?? "",
                Arguments = arguments.Length > 0 && Json.TryParseObject(arguments, out var parsed)
                    ? parsed
                    : new JsonObject(),
            });
        }
        return new Response
        {
            Message = Message.Assistant(content.ToString(), calls),
            FinishReason = finishReason,
        };
    }

    private string Endpoint()
    {
        var root = _options.BaseUrl.TrimEnd('/');
        return root.EndsWith("/chat/completions", StringComparison.Ordinal)
            ? root
            : root + "/chat/completions";
    }

    private JsonObject BuildBody(Request request, bool stream)
    {
        var messages = new JsonArray();
        foreach (var msg in request.Messages)
        {
            var item = new JsonObject { ["role"] = msg.Role };
            if (msg.Content != null)
            {
                item["content"] = msg.Content;
            }
            if (msg.ToolCalls.Count > 0)
            {
                item["tool_calls"] = new JsonArray(msg.ToolCalls.Select(call =>
                    (JsonNode?)new JsonObject
                    {
                        ["id"] = call.Id,
                        ["type"] = "function",
                        ["function"] = new JsonObject
                        {
                            ["name"] = call.Name,
                            ["arguments"] = Json.Stringify(call.Arguments),
                        },
                    }).ToArray());
            }
            if (msg.ToolId != null)
            {
                item["tool_call_id"] = msg.ToolId;
            }
            messages.Add(item);
        }
        var body = new JsonObject
        {
            ["model"] = _options.Model,
            ["messages"] = messages,
            ["stream"] = stream,
        };
        if (request.Temperature > 0)
        {
            body["temperature"] = request.Temperature;
        }
        if (request.Tools.Count > 0)
        {
            body["tools"] = new JsonArray(request.Tools.Select(tool => (JsonNode?)new JsonObject
            {
                ["type"] = "function",
                ["function"] = new JsonObject
                {
                    ["name"] = tool.Name,
                    ["description"] = tool.Description,
                    ["parameters"] = tool.Parameters?.DeepClone(),
                },
            }).ToArray());
        }
        if (request.ToolChoice != null)
        {
            body["tool_choice"] = request.ToolChoice;
        }
        if (request.ResponseFormat?.Schema != null)
        {
            body["response_format"] = new JsonObject
            {
                ["type"] = "json_schema",
                ["json_schema"] = new JsonObject
                {
                    ["name"] = request.ResponseFormat.Name ?? "structured_output",
                    ["schema"] = request.ResponseFormat.Schema.DeepClone(),
                },
            };
        }
        return body;
    }

    private void Validate()
    {
        if (string.IsNullOrEmpty(_options.Model))
        {
            throw new PraxoException("MODEL_CONFIG", "openai-compatible: model is required");
        }
    }

    private static Response ParseResponse(JsonNode? root)
    {
        var choice = Json.Get(root, "choices")?[0];
        var message = Json.Get(choice, "message");
        var content = Json.GetString(message, "content") ?? "";
        var calls = new List<ToolCall>();
        foreach (var item in Json.Array(Json.Get(message, "tool_calls")))
        {
            var function = Json.Get(item, "function");
            var arguments = Json.GetString(function, "arguments");
            calls.Add(new ToolCall
            {
                Id = Json.GetString(item, "id") ?? "",
                Name = Json.GetString(function, "name") ?? "",
                Arguments = arguments != null && Json.TryParseObject(arguments, out var parsed)
                    ? parsed
                    : new JsonObject(),
            });
        }
        var usage = Json.Get(root, "usage");
        return new Response
        {
            Message = Message.Assistant(content, calls),
            Usage = new Usage
            {
                InputTokens = Json.GetInt(usage, "prompt_tokens"),
                OutputTokens = Json.GetInt(usage, "completion_tokens"),
            },
            FinishReason = Json.GetString(choice, "finish_reason"),
        };
    }
}
