using System.Text;
using System.Text.Json.Nodes;
using Kelivela;

namespace Praxo.Core.Adapters;

public sealed class KelivelaConfig
{
    public required string Endpoint { get; init; }
    public required string Token { get; init; }
    public required string TemplateId { get; init; }
    public required string TemplateVersion { get; init; }
    public long TtlSeconds { get; init; } = 60;
    public IReadOnlyList<string> Capabilities { get; init; } =
        new[] { "files.read", "files.write", "commands.execute" };
    public string Network { get; init; } = "deny";
    public string Isolation { get; init; } = "none";
    public string Cleanup { get; init; } = "destroy";
    public TimeSpan Timeout { get; init; } = TimeSpan.FromSeconds(10);

    public void Validate()
    {
        if (!Uri.TryCreate(Endpoint, UriKind.Absolute, out var uri))
            throw new ArgumentException("endpoint must be a valid URL");
        if (uri.Scheme != "https" && uri.Scheme != "http")
            throw new ArgumentException("endpoint must use https or loopback http");
        if (uri.Scheme == "http" && !IsLoopback(uri.Host))
            throw new ArgumentException("plain http is limited to loopback");
        if (string.IsNullOrWhiteSpace(Token)) throw new ArgumentException("token is required");
        if (string.IsNullOrWhiteSpace(TemplateId) || string.IsNullOrWhiteSpace(TemplateVersion))
            throw new ArgumentException("template id and version are required");
        if (Cleanup is not ("destroy" or "detach"))
            throw new ArgumentException("cleanup must be destroy or detach");
    }

    private static bool IsLoopback(string host) =>
        host.Equals("localhost", StringComparison.OrdinalIgnoreCase) || host is "127.0.0.1" or "::1";
}

public sealed class KelivelaSession : IDisposable
{
    private readonly Client _client;
    private readonly Sandbox _sandbox;
    private readonly string _cleanup;

    public KelivelaSession(Client client, Sandbox sandbox, string cleanup)
    {
        _client = client;
        _sandbox = sandbox;
        _cleanup = cleanup;
    }

    public string Id => _sandbox.Id;

    public async Task<byte[]> ReadAsync(string path, CancellationToken ct = default) =>
        (await _client.ReadFileAsync(Id, path, ct: ct)).Data;

    public Task<FileEntry> WriteAsync(string path, byte[] data, CancellationToken ct = default) =>
        _client.WriteFileAsync(Id, path, data, ct: ct);

    public Task<IReadOnlyList<FileEntry>> ListAsync(string path = "", CancellationToken ct = default) =>
        _client.ListEntriesAsync(Id, path, ct);

    public Task DeleteAsync(string path, bool recursive = false, CancellationToken ct = default) =>
        _client.DeleteFileAsync(Id, path, recursive, ct);

    public async Task<Operation> ExecuteAsync(IReadOnlyList<string> argv, string? cwd = null,
        long timeoutMs = 30000, CancellationToken ct = default)
    {
        if (argv.Count == 0) throw new ArgumentException("argv is required");
        var operation = await _client.SubmitOperationAsync(Id, Guid.NewGuid().ToString(),
            new SubmitOperationRequest
            {
                Kind = "command",
                Argv = argv,
                Dir = string.IsNullOrWhiteSpace(cwd) ? null : cwd,
                TimeoutMs = timeoutMs,
            }, ct);
        operation = await _client.WaitOperationAsync(operation.Id,
            TimeSpan.FromMilliseconds(timeoutMs + 5000), ct);
        if (operation.State != "succeeded")
            throw new APIException(0, operation.ErrorCode ?? "UNAVAILABLE",
                $"operation ended {operation.State}");
        return operation;
    }

    public async Task<Sandbox> CloseAsync(CancellationToken ct = default)
    {
        if (_cleanup == "detach") return _sandbox;
        await _client.CloseSandboxAsync(Id, Guid.NewGuid().ToString(), ct);
        return await _client.WaitSandboxClosedAsync(Id, TimeSpan.FromSeconds(30), ct);
    }

