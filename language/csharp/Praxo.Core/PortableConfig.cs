using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Praxo.Core;

internal sealed class PortableDiagnostic
{
    public string Stage { get; init; } = "";

    public string Code { get; init; } = "";

    public IReadOnlyList<string> Path { get; init; } = Array.Empty<string>();

    public string Message { get; init; } = "";
}

internal sealed class PortableConfigException : Exception
{
    public IReadOnlyList<PortableDiagnostic> Diagnostics { get; }

    public PortableConfigException(IReadOnlyList<PortableDiagnostic> diagnostics)
        : base(string.Join("; ", diagnostics.Select(item => item.Code)))
    {
        Diagnostics = diagnostics;
    }
}

internal sealed class PortableAssemblyReport
{
    public List<string> Extensions { get; } = new();

    public List<string> SkippedExtensions { get; } = new();
}

internal interface IPortableBindings
{
    IModel Model(string adapter, string name);

    ITool Tool(string name, string binding);

    IPolicyHook? Policy(string binding);

    bool SupportsCapability(string id);

    bool SupportsExtension(string id);

    void Extension(string id, JsonObject? config);
}

internal static class PortableConfig
{
    private const string ApiVersion = "praxo.config/v1";
    private const long MaxPortableInt = 2147483647;
    private const int MaxInputBytes = 1 << 20;
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private static readonly System.Text.RegularExpressions.Regex Semver =
        new("^[0-9]+\\.[0-9]+\\.[0-9]+$");
    private static readonly System.Text.RegularExpressions.Regex EnvName =
        new("^[A-Za-z_][A-Za-z0-9_]*$");
    private static readonly System.Text.RegularExpressions.Regex Requirement =
        new("^[a-z0-9][a-z0-9.-]*$");
    private static readonly System.Text.RegularExpressions.Regex ExtensionId =
        new("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$");

    private enum ScanStatus
    {
        Ok,
        Duplicate,
        Trailing,
    }

    private sealed class ScanContext
    {
        public bool Object { get; init; }

        public HashSet<string> Keys { get; } = new(StringComparer.Ordinal);

        public bool ExpectKey { get; set; }
    }

    public static IReadOnlyList<PortableDiagnostic> Validate(byte[] data, bool allowNoPolicy)
    {
        var (document, error) = Parse(data);
        if (error != null)
        {
            return new[] { error };
        }
        return ValidateDocument(document!, allowNoPolicy);
    }

    public static IReadOnlyList<PortableDiagnostic> ValidateFile(string path, bool allowNoPolicy)
        => Validate(File.ReadAllBytes(path), allowNoPolicy);

    public static (Agent Agent, PortableAssemblyReport Report) Load(
        byte[] data,
        IPortableBindings bindings,
        bool allowNoPolicy,
        int? maxStepsCeiling)
    {
        var (document, error) = Parse(data);
        if (error != null)
        {
            throw new PortableConfigException(new[] { error });
        }
        var diagnostics = ValidateDocument(document!, allowNoPolicy);
        if (diagnostics.Count > 0)
        {
            throw new PortableConfigException(diagnostics);
        }
        return Assemble(document!, bindings, maxStepsCeiling);
    }

