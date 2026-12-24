using System.Text.Json.Nodes;

namespace Praxo.Core;

internal static partial class PortableConfig
{
    private static (Agent Agent, PortableAssemblyReport Report) Assemble(
        JsonObject document,
        IPortableBindings bindings,
        int? maxStepsCeiling)
    {
        var report = new PortableAssemblyReport();
        if (document["contractVersion"] is not JsonValue contractNode
            || !contractNode.TryGetValue<string>(out var contractVersion)
            || contractVersion != LegacyContractVersion)
        {
            throw new PortableConfigException(new[]
            {
                new PortableDiagnostic
                {
                    Stage = "semantics",
                    Code = "CONFIG_CONTRACT_UNSUPPORTED",
                    Path = new[] { "contractVersion" },
                    Message = "execution contract is not supported by this implementation",
                },
            });
        }
        var agentSpec = document["agent"]!.AsObject();
        if (document["mcpServers"] is JsonArray servers)
        {
            for (var index = 0; index < servers.Count; index++)
            {
                var server = servers[index]!.AsObject();
                var id = server["id"]!.GetValue<string>();
                var binding = server["binding"]!.GetValue<string>();
                var required = !server.TryGetPropertyValue("required", out var requiredNode)
                    || requiredNode!.GetValue<bool>();
                var instance = bindings.McpServer(id, binding);
                if (instance == null
                    || !string.Equals(instance.Id, id, StringComparison.Ordinal)
                    || !string.Equals(instance.Binding, binding, StringComparison.Ordinal))
                {
                    if (required)
                    {
                        throw BindingFailure("CONFIG_BINDING_UNRESOLVED",
                            new[] { "mcpServers", index.ToString() },
                            "MCP server binding is not supplied by the host");
                    }
                    report.SkippedMcpServers.Add(id);
                    continue;
                }
                var missingCapability = (server["capabilities"] as JsonArray)?
                    .Select(item => item!.GetValue<string>())
                    .FirstOrDefault(capability => !instance.Capabilities.Contains(capability, StringComparer.Ordinal));
                if (missingCapability != null)
                {
                    if (required)
                    {
                        throw BindingFailure("CONFIG_BINDING_UNRESOLVED",
                            new[] { "mcpServers", index.ToString(), "capabilities" },
                            "MCP server capability is not supplied by the host");
                    }
                    report.SkippedMcpServers.Add(id);
                    continue;
                }
                report.McpServers.Add(id);
            }
        }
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
        var installer = bindings as IPortableExtensionInstaller;
        var resolvedExtensions = new List<(string Id, JsonObject? Config)>();
        var extensionPlans = new List<PortableExtensionPlan>();
        if (document["extensions"] is JsonArray extensions)
        {
            foreach (var node in extensions)
            {
                var extension = node!.AsObject();
                var id = extension["id"]!.GetValue<string>();
                var required = !extension.TryGetPropertyValue("required", out var requiredNode)
                    || requiredNode!.GetValue<bool>();
                if (installer != null)
                {
                    PortableExtensionPlan plan;
                    try
                    {
                        plan = installer.Plan(id, extension["config"] as JsonObject);
                    }
                    catch (Exception)
                    {
                        if (required)
                        {
                            throw Failure("CONFIG_EXTENSION_UNSUPPORTED", "required extension is not supported by the selected implementation");
                        }
                        report.SkippedExtensions.Add(id);
                        continue;
                    }
                    if (!string.Equals(plan.Id, id, StringComparison.Ordinal))
                    {
                        throw Failure("CONFIG_EXTENSION_UNRESOLVED", "extension plan does not match the declared identifier");
                    }
                    extensionPlans.Add(plan);
                    resolvedExtensions.Add((id, extension["config"] as JsonObject));
                    continue;
                }
                if (!bindings.SupportsExtension(id))
                {
                    if (required)
                    {
                        throw Failure("CONFIG_EXTENSION_UNSUPPORTED", "required extension is not supported by the selected implementation");
                    }
                    report.SkippedExtensions.Add(id);
                    continue;
                }
                resolvedExtensions.Add((id, extension["config"] as JsonObject));
            }
        }

        var modelSpec = agentSpec["model"]!.AsObject();
        var credentials = modelSpec["credentials"] as JsonObject;
        var hints = new PortableModelHints
        {
            BaseUrl = modelSpec["baseUrl"]?.GetValue<string>(),
            CredentialEnv = credentials?["apiKeyEnv"]?.GetValue<string>(),
            TimeoutMs = modelSpec["timeoutMs"]?.GetValue<long>(),
        };
        var model = bindings.ModelWithHints(
            modelSpec["adapter"]!.GetValue<string>(),
            modelSpec["model"]!.GetValue<string>(),
            hints);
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
        Agent agent;
        try
        {
            agent = new Agent(options);
        }
        catch (Exception)
        {
            throw Failure("CONFIG_ASSEMBLY_FAILED", "governed assembly rejected the resolved configuration");
        }
        var activated = new List<PortableExtensionPlan>();
        for (var index = 0; index < resolvedExtensions.Count; index++)
        {
            var (id, extensionConfig) = resolvedExtensions[index];
            if (installer != null)
            {
                var plan = extensionPlans[index];
                try
                {
                    installer.Install(plan);
                }
                catch (Exception)
                {
                    CleanupExtensions(installer, activated);
                    throw Failure("CONFIG_EXTENSION_UNRESOLVED", "extension installation or activation failed");
                }
                try
                {
                    installer.Activate(plan);
                }
                catch (Exception)
                {
                    activated.Add(plan);
                    CleanupExtensions(installer, activated);
                    throw Failure("CONFIG_EXTENSION_UNRESOLVED", "extension installation or activation failed");
                }
                activated.Add(plan);
            }
            else
            {
                try
                {
                    bindings.Extension(id, extensionConfig);
                }
                catch (Exception)
                {
                    throw Failure("CONFIG_EXTENSION_UNRESOLVED", "extension binding is not supplied by the host");
                }
            }
            report.Extensions.Add(id);
        }
        return (agent, report);
    }

    private static void CleanupExtensions(
        IPortableExtensionInstaller installer,
        List<PortableExtensionPlan> plans)
    {
        for (var index = plans.Count - 1; index >= 0; index--)
        {
            try
            {
                installer.Cleanup(plans[index]);
            }
            catch (Exception)
            {
                // Cleanup errors must not replace the primary diagnostic.
            }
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

    private static PortableConfigException BindingFailure(
        string code,
        IReadOnlyList<string> path,
        string message)
        => new(new[]
        {
            new PortableDiagnostic
            {
                Stage = "binding",
                Code = code,
                Path = path,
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
}