    public IReadOnlyList<ITool> Tools() => new ITool[]
    {
        new ReadTool(this), new WriteTool(this), new ListTool(this),
        new DeleteTool(this), new ExecuteTool(this),
    };

    public void Dispose() => _client.Dispose();
}

public static class KelivelaProvider
{
    public static async Task<KelivelaSession> OpenAsync(KelivelaConfig config,
        string idempotencyKey, CancellationToken ct = default)
    {
        config.Validate();
        if (string.IsNullOrWhiteSpace(idempotencyKey))
            throw new ArgumentException("idempotencyKey is required");
        var client = new Client(config.Endpoint, config.Token);
        var sandbox = await client.CreateSandboxAsync(idempotencyKey, new CreateSandboxRequest
        {
            TemplateId = config.TemplateId,
            TemplateVersion = config.TemplateVersion,
            TtlSeconds = config.TtlSeconds,
            Capabilities = config.Capabilities,
            Requirements = new Controls(config.Network, config.Isolation),
        }, ct);
        sandbox = await client.WaitSandboxAsync(sandbox.Id, TimeSpan.FromSeconds(30), ct);
        if (sandbox.State != "ready")
            throw new APIException(0, "UNAVAILABLE", $"sandbox is {sandbox.State}");
        return new KelivelaSession(client, sandbox, config.Cleanup);
    }

    public static async Task<KelivelaSession> AttachAsync(KelivelaConfig config,
        string sandboxId, CancellationToken ct = default)
    {
        config.Validate();
        var client = new Client(config.Endpoint, config.Token);
        return new KelivelaSession(client, await client.AttachSandboxAsync(sandboxId, ct), config.Cleanup);
    }
}

internal abstract class RemoteTool : ITool, IToolSpecProvider
{
    protected readonly KelivelaSession Session;
    protected RemoteTool(KelivelaSession session) => Session = session;

    public abstract string Name { get; }
    public abstract string Description { get; }
    public abstract ToolSpec Spec();
    public abstract JsonNode? Invoke(JsonObject arguments);
}

internal sealed class ReadTool : RemoteTool
{
    public ReadTool(KelivelaSession session) : base(session) { }
    public override string Name => "fs.read";
    public override string Description => "Read a UTF-8 file from the remote sandbox.";
    public override ToolSpec Spec() => new()
    {
        Name = Name,
        Description = Description,
        Parameters = new JsonObject
        {
            ["type"] = "object",
            ["required"] = new JsonArray("path"),
            ["properties"] = new JsonObject { ["path"] = new JsonObject { ["type"] = "string" } },
        },
    };
    public override JsonNode? Invoke(JsonObject arguments)
    {
        var path = arguments["path"]?.GetValue<string>() ?? "";
        var data = Session.ReadAsync(path).GetAwaiter().GetResult();
        return new JsonObject
        {
            ["path"] = path,
            ["content"] = Encoding.UTF8.GetString(data),
            ["bytes"] = data.Length,
        };
    }
}

internal sealed class WriteTool : RemoteTool
{
    public WriteTool(KelivelaSession session) : base(session) { }
    public override string Name => "fs.write";
    public override string Description => "Write a UTF-8 file in the remote sandbox.";
    public override ToolSpec Spec() => new()
    {
        Name = Name,
        Description = Description,
        Risk = "write",
        Parameters = new JsonObject
        {
            ["type"] = "object",
            ["required"] = new JsonArray("path", "content"),
            ["properties"] = new JsonObject
            {
                ["path"] = new JsonObject { ["type"] = "string" },
                ["content"] = new JsonObject { ["type"] = "string" },
            },
        },
    };
    public override JsonNode? Invoke(JsonObject arguments)
    {
        var path = arguments["path"]?.GetValue<string>() ?? "";
        var data = Encoding.UTF8.GetBytes(arguments["content"]?.GetValue<string>() ?? "");
        var entry = Session.WriteAsync(path, data).GetAwaiter().GetResult();
        return new JsonObject
        {
            ["path"] = entry.Path,
            ["size"] = entry.Size,
            ["version"] = entry.Version ?? "",
        };
    }
}

