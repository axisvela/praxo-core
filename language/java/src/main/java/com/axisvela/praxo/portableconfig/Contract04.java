package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.CancellationToken;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Tool;

import java.util.List;
import java.util.Map;
import java.util.Set;

public final class Contract04 {
    public static final String SPEC_VERSION = "0.4.0";

    private Contract04() {}

    public record Diagnostic(String stage, String code, List<String> path) {
        public Diagnostic { path = List.copyOf(path); }
    }

    public record ModelHints(String baseUrl, String credentialEnv, Long timeoutMs) {}

    public record ExtensionPlan(String id, String version, String digest, List<String> permissions) {
        public ExtensionPlan { permissions = permissions == null ? List.of() : List.copyOf(permissions); }
    }

    public interface ExtensionInstaller {
        ExtensionPlan plan(String id, Map<String, Object> config) throws Exception;
        boolean verify(ExtensionPlan plan) throws Exception;
        Object install(ExtensionPlan plan) throws Exception;
        void activate(Object installed) throws Exception;
        void cleanup(Object installed) throws Exception;
    }

    public interface MCPTransport extends AutoCloseable {
        @Override void close() throws Exception;
    }

    public interface MCPOpener {
        MCPTransport open(CancellationToken cancellation) throws Exception;
    }

    public record MCPServerBinding(String id, String binding, Set<String> capabilities, Object value) {
        public MCPServerBinding { capabilities = capabilities == null ? Set.of() : Set.copyOf(capabilities); }
    }

    public record MCPPlan(MCPServerBinding binding, MCPOpener open) {}

    public static final class MCPBindingAbsent extends Exception {}

    public static final class PartialResourceError extends Exception {
        private final Object resource;
        public PartialResourceError(Object resource) { super("partial resource acquisition"); this.resource = resource; }
        public Object resource() { return resource; }
    }

    public interface Bindings {
        Model model(String adapter, String name) throws Exception;
        default Model modelWithHints(String adapter, String name, ModelHints hints) throws Exception {
            return model(adapter, name);
        }
        Tool tool(String name, String binding) throws Exception;
        Hook policy(String binding) throws Exception;
        default boolean supportsCapability(String id) { return false; }
        default ExtensionInstaller extensionInstaller() { return null; }
        default Map<String, MCPServerBinding> mcpServers() { return Map.of(); }
        default MCPPlan planMCPServer(String id, String binding) throws Exception {
            Map<String, MCPServerBinding> supplied = mcpServers();
            if (!supplied.containsKey(binding)) throw new MCPBindingAbsent();
            return new MCPPlan(supplied.get(binding), null);
        }
    }

    public record LoadOptions(Bindings bindings, boolean allowNoPolicy, Integer maxStepsCeiling,
            long openTimeoutMs, long cleanupTimeoutMs, CancellationToken cancellation) {
        public LoadOptions {
            if (bindings == null || cancellation == null || openTimeoutMs < 1 || cleanupTimeoutMs < 1
                    || openTimeoutMs > Integer.MAX_VALUE || cleanupTimeoutMs > Integer.MAX_VALUE) {
                throw Contract04Support.failure("CONFIG_BINDING_UNRESOLVED");
            }
        }
        public static LoadOptions defaults(Bindings bindings) {
            return new LoadOptions(bindings, false, null, 5000, 1000, new CancellationToken());
        }
    }

    public static final class AssemblyReport {
        private final String revision;
        final java.util.ArrayList<String> extensions = new java.util.ArrayList<>();
        final java.util.ArrayList<String> skippedExtensions = new java.util.ArrayList<>();
        final java.util.ArrayList<String> mcpServers = new java.util.ArrayList<>();
        final java.util.ArrayList<String> skippedMcpServers = new java.util.ArrayList<>();
        private final Contract04Resources resources;
        AssemblyReport(String revision, Contract04Resources resources) {
            this.revision = revision; this.resources = resources;
        }
        public String revision() { return revision; }
        public List<String> extensions() { return List.copyOf(extensions); }
        public List<String> skippedExtensions() { return List.copyOf(skippedExtensions); }
        public List<String> mcpServers() { return List.copyOf(mcpServers); }
        public List<String> skippedMcpServers() { return List.copyOf(skippedMcpServers); }
        public List<Diagnostic> release() { return resources.release(); }
    }

    public record LoadResult(Agent agent, AssemblyReport report) {}

    public static final class ConfigurationError extends RuntimeException {
        private final List<Diagnostic> diagnostics;
        private final AssemblyReport report;
        ConfigurationError(List<Diagnostic> diagnostics, AssemblyReport report) {
            super(diagnostics.stream().map(Diagnostic::code).reduce((a, b) -> a + "; " + b).orElse("configuration refused"));
            this.diagnostics = List.copyOf(diagnostics); this.report = report;
        }
        public List<Diagnostic> diagnostics() { return diagnostics; }
        public AssemblyReport report() { return report; }
    }

    public static LoadResult load(byte[] data, LoadOptions options) {
        return Contract04Assembly.load(data, options);
    }

    public record Limits(int childRuns, int modelCalls, int toolCalls, int maxDepth) {
        public Limits {
            if (childRuns < 0 || modelCalls < 0 || toolCalls < 0 || maxDepth < 0) {
                throw new DelegationError("input-denied");
            }
        }
    }

    public static final class DelegationError extends RuntimeException {
        private final String reason;
        public DelegationError(String reason) { super("delegation " + reason); this.reason = reason; }
        public String reason() { return reason; }
    }

    public interface Reservation {
        Object dispatch() throws Exception;
        void release();
    }

    public record Launch(String prompt, List<String> tools) {
        public Launch { tools = List.copyOf(tools); }
    }

    public static Limits parseLimits(byte[] data) {
        try {
            Map<String, Object> value = Contract04Support.parse(data);
            if (!value.keySet().equals(Set.of("childRuns", "modelCalls", "toolCalls", "maxDepth"))) throw new IllegalArgumentException();
            int[] limits = new int[4];
            int index = 0;
            for (String name : List.of("childRuns", "modelCalls", "toolCalls", "maxDepth")) {
                Long number = PortableValidator.integer(value.get(name));
                if (number == null || number < 0 || number > Integer.MAX_VALUE) throw new IllegalArgumentException();
                limits[index++] = number.intValue();
            }
            return new Limits(limits[0], limits[1], limits[2], limits[3]);
        } catch (RuntimeException error) { throw new DelegationError("input-denied"); }
    }

    public static Launch parseLaunch(byte[] data) {
        Map<String, Object> value;
        try { value = Contract04Support.parse(data); }
        catch (RuntimeException error) { throw new DelegationError("input-denied"); }
        if (Set.of("depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry")
                .stream().anyMatch(value::containsKey)) throw new DelegationError("reset-denied");
        if (!value.keySet().equals(Set.of("prompt", "tools")) || !(value.get("prompt") instanceof String prompt)
                || !(value.get("tools") instanceof List<?> raw)
                || raw.stream().anyMatch(item -> !(item instanceof String))) throw new DelegationError("input-denied");
        List<String> names = raw.stream().map(String.class::cast).toList();
        Contract04Node.names(names);
        return new Launch(prompt, names);
    }
}