    private static (Agent Agent, PortableAssemblyReport Report) Assemble(
        JsonObject document,
        IPortableBindings bindings,
        int? maxStepsCeiling)
    {
        var report = new PortableAssemblyReport();
        var agentSpec = document["agent"]!.AsObject();
        if (agentSpec["requirements"] is JsonArray requirements)
        {
            foreach (var requirement in requirements)
            {
                var id = requirement!.GetValue<string>();
                if (!bindings.SupportsCapability(id))
                {
                    throw Failure("CONFIG_CAPABILITY_UNSUPPORTED", "mandatory capability is not supported by the selected implementation");
                }
            }
        }
        if (document["extensions"] is JsonArray extensions)
        {
            foreach (var node in extensions)
            {
                var extension = node!.AsObject();
                var id = extension["id"]!.GetValue<string>();
                var required = !extension.TryGetPropertyValue("required", out var requiredNode)
                    || requiredNode!.GetValue<bool>();
                if (!bindings.SupportsExtension(id))
                {
                    if (required)
                    {
                        throw Failure("CONFIG_EXTENSION_UNSUPPORTED", "required extension is not supported by the selected implementation");
                    }
                    report.SkippedExtensions.Add(id);
                    continue;
                }
                bindings.Extension(id, extension["config"] as JsonObject);
                report.Extensions.Add(id);
            }
        }

        var modelSpec = agentSpec["model"]!.AsObject();
        var model = bindings.Model(
            modelSpec["adapter"]!.GetValue<string>(),
            modelSpec["model"]!.GetValue<string>());
        var registry = new ToolRegistry();
        if (agentSpec["tools"] is JsonArray tools)
        {
            foreach (var node in tools)
            {
                var toolSpec = node!.AsObject();
                var name = toolSpec["name"]!.GetValue<string>();
                var tool = bindings.Tool(name, toolSpec["binding"]!.GetValue<string>());
                if (!string.Equals(tool.Name, name, StringComparison.Ordinal))
                {
                    throw Failure("CONFIG_BINDING_UNRESOLVED", "declared tool binding is not supplied by the host");
                }
                registry.Register(tool);
            }
        }

        var governance = agentSpec["governance"]!.AsObject();
        var policySpec = governance["policy"] as JsonObject;
        IPolicyHook? policy = null;
        if (policySpec?["mode"]?.GetValue<string>() == "required")
        {
            policy = bindings.Policy(policySpec["binding"]!.GetValue<string>());
            if (policy == null)
            {
                throw Failure("CONFIG_BINDING_UNRESOLVED", "policy binding is not supplied by the host");
            }
        }

        var effectiveMaxSteps = 8;
        if (agentSpec["limits"] is JsonObject limits && limits["maxSteps"] is JsonNode maxStepsNode)
        {
            effectiveMaxSteps = maxStepsNode.GetValue<int>();
        }
        if (maxStepsCeiling.HasValue && effectiveMaxSteps > maxStepsCeiling.Value)
        {
            throw Failure("CONFIG_LIMIT_EXCEEDS_CEILING", "maxSteps exceeds the host ceiling");
        }
        var options = new AgentOptions(model)
        {
            Tools = registry,
            Policy = policy,
            Scope = BuildScope(governance["toolScope"]!.AsObject()),
            AllowNoPolicy = policySpec?["mode"]?.GetValue<string>() == "none",
            MaxSteps = effectiveMaxSteps,
        };
        try
        {
            return (new Agent(options), report);
        }
        catch (Exception)
        {
            throw Failure("CONFIG_ASSEMBLY_FAILED", "governed assembly rejected the resolved configuration");
        }
    }

    private static PortableConfigException Failure(string code, string message)
        => new(new[]
        {
            new PortableDiagnostic
            {
                Stage = "semantics",
                Code = code,
                Path = new[] { "agent" },
                Message = message,
            },
        });

    private static ToolScope BuildScope(JsonObject scope)
    {
        var mode = scope["mode"]!.GetValue<string>();
        if (mode == "none")
        {
            return ToolScope.None();
        }
        if (mode == "named")
        {
            return ToolScope.Named(scope["names"]!.AsArray()
                .Select(item => item!.GetValue<string>())
                .ToArray());
        }
        return ToolScope.AllRegistered();
    }

    private static List<PortableDiagnostic> ValidateDocument(JsonObject document, bool allowNoPolicy)
    {
        var diagnostics = new List<PortableDiagnostic>();
        AddSchema(diagnostics, document);
        AddSemantics(diagnostics, document, allowNoPolicy);
        return diagnostics
            .OrderBy(item => StageOrder(item.Stage))
            .ThenBy(item => string.Join(".", item.Path), StringComparer.Ordinal)
            .ThenBy(item => item.Code, StringComparer.Ordinal)
            .ToList();
    }

    private static int StageOrder(string stage) => stage switch
    {
        "parse" => 0,
        "schema" => 1,
        "semantics" => 2,
        "binding" => 3,
        _ => 4,
    };

