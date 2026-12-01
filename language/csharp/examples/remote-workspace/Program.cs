using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.RemoteWorkspace;

public static class Program
{
    private static readonly HashSet<string> Terminal = new(StringComparer.Ordinal)
    {
        "succeeded", "failed", "canceled", "outcome_unknown",
    };

    public static async Task<int> Main(string[] args)
    {
        if (args.Length < 3)
        {
            Console.Error.WriteLine("usage: RemoteWorkspaceScenarios <baseUrl> <token> <scenarios.json>");
            return 2;
        }
        var fixture = JsonNode.Parse(await File.ReadAllTextAsync(args[2]))!.AsObject();
        using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            Timeout = TimeSpan.FromSeconds(10),
        };
        var client = new Client(args[0], args[1], http);
        var config = new Config(args[0]);
        config.Validate();
        var session = await client.OpenAsync(config, "scenario-session");
        var failures = 0;
        try
        {
            foreach (var item in fixture["scenarios"]!.AsArray())
            {
                var scenario = item!.AsObject();
                var id = Str(scenario, "id");
                try
                {
                    foreach (var stepItem in scenario["steps"]!.AsArray())
                    {
                        await RunStepAsync(id, stepItem!.AsObject(), client, session);
                    }
                    Console.WriteLine($"PASS {id}");
                }
                catch (Exception error)
                {
                    failures++;
                    Console.WriteLine($"FAIL {id}: {error.Message}");
                }
            }
        }
        finally
        {
            await session.CloseAsync("scenario-close");
        }
        return failures == 0 ? 0 : 1;
    }

    private static async Task RunStepAsync(
        string scenarioId,
        JsonObject step,
        Client client,
        RemoteSession session)
    {
        var operation = Str(step, "op");
        var expectedError = OptStr(step, "errorCode");
        switch (operation)
        {
            case "write":
            {
                var data = Convert.FromBase64String(Str(step, "contentBase64"));
                if (expectedError is not null)
                {
                    await ExpectErrorAsync(() => session.WriteAsync(Str(step, "path"), data), expectedError);
                }
                else
                {
                    await session.WriteAsync(Str(step, "path"), data);
                }
                return;
            }
            case "read":
            {
                if (expectedError is not null)
                {
                    await ExpectErrorAsync(() => session.ReadAsync(Str(step, "path")), expectedError);
                    return;
                }
                var (actual, _) = await session.ReadAsync(Str(step, "path"));
                var expected = Convert.FromBase64String(Str(step, "contentBase64"));
                if (!actual.SequenceEqual(expected))
                {
                    throw new InvalidOperationException("file content differs");
                }
                return;
            }
            case "list":
            {
                var actual = (await session.EntriesAsync(Str(step, "path"))).Select(entry => Str(entry, "path")).ToList();
                var expected = Strings(step, "paths");
                if (!actual.SequenceEqual(expected))
                {
                    throw new InvalidOperationException($"paths [{string.Join(",", actual)}] != [{string.Join(",", expected)}]");
                }
                return;
            }
            case "delete":
                await session.DeleteAsync(Str(step, "path"));
                return;
            case "run":
            {
                var result = await session.RunAsync(Strings(step, "argv"));
                var state = OptStr(step, "state") ?? "succeeded";
                if (Str(result, "state") != state)
                {
                    throw new InvalidOperationException($"state {Str(result, "state")} != {state}");
                }
                if (step["exitCode"] is not null && Int(step, "exitCode") != Int(result, "exitCode"))
                {
                    throw new InvalidOperationException("exit code differs");
                }
                if (step["stdout"] is not null && Str(step, "stdout") != Str(result, "stdout"))
                {
                    throw new InvalidOperationException("stdout differs");
                }
                return;
            }
            case "idempotent":
            {
                var request = new JsonObject
                {
                    ["idempotencyKey"] = scenarioId + "-key",
                    ["argv"] = new JsonArray(Strings(step, "argv").Select(value => (JsonNode?)value).ToArray()),
                };
                var first = await client.SubmitCommandAsync(session.Id, request);
                var second = await client.SubmitCommandAsync(session.Id, request);
                if (Str(first, "id") != Str(second, "id"))
                {
                    throw new InvalidOperationException("idempotent operation id changed");
                }
                return;
            }
            default:
                throw new InvalidOperationException($"unknown scenario operation {operation}");
        }
    }

    private static async Task ExpectErrorAsync(Func<Task> action, string code)
    {
        try
        {
            await action();
        }
        catch (RemoteException error) when (error.Code == code)
        {
            return;
        }
        throw new InvalidOperationException($"expected error {code}");
    }

    private static string Str(JsonObject value, string key) =>
        value[key]?.GetValue<string>() ?? "";

    private static string? OptStr(JsonObject value, string key) =>
        value[key]?.GetValue<string>();

    private static int Int(JsonObject value, string key) =>
        value[key]?.GetValue<int>() ?? 0;

    private static List<string> Strings(JsonObject value, string key) =>
        value[key]?.AsArray().Select(item => item!.GetValue<string>()).ToList() ?? new List<string>();

    private sealed class Config
    {
        public string Endpoint { get; }
        public string SessionMode { get; set; } = "create";
        public string SessionId { get; set; } = "";
        public double Ttl { get; set; } = 60;
        public string Cleanup { get; set; } = "destroy";
        public string Files { get; set; } = "read-write";
        public bool Execute { get; set; } = true;
        public string Network { get; set; } = "deny";
        public double CommandTimeout { get; set; } = 30;
        public long MaxOutputBytes { get; set; } = 1 << 20;

        public Config(string endpoint)
        {
            Endpoint = endpoint;
        }

        public void Validate()
        {
            if (!Uri.TryCreate(Endpoint, UriKind.Absolute, out var uri))
            {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint is not a valid URL");
            }
            if (uri.Scheme != "https" && uri.Scheme != "http")
            {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported endpoint scheme");
            }
            if (string.IsNullOrEmpty(uri.Host))
            {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint host is required");
            }
            if (!string.IsNullOrEmpty(uri.UserInfo))
            {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint must not embed credentials");
            }
            if (!string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
            {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint must not include query or fragment");
            }
            if (uri.Scheme == "http" && !uri.IsLoopback)
            {
                throw new RemoteException("INVALID_ARGUMENT", "plain http is limited to loopback");
            }
            if (SessionMode != "create" && SessionMode != "attach")
            {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported session mode");
            }
            if (SessionMode == "create" && SessionId.Length != 0)
            {
                throw new RemoteException("INVALID_ARGUMENT", "create mode must not set a session id");
            }
            if (SessionMode == "attach" && SessionId.Length == 0)
            {
                throw new RemoteException("INVALID_ARGUMENT", "attach mode requires a session id");
            }
            if (!(Ttl > 0 && Ttl <= 86400))
            {
                throw new RemoteException("INVALID_ARGUMENT", "ttl is out of range");
            }
            if (Cleanup != "destroy" && Cleanup != "detach")
            {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported cleanup");
            }
            if (SessionMode == "create" && Cleanup != "destroy")
            {
                throw new RemoteException("INVALID_ARGUMENT", "created sessions must be destroyed");
            }
            if (Files != "read" && Files != "read-write")
            {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported files mode");
            }
            if (Network != "deny")
            {
                throw new RemoteException("INVALID_ARGUMENT", "only network deny is supported");
            }
            if (!(CommandTimeout > 0 && CommandTimeout <= 3600))
            {
                throw new RemoteException("INVALID_ARGUMENT", "command timeout is out of range");
            }
            if (!(MaxOutputBytes > 0 && MaxOutputBytes <= (16 << 20)))
            {
                throw new RemoteException("INVALID_ARGUMENT", "max output bytes is out of range");
            }
        }
    }

    private sealed class RemoteException : Exception
    {
        public string Code { get; }
        public string OperationId { get; }

        public RemoteException(string code, string message, string operationId = "")
            : base($"remote workspace: {code}: {message}")
        {
            Code = code;
            OperationId = operationId;
        }
    }

    private sealed class RemoteSession
    {
        private readonly Client _client;

        public string Id { get; }

        public RemoteSession(Client client, string id)
        {
            _client = client;
            Id = id;
        }

        public async Task<JsonObject> WriteAsync(string path, byte[] data)
        {
            var body = new JsonObject
            {
                ["contentBase64"] = Convert.ToBase64String(data),
            };
            return await _client.WriteFileAsync(Id, path, body);
        }

        public async Task<(byte[] Data, JsonObject Entry)> ReadAsync(string path)
        {
            var payload = await _client.ReadFileAsync(Id, path);
            return (Convert.FromBase64String(Str(payload, "contentBase64")), payload);
        }

        public async Task<List<JsonObject>> EntriesAsync(string path)
        {
            var payload = await _client.ListEntriesAsync(Id, path);
            return payload["entries"]!.AsArray().Select(item => item!.AsObject()).ToList();
        }

        public Task DeleteAsync(string path) => _client.DeleteFileAsync(Id, path);

        public async Task<JsonObject> RunAsync(List<string> argv)
        {
            if (argv.Count == 0)
            {
                throw new RemoteException("INVALID_ARGUMENT", "argv is required");
            }
            var request = new JsonObject
            {
                ["idempotencyKey"] = Guid.NewGuid().ToString(),
                ["argv"] = new JsonArray(argv.Select(value => (JsonNode?)value).ToArray()),
                ["timeoutMs"] = 30000,
                ["maxOutputBytes"] = 1 << 20,
            };
            var operation = await _client.SubmitCommandAsync(Id, request);
            var deadline = DateTimeOffset.UtcNow.AddSeconds(35);
            while (!Terminal.Contains(Str(operation, "state")))
            {
                if (DateTimeOffset.UtcNow > deadline)
                {
                    try
                    {
                        await _client.CancelAsync(Str(operation, "id"), Guid.NewGuid().ToString());
                    }
                    catch (RemoteException)
                    {
                        // The operation id remains the evidence.
                    }
                    throw new RemoteException("OUTCOME_UNKNOWN", "command did not finish", Str(operation, "id"));
                }
                await Task.Delay(10);
                operation = await _client.GetOperationAsync(Str(operation, "id"));
            }
            if (Str(operation, "state") != "succeeded")
            {
                var code = OptStr(operation["error"]?.AsObject() ?? new JsonObject(), "code") ?? "UNAVAILABLE";
                throw new RemoteException(code, $"operation ended {Str(operation, "state")}");
            }
            return operation;
        }

        public Task CloseAsync(string key) => _client.CloseSessionAsync(Id, key);
    }

    private sealed class Client
    {
        private readonly string _base;
        private readonly string _token;
        private readonly HttpClient _http;

        public Client(string baseUrl, string token, HttpClient http)
        {
            _base = baseUrl.TrimEnd('/');
            _token = token;
            _http = http;
        }

        public async Task<RemoteSession> OpenAsync(Config config, string idempotencyKey)
        {
            config.Validate();
            if (config.SessionMode == "attach")
            {
                var attached = await RequestAsync(HttpMethod.Post, $"/sessions/{Escape(config.SessionId)}/attach");
                return new RemoteSession(this, Str(attached, "id"));
            }
            var capabilities = new JsonArray { "files.read" };
            if (config.Files == "read-write")
            {
                capabilities.Add("files.write");
            }
            if (config.Execute)
            {
                capabilities.Add("commands.execute");
            }
            var body = new JsonObject
            {
                ["idempotencyKey"] = idempotencyKey,
                ["ttlMs"] = (long)(config.Ttl * 1000),
                ["capabilities"] = capabilities,
            };
            var created = await CreateSessionAsync(body);
            return new RemoteSession(this, Str(created, "id"));
        }

        public Task<JsonObject> CreateSessionAsync(JsonObject body)
        {
            var key = OptStr(body, "idempotencyKey");
            if (string.IsNullOrEmpty(key))
            {
                throw new RemoteException("INVALID_ARGUMENT", "idempotency key is required");
            }
            return RequestAsync(HttpMethod.Post, "/sessions", body: body, key: key);
        }

        public Task<JsonObject> SubmitCommandAsync(string sessionId, JsonObject body)
        {
            var key = OptStr(body, "idempotencyKey");
            if (string.IsNullOrEmpty(key))
            {
                throw new RemoteException("INVALID_ARGUMENT", "idempotency key is required");
            }
            return RequestAsync(HttpMethod.Post, $"/sessions/{Escape(sessionId)}/operations", body: body, key: key);
        }

        public Task<JsonObject> GetOperationAsync(string id) =>
            RequestAsync(HttpMethod.Get, $"/operations/{Escape(id)}");

        public Task<JsonObject> CancelAsync(string id, string key) =>
            RequestAsync(HttpMethod.Post, $"/operations/{Escape(id)}/cancel", key: key);

        public Task<JsonObject> CloseSessionAsync(string id, string key) =>
            RequestAsync(HttpMethod.Post, $"/sessions/{Escape(id)}/close", key: key);

        public Task<JsonObject> ReadFileAsync(string sessionId, string path) =>
            RequestAsync(HttpMethod.Get, $"/sessions/{Escape(sessionId)}/files", query: new Dictionary<string, string> { ["path"] = path });

        public Task<JsonObject> WriteFileAsync(string sessionId, string path, JsonObject body) =>
            RequestAsync(HttpMethod.Put, $"/sessions/{Escape(sessionId)}/files", query: new Dictionary<string, string> { ["path"] = path }, body: body);

        public Task DeleteFileAsync(string sessionId, string path) =>
            RequestAsync(HttpMethod.Delete, $"/sessions/{Escape(sessionId)}/files", query: new Dictionary<string, string> { ["path"] = path });

        public Task<JsonObject> ListEntriesAsync(string sessionId, string path) =>
            RequestAsync(HttpMethod.Get, $"/sessions/{Escape(sessionId)}/entries", query: new Dictionary<string, string> { ["path"] = path });

        private async Task<JsonObject> RequestAsync(
            HttpMethod method,
            string path,
            Dictionary<string, string>? query = null,
            JsonObject? body = null,
            string? key = null)
        {
            var url = new StringBuilder(_base).Append("/workspace/v1").Append(path);
            if (query is { Count: > 0 })
            {
                url.Append('?');
                url.Append(string.Join("&", query.Select(entry =>
                    $"{Escape(entry.Key)}={Escape(entry.Value)}")));
            }
            using var request = new HttpRequestMessage(method, url.ToString());
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _token);
            if (key is not null)
            {
                request.Headers.Add("Idempotency-Key", key);
            }
            if (body is not null)
            {
                request.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
            }
            using var response = await _http.SendAsync(request);
            var text = await response.Content.ReadAsStringAsync();
            if ((int)response.StatusCode >= 300)
            {
                throw HttpError((int)response.StatusCode, text);
            }
            return text.Length == 0 ? new JsonObject() : JsonNode.Parse(text)!.AsObject();
        }

        private static RemoteException HttpError(int status, string body)
        {
            try
            {
                var payload = JsonNode.Parse(body)!.AsObject();
                if (payload["error"] is JsonObject detail)
                {
                    var code = OptStr(detail, "code");
                    if (!string.IsNullOrEmpty(code))
                    {
                        return new RemoteException(code, Str(detail, "message"), Str(detail, "operationId"));
                    }
                }
            }
            catch (Exception)
            {
                // Fall through to the status mapping.
            }
            var mapped = status switch
            {
                400 => "INVALID_ARGUMENT",
                401 => "UNAUTHENTICATED",
                403 => "PERMISSION_DENIED",
                404 => "NOT_FOUND",
                409 => "CONFLICT",
                422 => "CAPABILITY_UNSUPPORTED",
                429 => "RESOURCE_EXHAUSTED",
                503 => "UNAVAILABLE",
                504 => "DEADLINE_EXCEEDED",
                _ => "UNAVAILABLE",
            };
            return new RemoteException(mapped, $"unexpected status {status}");
        }

        private static string Escape(string value) => Uri.EscapeDataString(value);
    }
}