internal sealed class ListTool : RemoteTool
{
    public ListTool(KelivelaSession session) : base(session) { }
    public override string Name => "fs.list";
    public override string Description => "List files in a remote sandbox directory.";
    public override ToolSpec Spec() => new()
    {
        Name = Name,
        Description = Description,
        Parameters = new JsonObject
        {
            ["type"] = "object",
            ["properties"] = new JsonObject { ["path"] = new JsonObject { ["type"] = "string" } },
        },
    };
    public override JsonNode? Invoke(JsonObject arguments)
    {
        var path = arguments["path"]?.GetValue<string>() ?? "";
        var entries = Session.ListAsync(path).GetAwaiter().GetResult();
        var items = new JsonArray();
        foreach (var entry in entries)
        {
            items.Add(new JsonObject
            {
                ["path"] = entry.Path,
                ["name"] = entry.Name,
                ["size"] = entry.Size,
                ["isDir"] = entry.IsDir,
            });
        }
        return new JsonObject { ["entries"] = items };
    }
}

internal sealed class DeleteTool : RemoteTool
{
    public DeleteTool(KelivelaSession session) : base(session) { }
    public override string Name => "fs.delete";
    public override string Description => "Delete a file or directory in the remote sandbox.";
    public override ToolSpec Spec() => new()
    {
        Name = Name,
        Description = Description,
        Risk = "write",
        Parameters = new JsonObject
        {
            ["type"] = "object",
            ["required"] = new JsonArray("path"),
            ["properties"] = new JsonObject
            {
                ["path"] = new JsonObject { ["type"] = "string" },
                ["recursive"] = new JsonObject { ["type"] = "boolean" },
            },
        },
    };
    public override JsonNode? Invoke(JsonObject arguments)
    {
        var path = arguments["path"]?.GetValue<string>() ?? "";
        var recursive = arguments["recursive"]?.GetValue<bool>() ?? false;
        Session.DeleteAsync(path, recursive).GetAwaiter().GetResult();
        return new JsonObject { ["path"] = path, ["status"] = "deleted" };
    }
}

internal sealed class ExecuteTool : RemoteTool
{
    public ExecuteTool(KelivelaSession session) : base(session) { }
    public override string Name => "fs.execute";
    public override string Description => "Execute a command in the remote sandbox.";
    public override ToolSpec Spec() => new()
    {
        Name = Name,
        Description = Description,
        Risk = "execute",
        Parameters = new JsonObject
        {
            ["type"] = "object",
            ["required"] = new JsonArray("command"),
            ["properties"] = new JsonObject
            {
                ["command"] = new JsonObject
                {
                    ["type"] = "array",
                    ["items"] = new JsonObject { ["type"] = "string" },
                },
                ["cwd"] = new JsonObject { ["type"] = "string" },
                ["timeoutMs"] = new JsonObject { ["type"] = "integer" },
            },
        },
    };
    public override JsonNode? Invoke(JsonObject arguments)
    {
        var command = arguments["command"]?.AsArray()
            .Select(item => item?.GetValue<string>() ?? "").ToList() ?? new List<string>();
        var cwd = arguments["cwd"]?.GetValue<string>();
        var timeoutMs = arguments["timeoutMs"]?.GetValue<long>() ?? 30000;
        var operation = Session.ExecuteAsync(command, cwd, timeoutMs).GetAwaiter().GetResult();
        return new JsonObject
        {
            ["exitCode"] = operation.ExitCode ?? 0,
            ["stdout"] = operation.Stdout,
            ["stderr"] = operation.Stderr,
        };
    }
}