    private static void AddSchema(List<PortableDiagnostic> diagnostics, JsonObject document)
    {
        void Add(IEnumerable<string> path, string message) => diagnostics.Add(new PortableDiagnostic
        {
            Stage = "schema",
            Code = "CONFIG_SCHEMA_INVALID",
            Path = path.ToList(),
            Message = message,
        });
        void Unknown(JsonObject value, string[] allowed, params string[] path)
        {
            foreach (var key in value.Select(pair => pair.Key))
            {
                if (!allowed.Contains(key, StringComparer.Ordinal))
                {
                    Add(path.Append(key), "unknown field");
                }
            }
        }

        Unknown(document, new[] { "apiVersion", "contractVersion", "agent", "extensions" });
        if (HasNull(document))
        {
            Add(Array.Empty<string>(), "null is not a supported value");
        }
        if (!TryString(document["apiVersion"], out var apiVersion) || apiVersion != ApiVersion)
        {
            Add(new[] { "apiVersion" }, "unsupported apiVersion");
        }
        if (!TryString(document["contractVersion"], out var contract) || !Semver.IsMatch(contract))
        {
            Add(new[] { "contractVersion" }, "contractVersion must be a semantic version");
        }
        if (document["agent"] is not JsonObject agent)
        {
            Add(new[] { "agent" }, "agent is required");
            return;
        }
        Unknown(agent, new[] { "model", "governance", "tools", "limits", "requirements" }, "agent");
        var model = agent["model"] as JsonObject ?? new JsonObject();
        if (agent["model"] is not JsonObject)
        {
            Add(new[] { "agent", "model" }, "model is required");
        }
        Unknown(model, new[] { "adapter", "model", "baseUrl", "credentials", "timeoutMs" }, "agent", "model");
        if (!TryString(model["adapter"], out var adapter) || adapter.Length == 0)
        {
            Add(new[] { "agent", "model", "adapter" }, "adapter is required");
        }
        if (!TryString(model["model"], out var modelName) || modelName.Length == 0)
        {
            Add(new[] { "agent", "model", "model" }, "model is required");
        }
        if (model.ContainsKey("baseUrl")
            && (!TryString(model["baseUrl"], out var baseUrl)
                || !(baseUrl.StartsWith("http://", StringComparison.Ordinal)
                    || baseUrl.StartsWith("https://", StringComparison.Ordinal))))
        {
            Add(new[] { "agent", "model", "baseUrl" }, "baseUrl must be an HTTP(S) URL");
        }
        if (model.ContainsKey("credentials"))
        {
            if (model["credentials"] is not JsonObject credentials)
            {
                Add(new[] { "agent", "model", "credentials" }, "credentials must be an object");
            }
            else
            {
                Unknown(credentials, new[] { "apiKeyEnv" }, "agent", "model", "credentials");
                if (!TryString(credentials["apiKeyEnv"], out var env) || !EnvName.IsMatch(env))
                {
                    Add(new[] { "agent", "model", "credentials", "apiKeyEnv" },
                        "apiKeyEnv must be an environment variable name");
                }
            }
        }
        if (model.ContainsKey("timeoutMs")
            && (!TryInt(model["timeoutMs"], out var timeout) || timeout < 1 || timeout > MaxPortableInt))
        {
            Add(new[] { "agent", "model", "timeoutMs" }, "timeoutMs is outside the portable range");
        }
        var governance = agent["governance"] as JsonObject ?? new JsonObject();
        if (agent["governance"] is not JsonObject)
        {
            Add(new[] { "agent", "governance" }, "governance is required");
        }
        Unknown(governance, new[] { "policy", "toolScope" }, "agent", "governance");
        if (governance["policy"] is JsonObject policy)
        {
            Unknown(policy, new[] { "mode", "binding" }, "agent", "governance", "policy");
            TryString(policy["mode"], out var mode);
            if (mode == "required")
            {
                if (!TryString(policy["binding"], out var binding) || binding.Length == 0)
                {
                    Add(new[] { "agent", "governance", "policy", "binding" }, "required policy needs a binding");
                }
            }
            else if (mode == "none")
            {
                if (TryString(policy["binding"], out var binding) && binding.Length > 0)
                {
                    Add(new[] { "agent", "governance", "policy", "binding" }, "no-policy mode must not set a binding");
                }
            }
            else
            {
                Add(new[] { "agent", "governance", "policy", "mode" }, "unsupported policy mode");
            }
        }
        else if (governance.ContainsKey("policy") && governance["policy"] != null)
        {
            Add(new[] { "agent", "governance", "policy" }, "policy must be an object");
        }
        var scope = governance["toolScope"] as JsonObject ?? new JsonObject();
        if (governance["toolScope"] is not JsonObject)
        {
            Add(new[] { "agent", "governance", "toolScope" }, "toolScope is required");
        }
        Unknown(scope, new[] { "mode", "names" }, "agent", "governance", "toolScope");
        TryString(scope["mode"], out var scopeMode);
        if (scopeMode == "none" || scopeMode == "all-registered")
        {
            if (scope["names"] is JsonArray names && names.Count > 0)
            {
                Add(new[] { "agent", "governance", "toolScope", "names" }, "names are not valid for this scope mode");
            }
        }
        else if (scopeMode == "named")
        {
            var valid = scope["names"] is JsonArray names
                && names.Count > 0
                && names.All(item => TryString(item, out var text) && text.Length > 0);
            if (!valid)
            {
                Add(new[] { "agent", "governance", "toolScope", "names" }, "named scope needs non-empty names");
            }
        }
        else
        {
            Add(new[] { "agent", "governance", "toolScope", "mode" }, "unsupported tool scope mode");
        }
        if (agent.ContainsKey("tools"))
        {
            if (agent["tools"] is not JsonArray tools)
            {
                Add(new[] { "agent", "tools" }, "tools must be an array");
            }
            else
            {
                for (var index = 0; index < tools.Count; index++)
                {
                    var indexText = index.ToString();
                    if (tools[index] is not JsonObject tool)
                    {
                        Add(new[] { "agent", "tools", indexText }, "tool entry must be an object");
                        continue;
                    }
                    Unknown(tool, new[] { "name", "binding" }, "agent", "tools", indexText);
                    if (!TryString(tool["name"], out var name) || name.Length == 0)
                    {
                        Add(new[] { "agent", "tools", indexText, "name" }, "tool name is required");
                    }
                    if (!TryString(tool["binding"], out var binding) || binding.Length == 0)
                    {
                        Add(new[] { "agent", "tools", indexText, "binding" }, "tool binding is required");
                    }
                }
            }
        }
        if (agent.ContainsKey("limits"))
        {
            if (agent["limits"] is not JsonObject limits)
            {
                Add(new[] { "agent", "limits" }, "limits must be an object");
            }
            else
            {
                Unknown(limits, new[] { "maxSteps" }, "agent", "limits");
                if (limits.ContainsKey("maxSteps")
                    && (!TryInt(limits["maxSteps"], out var maxSteps) || maxSteps < 1 || maxSteps > MaxPortableInt))
                {
                    Add(new[] { "agent", "limits", "maxSteps" }, "maxSteps is outside the portable range");
                }
            }
        }
        if (agent.ContainsKey("requirements"))
        {
            if (agent["requirements"] is not JsonArray requirements)
            {
                Add(new[] { "agent", "requirements" }, "requirements must be an array");
            }
            else
            {
                var seen = new HashSet<string>(StringComparer.Ordinal);
                for (var index = 0; index < requirements.Count; index++)
                {
                    var indexText = index.ToString();
                    if (!TryString(requirements[index], out var requirement) || !Requirement.IsMatch(requirement))
                    {
                        Add(new[] { "agent", "requirements", indexText }, "invalid capability identifier");
                        continue;
                    }
                    if (!seen.Add(requirement))
                    {
                        Add(new[] { "agent", "requirements", indexText }, "duplicate capability identifier");
                    }
                }
            }
        }
        if (document.ContainsKey("extensions"))
        {
            if (document["extensions"] is not JsonArray extensions)
            {
                Add(new[] { "extensions" }, "extensions must be an array");
            }
            else
            {
                for (var index = 0; index < extensions.Count; index++)
                {
                    var indexText = index.ToString();
                    if (extensions[index] is not JsonObject extension)
                    {
                        Add(new[] { "extensions", indexText }, "extension entry must be an object");
                        continue;
                    }
                    Unknown(extension, new[] { "id", "required", "config" }, "extensions", indexText);
                    if (!TryString(extension["id"], out var id) || !ExtensionId.IsMatch(id))
                    {
                        Add(new[] { "extensions", indexText, "id" },
                            "extension id must be a versioned stable identifier");
                    }
                    if (extension.ContainsKey("required"))
                    {
                        var requiredNode = extension["required"];
                        var kind = requiredNode?.GetValueKind();
                        if (kind != JsonValueKind.True && kind != JsonValueKind.False)
                        {
                            Add(new[] { "extensions", indexText, "required" }, "required must be a boolean");
                        }
                    }
                    if (extension.ContainsKey("config") && extension["config"] is not JsonObject)
                    {
                        Add(new[] { "extensions", indexText, "config" }, "extension config must be a JSON object");
                    }
                }
            }
        }
    }

