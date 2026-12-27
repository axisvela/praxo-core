package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.ToolScope;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

final class PortableConfig {
    record LoadResult(Agent agent, PortableAssemblyReport report) {
    }

    private PortableConfig() {
    }

    static List<PortableDiagnostic> validate(byte[] data, boolean allowNoPolicy) {
        Map<String, Object> document;
        try {
            document = PortableJson.parse(data);
        } catch (PortableConfigException error) {
            return error.diagnostics();
        }
        return PortableValidator.validate(document, allowNoPolicy);
    }

    static List<PortableDiagnostic> validateFile(Path path, boolean allowNoPolicy) throws IOException {
        return validate(Files.readAllBytes(path), allowNoPolicy);
    }

    static LoadResult load(byte[] data, PortableBindings bindings,
                           boolean allowNoPolicy, Integer maxStepsCeiling) {
        List<PortableDiagnostic> diagnostics = validate(data, allowNoPolicy);
        if (!diagnostics.isEmpty()) {
            throw new PortableConfigException(diagnostics);
        }
        Map<String, Object> document = PortableJson.parse(data);
        if (!"0.3.0".equals(document.get("contractVersion"))) {
            throw failure("CONFIG_CONTRACT_UNSUPPORTED", List.of("contractVersion"),
                    "execution contract is not supported by the legacy loader");
        }
        Map<String, Object> agentSpec = PortableValidator.map(document.get("agent"));
        PortableAssemblyReport report = new PortableAssemblyReport();

        List<Object> mcpServers = PortableValidator.list(document.get("mcpServers"));
        if (mcpServers != null) {
            for (int index = 0; index < mcpServers.size(); index++) {
                Map<String, Object> server = PortableValidator.map(mcpServers.get(index));
                String id = PortableValidator.string(server.get("id"));
                String binding = PortableValidator.string(server.get("binding"));
                boolean required = !(server.get("required") instanceof Boolean flag) || flag;
                PortableMCPServerBinding instance = bindings.mcpServers().get(binding);
                if (instance == null || !id.equals(instance.id()) || !binding.equals(instance.binding())) {
                    if (required) {
                        throw bindingFailure("CONFIG_BINDING_UNRESOLVED",
                                List.of("mcpServers", Integer.toString(index)),
                                "MCP server binding is not supplied by the host");
                    }
                    report.skippedMcpServers.add(id);
                    continue;
                }
                List<Object> capabilities = PortableValidator.list(server.get("capabilities"));
                String missingCapability = null;
                if (capabilities != null) {
                    for (Object item : capabilities) {
                        String capability = PortableValidator.string(item);
                        if (!instance.capabilities().contains(capability)) {
                            missingCapability = capability;
                            break;
                        }
                    }
                }
                if (missingCapability != null) {
                    if (required) {
                        throw bindingFailure("CONFIG_BINDING_UNRESOLVED",
                                List.of("mcpServers", Integer.toString(index), "capabilities"),
                                "MCP server capability is not supplied by the host");
                    }
                    report.skippedMcpServers.add(id);
                    continue;
                }
                report.mcpServers.add(id);
            }
        }

        List<Object> requirements = PortableValidator.list(agentSpec.get("requirements"));
        if (requirements != null) {
            for (Object requirement : requirements) {
                String id = PortableValidator.string(requirement);
                if (id == null || !bindings.supportsCapability(id)) {
                    throw failure("CONFIG_CAPABILITY_UNSUPPORTED",
                            List.of("agent", "requirements"),
                            "mandatory capability is not supported by the selected implementation");
                }
            }
        }
        List<Object> extensions = PortableValidator.list(document.get("extensions"));
        PortableExtensionInstaller installer = bindings instanceof PortableExtensionInstaller value
                ? value : null;
        List<String> resolvedExtensions = new java.util.ArrayList<>();
        List<Map<String, Object>> resolvedExtensionConfigs = new java.util.ArrayList<>();
        List<PortableExtensionPlan> extensionPlans = new java.util.ArrayList<>();
        if (extensions != null) {
            for (Object item : extensions) {
                Map<String, Object> extension = PortableValidator.map(item);
                String id = PortableValidator.string(extension.get("id"));
                Object requiredValue = extension.get("required");
                boolean required = !(requiredValue instanceof Boolean flag) || flag;
                Map<String, Object> config = PortableValidator.map(extension.get("config"));
                if (config == null) {
                    config = Map.of();
                }
                if (installer != null) {
                    PortableExtensionPlan plan;
                    try {
                        plan = installer.plan(id, config);
                    } catch (RuntimeException error) {
                        if (required) {
                            throw failure("CONFIG_EXTENSION_UNSUPPORTED",
                                    List.of("extensions"),
                                    "required extension is not supported by the selected implementation");
                        }
                        report.skippedExtensions.add(id);
                        continue;
                    }
                    if (!id.equals(plan.id())) {
                        throw failure("CONFIG_EXTENSION_UNRESOLVED",
                                List.of("extensions"),
                                "extension plan does not match the declared identifier");
                    }
                    extensionPlans.add(plan);
                    resolvedExtensions.add(id);
                    resolvedExtensionConfigs.add(config);
                    continue;
                }
                if (!bindings.supportsExtension(id)) {
                    if (required) {
                        throw failure("CONFIG_EXTENSION_UNSUPPORTED",
                                List.of("extensions"),
                                "required extension is not supported by the selected implementation");
                    }
                    report.skippedExtensions.add(id);
                    continue;
                }
                resolvedExtensions.add(id);
                resolvedExtensionConfigs.add(config);
            }
        }

        Map<String, Object> modelSpec = PortableValidator.map(agentSpec.get("model"));
        Map<String, Object> credentials = PortableValidator.map(modelSpec.get("credentials"));
        PortableModelHints hints = new PortableModelHints(
                PortableValidator.string(modelSpec.get("baseUrl")),
                credentials == null ? null : PortableValidator.string(credentials.get("apiKeyEnv")),
                PortableValidator.integer(modelSpec.get("timeoutMs")));
        Model model = bindings.modelWithHints(
                PortableValidator.string(modelSpec.get("adapter")),
                PortableValidator.string(modelSpec.get("model")),
                hints);
        Registry registry = new Registry();
        List<Object> tools = PortableValidator.list(agentSpec.get("tools"));
        if (tools != null) {
            for (Object item : tools) {
                Map<String, Object> toolSpec = PortableValidator.map(item);
                String name = PortableValidator.string(toolSpec.get("name"));
                Tool tool = bindings.tool(name, PortableValidator.string(toolSpec.get("binding")));
                if (!tool.name().equals(name)) {
                    throw failure("CONFIG_BINDING_UNRESOLVED",
                            List.of("agent", "tools"),
                            "declared tool binding is not supplied by the host");
                }
                registry.register(tool);
            }
        }

        Map<String, Object> governance = PortableValidator.map(agentSpec.get("governance"));
        Map<String, Object> policySpec = PortableValidator.map(governance.get("policy"));
        Hook policy = null;
        if (policySpec != null && "required".equals(PortableValidator.string(policySpec.get("mode")))) {
            policy = bindings.policy(PortableValidator.string(policySpec.get("binding")));
            if (policy == null) {
                throw failure("CONFIG_BINDING_UNRESOLVED",
                        List.of("agent", "governance", "policy"),
                        "policy binding is not supplied by the host");
            }
        }

        AgentOptions options = new AgentOptions(model);
        options.tools = registry;
        options.policy = policy;
        options.scope = buildScope(governance, registry);
        options.allowNoPolicy = policySpec != null
                && "none".equals(PortableValidator.string(policySpec.get("mode")));
        Map<String, Object> limits = PortableValidator.map(agentSpec.get("limits"));
        long effectiveMaxSteps = 8;
        if (limits != null && limits.get("maxSteps") instanceof Long maxSteps) {
            effectiveMaxSteps = maxSteps;
        }
        if (maxStepsCeiling != null && effectiveMaxSteps > maxStepsCeiling) {
            throw failure("CONFIG_LIMIT_EXCEEDS_CEILING",
                    List.of("agent", "limits", "maxSteps"),
                    "maxSteps exceeds the host ceiling");
        }
        options.maxSteps = (int) effectiveMaxSteps;
        Agent agent;
        try {
            agent = new Agent(options);
        } catch (RuntimeException error) {
            throw failure("CONFIG_ASSEMBLY_FAILED",
                    List.of("agent"),
                    "governed assembly rejected the resolved configuration");
        }
        List<PortableExtensionPlan> activated = new java.util.ArrayList<>();
        for (int index = 0; index < resolvedExtensions.size(); index++) {
            String id = resolvedExtensions.get(index);
            if (installer != null) {
                PortableExtensionPlan plan = extensionPlans.get(index);
                try {
                    installer.install(plan);
                } catch (RuntimeException error) {
                    cleanupExtensions(installer, activated);
                    throw failure("CONFIG_EXTENSION_UNRESOLVED",
                            List.of("extensions"),
                            "extension installation or activation failed");
                }
                try {
                    installer.activate(plan);
                } catch (RuntimeException error) {
                    activated.add(plan);
                    cleanupExtensions(installer, activated);
                    throw failure("CONFIG_EXTENSION_UNRESOLVED",
                            List.of("extensions"),
                            "extension installation or activation failed");
                }
                activated.add(plan);
            } else {
                try {
                    bindings.extension(id, resolvedExtensionConfigs.get(index));
                } catch (RuntimeException error) {
                    throw failure("CONFIG_EXTENSION_UNRESOLVED",
                            List.of("extensions"),
                            "extension binding is not supplied by the host");
                }
            }
            report.extensions.add(id);
        }
        return new LoadResult(agent, report);
    }

