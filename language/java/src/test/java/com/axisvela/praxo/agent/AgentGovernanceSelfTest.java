package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.context.ContextBudget;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.MiddlewareToolCall;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ResponseFormat;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public final class AgentGovernanceSelfTest {
    private AgentGovernanceSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        requiresPolicy();
        requiresScope();
        policyOptOut();
        noneScopeNoTools();
        namedFilters();
        namedUnregistered();
        allRegisteredSnapshot();
        governedBindsToolInstancesAtAssembly();
        legacyAndScopeConflict();
        policyConflict();
        emptyScopes();
        legacyAllowedToolsNormalize();
        policyMutationBeforeRun();
        policyMutationDuringRun();
        policyDecisionValidation();
        legacyAllowedToolsOwned();
        responseFormatOwned();
        legacyConstructor();
        System.out.println("agent governance ok");
    }

    private static void requiresPolicy() {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.scope = ToolScope.none();
        check(rejects(options), "policy required");
    }

    private static void requiresScope() {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.policy = action -> Decision.allow("");
        check(rejects(options), "scope required");
    }

    private static void policyOptOut() throws Exception {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.allowNoPolicy = true;
        check(rejects(options), "policy opt-out must not disable scope");
        options.scope = ToolScope.none();
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("ok"), "policy opt-out model-only run");
    }

    private static void noneScopeNoTools() throws Exception {
        RecordingTool tool = new RecordingTool("echo");
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(toolCall("echo"))));
        options.policy = action -> Decision.allow("");
        options.scope = ToolScope.none();
        options.tools = registry(tool);
        check(runRejects(options), "none scope rejects tools");
        check(tool.calls == 0, "none scope must not invoke");
    }

    private static void namedFilters() throws Exception {
        RecordingTool echo = new RecordingTool("echo");
        RecordingTool other = new RecordingTool("other");
        AgentOptions options = new AgentOptions(
                new ScriptModel(List.of(toolCall("echo"), content("final"))));
        options.policy = action -> Decision.allow("");
        options.scope = ToolScope.named("echo");
        options.tools = registry(echo, other);
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("final"), "named output");
        check(echo.calls == 1, "named echo calls");
        check(other.calls == 0, "named other calls");
    }

    private static void namedUnregistered() {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.policy = action -> Decision.allow("");
        options.scope = ToolScope.named("missing");
        options.tools = registry(new RecordingTool("echo"));
        check(rejects(options), "named unregistered");
    }

    private static void allRegisteredSnapshot() throws Exception {
        RecordingTool echo = new RecordingTool("echo");
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(toolCall("late"))));
        options.policy = action -> Decision.allow("");
        options.scope = ToolScope.allRegistered();
        Registry tools = registry(echo);
        options.tools = tools;
        Agent agent = new Agent(options);
        RecordingTool late = new RecordingTool("late");
        tools.register(late);
        boolean rejected = false;
        try {
            agent.run(new Session("s1"), "go");
        } catch (PraxoException | IllegalArgumentException error) {
            rejected = true;
        }
        check(rejected, "late tool rejected");
        check(late.calls == 0 && echo.calls == 0, "snapshot must not execute");
    }

    private static void governedBindsToolInstancesAtAssembly() throws Exception {
        for (ToolScope scope : List.of(
                ToolScope.named("echo"), ToolScope.allRegistered())) {
            VersionedTool original = new VersionedTool("echo", "original");
            VersionedTool replacement = new VersionedTool("echo", "replacement");
            Registry tools = registry(original);
            ScriptModel model = new ScriptModel(List.of(
                    toolCall("echo"), content("done")));
            AgentOptions options = new AgentOptions(model);
            options.policy = action -> Decision.allow("");
            options.scope = scope;
            options.tools = tools;
            Agent agent = new Agent(options);
            tools.register(replacement);
            Result result = agent.run(new Session("s1"), "go");
            check(result.output.equals("done"), "bound tool output");
            check(model.requests.get(0).tools().get(0).description()
                    .equals("original"), "bound tool spec");
            check(original.calls == 1 && replacement.calls == 0,
                    "bound tool instance executed");
        }
    }

    private static void legacyAndScopeConflict() {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.policy = action -> Decision.allow("");
        options.allowedTools.add("echo");
        options.scope = ToolScope.named("echo");
        check(rejects(options), "legacy and scope conflict");
    }

    private static void policyConflict() {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.requirePolicy = true;
        options.allowNoPolicy = true;
        options.scope = ToolScope.none();
        check(rejects(options), "policy conflict");
        options.policy = action -> Decision.allow("");
        check(rejects(options), "policy conflict even with policy");
    }

    private static void emptyScopes() throws Exception {
        AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("ok"))));
        options.allowNoPolicy = true;
        options.scope = ToolScope.named();
        check(rejects(options), "empty named scope rejected");
        options.scope = new ToolScope(ToolScope.Mode.UNSPECIFIED, List.of());
        check(rejects(options), "unspecified scope rejected");
        options.scope = ToolScope.named("echo");
        check(rejects(options), "named scope needs registry");
        options.scope = ToolScope.allRegistered();
        check(new Agent(options).run(new Session("empty"), "go").output.equals("ok"),
                "all registered with no registry is empty");
        options.tools = new Registry();
        options.model = new ScriptModel(List.of(content("ok")));
        check(new Agent(options).run(new Session("empty-registry"), "go").output.equals("ok"),
                "all registered with empty registry is empty");
    }

    private static void legacyAllowedToolsNormalize() throws Exception {
        RecordingTool echo = new RecordingTool("echo");
        AgentOptions options = new AgentOptions(
                new ScriptModel(List.of(toolCall("echo"), toolCall("late"))));
        options.allowNoPolicy = true;
        options.tools = registry(echo);
        options.allowedTools.add("missing");
        check(rejects(options), "legacy names validated as named scope");
        options.allowedTools.clear();
        options.allowedTools.add("echo");
        Agent agent = new Agent(options);
        RecordingTool late = new RecordingTool("late");
        options.tools.register(late);
        options.allowedTools.add("late");
        options.scope = ToolScope.allRegistered();
        check(runRejects(agent), "normalized legacy names stay fixed");
        check(late.calls == 0, "normalized scope denies late execution");
        check(echo.calls == 1, "normalized scope allows original tool");
    }

    private static void policyMutationBeforeRun() {
        for (boolean legacy : List.of(false, true)) {
            int[] modelCalls = {0};
            AgentOptions options = new AgentOptions(request -> {
                modelCalls[0]++;
                return content("bypassed");
            });
            options.legacy = legacy;
            options.scope = ToolScope.none();
            options.policy = action -> Decision.deny("blocked");
            Agent agent = new Agent(options);
            options.policy = null;
            options.allowNoPolicy = true;
            check(runRejects(agent), "policy removal before run denied");
            options.policy = action -> Decision.allow("");
            check(runRejects(agent), "policy replacement before run denied");
            check(modelCalls[0] == 0, "owned policy blocks model calls");
        }
    }

    private static void policyMutationDuringRun() {
        for (boolean legacy : List.of(false, true)) {
            RecordingTool echo = new RecordingTool("echo");
            AgentOptions options = new AgentOptions(new ScriptModel(List.of(content("unused"))));
            options.legacy = legacy;
            options.scope = ToolScope.named("echo");
            options.tools = registry(echo);
            int[] authorizations = {0};
            options.policy = action -> {
                authorizations[0]++;
                return action.kind().equals("tool.invoke")
                        ? Decision.deny("blocked") : Decision.allow("");
            };
            options.model = request -> {
                options.policy = null;
                options.tools = new Registry();
                return toolCall("echo");
            };
            Agent agent = new Agent(options);
            check(runRejects(agent), "policy removal during run denied");
            check(authorizations[0] == 2 && echo.calls == 0,
                    "original services used for model and tool authorization");
        }
    }

    private static void policyDecisionValidation() throws Exception {
        for (boolean legacy : List.of(false, true)) {
            int[] modelCalls = {0};
            RecordingTool tool = new RecordingTool("echo");
            AgentOptions toolOptions = legacy
                    ? AgentOptions.legacy(request -> {
                        modelCalls[0]++;
                        return toolCall("echo");
                    })
                    : new AgentOptions(request -> {
                        modelCalls[0]++;
                        return toolCall("echo");
                    });
            toolOptions.scope = ToolScope.named("echo");
            toolOptions.tools = registry(tool);
            toolOptions.policy = action -> action.kind().equals("tool.invoke")
                    ? null : Decision.allow("");
            check(runRejects(new Agent(toolOptions)), "null tool decision rejected");
            check(tool.calls == 0 && modelCalls[0] == 1, "null tool decision zero effects");

            RecordingTool ignored = new RecordingTool("echo");
            int[] modelOnlyCalls = {0};
            AgentOptions modelOptions = legacy
                    ? AgentOptions.legacy(request -> {
                        modelOnlyCalls[0]++;
                        return content("done");
                    })
                    : new AgentOptions(request -> {
                        modelOnlyCalls[0]++;
                        return content("done");
                    });
            modelOptions.scope = ToolScope.none();
            modelOptions.policy = action -> null;
            check(runRejects(new Agent(modelOptions)), "null model decision rejected");
            check(modelOnlyCalls[0] == 0, "null model decision zero model calls");

            AgentOptions failingOptions = legacy
                    ? AgentOptions.legacy(request -> {
                        modelOnlyCalls[0]++;
                        return content("done");
                    })
                    : new AgentOptions(request -> {
                        modelOnlyCalls[0]++;
                        return content("done");
                    });
            failingOptions.scope = ToolScope.none();
            failingOptions.policy = action -> {
                throw new IllegalStateException("backend unavailable");
            };
            try {
                new Agent(failingOptions).run(new Session("failure"), "go");
                throw new AssertionError("policy exception accepted");
            } catch (PraxoException error) {
                check("POLICY_ERROR".equals(error.code), "policy exception classified");
            }
            check(modelOnlyCalls[0] == 0, "policy exception zero model calls");

            int[] step = {0};
            RecordingTool editedTool = new RecordingTool("echo");
            AgentOptions editedOptions = legacy
                    ? AgentOptions.legacy(request -> {
                        step[0]++;
                        return step[0] == 1 ? toolCall("echo") : content("done");
                    })
                    : new AgentOptions(request -> {
                        step[0]++;
                        return step[0] == 1 ? toolCall("echo") : content("done");
                    });
            editedOptions.scope = ToolScope.named("echo");
            editedOptions.tools = registry(editedTool);
            editedOptions.middleware.add(new Middleware() {
                @Override
                public void beforeTool(MiddlewareToolCall call) {
                    call.call = new ToolCall(
                            call.call.id(), call.call.name(), Map.of("value", "edited"));
                }
            });
            editedOptions.policy = action -> action.kind().equals("tool.invoke")
                    && action.arguments() != null
                    && "edited".equals(action.arguments().get("value"))
                    ? null : Decision.allow("");
            check(runRejects(new Agent(editedOptions)), "malformed final decision rejected");
            check(editedTool.calls == 0, "malformed final decision zero effects");
        }
    }

    private static void legacyAllowedToolsOwned() {
        RecordingTool other = new RecordingTool("other");
        AgentOptions options = AgentOptions.legacy(new ScriptModel(List.of(toolCall("other"))));
        options.allowedTools.add("echo");
        options.tools = registry(new RecordingTool("echo"), other);
        Agent agent = new Agent(options);
        options.allowedTools.clear();
        check(runRejects(agent), "legacy allowlist copied");
        check(other.calls == 0, "clearing legacy allowlist cannot widen authority");
    }

    private static void legacyConstructor() throws Exception {
        AgentOptions options = AgentOptions.legacy(new ScriptModel(List.of(content("ok"))));
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("ok"), "legacy constructor");
    }

    private static boolean rejects(AgentOptions options) {
        try {
            new Agent(options);
            return false;
        } catch (PraxoException error) {
            return true;
        }
    }

    private static boolean runRejects(AgentOptions options) {
        return runRejects(new Agent(options));
    }

    private static void responseFormatOwned() throws Exception {
        for (boolean legacy : List.of(false, true)) {
            Map<String, Object> schema = Json.object("""
                    {"title":"original","anyOf":[{"properties":{"value":{
                    "enum":["original",{"enabled":true}]}}}],"required":["value"]}
                    """);
            String expected = Json.stringify(schema);
            int[] modelCalls = {0};
            AgentOptions options = new AgentOptions(request -> {
                modelCalls[0]++;
                check(request.responseFormat().name().equals("original"), "owned format name");
                check(Json.stringify(request.responseFormat().schema()).equals(expected),
                        "owned nested schema objects and arrays");
                return content("ok");
            });
            options.legacy = legacy;
            options.allowNoPolicy = true;
            options.scope = ToolScope.none();
            options.context = new ContextBudget(1000, 2);
            options.responseFormat = new ResponseFormat("original", schema);
            Agent agent = new Agent(options);
            schema.put("title", "changed");
            Map<String, Object> branch = Json.asObject(Json.asArray(schema.get("anyOf")).get(0));
            Map<String, Object> properties = Json.asObject(branch.get("properties"));
            List<Object> values = Json.asArray(Json.asObject(properties.get("value")).get("enum"));
            values.set(0, "changed");
            Json.asObject(values.get(1)).put("enabled", false);
            Json.asArray(schema.get("required")).add("changed");
            options.responseFormat = new ResponseFormat("changed", Map.of());
            options.context = new ContextBudget(1, 1);
            check(agent.run(new Session("config"), "go").output.equals("ok"),
                    "original context budget retained");
            check(modelCalls[0] == 1, "original model service retained");
        }
        AgentOptions options = new AgentOptions(request -> {
            check(request.responseFormat().name().equals("name-only"), "format without schema name");
            check(request.responseFormat().schema() == null, "null schema preserved");
            return content("ok");
        });
        options.allowNoPolicy = true;
        options.scope = ToolScope.none();
        options.responseFormat = new ResponseFormat("name-only", null);
        new Agent(options).run(new Session("null-schema"), "go");
    }

    private static boolean runRejects(Agent agent) {
        try {
            agent.run(new Session("s1"), "go");
            return false;
        } catch (PraxoException | IllegalArgumentException error) {
            return true;
        } catch (Exception error) {
            return false;
        }
    }

    private static Registry registry(Tool... tools) {
        Registry registry = new Registry();
        for (Tool tool : tools) {
            registry.register(tool);
        }
        return registry;
    }

    private static Response content(String text) {
        return Response.of(Message.assistant(text, List.of()));
    }

    private static Response toolCall(String name) {
        return Response.of(Message.assistant("", List.of(
                new ToolCall("c1", name, Map.of()))));
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }

    private static final class ScriptModel implements Model {
        private final List<Response> responses;
        private final List<Request> requests = new ArrayList<>();
        private int index;

        ScriptModel(List<Response> responses) {
            this.responses = new ArrayList<>(responses);
        }

        @Override
        public Response generate(Request request) {
            requests.add(request);
            return responses.get(index++);
        }
    }

    private static final class VersionedTool implements Tool {
        private final String name;
        private final String version;
        private int calls;

        VersionedTool(String name, String version) {
            this.name = name;
            this.version = version;
        }

        @Override
        public String name() {
            return name;
        }

        @Override
        public String description() {
            return version;
        }

        public ToolSpec spec() {
            return new ToolSpec(name, version, Map.of("type", "object"), null);
        }

        @Override
        public Object invoke(Map<String, Object> arguments) {
            calls += 1;
            return version;
        }
    }

    private static final class RecordingTool implements Tool {
        private final String name;
        private int calls;

        RecordingTool(String name) {
            this.name = name;
        }

        @Override
        public String name() {
            return name;
        }

        @Override
        public String description() {
            return name;
        }

        @Override
        public Object invoke(Map<String, Object> arguments) {
            calls += 1;
            return arguments;
        }
    }
}