    private static void AddSemantics(
        List<PortableDiagnostic> diagnostics,
        JsonObject document,
        bool allowNoPolicy)
    {
        void Add(string code, IEnumerable<string> path, string message) => diagnostics.Add(new PortableDiagnostic
        {
            Stage = "semantics",
            Code = code,
            Path = path.ToList(),
            Message = message,
        });
        var agent = document["agent"] as JsonObject ?? new JsonObject();
        var governance = agent["governance"] as JsonObject ?? new JsonObject();
        var policy = governance["policy"] as JsonObject;
        if (policy == null)
        {
            Add("CONFIG_POLICY_REQUIRED", new[] { "agent", "governance", "policy" },
                "policy must be explicitly configured or explicitly opted out");
        }
        else
        {
            TryString(policy["mode"], out var policyMode);
            if (policyMode == "none" && !allowNoPolicy)
            {
                Add("CONFIG_POLICY_NOT_PERMITTED", new[] { "agent", "governance", "policy", "mode" },
                    "no-policy mode requires a trusted host opt-in");
            }
            if (TryString(policy["binding"], out var binding)
                && binding.Length > 0
                && !BindingSafe(binding))
            {
                Add("CONFIG_BINDING_INVALID", new[] { "agent", "governance", "policy", "binding" },
                    "binding must be a stable identifier, not a URL or path");
            }
        }
        var declared = new HashSet<string>(StringComparer.Ordinal);
        var duplicates = new HashSet<string>(StringComparer.Ordinal);
        if (agent["tools"] is JsonArray tools)
        {
            for (var index = 0; index < tools.Count; index++)
            {
                if (tools[index] is not JsonObject tool)
                {
                    continue;
                }
                if (TryString(tool["name"], out var name))
                {
                    if (!declared.Add(name))
                    {
                        duplicates.Add(name);
                    }
                }
                if (TryString(tool["binding"], out var binding)
                    && binding.Length > 0
                    && !BindingSafe(binding))
                {
                    Add("CONFIG_BINDING_INVALID", new[] { "agent", "tools", index.ToString(), "binding" },
                        "binding must be a stable identifier, not a URL or path");
                }
            }
        }
        foreach (var _name in duplicates.OrderBy(item => item, StringComparer.Ordinal))
        {
            Add("CONFIG_DUPLICATE_TOOL", new[] { "agent", "tools" }, "duplicate tool name");
        }
        if (governance["toolScope"] is JsonObject scope
            && TryString(scope["mode"], out var scopeMode)
            && scopeMode == "named"
            && scope["names"] is JsonArray names)
        {
            for (var index = 0; index < names.Count; index++)
            {
                if (TryString(names[index], out var name) && !declared.Contains(name))
                {
                    Add("CONFIG_SCOPE_UNKNOWN_TOOL",
                        new[] { "agent", "governance", "toolScope", "names", index.ToString() },
                        "named scope references an undeclared tool");
                }
            }
        }
        var declaredExtensions = new HashSet<string>(StringComparer.Ordinal);
        var duplicateExtension = false;
        if (document["extensions"] is JsonArray extensions)
        {
            foreach (var node in extensions)
            {
                if (node is JsonObject extension && TryString(extension["id"], out var id))
                {
                    if (!declaredExtensions.Add(id))
                    {
                        duplicateExtension = true;
                    }
                }
            }
        }
        if (duplicateExtension)
        {
            Add("CONFIG_DUPLICATE_EXTENSION", new[] { "extensions" }, "duplicate extension id");
        }
    }

