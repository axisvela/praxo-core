package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.ToolScope;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

import static com.axisvela.praxo.portableconfig.Contract04.*;
import static com.axisvela.praxo.portableconfig.Contract04Support.*;

final class Contract04Assembly {
    record Prepared(Agent agent, Model model, List<Tool> tools, Hook policy, List<String> scope) {}
    private record PlannedMCP(MCPPlan plan, List<String> path) {}

    private Contract04Assembly() {}

    static LoadResult load(byte[] data, LoadOptions options) { return load(data, options, ignored -> {}); }

    static LoadResult load(byte[] data, LoadOptions options, Consumer<Prepared> preflight) {
        if (data == null) throw error("parse", "CONFIG_JSON_INVALID");
        if (data.length > 1 << 20) throw error("parse", "CONFIG_JSON_TOO_LARGE");
        byte[] snapshot = data.clone();
        Map<String, Object> doc = parse(snapshot);
        List<PortableDiagnostic> diagnostics = PortableValidator.validate(doc, options.allowNoPolicy());
        if (!diagnostics.isEmpty()) throw translate(diagnostics);
        if (!SPEC_VERSION.equals(doc.get("contractVersion"))) throw error("semantics", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion");
        if (options.cancellation().isCancelled()) throw failure("CONFIG_BINDING_UNRESOLVED");
        Map<String, Object> agent = map(doc.get("agent"));
        long maxSteps = map(agent.get("limits")).getOrDefault("maxSteps", 8L) instanceof Long n ? n : 8;
        Integer ceiling = options.maxStepsCeiling();
        if (ceiling != null && ceiling < 1) throw error("semantics", "CONFIG_HOST_LIMIT_INVALID", "agent", "limits", "maxSteps");
        if (ceiling != null && maxSteps > ceiling) throw error("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", "agent", "limits", "maxSteps");
        Contract04Resources resources = new Contract04Resources(options.cleanupTimeoutMs());
        AssemblyReport report;
        try { report = new AssemblyReport(HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(snapshot)), resources); }
        catch (java.security.NoSuchAlgorithmException error) { throw new IllegalStateException(error); }
        try {
            List<PlannedMCP> servers = mcp(doc, options.bindings(), report);
            for (Object value : list(agent.get("requirements"))) {
                if (!options.bindings().supportsCapability(text(value))) {
                    throw error("semantics", "CONFIG_CAPABILITY_UNSUPPORTED", "agent", "requirements");
                }
            }
            ExtensionInstaller installer = options.bindings().extensionInstaller();
            List<ExtensionPlan> extensions = extensions(doc, installer, report);
            Prepared prepared = agent(agent, options.bindings(), (int) maxSteps);
            preflight.accept(prepared);
            for (PlannedMCP server : servers) {
                if (options.cancellation().isCancelled()) throw failure("CONFIG_BINDING_UNRESOLVED");
                MCPPlan plan = server.plan();
                if (plan.open() == null) continue;
                try {
                    Object opened = resources.acquire(() -> plan.open().open(options.cancellation()),
                            value -> ((MCPTransport) value).close(), server.path(), options.openTimeoutMs(), options.cancellation());
                    if (!(opened instanceof MCPTransport)) throw new IllegalStateException();
                } catch (Exception error) { throw failure("CONFIG_BINDING_UNRESOLVED", server.path().toArray(String[]::new)); }
            }
            for (ExtensionPlan plan : extensions) {
                try {
                    resources.acquire(() -> {
                        Object installed = installer.install(plan);
                        if (installed == null) throw new IllegalStateException();
                        try { installer.activate(installed); }
                        catch (Exception error) { throw new PartialResourceError(installed); }
                        return installed;
                    }, installer::cleanup, List.of("extensions"), options.openTimeoutMs(), options.cancellation());
                } catch (Exception error) { throw failure("CONFIG_EXTENSION_UNRESOLVED", "extensions"); }
                report.extensions.add(plan.id());
            }
            if (options.cancellation().isCancelled()) throw failure("CONFIG_BINDING_UNRESOLVED");
            return new LoadResult(prepared.agent(), report);
        } catch (RuntimeException | Error error) {
            List<Diagnostic> combined = new ArrayList<>(error instanceof ConfigurationError config
                    ? config.diagnostics() : List.of(new Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", List.of())));
            combined.addAll(resources.release());
            ConfigurationError converted = new ConfigurationError(combined, report);
            if (error instanceof Error fatal) {
                fatal.addSuppressed(converted);
                throw fatal;
            }
            throw converted;
        }
    }

    private static List<PlannedMCP> mcp(Map<String, Object> doc, Bindings bindings, AssemblyReport report) {
        List<PlannedMCP> plans = new ArrayList<>();
        int index = 0;
        for (Object value : list(doc.get("mcpServers"))) {
            Map<String, Object> server = map(value);
            String id = text(server.get("id")), binding = text(server.get("binding"));
            List<String> path = List.of("mcpServers", Integer.toString(index++));
            MCPPlan plan;
            try { plan = bindings.planMCPServer(id, binding); }
            catch (MCPBindingAbsent error) {
                if (!Boolean.FALSE.equals(server.get("required"))) throw failure("CONFIG_BINDING_UNRESOLVED", path.toArray(String[]::new));
                report.skippedMcpServers.add(id);
                continue;
            } catch (Exception error) { throw failure("CONFIG_BINDING_UNRESOLVED", path.toArray(String[]::new)); }
            if (plan == null || plan.binding() == null || !id.equals(plan.binding().id()) || !binding.equals(plan.binding().binding())) {
                throw failure("CONFIG_BINDING_UNRESOLVED", path.toArray(String[]::new));
            }
            for (Object capability : list(server.get("capabilities"))) {
                if (!plan.binding().capabilities().contains(text(capability))) {
                    throw failure("CONFIG_BINDING_UNRESOLVED", "mcpServers", Integer.toString(index - 1), "capabilities");
                }
            }
            plans.add(new PlannedMCP(plan, path));
            report.mcpServers.add(id);
        }
        return plans;
    }

    private static List<ExtensionPlan> extensions(Map<String, Object> doc, ExtensionInstaller installer, AssemblyReport report) {
        List<ExtensionPlan> plans = new ArrayList<>();
        for (Object value : list(doc.get("extensions"))) {
            Map<String, Object> extension = map(value);
            String id = text(extension.get("id"));
            if (installer == null) {
                if (!Boolean.FALSE.equals(extension.get("required"))) throw error("semantics", "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                report.skippedExtensions.add(id);
                continue;
            }
            ExtensionPlan plan;
            try { plan = installer.plan(id, copyMap(map(extension.get("config")))); }
            catch (Exception error) {
                if (!Boolean.FALSE.equals(extension.get("required"))) throw error("semantics", "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                report.skippedExtensions.add(id);
                continue;
            }
            try {
                if (plan == null || !id.equals(plan.id()) || !installer.verify(plan)) throw new IllegalStateException();
            } catch (Exception error) { throw failure("CONFIG_EXTENSION_UNRESOLVED", "extensions"); }
            plans.add(plan);
        }
        return plans;
    }

    private static Prepared agent(Map<String, Object> cfg, Bindings bindings, int maxSteps) {
        Map<String, Object> spec = map(cfg.get("model")), credentials = map(spec.get("credentials"));
        Model model;
        try {
            model = bindings.modelWithHints(text(spec.get("adapter")), text(spec.get("model")),
                    new ModelHints(text(spec.get("baseUrl")), text(credentials.get("apiKeyEnv")), PortableValidator.integer(spec.get("timeoutMs"))));
            if (model == null) throw new IllegalStateException();
        } catch (Exception error) { throw failure("CONFIG_BINDING_UNRESOLVED", "agent", "model"); }
        Registry registry = new Registry();
        List<Tool> tools = new ArrayList<>();
        for (Object value : list(cfg.get("tools"))) {
            Map<String, Object> toolSpec = map(value);
            try {
                Tool supplied = bindings.tool(text(toolSpec.get("name")), text(toolSpec.get("binding")));
                if (supplied == null || !toolSpec.get("name").equals(supplied.name())) throw new IllegalStateException();
                Tool frozen = freeze(supplied);
                tools.add(frozen); registry.register(frozen);
            } catch (Exception error) { throw failure("CONFIG_BINDING_UNRESOLVED", "agent", "tools"); }
        }
        Map<String, Object> governance = map(cfg.get("governance")), policySpec = map(governance.get("policy"));
        Hook policy = null;
        if ("required".equals(policySpec.get("mode"))) {
            try {
                policy = bindings.policy(text(policySpec.get("binding")));
                if (policy == null) throw new IllegalStateException();
            } catch (Exception error) { throw failure("CONFIG_BINDING_UNRESOLVED", "agent", "governance", "policy"); }
        }
        Map<String, Object> scopeSpec = map(governance.get("toolScope"));
        List<String> names = switch (text(scopeSpec.get("mode"))) {
            case "named" -> list(scopeSpec.get("names")).stream().map(Contract04Support::text).toList();
            case "all-registered" -> tools.stream().map(Tool::name).toList();
            default -> List.of();
        };
        AgentOptions options = new AgentOptions(model);
        options.tools = registry; options.policy = policy;
        options.scope = names.isEmpty() ? ToolScope.none() : ToolScope.named(names.toArray(String[]::new));
        options.allowNoPolicy = "none".equals(policySpec.get("mode")); options.maxSteps = maxSteps;
        try { return new Prepared(new Agent(options), model, List.copyOf(tools), policy, List.copyOf(names)); }
        catch (RuntimeException error) { throw failure("CONFIG_ASSEMBLY_FAILED", "agent"); }
    }
}
