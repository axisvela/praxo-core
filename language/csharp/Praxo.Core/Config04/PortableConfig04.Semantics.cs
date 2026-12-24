using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core.Config04;

public static partial class PortableConfig04
{
    public static IReadOnlyList<ConfigDiagnostic04> Validate(byte[] data, bool hostAllowNoPolicy = false)
    {
        var (document, error) = Parse(data);
        if (error != null)
        {
            return new[] { error };
        }
        return ValidateDocument(document!, hostAllowNoPolicy);
    }

    public static IReadOnlyList<ConfigDiagnostic04> Validate(string json, bool hostAllowNoPolicy = false)
        => Validate(Encoding.UTF8.GetBytes(json ?? ""), hostAllowNoPolicy);

    public static IReadOnlyList<ConfigDiagnostic04> ValidateFile(string path, bool hostAllowNoPolicy = false)
        => Validate(File.ReadAllBytes(path), hostAllowNoPolicy);

    private static IReadOnlyList<ConfigDiagnostic04> ValidateDocument(JsonObject document, bool hostAllowNoPolicy)
    {
        var diagnostics = new List<ConfigDiagnostic04>();
        AddSchema(diagnostics, document);
        AddSemantics(diagnostics, document, hostAllowNoPolicy);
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

    private static void AddSemantics(
        List<ConfigDiagnostic04> diagnostics,
        JsonObject document,
        bool hostAllowNoPolicy)
    {
        void Add(string code, IEnumerable<string> path, string message)
            => diagnostics.Add(new ConfigDiagnostic04("semantics", code, path, message));

        var agent = document["agent"] as JsonObject ?? new JsonObject();
        var governance = agent["governance"] as JsonObject ?? new JsonObject();
        if (governance["policy"] is null)
        {
            Add("CONFIG_POLICY_REQUIRED", new[] { "agent", "governance", "policy" },
                "policy must be explicitly configured or explicitly opted out");
        }
        if (governance["policy"] is JsonObject policy)
        {
            if (TryString(policy["mode"], out var policyMode) && policyMode == "none" && !hostAllowNoPolicy)
            {
                Add("CONFIG_POLICY_NOT_PERMITTED", new[] { "agent", "governance", "policy", "mode" },
                    "no-policy mode requires a trusted host opt-in");
            }
            if (TryString(policy["binding"], out var policyBinding) && !BindingSafe(policyBinding))
            {
                Add("CONFIG_BINDING_INVALID", new[] { "agent", "governance", "policy", "binding" },
                    "binding must be a stable identifier, not a URL or path");
            }
        }

        var declared = new HashSet<string>(StringComparer.Ordinal);
        var duplicateNames = new HashSet<string>(StringComparer.Ordinal);
        if (agent["tools"] is JsonArray tools)
        {
            for (var index = 0; index < tools.Count; index++)
            {
                if (tools[index] is not JsonObject tool)
                {
                    continue;
                }
                if (TryString(tool["name"], out var name) && !declared.Add(name))
                {
                    duplicateNames.Add(name);
                }
                if (TryString(tool["binding"], out var binding) && !BindingSafe(binding))
                {
                    Add("CONFIG_BINDING_INVALID",
                        new[] { "agent", "tools", index.ToString(), "binding" },
                        "binding must be a stable identifier, not a URL or path");
                }
            }
        }
        foreach (var name in duplicateNames.OrderBy(item => item, StringComparer.Ordinal))
        {
            Add("CONFIG_DUPLICATE_TOOL", new[] { "agent", "tools" }, $"duplicate tool name {name}");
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
                        $"named scope references undeclared tool {name}");
                }
            }
        }

        var declaredExtensions = new HashSet<string>(StringComparer.Ordinal);
        var duplicateExtension = false;
        if (document["extensions"] is JsonArray extensions)
        {
            foreach (var node in extensions)
            {
                if (node is JsonObject extension
                    && TryString(extension["id"], out var id)
                    && !declaredExtensions.Add(id))
                {
                    duplicateExtension = true;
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
