using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Praxo.Core.Config04;

public static partial class PortableConfig04
{
    public const string ContractVersion = "0.4.0";

    public static ConfigAssembly04Result Assemble(
        byte[] data,
        IConfigBindings04 bindings,
        bool hostAllowNoPolicy = false,
        int? maxStepsCeiling = null,
        string installedContract = ContractVersion,
        TimeSpan? openTimeout = null,
        TimeSpan? cleanupTimeout = null,
        CancellationToken cancellationToken = default)
        => AssembleAsync(
            data, bindings, hostAllowNoPolicy, maxStepsCeiling, installedContract,
            openTimeout, cleanupTimeout, cancellationToken).ConfigureAwait(false).GetAwaiter().GetResult();

    public static ConfigAssembly04Result Assemble(
        string json,
        IConfigBindings04 bindings,
        bool hostAllowNoPolicy = false,
        int? maxStepsCeiling = null,
        string installedContract = ContractVersion,
        TimeSpan? openTimeout = null,
        TimeSpan? cleanupTimeout = null,
        CancellationToken cancellationToken = default)
        => Assemble(
            Encoding.UTF8.GetBytes(json ?? ""), bindings, hostAllowNoPolicy, maxStepsCeiling,
            installedContract, openTimeout, cleanupTimeout, cancellationToken);

    public static (Agent Agent, ConfigAssemblyReport04 Report) Load(
        byte[] data,
        IConfigBindings04 bindings,
        bool hostAllowNoPolicy = false,
        int? maxStepsCeiling = null)
    {
        var result = Assemble(data, bindings, hostAllowNoPolicy, maxStepsCeiling);
        if (!result.Succeeded)
        {
            throw new PortableConfig04Exception(result.Diagnostics, result.Report);
        }
        return (result.Agent!, result.Report);
    }

    public static async Task<ConfigAssembly04Result> AssembleAsync(
        byte[]? data,
        IConfigBindings04? bindings,
        bool hostAllowNoPolicy = false,
        int? maxStepsCeiling = null,
        string installedContract = ContractVersion,
        TimeSpan? openTimeout = null,
        TimeSpan? cleanupTimeout = null,
        CancellationToken cancellationToken = default)
    {
        var openBound = openTimeout ?? TimeSpan.FromSeconds(5);
        var cleanupBound = cleanupTimeout ?? TimeSpan.FromSeconds(1);
        var lifetime = new ConfigLifetime04(cleanupBound);
        var report = new ConfigAssemblyReport04 { Lifetime = lifetime };
        if (openBound <= TimeSpan.Zero || cleanupBound <= TimeSpan.Zero
            || openBound == Timeout.InfiniteTimeSpan || cleanupBound == Timeout.InfiniteTimeSpan)
        {
            return Failure(report, Diag(
                "CONFIG_BINDING_UNRESOLVED", "binding", Array.Empty<string>(),
                "candidate preparation bounds are invalid"));
        }

        var snapshot = data == null ? null : (byte[])data.Clone();
        var (document, parseError) = Parse(snapshot);
        if (parseError != null)
        {
            return Failure(report, parseError);
        }
        var validation = ValidateDocument(document!, hostAllowNoPolicy);
        if (validation.Count > 0)
        {
            return Failure(report, validation);
        }
        report.Revision = Convert.ToHexString(SHA256.HashData(snapshot!)).ToLowerInvariant();

        try
        {
            if (bindings == null)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", Array.Empty<string>(),
                    "host bindings are required");
            }
            TryString(document!["contractVersion"], out var contractVersion);
            if (!string.Equals(contractVersion, ContractVersion, StringComparison.Ordinal)
                || !string.Equals(contractVersion, installedContract, StringComparison.Ordinal))
            {
                throw Refusal("CONFIG_CONTRACT_UNSUPPORTED", "semantics", new[] { "contractVersion" },
                    "execution contract is not supported by this implementation");
            }