    private static void cleanupExtensions(
            PortableExtensionInstaller installer,
            List<PortableExtensionPlan> plans) {
        for (int index = plans.size() - 1; index >= 0; index--) {
            try {
                installer.cleanup(plans.get(index));
            } catch (RuntimeException ignored) {
                // Cleanup errors must not replace the primary diagnostic.
            }
        }
    }

    private static ToolScope buildScope(Map<String, Object> governance, Registry registry) {
        Map<String, Object> scope = PortableValidator.map(governance.get("toolScope"));
        String mode = PortableValidator.string(scope.get("mode"));
        if ("none".equals(mode)) {
            return ToolScope.none();
        }
        if ("named".equals(mode)) {
            List<String> names = PortableValidator.list(scope.get("names")).stream()
                    .map(PortableValidator::string)
                    .toList();
            return ToolScope.named(names.toArray(new String[0]));
        }
        List<String> declared = registry.specs().stream().map(ToolSpec::name).toList();
        return ToolScope.named(declared.toArray(new String[0]));
    }

    private static PortableConfigException failure(String code, List<String> path, String message) {
        return new PortableConfigException(List.of(
                new PortableDiagnostic("semantics", code, path, message)));
    }

    private static PortableConfigException bindingFailure(String code, List<String> path, String message) {
        return new PortableConfigException(List.of(
                new PortableDiagnostic("binding", code, path, message)));
    }
}
