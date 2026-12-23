using System.Text.Json.Nodes;

namespace Praxo.Core;

internal static partial class PortableConfig
{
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
        var declaredServers = new HashSet<string>(StringComparer.Ordinal);
        var duplicateServer = false;
        if (document["mcpServers"] is JsonArray servers)
        {
            for (var index = 0; index < servers.Count; index++)
            {
                if (servers[index] is not JsonObject server)
                {
                    continue;
                }
                if (TryString(server["id"], out var serverId) && !declaredServers.Add(serverId))
                {
                    duplicateServer = true;
                }
                if (TryString(server["binding"], out var serverBinding)
                    && serverBinding.Length > 0
                    && !BindingSafe(serverBinding))
                {
                    Add("CONFIG_BINDING_INVALID",
                        new[] { "mcpServers", index.ToString(), "binding" },
                        "binding must be a stable identifier, not a URL or path");
                }
            }
        }
        if (duplicateServer)
        {
            Add("CONFIG_DUPLICATE_MCP_SERVER", new[] { "mcpServers" }, "duplicate MCP server id");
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
}