            var agentSpec = document!["agent"]!.AsObject();
            var limit = 8L;
            if (agentSpec["limits"] is JsonObject limitsNode && limitsNode.ContainsKey("maxSteps"))
            {
                TryLong(limitsNode["maxSteps"], out limit);
            }
            if (maxStepsCeiling.HasValue)
            {
                if (maxStepsCeiling.Value < 1 || maxStepsCeiling.Value > MaxPortableInt)
                {
                    throw Refusal("CONFIG_HOST_LIMIT_INVALID", "semantics",
                        new[] { "agent", "limits", "maxSteps" }, "host ceiling is outside the supported range");
                }
                if (limit > maxStepsCeiling.Value)
                {
                    throw Refusal("CONFIG_LIMIT_EXCEEDS_CEILING", "semantics",
                        new[] { "agent", "limits", "maxSteps" }, "maxSteps exceeds the host ceiling");
                }
            }
            if (cancellationToken.IsCancellationRequested)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", Array.Empty<string>(),
                    "candidate preparation was canceled");
            }

            var mcpPlans = ResolveMcpPlans(document, bindings, report);
            if (agentSpec["requirements"] is JsonArray requirements)
            {
                foreach (var node in requirements)
                {
                    var requirement = node!.GetValue<string>();
                    bool supported;
                    try
                    {
                        supported = bindings.SupportsCapability(requirement);
                    }
                    catch (Exception)
                    {
                        supported = false;
                    }
                    if (!supported)
                    {
                        throw Refusal("CONFIG_CAPABILITY_UNSUPPORTED", "semantics",
                            new[] { "agent", "requirements" },
                            "mandatory capability is not supported by the selected implementation");
                    }
                }
            }

            var (installer, extensionPlans) = PlanExtensions(document, bindings, report);
            var agent = BuildAgent(document, bindings, (int)limit);

            await OpenTransportsAsync(mcpPlans, lifetime, openBound, cleanupBound, cancellationToken)
                .ConfigureAwait(false);
            await InstallExtensionsAsync(installer, extensionPlans, lifetime, report, openBound, cleanupBound, cancellationToken)
                .ConfigureAwait(false);

            if (cancellationToken.IsCancellationRequested)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", Array.Empty<string>(),
                    "candidate preparation was canceled");
            }
            return new ConfigAssembly04Result(agent, report, Array.Empty<ConfigDiagnostic04>());
        }
        catch (ConfigRefusalException refusal)
        {
            return await FailPreparationAsync(lifetime, report, refusal.Diagnostic).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return await FailPreparationAsync(
                lifetime, report,
                Diag("CONFIG_BINDING_UNRESOLVED", "binding", Array.Empty<string>(),
                    "candidate preparation was canceled")).ConfigureAwait(false);
        }
    }

    private static List<(string[] Path, McpServerPlan04 Plan)> ResolveMcpPlans(
        JsonObject document,
        IConfigBindings04 bindings,
        ConfigAssemblyReport04 report)
    {
        var plans = new List<(string[] Path, McpServerPlan04 Plan)>();
        if (document["mcpServers"] is not JsonArray servers)
        {
            return plans;
        }
        var planner = bindings as IMcpServerPlanner04;
        for (var index = 0; index < servers.Count; index++)
        {
            var path = new[] { "mcpServers", index.ToString() };
            var server = servers[index]!.AsObject();
            var id = server["id"]!.GetValue<string>();
            var binding = server["binding"]!.GetValue<string>();
            var required = !server.ContainsKey("required") || server["required"]!.GetValue<bool>();
            McpServerPlan04? plan = null;
            var absent = false;
            if (planner != null)
            {
                try
                {
                    plan = planner.PlanMcpServer(id, binding);
                }
                catch (McpBindingAbsent04Exception)
                {
                    absent = true;
                }
                catch (Exception)
                {
                    throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                        "MCP server binding is not supplied by the host");
                }
            }
            else
            {
                McpServerBinding04? instance = null;
                try
                {
                    instance = bindings.McpServer(id, binding);
                }
                catch (McpBindingAbsent04Exception)
                {
                    absent = true;
                }
                catch (Exception)
                {
                    throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                        "MCP server binding is not supplied by the host");
                }
                plan = instance == null ? null : new McpServerPlan04(instance);
            }

            if (absent || plan?.Binding == null)
            {
                if (required)
                {
                    throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                        "MCP server binding is not supplied by the host");
                }
                report.MutableSkippedMcpServers.Add(id);
                continue;
            }

            var bound = plan.Binding;
            if (!string.Equals(bound.Id, id, StringComparison.Ordinal)
                || !string.Equals(bound.Binding, binding, StringComparison.Ordinal))
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                    "MCP server identity or binding does not match the declaration");
            }
            var supplied = new HashSet<string>(bound.Capabilities ?? Array.Empty<string>(), StringComparer.Ordinal);
            if (server["capabilities"] is JsonArray capabilities
                && capabilities.Any(item => !supplied.Contains(item!.GetValue<string>())))
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding",
                    path.Append("capabilities"),
                    "MCP server capability is not supplied by the host");
            }
            plans.Add((path, plan));
            report.MutableMcpServers.Add(id);
        }
        return plans;
    }

    private static (IConfigExtensionInstaller04? Installer, List<ExtensionPlan04> Plans) PlanExtensions(
        JsonObject document,
        IConfigBindings04 bindings,
        ConfigAssemblyReport04 report)
    {
        var plans = new List<ExtensionPlan04>();
        if (document["extensions"] is not JsonArray extensions || extensions.Count == 0)
        {
            return (null, plans);
        }
        if (bindings is not IConfigExtensionInstaller04 installer)
        {
            throw Refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", "binding", new[] { "extensions" },
                "candidate extension requires planning, verification and owned cleanup");
        }
        foreach (var node in extensions)
        {
            var extension = node!.AsObject();
            var id = extension["id"]!.GetValue<string>();
            var required = !extension.ContainsKey("required") || extension["required"]!.GetValue<bool>();
            var config = extension["config"] is JsonObject cfg ? (JsonObject)cfg.DeepClone() : new JsonObject();
            ExtensionPlan04? plan;
            try
            {
                plan = installer.Plan(id, config);
            }
            catch (Exception)
            {
                if (!required)
                {
                    report.MutableSkippedExtensions.Add(id);
                    continue;
                }
                throw Refusal("CONFIG_EXTENSION_UNSUPPORTED", "semantics", new[] { "extensions" },
                    "required extension is not supported by the selected implementation");
            }
            if (plan == null || !string.Equals(plan.Id, id, StringComparison.Ordinal))
            {
                throw Refusal("CONFIG_EXTENSION_UNRESOLVED", "binding", new[] { "extensions" },
                    "extension plan does not match the declared identifier");
            }
            try
            {
                installer.Verify(plan);
            }
            catch (Exception)
            {
                throw Refusal("CONFIG_EXTENSION_UNRESOLVED", "binding", new[] { "extensions" },
                    "extension digest or provenance verification failed");
            }
            plans.Add(plan);
        }
        return (installer, plans);
    }

    private static Agent BuildAgent(JsonObject document, IConfigBindings04 bindings, int limit)
    {
        var agentSpec = document["agent"]!.AsObject();
        var modelSpec = agentSpec["model"]!.AsObject();
        var hints = new ConfigModelHints04
        {
            BaseUrl = TryString(modelSpec["baseUrl"], out var baseUrl) ? baseUrl : null,
            CredentialEnv = modelSpec["credentials"] is JsonObject creds
                && TryString(creds["apiKeyEnv"], out var env) ? env : null,
            TimeoutMs = modelSpec.ContainsKey("timeoutMs") && TryLong(modelSpec["timeoutMs"], out var timeout)
                ? timeout
                : null,
        };
        IModel model;
        try
        {
            model = bindings.ModelWithHints(
                modelSpec["adapter"]!.GetValue<string>(),
                modelSpec["model"]!.GetValue<string>(),
                hints);
        }
        catch (Exception)
        {
            throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "agent", "model" },
                "model binding is not supplied by the host");
        }
        if (model == null)
        {
            throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "agent", "model" },
                "model binding is not supplied by the host");
        }

        var registry = new ToolRegistry();
        var declared = new List<string>();
        if (agentSpec["tools"] is JsonArray tools)
        {
            foreach (var node in tools)
            {
                var toolSpec = node!.AsObject();
                var name = toolSpec["name"]!.GetValue<string>();
                ITool tool;
                try
                {
                    tool = bindings.Tool(name, toolSpec["binding"]!.GetValue<string>());
                }
                catch (Exception)
                {
                    throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "agent", "tools" },
                        "declared tool binding is not supplied by the host");
                }
                if (tool == null || !string.Equals(tool.Name, name, StringComparison.Ordinal))
                {
                    throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "agent", "tools" },
                        "declared tool binding is not supplied by the host");
                }
                registry.Register(tool);
                declared.Add(name);
            }
        }

        var governance = agentSpec["governance"]!.AsObject();
        var policySpec = governance["policy"] as JsonObject;
        var policyMode = policySpec!["mode"]!.GetValue<string>();
        IPolicyHook? policy = null;
        if (policyMode == "required")
        {
            try
            {
                policy = bindings.Policy(policySpec["binding"]!.GetValue<string>());
            }
            catch (Exception)
            {
                policy = null;
            }
            if (policy == null)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding",
                    new[] { "agent", "governance", "policy" }, "policy binding is not supplied by the host");
            }
        }

        var scopeSpec = governance["toolScope"]!.AsObject();
        var scopeMode = scopeSpec["mode"]!.GetValue<string>();
        var scope = scopeMode switch
        {
            "none" => ToolScope.None(),
            "named" => ToolScope.Named(scopeSpec["names"]!.AsArray()
                .Select(item => item!.GetValue<string>()).ToArray()),
            _ => declared.Count > 0
                ? ToolScope.Named(declared.Distinct(StringComparer.Ordinal).ToArray())
                : ToolScope.None(),
        };

        try
        {
            return new Agent(new AgentOptions(model)
            {
                Tools = registry,
                Policy = policy,
                Scope = scope,
                AllowNoPolicy = policyMode == "none",
                MaxSteps = limit,
            });
        }
        catch (Exception)
        {
            throw Refusal("CONFIG_ASSEMBLY_FAILED", "binding", new[] { "agent" },
                "governed assembly rejected the resolved configuration");
        }
    }
}
