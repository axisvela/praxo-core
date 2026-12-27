package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;

final class Fixtures {
    private Fixtures() {}

    static void check(boolean value, String message) { if (!value) throw new AssertionError(message); }
    static byte[] bytes(String value) { return value.getBytes(StandardCharsets.UTF_8); }
    static Map<String, Object> map(Object value) { return Json.asObject(value); }
    static List<Object> list(Object value) { return Json.asArray(value); }
    static byte[] encode(Object value) { return bytes(Json.stringify(value)); }
    static Map<String, Object> read(Path path) throws Exception { return map(Json.parse(Files.readString(path))); }

    static Map<String, Object> definition() {
        return map(Json.parse("""
                {"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{
                "model":{"adapter":"fixture","model":"fixture"},
                "governance":{"policy":{"mode":"required","binding":"policy.read.v1"},
                "toolScope":{"mode":"named","names":["read"]}},
                "tools":[{"name":"read","binding":"tool.read.v1"}],"requirements":["final-tool-reauthorization"]}}
                """));
    }

    static final class CountTool implements Tool {
        final String name;
        final AtomicInteger effects = new AtomicInteger();
        CountTool(String name) { this.name = name; }
        public String name() { return name; }
        public String description() { return name; }
        public Object invoke(Map<String, Object> args) { effects.incrementAndGet(); return "ok"; }
    }

    static final class ReadModel implements Model {
        final AtomicInteger calls = new AtomicInteger();
        public Response generate(com.axisvela.praxo.model.Request request) {
            calls.incrementAndGet();
            if (request.messages().stream().anyMatch(m -> Message.TOOL.equals(m.role()))) {
                return Response.of(Message.of(Message.ASSISTANT, "done"));
            }
            return Response.of(Message.assistant("", List.of(new ToolCall("read-1", "read", Map.of()))));
        }
    }

    static class Bindings implements Contract04.Bindings {
        final AtomicInteger factories = new AtomicInteger();
        Model model = request -> Response.of(Message.of(Message.ASSISTANT, "done"));
        Hook policy = action -> Decision.allow("");
        final Map<String, Tool> tools = new LinkedHashMap<>();
        Set<String> capabilities = Set.of("final-tool-reauthorization");
        Map<String, Contract04.MCPServerBinding> servers = new LinkedHashMap<>();
        Contract04.ExtensionInstaller installer;
        public Model model(String adapter, String name) { factories.incrementAndGet(); return model; }
        public Tool tool(String name, String binding) {
            if (!tools.containsKey(name)) throw new IllegalArgumentException("unbound");
            return tools.get(name);
        }
        public Hook policy(String binding) { return policy; }
        public boolean supportsCapability(String id) { return capabilities.contains(id); }
        public Contract04.ExtensionInstaller extensionInstaller() { return installer; }
        public Map<String, Contract04.MCPServerBinding> mcpServers() { return servers; }
    }

    static Bindings full(Map<String, Object> document) {
        Bindings bindings = new Bindings();
        Map<String, Object> agent = document.get("agent") instanceof Map<?, ?> ? map(document.get("agent")) : Map.of();
        if (agent.get("requirements") instanceof List<?> requirements) {
            bindings.capabilities = Set.copyOf(requirements.stream().filter(String.class::isInstance).map(String.class::cast).toList());
        }
        if (agent.get("tools") instanceof List<?> tools) {
            for (Object value : tools) if (value instanceof Map<?, ?> entry && entry.get("name") instanceof String name) {
                bindings.tools.put(name, new CountTool(name));
            }
        }
        if (document.get("mcpServers") instanceof List<?> servers) {
            for (Object value : servers) if (value instanceof Map<?, ?> entry &&
                    entry.get("id") instanceof String id && entry.get("binding") instanceof String binding) {
                List<?> capabilities = entry.get("capabilities") instanceof List<?> list ? list : List.of();
                bindings.servers.put(binding, new Contract04.MCPServerBinding(id, binding,
                        Set.copyOf(capabilities.stream().filter(String.class::isInstance).map(String.class::cast).toList()), null));
            }
        }
        bindings.installer = new Contract04.ExtensionInstaller() {
            public Contract04.ExtensionPlan plan(String id, Map<String, Object> config) {
                return new Contract04.ExtensionPlan(id, "1.0.0", "sha256:fixture", List.of());
            }
            public boolean verify(Contract04.ExtensionPlan plan) { return true; }
            public Object install(Contract04.ExtensionPlan plan) { return plan.id(); }
            public void activate(Object value) {}
            public void cleanup(Object value) {}
        };
        return bindings;
    }
}
