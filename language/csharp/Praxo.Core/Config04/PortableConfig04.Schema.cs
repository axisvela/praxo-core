using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Praxo.Core.Config04;

public static partial class PortableConfig04
{
    private const string ApiVersion = "praxo.config/v1";

    private static readonly Regex Semver = new(@"\A[0-9]+\.[0-9]+\.[0-9]+\z", RegexOptions.CultureInvariant);
    private static readonly Regex EnvName = new(@"\A[A-Za-z_][A-Za-z0-9_]*\z", RegexOptions.CultureInvariant);
    private static readonly Regex RequirementPattern = new(@"\A[a-z0-9][a-z0-9.-]*\z", RegexOptions.CultureInvariant);
    private static readonly Regex ExtensionIdPattern = new(
        @"\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+\z",
        RegexOptions.CultureInvariant);
    private static readonly Regex McpIdPattern = new(
        @"\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+\z",
        RegexOptions.CultureInvariant);

    private static void AddSchema(List<ConfigDiagnostic04> diagnostics, JsonObject document)
    {
        void Add(IEnumerable<string> path, string message)
            => diagnostics.Add(new ConfigDiagnostic04("schema", "CONFIG_SCHEMA_INVALID", path, message));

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

        void Required(JsonObject value, string[] keys, params string[] path)
        {
            foreach (var key in keys)
            {
                if (!value.ContainsKey(key))
                {
                    Add(path.Append(key), "required field is missing");
                }
            }
        }

        Required(document, new[] { "apiVersion", "contractVersion", "agent" });
        Unknown(document, new[] { "apiVersion", "contractVersion", "agent", "extensions", "mcpServers" });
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
        if (document["agent"] is JsonObject agent)
        {
            AddAgentSchema(Add, Unknown, Required, agent);
        }
        else
        {
            Add(new[] { "agent" }, "agent must be an object");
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
                    var path = new[] { "extensions", index.ToString(CultureInfo.InvariantCulture) };
                    if (extensions[index] is not JsonObject extension)
                    {
                        Add(path, "extension entry must be an object");
                        continue;
                    }
                    Unknown(extension, new[] { "id", "required", "config" }, path);
                    Required(extension, new[] { "id" }, path);
                    if (!TryString(extension["id"], out var id) || !ExtensionIdPattern.IsMatch(id))
                    {
                        Add(path.Append("id"), "extension id must be a versioned stable identifier");
                    }
                    if (extension.ContainsKey("required") && !IsBool(extension["required"]))
                    {
                        Add(path.Append("required"), "required must be a boolean");
                    }
                    if (extension.ContainsKey("config") && extension["config"] is not JsonObject)
                    {
                        Add(path.Append("config"), "extension config must be a JSON object");
                    }
                }
            }
        }
        if (document.ContainsKey("mcpServers"))
        {
            if (document["mcpServers"] is not JsonArray servers)
            {
                Add(new[] { "mcpServers" }, "mcpServers must be an array");
            }
            else
            {
                AddMcpSchema(Add, Unknown, Required, servers);
            }
        }
    }

    private static void AddMcpSchema(
        Action<IEnumerable<string>, string> add,
        Action<JsonObject, string[], string[]> unknown,
        Action<JsonObject, string[], string[]> required,
        JsonArray servers)
    {
        string[] allowedCaps = { "tools.list", "tools.call", "tools.read" };
        for (var index = 0; index < servers.Count; index++)
        {
            var path = new[] { "mcpServers", index.ToString(CultureInfo.InvariantCulture) };
            if (servers[index] is not JsonObject server)
            {
                add(path, "MCP server entry must be an object");
                continue;
            }
            unknown(server, new[] { "id", "transport", "required", "capabilities", "binding" }, path);
            required(server, new[] { "id", "transport", "binding" }, path);
            if (!TryString(server["id"], out var serverId) || !McpIdPattern.IsMatch(serverId))
            {
                add(path.Append("id"), "MCP server id must be a versioned stable identifier");
            }
            if (!TryString(server["transport"], out var transport) || transport != "host-bound")
            {
                add(path.Append("transport"), "only host-bound MCP transport is supported");
            }
            if (server.ContainsKey("required") && !IsBool(server["required"]))
            {
                add(path.Append("required"), "required must be a boolean");
            }
            if (!TryString(server["binding"], out var serverBinding) || serverBinding.Length == 0)
            {
                add(path.Append("binding"), "MCP server binding is required");
            }
            if (server.ContainsKey("capabilities"))
            {
                if (server["capabilities"] is not JsonArray capabilities)
                {
                    add(path.Append("capabilities"), "capabilities must be an array");
                }
                else
                {
                    var seen = new HashSet<string>(StringComparer.Ordinal);
                    for (var capIndex = 0; capIndex < capabilities.Count; capIndex++)
                    {
                        var capPath = path.Append("capabilities").Append(capIndex.ToString(CultureInfo.InvariantCulture));
                        if (!TryString(capabilities[capIndex], out var capability)
                            || !allowedCaps.Contains(capability, StringComparer.Ordinal))
                        {
                            add(capPath, "unsupported MCP capability");
                        }
                        else if (!seen.Add(capability))
                        {
                            add(capPath, "duplicate MCP capability");
                        }
                    }
                }
            }
        }
    }

    private static void AddAgentSchema(
        Action<IEnumerable<string>, string> add,
        Action<JsonObject, string[], string[]> unknown,
        Action<JsonObject, string[], string[]> required,
        JsonObject agent)
    {
        string[] agentPath = { "agent" };
        unknown(agent, new[] { "model", "governance", "tools", "limits", "requirements" }, agentPath);
        required(agent, new[] { "model", "governance" }, agentPath);

        if (agent["model"] is JsonObject model)
        {
            string[] modelPath = { "agent", "model" };
            unknown(model, new[] { "adapter", "model", "baseUrl", "credentials", "timeoutMs" }, modelPath);
            required(model, new[] { "adapter", "model" }, modelPath);
            if (!TryString(model["adapter"], out var adapter) || adapter.Length == 0)
            {
                add(modelPath.Append("adapter"), "adapter is required");
            }
            if (!TryString(model["model"], out var modelName) || modelName.Length == 0)
            {
                add(modelPath.Append("model"), "model is required");
            }
            if (model.ContainsKey("baseUrl"))
            {
                if (!TryString(model["baseUrl"], out var baseUrl)
                    || !Regex.IsMatch(baseUrl, @"\Ahttps?://", RegexOptions.CultureInvariant)
                    || !Uri.TryCreate(baseUrl, UriKind.Absolute, out var uri)
                    || (uri.Scheme != "http" && uri.Scheme != "https"))
                {
                    add(modelPath.Append("baseUrl"), "baseUrl must be an HTTP(S) URL");
                }
            }
            if (model.ContainsKey("credentials"))
            {
                if (model["credentials"] is not JsonObject credentials)
                {
                    add(modelPath.Append("credentials"), "credentials must be an object");
                }
                else
                {
                    unknown(credentials, new[] { "apiKeyEnv" }, modelPath.Append("credentials").ToArray());
                    required(credentials, new[] { "apiKeyEnv" }, modelPath.Append("credentials").ToArray());
                    if (!TryString(credentials["apiKeyEnv"], out var env) || !EnvName.IsMatch(env))
                    {
                        add(modelPath.Append("credentials").Append("apiKeyEnv"), "apiKeyEnv must be an environment variable name");
                    }
                }
            }
            if (model.ContainsKey("timeoutMs") && !IsIntInRange(model["timeoutMs"], 1, MaxPortableInt))
            {
                add(modelPath.Append("timeoutMs"), "timeoutMs is outside the portable range");
            }
        }
        else
        {
            add(agentPath.Append("model"), "model must be an object");
        }

        if (agent["governance"] is JsonObject governance)
        {
            string[] govPath = { "agent", "governance" };
            unknown(governance, new[] { "policy", "toolScope" }, govPath);
            required(governance, new[] { "toolScope" }, govPath);
            AddGovernanceSchema(add, unknown, required, governance, govPath);
        }
        else
        {
            add(agentPath.Append("governance"), "governance must be an object");
        }

        if (agent.ContainsKey("tools"))
        {
            if (agent["tools"] is not JsonArray tools)
            {
                add(agentPath.Append("tools"), "tools must be an array");
            }
            else
            {
                for (var index = 0; index < tools.Count; index++)
                {
                    var toolPath = agentPath.Append("tools").Append(index.ToString(CultureInfo.InvariantCulture)).ToArray();
                    if (tools[index] is not JsonObject tool)
                    {
                        add(toolPath, "tool entry must be an object");
                        continue;
                    }
                    unknown(tool, new[] { "name", "binding" }, toolPath);
                    required(tool, new[] { "name", "binding" }, toolPath);
                    if (!TryString(tool["name"], out var name) || name.Length == 0)
                    {
                        add(toolPath.Append("name"), "tool name is required");
                    }
                    if (!TryString(tool["binding"], out var binding) || binding.Length == 0)
                    {
                        add(toolPath.Append("binding"), "tool binding is required");
                    }
                }
            }
        }

        if (agent.ContainsKey("limits"))
        {
            if (agent["limits"] is not JsonObject limits)
            {
                add(agentPath.Append("limits"), "limits must be an object");
            }
            else
            {
                unknown(limits, new[] { "maxSteps" }, agentPath.Append("limits").ToArray());
                if (limits.ContainsKey("maxSteps") && !IsIntInRange(limits["maxSteps"], 1, MaxPortableInt))
                {
                    add(agentPath.Append("limits").Append("maxSteps"), "maxSteps is outside the portable range");
                }
            }
        }

        if (agent.ContainsKey("requirements"))
        {
            if (agent["requirements"] is not JsonArray requirements)
            {
                add(agentPath.Append("requirements"), "requirements must be an array");
            }
            else
            {
                var seen = new HashSet<string>(StringComparer.Ordinal);
                for (var index = 0; index < requirements.Count; index++)
                {
                    var reqPath = agentPath.Append("requirements").Append(index.ToString(CultureInfo.InvariantCulture));
                    if (!TryString(requirements[index], out var requirement) || !RequirementPattern.IsMatch(requirement))
                    {
                        add(reqPath, "invalid capability identifier");
                    }
                    else if (!seen.Add(requirement))
                    {
                        add(reqPath, "duplicate capability identifier");
                    }
                }
            }
        }
    }

    private static void AddGovernanceSchema(
        Action<IEnumerable<string>, string> add,
        Action<JsonObject, string[], string[]> unknown,
        Action<JsonObject, string[], string[]> required,
        JsonObject governance,
        string[] govPath)
    {
        if (governance.ContainsKey("policy"))
        {
            var policyPath = govPath.Append("policy").ToArray();
            if (governance["policy"] is not JsonObject policy)
            {
                add(policyPath, "policy must be an object");
            }
            else
            {
                unknown(policy, new[] { "mode", "binding" }, policyPath);
                required(policy, new[] { "mode" }, policyPath);
                TryString(policy["mode"], out var mode);
                if (mode != "required" && mode != "none")
                {
                    add(policyPath.Append("mode"), "unsupported policy mode");
                }
                if (mode == "required" && !policy.ContainsKey("binding"))
                {
                    add(policyPath.Append("binding"), "required policy needs a binding");
                }
                if (mode != "required" && policy.ContainsKey("binding"))
                {
                    add(policyPath.Append("binding"), "no-policy mode must not set a binding");
                }
                if (policy.ContainsKey("binding")
                    && (!TryString(policy["binding"], out var binding) || binding.Length == 0))
                {
                    add(policyPath.Append("binding"), "policy binding must be a non-empty string");
                }
            }
        }

        var scopePath = govPath.Append("toolScope").ToArray();
        if (governance["toolScope"] is not JsonObject scope)
        {
            add(scopePath, "toolScope must be an object");
            return;
        }
        unknown(scope, new[] { "mode", "names" }, scopePath);
        required(scope, new[] { "mode" }, scopePath);
        TryString(scope["mode"], out var scopeMode);
        if (scopeMode != "none" && scopeMode != "named" && scopeMode != "all-registered")
        {
            add(scopePath.Append("mode"), "unsupported tool scope mode");
        }
        if (scopeMode == "named" && !scope.ContainsKey("names"))
        {
            add(scopePath.Append("names"), "named scope needs names");
        }
        if (scopeMode != "named" && scope.ContainsKey("names"))
        {
            add(scopePath.Append("names"), "names are not valid for this scope mode");
        }
        if (scope.ContainsKey("names"))
        {
            var namesPath = scopePath.Append("names").ToArray();
            if (scope["names"] is not JsonArray names)
            {
                add(namesPath, "names must be an array");
            }
            else
            {
                if (names.Count == 0)
                {
                    add(namesPath, "names must not be empty");
                }
                var seenNames = new HashSet<string>(StringComparer.Ordinal);
                for (var index = 0; index < names.Count; index++)
                {
                    var itemPath = namesPath.Append(index.ToString(CultureInfo.InvariantCulture));
                    if (!TryString(names[index], out var name) || name.Length == 0)
                    {
                        add(itemPath, "tool scope name must be a non-empty string");
                    }
                    else if (!seenNames.Add(name))
                    {
                        add(itemPath, "duplicate tool scope name");
                    }
                }
            }
        }
    }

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

    private static bool IsBool(JsonNode? node)
        => node is JsonValue value
            && (value.GetValueKind() == JsonValueKind.True || value.GetValueKind() == JsonValueKind.False);

    private static bool IsIntInRange(JsonNode? node, long min, long max)
    {
        if (node is not JsonValue value || value.GetValueKind() != JsonValueKind.Number)
        {
            return false;
        }
        if (!decimal.TryParse(value.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number))
        {
            return false;
        }
        return number == decimal.Truncate(number) && number >= min && number <= max;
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

    private static bool TryLong(JsonNode? node, out long value)
        => long.TryParse(node?.ToJsonString() ?? "", NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out value);
}
