using System.Text.Json;
using System.Text.Json.Nodes;

namespace Praxo.Core;

internal static partial class PortableConfig
{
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
        if (document.ContainsKey("mcpServers"))
        {
            if (document["mcpServers"] is not JsonArray servers)
            {
                Add(new[] { "mcpServers" }, "mcpServers must be an array");
            }
            else
            {
                var allowedCapabilities = new HashSet<string>(StringComparer.Ordinal)
                {
                    "tools.list", "tools.call", "tools.read",
                };
                for (var index = 0; index < servers.Count; index++)
                {
                    var indexText = index.ToString();
                    if (servers[index] is not JsonObject server)
                    {
                        Add(new[] { "mcpServers", indexText }, "MCP server entry must be an object");
                        continue;
                    }
                    Unknown(server, new[] { "id", "transport", "required", "capabilities", "binding" },
                        "mcpServers", indexText);
                    if (!TryString(server["id"], out var serverId) || !ExtensionId.IsMatch(serverId))
                    {
                        Add(new[] { "mcpServers", indexText, "id" },
                            "MCP server id must be a versioned stable identifier");
                    }
                    if (!TryString(server["transport"], out var transport) || transport != "host-bound")
                    {
                        Add(new[] { "mcpServers", indexText, "transport" },
                            "only host-bound MCP transport is supported");
                    }
                    if (server.ContainsKey("required"))
                    {
                        var requiredNode = server["required"];
                        var kind = requiredNode?.GetValueKind();
                        if (kind != JsonValueKind.True && kind != JsonValueKind.False)
                        {
                            Add(new[] { "mcpServers", indexText, "required" }, "required must be a boolean");
                        }
                    }
                    if (!TryString(server["binding"], out var serverBinding) || serverBinding.Length == 0)
                    {
                        Add(new[] { "mcpServers", indexText, "binding" }, "MCP server binding is required");
                    }
                    if (server.ContainsKey("capabilities"))
                    {
                        if (server["capabilities"] is not JsonArray capabilities)
                        {
                            Add(new[] { "mcpServers", indexText, "capabilities" },
                                "capabilities must be an array");
                        }
                        else
                        {
                            var seenCaps = new HashSet<string>(StringComparer.Ordinal);
                            for (var capIndex = 0; capIndex < capabilities.Count; capIndex++)
                            {
                                var capText = capIndex.ToString();
                                if (!TryString(capabilities[capIndex], out var capability)
                                    || !allowedCapabilities.Contains(capability))
                                {
                                    Add(new[] { "mcpServers", indexText, "capabilities", capText },
                                        "unsupported MCP capability");
                                }
                                else if (!seenCaps.Add(capability))
                                {
                                    Add(new[] { "mcpServers", indexText, "capabilities", capText },
                                        "duplicate MCP capability");
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
