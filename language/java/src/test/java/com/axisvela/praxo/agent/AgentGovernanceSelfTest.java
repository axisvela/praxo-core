package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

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
        legacyAndScopeConflict();
        policyConflict();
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
        } catch (PraxoException error) {
            rejected = error.code.equals("AGENT_TOOL_NOT_ALLOWED");
        }
        check(rejected, "late tool rejected");
        check(late.calls == 0 && echo.calls == 0, "snapshot must not execute");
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
        try {
            new Agent(options).run(new Session("s1"), "go");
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
        private int index;

        ScriptModel(List<Response> responses) {
            this.responses = new ArrayList<>(responses);
        }

        @Override
        public Response generate(Request request) {
            return responses.get(index++);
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