    private static bool BindingSafe(string value)
        => value.Length > 0
            && !value.StartsWith(".", StringComparison.Ordinal)
            && !value.Contains("://", StringComparison.Ordinal)
            && !value.Contains('/', StringComparison.Ordinal)
            && !value.Contains('\\', StringComparison.Ordinal)
            && !value.Contains(' ', StringComparison.Ordinal)
            && !value.Contains('\t', StringComparison.Ordinal)
            && !value.Contains('\n', StringComparison.Ordinal);

    private static bool HasNull(JsonNode? node)
    {
        if (node is null)
        {
            return true;
        }
        if (node is JsonObject obj)
        {
            return obj.Any(pair => HasNull(pair.Value));
        }
        if (node is JsonArray array)
        {
            return array.Any(HasNull);
        }
        return false;
    }

    private static bool TryString(JsonNode? node, out string value)
    {
        if (node is JsonValue jsonValue
            && jsonValue.GetValueKind() == JsonValueKind.String
            && jsonValue.TryGetValue<string>(out var text))
        {
            value = text;
            return true;
        }
        value = "";
        return false;
    }

    private static bool TryInt(JsonNode? node, out long value)
    {
        if (node is JsonValue jsonValue
            && jsonValue.GetValueKind() == JsonValueKind.Number
            && jsonValue.TryGetValue<long>(out var number))
        {
            value = number;
            return true;
        }
        value = 0;
        return false;
    }

