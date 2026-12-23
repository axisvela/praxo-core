package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.FuncTool;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;

public final class PortableConfigSelfTest {
    private static int passed;

    private PortableConfigSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        Path root = proposalRoot();
        manifest(root, "fixtures/manifest.json");
        manifest(root, "fixtures/mcp-manifest.json");
        inputLimits();
        defaultMaxStepsCeiling();
        loadAndRun(root);
        policyDenial(root);
        requiredExtension(root);
        optionalExtension(root);
        resolvedExtension(root);
        mcpBinding(root);
        cleanupOnFailure(root);
        System.out.println("portable config self-test passed (" + passed + ")");
    }

    private static void manifest(Path root, String manifestPath) throws Exception {
        Map<String, Object> document = Json.object(Files.readString(root.resolve(manifestPath)));
        for (Object item : Json.asArray(document.get("cases"))) {
            Map<String, Object> testCase = Json.asObject(item);
            String file = Json.string(testCase.get("file"));
            boolean valid = Json.bool(testCase.get("valid"));
            boolean allowNoPolicy = Json.bool(testCase, "hostAllowNoPolicy", false);
            List<PortableDiagnostic> diagnostics = PortableConfig.validateFile(
                    root.resolve(file), allowNoPolicy);
            check(diagnostics.isEmpty() == valid, "manifest " + file + ": " + diagnostics);
            Object expected = testCase.get("expect");
            if (expected != null) {
                for (Object expectation : Json.asArray(expected)) {
                    Map<String, Object> entry = Json.asObject(expectation);
                    String key = Json.string(entry.get("stage")) + "/" + Json.string(entry.get("code"));
                    boolean found = diagnostics.stream()
                            .anyMatch(diagnostic -> (diagnostic.stage() + "/" + diagnostic.code()).equals(key));
                    check(found, "manifest " + file + " missing " + key);
                }
            }
        }
    }

    private static void loadAndRun(Path root) throws Exception {
        AtomicInteger calls = new AtomicInteger();
        Tool tool = new FuncTool("catalog.lookup", "catalog.lookup", arguments -> {
            calls.incrementAndGet();
            return arguments;
        });
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(
                toolCall("catalog.lookup"), content("done"));
        bindings.tools.put("catalog.lookup", tool);
        bindings.policy = action -> Decision.allow("ok");
        bindings.capabilities.add("final-tool-reauthorization");

        PortableConfig.LoadResult loaded = PortableConfig.load(
                Files.readAllBytes(root.resolve("example.catalog-read.json")), bindings, false, null);
        check(bindings.hints != null
                && "https://models.example.com/v1".equals(bindings.hints.baseUrl())
                && "PRAXO_API_KEY".equals(bindings.hints.credentialEnv())
                && Long.valueOf(30000).equals(bindings.hints.timeoutMs()),
                "portable config model hints");
        var result = loaded.agent().run(new Session("s"), "go");
        check(result.output.equals("done") && calls.get() == 1, "portable config tool loop");
    }

    private static void policyDenial(Path root) throws Exception {
        AtomicInteger calls = new AtomicInteger();
        Tool tool = new FuncTool("catalog.lookup", "catalog.lookup", arguments -> {
            calls.incrementAndGet();
            return arguments;
        });
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(toolCall("catalog.lookup"), content("done"));
        bindings.tools.put("catalog.lookup", tool);
        bindings.policy = action -> "tool.invoke".equals(action.kind())
                ? Decision.deny("denied") : Decision.allow("ok");
        bindings.capabilities.add("final-tool-reauthorization");

        PortableConfig.LoadResult loaded = PortableConfig.load(
                Files.readAllBytes(root.resolve("example.catalog-read.json")), bindings, false, null);
        boolean rejected = false;
        try {
            loaded.agent().run(new Session("s"), "go");
        } catch (PraxoException error) {
            rejected = "AGENT_POLICY_DENIED".equals(error.code);
        }
        check(rejected && calls.get() == 0, "portable config policy denial");
    }

    private static void requiredExtension(Path root) throws Exception {
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(content("done"));
        bindings.policy = action -> Decision.allow("ok");
        boolean rejected = false;
        try {
            PortableConfig.load(
                    Files.readAllBytes(root.resolve("valid/with-extensions.json")), bindings, false, null);
        } catch (PortableConfigException error) {
            rejected = error.diagnostics().stream()
                    .anyMatch(diagnostic -> diagnostic.code().equals("CONFIG_EXTENSION_UNSUPPORTED"));
        }
        check(rejected, "portable config required extension");
    }

    private static void optionalExtension(Path root) throws Exception {
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(content("done"));
        bindings.policy = action -> Decision.allow("ok");
        bindings.extensions.add("middleware.pii-redaction.v1");
        PortableConfig.LoadResult loaded = PortableConfig.load(
                Files.readAllBytes(root.resolve("valid/with-extensions.json")), bindings, false, null);
        check(loaded.report().extensions.equals(List.of("middleware.pii-redaction.v1"))
                        && loaded.report().skippedExtensions.equals(List.of("memory.vector.v1")),
                "portable config optional extension");
    }

    private static void resolvedExtension(Path root) throws Exception {
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(content("done"));
        bindings.policy = action -> Decision.allow("ok");
        bindings.extensions.add("middleware.pii-redaction.v1");
        bindings.extensions.add("memory.vector.v1");
        PortableConfig.LoadResult loaded = PortableConfig.load(
                Files.readAllBytes(root.resolve("valid/with-extensions.json")), bindings, false, null);
        check(loaded.report().skippedExtensions.isEmpty()
                        && loaded.report().extensions.contains("memory.vector.v1"),
                "portable config required extension resolved");

        InstallingBindings installer = new InstallingBindings();
        installer.model = new ScriptModel(content("done"));
        installer.policy = action -> Decision.allow("ok");
        PortableConfig.LoadResult installed = PortableConfig.load(
                Files.readAllBytes(root.resolve("valid/with-extensions.json")),
                installer, false, null);
        check(installed.report().extensions.size() == 2
                        && installer.events.equals(List.of(
                                "plan:middleware.pii-redaction.v1",
                                "plan:memory.vector.v1",
                                "install:middleware.pii-redaction.v1",
                                "activate:middleware.pii-redaction.v1",
                                "install:memory.vector.v1",
                                "activate:memory.vector.v1")),
                "portable config extension installer order");
    }

    private static void mcpBinding(Path root) throws Exception {
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(content("done"));
        bindings.tools.put("catalog.lookup", new FuncTool("catalog.lookup", "catalog.lookup", arguments -> arguments));
        bindings.policy = action -> Decision.allow("ok");
        bindings.capabilities.add("final-tool-reauthorization");
        boolean rejected = false;
        try {
            PortableConfig.load(
                    Files.readAllBytes(root.resolve("valid/with-mcp-servers.json")),
                    bindings, false, null);
        } catch (PortableConfigException error) {
            rejected = error.diagnostics().stream()
                    .anyMatch(item -> item.stage().equals("binding")
                            && item.code().equals("CONFIG_BINDING_UNRESOLVED"));
        }
        check(rejected, "portable config required MCP binding");

        bindings.mcpServers.put("calendar.remote.v1", new PortableMCPServerBinding(
                "calendar.calendar-read.v1", "calendar.remote.v1",
                Set.of("tools.list", "tools.call")));
        PortableConfig.LoadResult loaded = PortableConfig.load(
                Files.readAllBytes(root.resolve("valid/with-mcp-servers.json")),
                bindings, false, null);
        check(loaded.report().mcpServers.equals(List.of("calendar.calendar-read.v1"))
                        && loaded.report().skippedMcpServers.isEmpty(),
                "portable config MCP binding resolved");

        String optional = Files.readString(root.resolve("valid/with-mcp-servers.json"))
                .replace("\"required\": true", "\"required\": false");
        TestBindings skipBindings = new TestBindings();
        skipBindings.model = new ScriptModel(content("done"));
        skipBindings.tools.put("catalog.lookup", new FuncTool("catalog.lookup", "catalog.lookup", arguments -> arguments));
        skipBindings.policy = action -> Decision.allow("ok");
        skipBindings.capabilities.add("final-tool-reauthorization");
        PortableConfig.LoadResult skipped = PortableConfig.load(
                optional.getBytes(StandardCharsets.UTF_8), skipBindings, false, null);
        check(skipped.report().mcpServers.isEmpty()
                        && skipped.report().skippedMcpServers.equals(List.of("calendar.calendar-read.v1")),
                "portable config optional MCP skipped");
    }

    private static void cleanupOnFailure(Path root) throws Exception {
        for (String mode : List.of("install", "activate")) {
            InstallingBindings installer = new InstallingBindings();
            installer.model = new ScriptModel(content("done"));
            installer.policy = action -> Decision.allow("ok");
            if (mode.equals("install")) {
                installer.failInstall = "memory.vector.v1";
            } else {
                installer.failActivate = "memory.vector.v1";
            }
            boolean rejected = false;
            try {
                PortableConfig.load(
                        Files.readAllBytes(root.resolve("valid/with-extensions.json")),
                        installer, false, null);
            } catch (PortableConfigException error) {
                rejected = true;
            }
            check(rejected, "portable config extension failure " + mode);
            check(installer.events.contains("cleanup:middleware.pii-redaction.v1"),
                    "portable config extension cleanup " + mode);
            if (mode.equals("activate")) {
                check(installer.events.contains("cleanup:memory.vector.v1"),
                        "portable config failed activation cleanup");
            }
        }
    }

    private static Response content(String text) {
        return Response.of(Message.assistant(text, List.of()));
    }

    private static Response toolCall(String name) {
        return Response.of(Message.assistant("", List.of(
                new ToolCall("c1", name, new HashMap<>()))));
    }

    private static Path proposalRoot() {
        Path directory = Path.of("").toAbsolutePath();
        while (directory != null) {
            Path candidate = directory.resolve("spec/proposals/portable-config");
            if (Files.isDirectory(candidate)) {
                return candidate;
            }
            directory = directory.getParent();
        }
        throw new IllegalStateException("portable config fixtures not found");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new IllegalStateException(message);
        }
        passed++;
    }

    private static void inputLimits() {
        List<PortableDiagnostic> tooLarge = PortableConfig.validate(new byte[(1 << 20) + 1], false);
        check(tooLarge.stream().anyMatch(item -> item.code().equals("CONFIG_JSON_TOO_LARGE")),
                "portable config input limit");
        StringBuilder deep = new StringBuilder("{\"agent\":");
        deep.append("[".repeat(65)).append("]".repeat(65)).append('}');
        List<PortableDiagnostic> tooDeep = PortableConfig.validate(
                deep.toString().getBytes(StandardCharsets.UTF_8), false);
        check(tooDeep.stream().anyMatch(item -> item.code().equals("CONFIG_JSON_TOO_DEEP")),
                "portable config depth limit");
    }

    private static void defaultMaxStepsCeiling() {
        String json = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.3.0\","
                + "\"agent\":{\"model\":{\"adapter\":\"reference\",\"model\":\"fixture\"},"
                + "\"governance\":{\"policy\":{\"mode\":\"none\"},\"toolScope\":{\"mode\":\"none\"}}}}";
        TestBindings bindings = new TestBindings();
        bindings.model = new ScriptModel(content("done"));
        boolean rejected = false;
        try {
            PortableConfig.load(json.getBytes(StandardCharsets.UTF_8), bindings, true, 4);
        } catch (PortableConfigException error) {
            rejected = error.diagnostics().stream()
                    .anyMatch(item -> item.code().equals("CONFIG_LIMIT_EXCEEDS_CEILING"));
        }
        check(rejected, "portable config default maxSteps ceiling");
    }

    private static final class ScriptModel implements Model {
        private final Deque<Response> responses = new ArrayDeque<>();

        private ScriptModel(Response... responses) {
            this.responses.addAll(List.of(responses));
        }

        @Override
        public Response generate(Request request) {
            return responses.removeFirst();
        }
    }

    private static class TestBindings implements PortableBindings {
        protected Model model;
        private PortableModelHints hints;
        private final Map<String, Tool> tools = new HashMap<>();
        protected Hook policy;
        private final Set<String> capabilities = new HashSet<>();
        private final Set<String> extensions = new HashSet<>();
        private final Map<String, PortableMCPServerBinding> mcpServers = new HashMap<>();

        @Override
        public Model model(String adapter, String name) {
            return model;
        }

        @Override
        public Model modelWithHints(String adapter, String name, PortableModelHints hints) {
            this.hints = hints;
            return model(adapter, name);
        }

        @Override
        public Tool tool(String name, String binding) {
            return tools.get(name);
        }

        @Override
        public Hook policy(String binding) {
            return policy;
        }

        @Override
        public boolean supportsCapability(String id) {
            return capabilities.contains(id);
        }

        @Override
        public boolean supportsExtension(String id) {
            return extensions.contains(id);
        }

        @Override
        public void extension(String id, Map<String, Object> config) {
        }

        @Override
        public Map<String, PortableMCPServerBinding> mcpServers() {
            return mcpServers;
        }
    }

    private static final class InstallingBindings extends TestBindings
            implements PortableExtensionInstaller {
        private final List<String> events = new ArrayList<>();
        private String failInstall;
        private String failActivate;

        @Override
        public PortableExtensionPlan plan(String id, Map<String, Object> config) {
            events.add("plan:" + id);
            return new PortableExtensionPlan(id, "1.0.0", "sha256:test", List.of());
        }

        @Override
        public void install(PortableExtensionPlan plan) {
            events.add("install:" + plan.id());
            if (plan.id().equals(failInstall)) {
                throw new IllegalStateException("install failed");
            }
        }

        @Override
        public void activate(PortableExtensionPlan plan) {
            events.add("activate:" + plan.id());
            if (plan.id().equals(failActivate)) {
                throw new IllegalStateException("activate failed");
            }
        }

        @Override
        public void cleanup(PortableExtensionPlan plan) {
            events.add("cleanup:" + plan.id());
        }
    }
}