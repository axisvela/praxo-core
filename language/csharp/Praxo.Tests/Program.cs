using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class Program
{
    private static int _passed;

    public static int Main(string[] args)
    {
        if (args.Contains("--fake-mcp-server"))
        {
            return FakeMcpServer.Run(args);
        }
        TestToolCallJson();
        TestToolCallStrip();
        TestJsonSchema();
        TestContextEstimate();
        TestContextCompaction();
        TestMemoryOrdering();
        TestCheckpointAllowlist();
        TestPiiRedaction();
        TestCallLimit();
        TestCapacityFailClosed();
        TestPluginValidation();
        TestPluginProcessHost();
        TestPolicy();
        TestSafeDefaults();
        TestAgentDirect();
        TestAgentToolLoop();
        TestFinalArguments();
        TestFinalName();
        TestUnchangedSingleAuthorization();
        TestInitialDenial();
        TestHitl();
        TestStartupCleanup();
        TestStartupEventCleanup();
        TestRunIdsUnique();
        TestExecutionCorrelation();
        TestAfterRunContinues();
        TestCleanupFailClosed();
        TestOpenAiStreamCompletion();
        TestOpenAiStreamTruncated();
        TestOpenAiStreamHalfPacket();
        _passed += ProviderAdapterTests.Run();
        _passed += ProviderErrorBodyTests.Run();
        HarmovelaSinkTests.Run();
        _passed += OtelSinkTests.Run();
        _passed += DelegationTests.Run();
        _passed += RepresentativeChainTests.Run();
        _passed += RetrieverTests.Run();
        TestParallelTools();
        TestModelCancellation();
        TestToolCancellation();
        TestStreamCallbackFailure();
        _passed += McpTests.Run();
        _passed += McpHttpTests.Run();
        _passed += RedirectBehaviorTests.Run();
        _passed += GovernanceCandidateTests.Run();
        _passed += AgentGovernanceContractTests.Run();
        _passed += PortableConfigTests.Run();
        _passed += ErrorClassifierTests.Run();
        _passed += LifecycleContractTests.Run();
        _passed += StreamContractTests.Run();
        var spec04Root = Spec04Paths.FindRepoRoot();
        _passed += Spec04GovernanceChecks.Run(spec04Root);
        _passed += Spec04ConfigVectorChecks.Run(spec04Root);
        _passed += Spec04DelegationInputChecks.Run();
        _passed += Spec04DelegationVectorChecks.Run(spec04Root);
        _passed += Spec04LifecycleChecks.Run(spec04Root);
        _passed += Spec05CorrelationChecks.Run(spec04Root);
        _passed += Spec05CorrelationCorChecks.Run(spec04Root);
        _passed += LifecycleOtelTests.Run();
        Console.WriteLine($"C# core tests passed ({_passed})");
        return 0;
    }

    private static void TestToolCallJson()
    {
        var call = ToolCallParser.Parse("{\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}");
        Check(call != null, "json tool call");
        Check(call!.Name == "echo", "tool name");
        Check(call.Input["text"]?.GetValue<string>() == "hi", "tool input");
    }

    private static void TestToolCallStrip()
    {
        var text = ToolCallParser.StripMarkup(
            "hello<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>world");
        Check(text == "helloworld", "strip markup");
    }

    private static void TestJsonSchema()
    {
        var schema = Json.Parse("{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}");
        var errors = JsonSchema.Validate(schema, new JsonObject());
        Check(errors.Count == 1 && errors[0].Path == "$.name", "schema required path");
        Check(JsonSchema.Validate(schema, new JsonObject { ["name"] = "ok" }).Count == 0, "schema valid");
        var unicodeSchema = Json.Parse("{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}");
        Check(JsonSchema.Validate(unicodeSchema, JsonValue.Create("你好")).Count == 0, "schema unicode two");
        Check(JsonSchema.Validate(unicodeSchema, JsonValue.Create("你")).Count == 1, "schema unicode one");
        var integerSchema = Json.Parse("{\"type\":\"integer\"}");
        Check(JsonSchema.Validate(integerSchema, JsonValue.Create(2.0)).Count == 0, "schema integer");
        Check(JsonSchema.Validate(integerSchema, JsonValue.Create(2.5)).Count == 1, "schema integer fraction");
        var untypedEnum = Json.Parse("{\"enum\":[\"a\",null,{\"x\":1},[1]]}");
        Check(JsonSchema.Validate(untypedEnum, JsonValue.Create("a")).Count == 0, "schema untyped enum string");
        Check(JsonSchema.Validate(untypedEnum, null).Count == 0, "schema untyped enum null");
        Check(JsonSchema.Validate(untypedEnum, Json.Parse("{\"x\":1.0}")).Count == 0, "schema untyped enum object");
        Check(JsonSchema.Validate(untypedEnum, Json.Parse("[1.0]")).Count == 0, "schema untyped enum array");
        Check(JsonSchema.Validate(untypedEnum, JsonValue.Create("b")).Count == 1, "schema untyped enum reject");
        Check(JsonSchema.Validate(Json.Parse("{\"enum\":[]}"), JsonValue.Create("b")).Count == 0, "schema empty enum unset");
        Check(JsonSchema.Validate(Json.Parse("{\"type\":\"object\",\"enum\":[{\"x\":1}]}"), Json.Parse("{\"x\":1.0}")).Count == 0,
            "schema object enum");
        Check(JsonSchema.Validate(Json.Parse("{\"type\":\"number\",\"enum\":[1]}"), JsonValue.Create(1.0)).Count == 0,
            "schema numeric enum equality");
        Check(JsonSchema.Validate(Json.Parse("{\"type\":\"number\",\"minimum\":1.5}"), JsonValue.Create(1)).Count == 1,
            "schema fractional minimum");
        foreach (var raw in new[]
        {
            "[]", "{\"type\":42}", "{\"required\":true}", "{\"properties\":[]}",
            "{\"items\":false}", "{\"minimum\":\"x\"}", "{\"minLength\":1.5}",
            "{\"properties\":{\"absent\":{\"type\":42}}}",
        })
        {
            var rejected = false;
            try
            {
                JsonSchema.Validate(Json.Parse(raw), null);
            }
            catch (ArgumentException)
            {
                rejected = true;
            }
            Check(rejected, $"malformed schema accepted: {raw}");
        }
        Check(ValidPattern("^a+$", "aaa"), "simple pattern");
        Check(!ValidPattern("^a+$", "aaa\n"), "end anchor newline");
        Check(ValidPattern("^.$", "\U0001F600"), "dot unicode");
        Check(!ValidPattern("^.$", "\n"), "dot newline");
        Check(ValidPattern("^\\d+$", "123"), "ascii digit");
        Check(!ValidPattern("^\\d+$", "\u0663"), "unicode digit");
        Check(ValidPattern("^\\w+$", "abc_1"), "ascii word");
        Check(!ValidPattern("^\\w+$", "\u00e9"), "unicode word");
        Check(ValidPattern("^\\bword\\b$", "word"), "word boundary");
        Check(!ValidPattern("^\\bword\\b$", "xword"), "word boundary inside");
        Check(ValidPattern("^(foo|bar)+$", "foobar"), "alternation pattern");
        Check(!ValidPattern("^(foo|bar)+$", "foobaz"), "alternation reject");
        Check(ValidPattern("^(?:ab)+$", "abab"), "noncapturing group");
        Check(ValidPattern("^[\\x41-\\x43]+$", "ABC"), "escaped class range");
        Check(ValidPattern("^[\\d]+$", "123"), "escaped class shorthand");
        Check(ValidPattern("^[^\\d]+$", "abc"), "negated class shorthand");
        Check(ValidPattern("^[a-\u00e9]+$", "b\u00e9"), "unicode class range high");
        Check(ValidPattern("^[^a]$", "\u00e9"), "negated class unicode");
        Check(ValidPattern("^a+a+a+b$", "aaab"), "disjoint quantifier separator");
        Check(ValidPattern("^a{1,1000}$", new string('a', 1000)), "repeat upper bound");
        Check(ValidPattern("^a+?$", "aaa"), "lazy quantifier");
        Check(ValidPattern("^a\\.b$", "a.b"), "escaped dot");
        foreach (var pattern in new[]
        {
            "(a+)+$", "(a*)*", "(a|a)+$", "(a|aa)+$", "(a?)+",
            "(\\w+|\\d+)+$", "a+a+a+a+b", "(a{2,3})+",
            new string('(', 40) + "a" + new string(')', 40),
        })
        {
            var patternErrors = JsonSchema.Validate(
                Json.Parse($"{{\"type\":\"string\",\"pattern\":{JsonSerializer.Serialize(pattern)}}}"),
                JsonValue.Create("aaaa"));
            Check(patternErrors.Count == 1 && patternErrors[0].Message.StartsWith("invalid pattern"),
                $"pathological pattern accepted: {pattern}");
        }
        foreach (var pattern in new[]
        {
            "a(?=b)", "(?<!a)b", "(a)\\1", "(?i)a", "[[:alpha:]]",
            "a++", "\\q", "\\p{L}", "\\P{L}", "\\A", "a\\z", "\\v",
            "\\a", "\\x{41}", "a{1001}", "a**", "(?:a", "a)",
        })
        {
            var patternErrors = JsonSchema.Validate(
                Json.Parse($"{{\"type\":\"string\",\"pattern\":{JsonSerializer.Serialize(pattern)}}}"),
                JsonValue.Create("a"));
            Check(patternErrors.Count == 1 && patternErrors[0].Message.StartsWith("invalid pattern"),
                $"unsupported pattern accepted: {pattern}");
        }
    }

    private static bool ValidPattern(string pattern, string value)
    {
        var schema = Json.Parse(
            $"{{\"type\":\"string\",\"pattern\":{JsonSerializer.Serialize(pattern)}}}");
        return JsonSchema.Validate(schema, JsonValue.Create(value)).Count == 0;
    }

    private static void TestContextEstimate()
    {
        var messages = new List<Message>
        {
            Message.Text(Roles.System, "sys"),
            Message.Text(Roles.User, "message 0"),
            Message.Text(Roles.User, "message 1"),
        };
        Check(ContextEstimator.EstimateTokens(messages) == 16, "context estimate");
    }

    private static void TestContextCompaction()
    {
        var messages = new List<Message> { Message.Text(Roles.System, "sys") };
        for (var index = 0; index < 10; index++)
        {
            messages.Add(Message.Text(Roles.User, $"message {index}"));
        }
        var (output, ok) = new ContextBudget(30, 2).Compact(messages);
        Check(ok, "compact ok");
        Check(ContextEstimator.EstimateTokens(output) == 25, "compact tokens");
        Check(output.Count == 3, "compact size");
    }

    private static void TestMemoryOrdering()
    {
        var store = new InMemoryMemoryStore();
        store.Put("s1", new MemoryRecord { Id = "m1", Content = "Alpha", CreatedAt = "2026-01-01T00:00:00Z" });
        store.Put("s1", new MemoryRecord { Id = "m2", Content = "beta", CreatedAt = "2026-01-02T00:00:00Z" });
        var found = store.Search("s1", "alpha", 10);
        Check(found.Count == 1 && found[0].Id == "m1", "memory search");
    }

    private static void TestCheckpointAllowlist()
    {
        var allow = new CheckpointAllowlist();
        allow.Register("spec.payload");
        var encoded = allow.Marshal("spec.payload", new JsonObject { ["value"] = "x" });
        var decoded = allow.Unmarshal(encoded);
        Check(decoded?["value"]?.GetValue<string>() == "x", "checkpoint roundtrip");
        var rejected = false;
        try
        {
            allow.Marshal("spec.missing", new JsonObject());
        }
        catch (PraxoException ex) when (ex.Code == "CHECKPOINT_TYPE_NOT_ALLOWED")
        {
            rejected = true;
        }
        Check(rejected, "checkpoint rejects unregistered");
    }

    private static void TestPiiRedaction()
    {
        Check(PiiRedactor.Defaults().Redact("email a@b.com") == "email [REDACTED:email]", "pii redaction");

        var original = new JsonObject
        {
            ["email"] = "a@b.com",
            ["nested"] = new JsonObject { ["ssn"] = "123-45-6789" },
        };
        var request = Request.Of(new[]
        {
            new Message
            {
                Role = "assistant",
                ToolCalls = new List<ToolCall>
                {
                    new() { Id = "call-1", Name = "lookup", Arguments = original },
                },
            },
        });
        var call = new ModelCall { RunId = "r1", SessionId = "s1", Request = request };
        new PiiMiddleware(PiiRedactor.Defaults()).BeforeModel(call);
        var redacted = call.Request.Messages[0].ToolCalls[0].Arguments;
        Check(redacted["email"]?.GetValue<string>() == "[REDACTED:email]", "pii tool-call email");
        Check(
            (redacted["nested"] as JsonObject)?["ssn"]?.GetValue<string>() == "[REDACTED:ssn]",
            "pii nested tool-call ssn");
        Check(original["email"]?.GetValue<string>() == "a@b.com", "pii caller arguments unchanged");

        var imageBlock = new ContentBlock
        {
            Type = "image",
            Text = "email a@b.com",
            ImageUrl = "https://example.com/a.png?sig=secret",
            Data = "base64data",
        };
        var blockCall = new ModelCall
        {
            RunId = "r1",
            SessionId = "s1",
            Request = Request.Of(new[]
            {
                new Message
                {
                    Role = "user",
                    Content = "email a@b.com",
                    ContentBlocks = new List<ContentBlock> { imageBlock },
                },
            }),
        };
        new PiiMiddleware(
            PiiRedactor.Defaults(),
            new PiiBlockPolicy(PiiFieldPolicy.Drop, PiiFieldPolicy.Keep)).BeforeModel(blockCall);
        var dropped = blockCall.Request.Messages[0].ContentBlocks[0];
        Check(dropped.ImageUrl == null, "pii block image_url dropped");
        Check(dropped.Data == "base64data", "pii block data kept");
        Check(dropped.Text == "email [REDACTED:email]", "pii block text redacted");
        Check(
            imageBlock.ImageUrl == "https://example.com/a.png?sig=secret",
            "pii block caller unchanged");

        var rejectCall = new ModelCall
        {
            RunId = "r1",
            SessionId = "s1",
            Request = Request.Of(new[]
            {
                new Message
                {
                    Role = "user",
                    Content = "email a@b.com",
                    ContentBlocks = new List<ContentBlock> { imageBlock },
                },
            }),
        };
        var rejectedBlock = false;
        try
        {
            new PiiMiddleware(
                PiiRedactor.Defaults(),
                new PiiBlockPolicy(PiiFieldPolicy.Keep, PiiFieldPolicy.Reject))
                .BeforeModel(rejectCall);
        }
        catch (PraxoException ex) when (ex.Code == "POLICY_ERROR")
        {
            rejectedBlock = true;
        }
        Check(rejectedBlock, "pii block data rejected");

        Event? delivered = null;
        var sink = new PiiRedactedSink(
            new DelegateSink(ev => delivered = ev),
            PiiRedactor.Defaults());
        var piiEvent = new Event("tool", "s1")
        {
            RunId = "r1",
            Data = new JsonObject
            {
                ["email"] = "a@b.com",
                ["nested"] = new JsonObject { ["note"] = "ssn 123-45-6789" },
            },
        };
        sink.Emit(piiEvent);
        Check(piiEvent.Data?["email"]?.GetValue<string>() == "a@b.com", "pii sink original unchanged");
        Check(
            delivered?.Data?["email"]?.GetValue<string>() == "[REDACTED:email]",
            "pii sink email redacted");
        Check(
            (delivered?.Data?["nested"] as JsonObject)?["note"]?.GetValue<string>()
                == "ssn [REDACTED:ssn]",
            "pii sink nested redacted");
        Check(delivered?.Type == "tool" && delivered?.SessionId == "s1"
            && delivered?.RunId == "r1", "pii sink metadata preserved");

        JsonNode deep = new JsonObject { ["email"] = "a@b.com" };
        for (var i = 0; i < 34; i += 1)
        {
            deep = new JsonObject { ["nested"] = deep };
        }
        var many = new JsonObject();
        var items = new JsonArray();
        for (var i = 0; i < 4096; i += 1)
        {
            items.Add(JsonValue.Create("x"));
        }
        many["items"] = items;
        var large = new JsonObject { ["value"] = new string('x', (1 << 20) + 1) };
        foreach (var data in new[] { deep, many, large })
        {
            var boundedCalled = false;
            var boundedSink = new PiiRedactedSink(
                new DelegateSink(_ => boundedCalled = true),
                PiiRedactor.Defaults());
            var boundedEvent = new Event("tool", "s1")
            {
                RunId = "r1",
                Data = (JsonObject)data,
            };
            var boundedRejected = false;
            try
            {
                boundedSink.Emit(boundedEvent);
            }
            catch (PraxoException ex) when (ex.Code == "POLICY_ERROR")
            {
                boundedRejected = true;
            }
            Check(boundedRejected, "pii sink bounded data rejected");
            Check(!boundedCalled, "pii sink not called after rejection");
        }
    }

    private static void TestCallLimit()
    {
        var modelLimit = new CallLimitMiddleware(1, 0);
        var modelCall = new ModelCall { RunId = "r1" };
        modelLimit.BeforeModel(modelCall);
        var rejected = false;
        try
        {
            modelLimit.BeforeModel(modelCall);
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_MODEL_CALL_LIMIT")
        {
            rejected = true;
        }
        Check(rejected, "model call limit");

        var toolLimit = new CallLimitMiddleware(0, 1);
        var toolCall = new MiddlewareToolCall { RunId = "r2" };
        toolLimit.BeforeTool(toolCall);
        rejected = false;
        try
        {
            toolLimit.BeforeTool(toolCall);
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_TOOL_CALL_LIMIT")
        {
            rejected = true;
        }
        Check(rejected, "tool call limit");

        var isolated = new CallLimitMiddleware(1, 0);
        var first = new ModelCall { RunId = "run-1" };
        var second = new ModelCall { RunId = "run-2" };
        isolated.BeforeModel(first);
        isolated.BeforeModel(second);
        rejected = false;
        try
        {
            isolated.BeforeModel(first);
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_MODEL_CALL_LIMIT")
        {
            rejected = true;
        }
        Check(rejected, "call limit state is isolated by run");

        var failed = new CallLimitMiddleware(1, 0);
        var failedRun = new ModelCall { RunId = "failed" };
        failed.BeforeRun(new RunState { RunId = "failed" });
        failed.BeforeModel(failedRun);
        failed.AfterRun(null, new PraxoException("RUN_FAILED", "run failed"));
        rejected = false;
        try
        {
            failed.BeforeModel(failedRun);
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_MODEL_CALL_LIMIT")
        {
            rejected = true;
        }
        Check(!rejected, "call limit releases failed run state");
    }

    private static void TestCapacityFailClosed()
    {
        var options = new AgentOptions.Legacy(new StaticModel("done"))
        {
            SystemPrompt = new string('x', 1000),
            Context = new ContextBudget(10, 0),
        };
        var rejected = false;
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_CONTEXT_BUDGET")
        {
            rejected = true;
        }
        Check(rejected, "capacity fail closed");
    }

    private static void TestPluginValidation()
    {
        var manifest = Plugin.ParseManifest(
            "{\"schemaVersion\":1,\"id\":\"com.example.echo\",\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\",\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},\"protocol\":\"jsonrpc-2\",\"capabilities\":[],\"permissions\":{},\"limits\":{},\"health\":{},\"isolation\":\"process\"}");
        Check(manifest.Id == "com.example.echo", "plugin manifest");
    }

    private static void TestPluginProcessHost()
    {
        var fixture = Path.Combine(AppContext.BaseDirectory, "fixtures", "process_plugin.py");
        var config = new PluginProcessConfig
        {
            PluginId = "com.example.echo",
            Path = PythonExecutable(),
            Args = new List<string> { fixture },
            InvokeTimeout = TimeSpan.FromSeconds(2),
            GracePeriod = TimeSpan.FromSeconds(2),
        };
        using (var host = new PluginProcessHost(config))
        {
            host.Start();
            Check(host.IsActive, "plugin process active");
            var payload = Encoding.UTF8.GetBytes("{\"text\":\"hi\"}");
            Check(host.Invoke("tool.provider", "echo", payload).SequenceEqual(payload),
                "plugin process echo");
            try
            {
                host.Invoke("tool.provider", "denied");
                throw new InvalidOperationException("expected capability denial");
            }
            catch (PluginProcessException error)
            {
                Check(error.Code == "CAPABILITY_DENIED", "plugin process denied");
            }
        }

        var isolated = new PluginProcessConfig
        {
            PluginId = "com.example.echo",
            Path = config.Path,
            Args = config.Args,
            InvokeTimeout = TimeSpan.FromSeconds(2),
            GracePeriod = TimeSpan.FromSeconds(2),
        };
        using (var host = new PluginProcessHost(isolated))
        {
            host.Start();
            Check(host.Invoke("tool.provider", "env",
                Encoding.UTF8.GetBytes("PATH")).Length == 0,
                "plugin default environment isolated");
            Check(host.Invoke("tool.provider", "env",
                Encoding.UTF8.GetBytes("PRAXOVELA_PLUGIN_TOKEN")).Length > 0,
                "plugin token environment present");
        }
        var explicitConfig = new PluginProcessConfig
        {
            PluginId = "com.example.echo",
            Path = config.Path,
            Args = config.Args,
            Env = new Dictionary<string, string> { ["PRAXO_TEST_ENV"] = "replaced" },
            InvokeTimeout = TimeSpan.FromSeconds(2),
            GracePeriod = TimeSpan.FromSeconds(2),
        };
        using (var host = new PluginProcessHost(explicitConfig))
        {
            host.Start();
            Check(Encoding.UTF8.GetString(host.Invoke("tool.provider", "env",
                Encoding.UTF8.GetBytes("PRAXO_TEST_ENV"))) == "replaced",
                "plugin explicit environment present");
            Check(host.Invoke("tool.provider", "env",
                Encoding.UTF8.GetBytes("PATH")).Length == 0,
                "plugin parent environment excluded");
        }
        using (var host = new PluginProcessHost(isolated))
        {
            host.Start();
            var tasks = Enumerable.Range(0, 8).Select(index => Task.Run(() =>
            {
                var payload = Encoding.UTF8.GetBytes($"{{\"text\":\"worker-{index}\"}}");
                return (index, payload: host.Invoke("tool.provider", "echo", payload));
            })).ToArray();
            Check(Task.WaitAll(tasks, TimeSpan.FromSeconds(10)), "plugin concurrent calls bounded");
            foreach (var task in tasks)
            {
                var expected = Encoding.UTF8.GetBytes($"{{\"text\":\"worker-{task.Result.index}\"}}");
                Check(task.Result.payload.SequenceEqual(expected), "plugin concurrent response matched");
            }
        }

        var idle = new PluginProcessHost(config);
        try
        {
            idle.Invoke("tool.provider", "echo");
            throw new InvalidOperationException("expected not active");
        }
        catch (PluginProcessException error)
        {
            Check(error.Code == "NOT_ACTIVE", "plugin process not active");
        }

        var slow = new PluginProcessConfig
        {
            PluginId = "com.example.echo",
            Path = config.Path,
            Args = config.Args,
            InvokeTimeout = TimeSpan.FromMilliseconds(200),
        };
        using var slowHost = new PluginProcessHost(slow);
        slowHost.Start();
        try
        {
            slowHost.Invoke("tool.provider", "block");
            throw new InvalidOperationException("expected timeout");
        }
        catch (PluginProcessException error)
        {
            Check(error.Code == "TIMEOUT", "plugin process timeout");
        }
        var stalled = new PluginProcessConfig
        {
            PluginId = "com.example.echo",
            Path = config.Path,
            Args = new List<string>(config.Args) { "--stall-write" },
            StartTimeout = TimeSpan.FromSeconds(2),
            InvokeTimeout = TimeSpan.FromMilliseconds(200),
            MaxFrameBytes = 16 << 20,
        };
        using var stalledHost = new PluginProcessHost(stalled);
        stalledHost.Start();
        var started = System.Diagnostics.Stopwatch.StartNew();
        try
        {
            stalledHost.Invoke("tool.provider", "echo", new byte[8 << 20]);
            throw new InvalidOperationException("expected write timeout");
        }
        catch (PluginProcessException error)
        {
            Check(error.Code == "TIMEOUT", "plugin process write timeout");
            Check(started.Elapsed < TimeSpan.FromSeconds(2), "plugin write timeout bounded");
        }
    }
    private static string PythonExecutable()
    {
        var configured = Environment.GetEnvironmentVariable("PYTHON");
        if (!string.IsNullOrEmpty(configured))
        {
            return configured;
        }
        var names = OperatingSystem.IsWindows()
            ? new[] { "python.exe", "python3.exe" }
            : new[] { "python3", "python" };
        foreach (var directory in (Environment.GetEnvironmentVariable("PATH") ?? "")
                     .Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (var name in names)
            {
                var candidate = Path.Combine(directory, name);
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }
        }
        return "python";
    }

    private static void TestPolicy()
    {
        var root = Path.Combine(Path.GetTempPath(), $"praxo-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(root);
        try
        {
            var allowedRoot = Path.Combine(root, "root");
            var outside = Path.Combine(root, "outside");
            Directory.CreateDirectory(allowedRoot);
            Directory.CreateDirectory(outside);
            var checker = new PathChecker(new[] { new PathGrant { Root = allowedRoot, Access = "readwrite" } });
            Check(checker.Check(Path.Combine(allowedRoot, "a.txt"), "read").Allowed, "policy allows inside");
            Check(!checker.Check(Path.Combine(root, "root-evil", "x.txt"), "read").Allowed, "policy denies sibling");
            Check(!checker.Check(Path.Combine(outside, "x.txt"), "read").Allowed, "policy denies outside");
            var emptyRejected = false;
            try
            {
                new PathChecker(new[] { new PathGrant { Root = "", Access = "read" } });
            }
            catch (PraxoException error) when (error.Code == "POLICY_ERROR")
            {
                emptyRejected = true;
            }
            Check(emptyRejected, "policy rejects empty root");
            if (!OperatingSystem.IsWindows())
            {
                var rootChecker = new PathChecker(new[] { new PathGrant { Root = "/", Access = "read" } });
                Check(rootChecker.Check("/outside", "read").Allowed, "policy permits root descendants");
            }
            var link = Path.Combine(allowedRoot, "link");
            var linked = false;
            try
            {
                Directory.CreateSymbolicLink(link, outside);
                linked = true;
            }
            catch (Exception)
            {
                try
                {
                    File.CreateSymbolicLink(link, outside);
                    linked = true;
                }
                catch (Exception)
                {
                    linked = false;
                }
            }
            if (linked)
            {
                Check(!checker.Check(Path.Combine(link, "x.txt"), "read").Allowed, "policy denies symlink escape");
            }
        }
        finally
        {
            Directory.Delete(root, true);
        }
    }

    private static void TestSafeDefaults()
    {
        var model = new StaticModel("hello");
        var missingPolicy = false;
        try
        {
            _ = new Agent(new AgentOptions.Legacy(model) { RequirePolicy = true });
        }
        catch (InvalidOperationException error)
        {
            missingPolicy = error.Message.Contains("require policy");
        }
        Check(missingPolicy, "require policy guard");

        var missingScope = false;
        try
        {
            _ = new Agent(new AgentOptions.Legacy(model) { RequireToolScope = true });
        }
        catch (InvalidOperationException error)
        {
            missingScope = error.Message.Contains("require tool scope");
        }
        Check(missingScope, "require tool scope guard");

        var guarded = new Agent(new AgentOptions.Legacy(model)
        {
            AllowedTools = new List<string> { "echo" },
            Policy = new AllowAllPolicy(),
            RequirePolicy = true,
            RequireToolScope = true,
        });
        Check(guarded != null, "safe defaults explicit configuration");
    }

    private sealed class AllowAllPolicy : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action) => new() { Allowed = true };
    }

    private static void TestAgentDirect()
    {
        var model = new StaticModel("hello");
        var agent = new Agent(new AgentOptions.Legacy(model));
        var result = agent.Run(new Session("s1"), "hello");
        Check(result.Output == "hello" && result.Steps == 1, "agent direct answer");
    }

    private static void TestAgentToolLoop()
    {
        var calls = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args =>
        {
            calls++;
            return args.DeepClone();
        }));
        var model = new ScriptedToolModel();
        var agent = new Agent(new AgentOptions.Legacy(model)
        {
            Tools = registry,
            MaxSteps = 8,
        });
        var result = agent.Run(new Session("s1"), "use the tool");
        Check(result.Output == "done" && result.Steps == 2 && calls == 1, "agent tool loop");
    }

    private static void TestFinalArguments()
    {
        var invoked = new List<JsonObject>();
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args =>
        {
            invoked.Add((JsonObject)args.DeepClone());
            return args.DeepClone();
        }));
        var policy = new RecordingPolicy();
        var middleware = new MutatingMiddleware
        {
            Mutate = call => call.Call.Arguments = new JsonObject { ["text"] = "mutated" },
        };
        var options = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = policy,
        };
        options.Middleware.Add(middleware);
        var result = new Agent(options).Run(new Session("s1"), "go");
        var toolActions = policy.Actions.Where(action => action.Kind == "tool.invoke").ToList();
        Check(result.Output == "done" && invoked.Count == 1, "final arguments effect");
        Check(toolActions.Count == 2, "final arguments reauthorized");
        Check(toolActions[0].Arguments?["text"]?.GetValue<string>() == "hi", "original arguments authorized");
        Check(toolActions[1].Arguments?["text"]?.GetValue<string>() == "mutated", "final arguments authorized");
        Check(invoked[0]["text"]?.GetValue<string>() == "mutated", "final arguments invoked");
    }

    private static void TestFinalName()
    {
        var echoCalls = 0;
        var otherCalls = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args => { echoCalls++; return args.DeepClone(); }));
        registry.Register(new FuncTool("other", "Other", args => { otherCalls++; return args.DeepClone(); }));
        var policy = new RecordingPolicy();
        var middleware = new MutatingMiddleware
        {
            Mutate = call => call.Call.Name = "other",
        };
        var options = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = policy,
        };
        options.Middleware.Add(middleware);
        new Agent(options).Run(new Session("s1"), "go");
        var toolActions = policy.Actions.Where(action => action.Kind == "tool.invoke").ToList();
        Check(echoCalls == 0 && otherCalls == 1, "final name uses final tool");
        Check(toolActions.Count == 2
            && toolActions[0].ToolName == "echo"
            && toolActions[1].ToolName == "other", "final name authorized");

        var deniedCalls = 0;
        var deniedRegistry = new ToolRegistry();
        deniedRegistry.Register(new FuncTool("echo", "Echo", args => args.DeepClone()));
        deniedRegistry.Register(new FuncTool("other", "Other", args =>
        {
            deniedCalls++;
            return args.DeepClone();
        }));
        var deniedMiddleware = new MutatingMiddleware
        {
            Mutate = call => call.Call.Name = "other",
        };
        var deniedOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = deniedRegistry,
            AllowedTools = new List<string> { "echo" },
        };
        deniedOptions.Middleware.Add(deniedMiddleware);
        var denied = false;
        try
        {
            new Agent(deniedOptions).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_TOOL_NOT_ALLOWED")
        {
            denied = true;
        }
        Check(denied && deniedCalls == 0, "final name checks allowlist");
    }

    private static void TestUnchangedSingleAuthorization()
    {
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args => args.DeepClone()));
        var policy = new RecordingPolicy();
        var middleware = new MutatingMiddleware();
        var options = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = policy,
        };
        options.Middleware.Add(middleware);
        new Agent(options).Run(new Session("s1"), "go");
        var toolActions = policy.Actions.Where(action => action.Kind == "tool.invoke").ToList();
        Check(toolActions.Count == 1, "unchanged call authorized once");
    }

    private static void TestInitialDenial()
    {
        var toolCalls = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args =>
        {
            toolCalls++;
            return args.DeepClone();
        }));
        var policy = new RecordingPolicy
        {
            Handler = action => action.Kind == "tool.invoke"
                ? Decision.Deny("blocked")
                : Decision.Allow("ok"),
        };
        var middleware = new MutatingMiddleware();
        var options = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = policy,
        };
        options.Middleware.Add(middleware);
        var denied = false;
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_POLICY_DENIED")
        {
            denied = true;
        }
        Check(denied && middleware.BeforeToolCalls == 0 && toolCalls == 0,
            "initial denial prevents middleware and effect");
    }

    private static void TestHitl()
    {
        var calls = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args =>
        {
            calls++;
            return args.DeepClone();
        }));
        var options = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            OnInterruptDecision = new HitlHandler(_ => new InterruptDecision
            {
                Action = InterruptAction.Approve,
            }),
        };
        options.InterruptOn.Add("echo");
        var result = new Agent(options).Run(new Session("s1"), "go");
        Check(result.Output == "done" && calls == 1,
            "hitl approve runs the tool");

        calls = 0;
        var policy = new RecordingPolicy();
        var editOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = policy,
            OnInterruptDecision = new HitlHandler(_ => new InterruptDecision
            {
                Action = InterruptAction.Edit,
                Arguments = new JsonObject { ["value"] = "edited" },
            }),
        };
        editOptions.InterruptOn.Add("echo");
        new Agent(editOptions).Run(new Session("s1"), "go");
        var toolActions = policy.Actions.Where(action => action.Kind == "tool.invoke").ToList();
        Check(calls == 1 && toolActions.Count == 2,
            "hitl edit reauthorizes final arguments");

        calls = 0;
        var rejected = false;
        var rejectOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            OnInterruptDecision = new HitlHandler(_ => new InterruptDecision
            {
                Action = InterruptAction.Reject,
                Reason = "not allowed",
            }),
        };
        rejectOptions.InterruptOn.Add("echo");
        try
        {
            new Agent(rejectOptions).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_APPROVAL_DENIED")
        {
            rejected = true;
        }
        Check(rejected && calls == 0, "hitl reject prevents effects");

        var unhandled = false;
        var unhandledOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
        };
        unhandledOptions.InterruptOn.Add("echo");
        try
        {
            new Agent(unhandledOptions).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_INTERRUPT_UNHANDLED")
        {
            unhandled = true;
        }
        Check(unhandled && calls == 0, "hitl requires a handler");

        var sink = new RecordingSink();
        var eventOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Events = sink,
            OnInterruptDecision = new HitlHandler(_ => new InterruptDecision
            {
                Action = InterruptAction.Approve,
            }),
        };
        eventOptions.InterruptOn.Add("echo");
        new Agent(eventOptions).Run(new Session("s1"), "go");
        Check(sink.Events.Count(item => item.Type == "tool.interrupt") == 1,
            "hitl emits tool.interrupt");

        calls = 0;
        var mutated = false;
        var mutationOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            Policy = new RecordingPolicy(),
            OnInterruptDecision = new HitlHandler(interrupt =>
            {
                interrupt.Call.Arguments["text"] = "blocked";
                return new InterruptDecision { Action = InterruptAction.Approve };
            }),
        };
        mutationOptions.InterruptOn.Add("echo");
        try
        {
            new Agent(mutationOptions).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_APPROVAL_DENIED"
            && ex.Message.Contains("changed after approval"))
        {
            mutated = true;
        }
        Check(mutated && calls == 0, "hitl approval cannot mutate call");

        calls = 0;
        var booleanMutated = false;
        var booleanOptions = new AgentOptions.Legacy(new ScriptedToolModel())
        {
            Tools = registry,
            OnInterrupt = new HitlApproval(interrupt =>
            {
                interrupt.Call.Arguments["text"] = "blocked";
                return true;
            }),
        };
        booleanOptions.InterruptOn.Add("echo");
        try
        {
            new Agent(booleanOptions).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_APPROVAL_DENIED")
        {
            booleanMutated = true;
        }
        Check(booleanMutated && calls == 0,
            "hitl boolean approval cannot mutate call");
    }

    private static void TestStartupCleanup()
    {
        var calls = new List<string>();
        var sink = new RecordingSink();
        var first = new LifecycleMiddleware
        {
            Before = () => calls.Add("first.before"),
            After = (_, _) => calls.Add("first.after"),
        };
        var second = new LifecycleMiddleware
        {
            Before = () =>
            {
                calls.Add("second.before");
                throw new PraxoException("STARTUP_FAILED", "startup failed");
            },
            After = (_, _) => calls.Add("second.after"),
        };
        var third = new LifecycleMiddleware
        {
            Before = () => calls.Add("third.before"),
            After = (_, _) => calls.Add("third.after"),
        };
        var options = new AgentOptions.Legacy(new StaticTestModel()) { Events = sink };
        options.Middleware.Add(first);
        options.Middleware.Add(second);
        options.Middleware.Add(third);
        var failure = "";
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "STARTUP_FAILED")
        {
            failure = ex.Message;
        }
        Check(failure == "startup failed", "startup failure preserved");
        Check(calls.SequenceEqual(new[]
        {
            "first.before", "second.before", "first.after", "second.after",
        }), "startup cleanup order");
        Check(sink.Events.Count == 0, "startup emits no run events");
    }

    private static void TestStartupEventCleanup()
    {
        var calls = new List<string>();
        var events = new List<string>();
        var options = new AgentOptions.Legacy(new FailingTestModel("model must not run"));
        options.Events = new DelegateSink(@event =>
        {
            events.Add(@event.Type);
            if (@event.Type == "run.started")
            {
                throw new PraxoException("SINK_FAILED", "sink unavailable");
            }
        });
        options.Middleware.Add(new LifecycleMiddleware
        {
            Before = () => calls.Add("acquire"),
            After = (_, error) => calls.Add($"release:{error?.Code}"),
        });
        var failure = "";
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex)
        {
            failure = ex.Message;
        }
        Check(failure == "sink unavailable", "startup event failure preserved");
        Check(calls.SequenceEqual(new[] { "acquire", "release:SINK_FAILED" }),
            "startup event cleanup");
        Check(events.SequenceEqual(new[] { "run.started", "run.failed" }),
            "startup event failure events");
    }

    private static void TestRunIdsUnique()
    {
        var ids = new System.Collections.Concurrent.ConcurrentDictionary<string, bool>();
        var options = new AgentOptions.Legacy(new StaticTestModel());
        options.Events = new DelegateSink(@event =>
        {
            if (@event.Type == "run.started"
                && !ids.TryAdd(@event.RunId!, true))
            {
                throw new PraxoException("DUPLICATE_RUN_ID", "duplicate run id");
            }
        });
        var agent = new Agent(options);
        var tasks = Enumerable.Range(0, 2000)
            .Select(_ => Task.Run(() => agent.Run(new Session("s1"), "go")))
            .ToArray();
        Task.WaitAll(tasks);
        Check(ids.Count == 2000, "unique run ids: " + ids.Count);
    }

    private static void TestExecutionCorrelation()
    {
        static bool Matches(ExecutionCorrelation? item, ExecutionCorrelation expected)
            => item != null
                && item.RunId == expected.RunId
                && item.RootRunId == expected.RootRunId
                && item.ParentRunId == expected.ParentRunId
                && item.SessionId == expected.SessionId;

        Check(ExecutionCorrelation.Current == null, "execution correlation starts absent");
        var policySeen = new List<ExecutionCorrelation?>();
        var middlewareSeen = new List<ExecutionCorrelation?>();
        var modelSeen = new List<ExecutionCorrelation?>();
        var toolSeen = new List<ExecutionCorrelation?>();
        var step = 0;
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "Echo", args =>
        {
            toolSeen.Add(ExecutionCorrelation.Current);
            return args.DeepClone();
        }));
        var options = new AgentOptions.Legacy(new DelegateModel(request =>
        {
            modelSeen.Add(ExecutionCorrelation.Current);
            if (step++ == 0)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall { Id = "c1", Name = "echo", Arguments = new JsonObject { ["text"] = "hi" } },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        }))
        {
            Tools = registry,
            Policy = new RecordingPolicy
            {
                Handler = action =>
                {
                    policySeen.Add(ExecutionCorrelation.Current);
                    return Decision.Allow("ok");
                },
            },
        };
        options.Middleware.Add(new LifecycleMiddleware
        {
            Before = () => middlewareSeen.Add(ExecutionCorrelation.Current),
        });
        var result = new Agent(options).Run(new Session("parent-session"), "go");
        Check(ExecutionCorrelation.Current == null, "execution correlation restored after run");
        var correlation = modelSeen[0];
        Check(correlation != null && correlation.RunId == result.RunId, "correlation run id");
        Check(correlation!.RootRunId == result.RunId && correlation.ParentRunId == "",
            "root correlation linkage");
        Check(correlation.SessionId == "parent-session", "root correlation session");
        Check(modelSeen.All(item => Matches(item, correlation)), "model sees correlation");
        Check(policySeen.Count > 0 && policySeen.All(item => Matches(item, correlation)),
            "policy sees correlation");
        Check(middlewareSeen.Count > 0 && middlewareSeen.All(item => Matches(item, correlation)),
            "middleware sees correlation");
        Check(toolSeen.Count == 1 && toolSeen.All(item => Matches(item, correlation)),
            "tool sees correlation");

        var childSeen = new List<ExecutionCorrelation?>();
        var childResult = default(RunResult);
        var parentSeen = new List<ExecutionCorrelation?>();
        var parentAfterChild = new List<ExecutionCorrelation?>();
        var childModel = new DelegateModel(request =>
        {
            childSeen.Add(ExecutionCorrelation.Current);
            return new Response { Message = Message.Assistant("child") };
        });
        var childAgent = new Agent(new AgentOptions.Legacy(childModel));
        var childStep = 0;
        var parentModel = new DelegateModel(request =>
        {
            parentSeen.Add(ExecutionCorrelation.Current);
            if (childStep++ == 0)
            {
                childResult = childAgent.Run(new Session("child-session"), "child");
                parentAfterChild.Add(ExecutionCorrelation.Current);
            }
            return new Response { Message = Message.Assistant("parent") };
        });
        var parentResult = new Agent(new AgentOptions.Legacy(parentModel))
            .Run(new Session("parent-session"), "parent");
        Check(ExecutionCorrelation.Current == null, "nested correlation restored");
        var parentCorrelation = parentSeen[0];
        var childCorrelation = childSeen[0];
        Check(parentCorrelation != null && parentCorrelation.RunId == parentResult.RunId,
            "nested parent correlation");
        Check(childCorrelation != null && childResult != null
            && childCorrelation.RunId == childResult.RunId
            && childCorrelation.RootRunId == parentResult.RunId
            && childCorrelation.ParentRunId == parentResult.RunId
            && childCorrelation.SessionId == "child-session",
            "nested child correlation linkage");
        Check(parentAfterChild.Count == 1 && Matches(parentAfterChild[0], parentCorrelation!),
            "nested parent correlation restored");

        var failingAgent = new Agent(new AgentOptions.Legacy(new DelegateModel(
            request => throw new PraxoException("RUN_FAILED", "boom"))));
        var failed = false;
        try
        {
            failingAgent.Run(new Session("failure"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "RUN_FAILED")
        {
            failed = true;
        }
        Check(failed && ExecutionCorrelation.Current == null,
            "correlation restored after error");

        var started = new CountdownEvent(2);
        var release = new ManualResetEventSlim(false);
        var concurrentSeen = new System.Collections.Concurrent.ConcurrentDictionary<int, ExecutionCorrelation?>();
        Task<RunResult>[] tasks = Enumerable.Range(0, 2).Select(index =>
        {
            var agent = new Agent(new AgentOptions.Legacy(new DelegateModel(request =>
            {
                concurrentSeen[index] = ExecutionCorrelation.Current;
                started.Signal();
                release.Wait(5000);
                return new Response { Message = Message.Assistant("done") };
            })));
            var sessionId = index == 0 ? "a" : "b";
            return Task.Factory.StartNew(
                () => agent.Run(new Session(sessionId), "go"),
                CancellationToken.None,
                TaskCreationOptions.LongRunning,
                TaskScheduler.Default);
        }).ToArray();
        Check(started.Wait(5000), "concurrent correlations entered");
        release.Set();
        Task.WaitAll(tasks);
        var firstCorrelation = concurrentSeen[0];
        var secondCorrelation = concurrentSeen[1];
        Check(firstCorrelation != null && secondCorrelation != null
            && firstCorrelation.RunId != secondCorrelation.RunId
            && firstCorrelation.SessionId == "a"
            && secondCorrelation.SessionId == "b"
            && ExecutionCorrelation.Current == null,
            "concurrent correlations isolated");
    }

    private static void TestAfterRunContinues()
    {
        var calls = new List<string>();
        var first = new LifecycleMiddleware
        {
            After = (_, _) =>
            {
                calls.Add("first.after");
                throw new PraxoException("CLEANUP_FAILED", "cleanup failed");
            },
        };
        var second = new LifecycleMiddleware
        {
            After = (_, _) => calls.Add("second.after"),
        };
        var options = new AgentOptions.Legacy(new FailingTestModel("run failed"));
        options.Middleware.Add(first);
        options.Middleware.Add(second);
        var failure = "";
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "RUN_FAILED")
        {
            failure = ex.Message;
        }
        Check(failure == "run failed", "run error preserved");
        Check(calls.SequenceEqual(new[] { "first.after", "second.after" }),
            "after-run continues after a failure");
    }

    private static void TestCleanupFailClosed()
    {
        var calls = new List<string>();
        var sink = new RecordingSink();
        var first = new LifecycleMiddleware
        {
            After = (_, _) =>
            {
                calls.Add("first.after");
                throw new PraxoException("CLEANUP_FAILED", "cleanup failed");
            },
        };
        var second = new LifecycleMiddleware
        {
            After = (_, _) => calls.Add("second.after"),
        };
        var options = new AgentOptions.Legacy(new StaticTestModel()) { Events = sink };
        options.Middleware.Add(first);
        options.Middleware.Add(second);
        var failure = "";
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (PraxoException ex) when (ex.Code == "CLEANUP_FAILED")
        {
            failure = ex.Message;
        }
        Check(failure == "cleanup failed", "cleanup error fails closed");
        Check(calls.SequenceEqual(new[] { "first.after", "second.after" }),
            "cleanup continues after a failure");
        Check(sink.Events.Select(item => item.Type)
            .SequenceEqual(new[] { "run.started", "run.failed" }),
            "cleanup failure emits failed");
    }

    private static void TestOpenAiStreamCompletion()
    {
        var body = "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n" +
            "data: [DONE]\n\n";
        var deltas = new List<string>();
        var response = StreamModel(body).GenerateStream(
            new Request
            {
                Messages = new List<Message> { Message.Text(Roles.User, "hi") },
            },
            deltas.Add);
        Check(response.Message.Content == "hi", "stream content");
        Check(deltas.SequenceEqual(new[] { "hi" }), "stream deltas");
    }

    private static void TestOpenAiStreamTruncated()
    {
        var body = "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n";
        var rejected = false;
        try
        {
            StreamModel(body).GenerateStream(
                new Request
                {
                    Messages = new List<Message> { Message.Text(Roles.User, "hi") },
                },
                _ => { });
        }
        catch (PraxoException ex) when (ex.Code == "MODEL_STREAM")
        {
            rejected = true;
        }
        Check(rejected, "truncated stream rejected");
    }

    private static void TestOpenAiStreamHalfPacket()
    {
        var body = "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n" +
            "data: {\"choices\"";
        var rejected = false;
        try
        {
            StreamModel(body).GenerateStream(
                new Request
                {
                    Messages = new List<Message> { Message.Text(Roles.User, "hi") },
                },
                _ => { });
        }
        catch (PraxoException ex) when (ex.Code == "MODEL_STREAM")
        {
            rejected = true;
        }
        Check(rejected, "half-packet stream rejected");
    }

    private static void TestParallelTools()
    {
        var started = new CountdownEvent(2);
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("a", "A", args =>
        {
            started.Signal();
            if (!started.Wait(TimeSpan.FromSeconds(2)))
            {
                throw new InvalidOperationException("tools did not start concurrently");
            }
            Thread.Sleep(100);
            return new JsonObject { ["name"] = "a" };
        }));
        registry.Register(new FuncTool("b", "B", args =>
        {
            started.Signal();
            if (!started.Wait(TimeSpan.FromSeconds(2)))
            {
                throw new InvalidOperationException("tools did not start concurrently");
            }
            return new JsonObject { ["name"] = "b" };
        }));
        var model = new ParallelToolModel();
        var options = new AgentOptions.Legacy(model)
        {
            Tools = registry,
            MaxParallelTools = 2,
        };
        var result = new Agent(options).Run(new Session("s1"), "go");
        Check(result.Output == "done", "parallel run completed");
        var names = model.SecondRequestMessages?
            .Where(message => message.Role == Roles.Tool)
            .Select(message => Json.Parse(message.Content ?? "{}")?["name"]?.GetValue<string>())
            .ToList();
        Check(names != null && names.SequenceEqual(new[] { "a", "b" }),
            "parallel results keep order");
    }

    private static void TestModelCancellation()
    {
        var cts = new CancellationTokenSource();
        var calls = new List<string>();
        var sink = new RecordingSink();
        var middleware = new LifecycleMiddleware
        {
            After = (_, _) => calls.Add("after"),
        };
        var options = new AgentOptions.Legacy(new CancellingModel(cts))
        {
            CancellationToken = cts.Token,
            Events = sink,
        };
        options.Middleware.Add(middleware);
        var cancelled = false;
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (OperationCanceledException)
        {
            cancelled = true;
        }
        Check(cancelled, "model cancellation propagated");
        Check(calls.SequenceEqual(new[] { "after" }), "model cancellation runs after-run");
        Check(sink.Events.Select(item => item.Type)
            .SequenceEqual(new[] { "run.started", "run.failed" }),
            "model cancellation emits failed");
    }

    private static void TestToolCancellation()
    {
        var cts = new CancellationTokenSource();
        var effectCalls = 0;
        var calls = new List<string>();
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("cancel", "Cancel", args =>
        {
            cts.Cancel();
            return new JsonObject();
        }));
        registry.Register(new FuncTool("effect", "Effect", args =>
        {
            effectCalls++;
            return new JsonObject();
        }));
        var middleware = new LifecycleMiddleware
        {
            After = (_, _) => calls.Add("after"),
        };
        var options = new AgentOptions.Legacy(new CancellationToolModel())
        {
            Tools = registry,
            MaxParallelTools = 1,
            CancellationToken = cts.Token,
        };
        options.Middleware.Add(middleware);
        var cancelled = false;
        try
        {
            new Agent(options).Run(new Session("s1"), "go");
        }
        catch (OperationCanceledException)
        {
            cancelled = true;
        }
        Check(cancelled, "tool cancellation propagated");
        Check(effectCalls == 0, "tool cancellation stops later effects");
        Check(calls.SequenceEqual(new[] { "after" }), "tool cancellation runs after-run");
    }

    private static void TestStreamCallbackFailure()
    {
        var calls = new List<string>();
        var sink = new RecordingSink();
        var middleware = new LifecycleMiddleware
        {
            After = (_, _) => calls.Add("after"),
        };
        var options = new AgentOptions.Legacy(new StreamCallbackModel())
        {
            Events = sink,
        };
        options.Middleware.Add(middleware);
        var failed = false;
        try
        {
            new Agent(options).RunStream(
                new Session("s1"),
                "go",
                _ => throw new PraxoException("CALLBACK", "callback failed"));
        }
        catch (PraxoException ex) when (ex.Code == "CALLBACK")
        {
            failed = true;
        }
        Check(failed, "stream callback failure propagated");
        Check(calls.SequenceEqual(new[] { "after" }), "stream failure runs after-run");
        Check(sink.Events.Select(item => item.Type)
            .SequenceEqual(new[] { "run.started", "run.failed" }),
            "stream failure emits failed");
    }

    private static OpenAiCompatibleModel StreamModel(string body)
        => new(
            new HttpClient(new StubHandler(body)),
            new OpenAiCompatibleOptions
            {
                BaseUrl = "http://localhost/v1",
                Model = "test",
            });

    private static void Check(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
        _passed++;
    }

    private sealed class StubHandler : HttpMessageHandler
    {
        private readonly string _body;

        public StubHandler(string body)
        {
            _body = body;
        }

        protected override HttpResponseMessage Send(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
            => new(HttpStatusCode.OK)
            {
                Content = new StringContent(
                    _body,
                    Encoding.UTF8,
                    "text/event-stream"),
            };

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
            => Task.FromResult(Send(request, cancellationToken));
    }

    private sealed class LifecycleMiddleware : IMiddleware
    {
        public System.Action? Before { get; init; }

        public System.Action<RunResult?, PraxoException?>? After { get; init; }

        public void BeforeRun(RunState state)
        {
            Before?.Invoke();
        }

        public void AfterRun(RunResult? result, PraxoException? error)
        {
            After?.Invoke(result, error);
        }
    }

    private sealed class RecordingSink : IEventSink
    {
        public List<Event> Events { get; } = new();

        public void Emit(Event @event)
        {
            Events.Add(@event);
        }
    }

    private sealed class DelegateSink : IEventSink
    {
        private readonly System.Action<Event> _emit;

        public DelegateSink(System.Action<Event> emit)
        {
            _emit = emit;
        }

        public void Emit(Event @event) => _emit(@event);
    }

    private sealed class DelegateModel : IModel
    {
        private readonly Func<Request, Response> _generate;

        public DelegateModel(Func<Request, Response> generate)
        {
            _generate = generate;
        }

        public Response Generate(Request request) => _generate(request);
    }

    private sealed class StaticTestModel : IModel
    {
        public Response Generate(Request request)
            => new() { Message = Message.Assistant("done") };
    }

    private sealed class FailingTestModel : IModel
    {
        private readonly string _message;

        public FailingTestModel(string message)
        {
            _message = message;
        }

        public Response Generate(Request request)
            => throw new PraxoException("RUN_FAILED", _message);
    }

    private sealed class CancellingModel : IModel
    {
        private readonly CancellationTokenSource _cts;

        public CancellingModel(CancellationTokenSource cts)
        {
            _cts = cts;
        }

        public Response Generate(Request request)
        {
            _cts.Cancel();
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class CancellationToolModel : IModel
    {
        private int _step;

        public Response Generate(Request request)
        {
            if (_step++ == 0)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall
                        {
                            Id = "c1",
                            Name = "cancel",
                            Arguments = new JsonObject(),
                        },
                        new ToolCall
                        {
                            Id = "c2",
                            Name = "effect",
                            Arguments = new JsonObject(),
                        },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class StreamCallbackModel : IModel, IStreamingModel
    {
        public Response Generate(Request request)
            => new() { Message = Message.Assistant("done") };

        public Response GenerateStream(Request request, Action<string> onDelta)
        {
            onDelta("x");
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class ParallelToolModel : IModel
    {
        private int _step;

        public IReadOnlyList<Message>? SecondRequestMessages { get; private set; }

        public Response Generate(Request request)
        {
            if (_step++ == 0)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall
                        {
                            Id = "a1",
                            Name = "a",
                            Arguments = new JsonObject(),
                        },
                        new ToolCall
                        {
                            Id = "b1",
                            Name = "b",
                            Arguments = new JsonObject(),
                        },
                    }),
                };
            }
            SecondRequestMessages = request.Messages;
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class ScriptedToolModel : IModel
    {
        private int _step;

        public Response Generate(Request request)
        {
            if (_step++ == 0)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall { Id = "c1", Name = "echo", Arguments = new JsonObject { ["text"] = "hi" } },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("done") };
        }
    }

    private sealed class HitlHandler : IInterruptHandler
    {
        private readonly Func<Interrupt, InterruptDecision> _handler;

        public HitlHandler(Func<Interrupt, InterruptDecision> handler)
        {
            _handler = handler;
        }

        public InterruptDecision Decide(Interrupt interrupt)
            => _handler(interrupt);
    }

    private sealed class HitlApproval : IInterruptApproval
    {
        private readonly Func<Interrupt, bool> _approval;

        public HitlApproval(Func<Interrupt, bool> approval)
        {
            _approval = approval;
        }

        public bool Approve(Interrupt interrupt) => _approval(interrupt);
    }

    private sealed class RecordingPolicy : IPolicyHook
    {
        public List<Praxo.Core.Action> Actions { get; } = new();

        public Func<Praxo.Core.Action, Decision>? Handler { get; set; }

        public Decision Authorize(Praxo.Core.Action action)
        {
            Actions.Add(new Praxo.Core.Action
            {
                Kind = action.Kind,
                SessionId = action.SessionId,
                ToolName = action.ToolName,
                Arguments = (JsonObject?)action.Arguments?.DeepClone(),
            });
            return Handler?.Invoke(action) ?? Decision.Allow("ok");
        }
    }

    private sealed class MutatingMiddleware : IMiddleware
    {
        public Action<MiddlewareToolCall>? Mutate { get; set; }

        public int BeforeToolCalls { get; private set; }

        public void BeforeTool(MiddlewareToolCall call)
        {
            BeforeToolCalls++;
            Mutate?.Invoke(call);
        }
    }
}