    private static (JsonObject? Document, PortableDiagnostic? Error) Parse(byte[] data)
    {
        if (data.Length > MaxInputBytes)
        {
            return (null, ParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"));
        }
        string text;
        try
        {
            text = StrictUtf8.GetString(data);
        }
        catch (DecoderFallbackException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8"));
        }
        switch (Scan(text))
        {
            case ScanStatus.Duplicate:
                return (null, ParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key"));
            case ScanStatus.Trailing:
                return (null, ParseError("CONFIG_JSON_TRAILING", "trailing data after the JSON object"));
        }
        JsonNode? node;
        try
        {
            node = JsonNode.Parse(text);
        }
        catch (JsonException)
        {
            return (null, ParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON"));
        }
        if (node is not JsonObject document)
        {
            return (null, ParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"));
        }
        return (document, null);
    }

    private static PortableDiagnostic ParseError(string code, string message) => new()
    {
        Stage = "parse",
        Code = code,
        Path = Array.Empty<string>(),
        Message = message,
    };

    private static ScanStatus Scan(string text)
    {
        var stack = new List<ScanContext>();
        var index = 0;
        var finished = false;
        while (index < text.Length)
        {
            var character = text[index];
            if (finished)
            {
                if (!char.IsWhiteSpace(character))
                {
                    return ScanStatus.Trailing;
                }
                index++;
                continue;
            }
            if (character == '"')
            {
                var start = index;
                var end = index + 1;
                while (end < text.Length)
                {
                    if (text[end] == '\\')
                    {
                        end += 2;
                        continue;
                    }
                    if (text[end] == '"')
                    {
                        break;
                    }
                    end++;
                }
                if (end >= text.Length)
                {
                    return ScanStatus.Ok;
                }
                string decoded;
                try
                {
                    decoded = JsonSerializer.Deserialize<string>(text.Substring(start, end - start + 1)) ?? "";
                }
                catch (JsonException)
                {
                    return ScanStatus.Ok;
                }
                index = end + 1;
                if (stack.Count > 0)
                {
                    var top = stack[^1];
                    if (top.Object && top.ExpectKey)
                    {
                        var next = index;
                        while (next < text.Length && char.IsWhiteSpace(text[next]))
                        {
                            next++;
                        }
                        if (next < text.Length && text[next] == ':')
                        {
                            if (!top.Keys.Add(decoded))
                            {
                                return ScanStatus.Duplicate;
                            }
                            top.ExpectKey = false;
                        }
                    }
                }
                continue;
            }
            if (character == '{')
            {
                stack.Add(new ScanContext { Object = true, ExpectKey = true });
            }
            else if (character == '[')
            {
                stack.Add(new ScanContext { Object = false });
            }
            else if (character == '}' || character == ']')
            {
                if (stack.Count > 0)
                {
                    stack.RemoveAt(stack.Count - 1);
                }
                if (stack.Count == 0)
                {
                    finished = true;
                }
            }
            else if (character == ',' && stack.Count > 0 && stack[^1].Object)
            {
                stack[^1].ExpectKey = true;
            }
            index++;
        }
        return ScanStatus.Ok;
    }
}
