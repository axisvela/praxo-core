package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.RunState;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Action;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.FutureTask;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

public final class AgentAuthorizationSelfTest {
    private AgentAuthorizationSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        argumentChangesAreReauthorized();
        nameChangesUseFinalTool();
        unchangedToolAuthorizedOnce();
        initialDenialPreventsMiddleware();
        finalNameMustRemainAllowed();
        correlationIsVisibleAcrossBoundaries();
        nestedRunCorrelationIsLinked();
        wrappedTasksKeepCallerCorrelation();
        System.out.println("agent authorization ok");
    }

    private static void argumentChangesAreReauthorized() throws Exception {
        RecordingTool tool = new RecordingTool("echo");
        Registry tools = new Registry();
        tools.register(tool);
        List<Action> actions = new ArrayList<>();
        Hook hook = action -> {
            actions.add(action);
            return decision(action);
        };
        AgentOptions options = AgentOptions.legacy(scriptModel("echo"));
        options.tools = tools;
        options.policy = hook;
        options.middleware.add(new Middleware() {
            @Override
            public void beforeTool(com.axisvela.praxo.middleware.MiddlewareToolCall call) {
                call.call = new ToolCall("c-echo", "echo", Map.of("text", "denied"));
            }
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected policy denial");
        } catch (PraxoException error) {
            check(error.code.equals("AGENT_POLICY_DENIED"), "policy error: " + error.code);
        }
        check(tool.calls.isEmpty(), "tool executed after final denial");
        List<String> names = new ArrayList<>();
        for (Action action : actions) {
            if (action.kind().equals("tool.invoke")) {
                names.add(action.toolName());
            }
        }
        check(names.equals(List.of("echo", "echo")), "tool authorizations: " + names);
    }

    private static void nameChangesUseFinalTool() throws Exception {
        RecordingTool original = new RecordingTool("echo");
        RecordingTool replacement = new RecordingTool("admin");
        Registry tools = new Registry();
        tools.register(original);
        tools.register(replacement);
        List<Action> actions = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(scriptModel("echo"));
        options.tools = tools;
        options.policy = action -> {
            actions.add(action);
            return decision(action);
        };
        options.middleware.add(new Middleware() {
            @Override
            public void beforeTool(com.axisvela.praxo.middleware.MiddlewareToolCall call) {
                call.call = new ToolCall("c-echo", "admin", Map.of());
            }
        });
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("done"), "output: " + result.output);
        check(original.calls.isEmpty(), "original tool executed");
        check(replacement.calls.size() == 1, "replacement calls: " + replacement.calls.size());
        List<String> names = new ArrayList<>();
        for (Action action : actions) {
            if (action.kind().equals("tool.invoke")) {
                names.add(action.toolName());
            }
        }
        check(names.equals(List.of("echo", "admin")), "tool authorizations: " + names);
    }

    private static void unchangedToolAuthorizedOnce() throws Exception {
        RecordingTool tool = new RecordingTool("echo");
        Registry tools = new Registry();
        tools.register(tool);
        List<Action> actions = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(scriptModel("echo"));
        options.tools = tools;
        options.policy = action -> {
            actions.add(action);
            return decision(action);
        };
        new Agent(options).run(new Session("s1"), "go");
        long count = actions.stream().filter(a -> a.kind().equals("tool.invoke")).count();
        check(count == 1, "tool authorizations: " + count);
        check(tool.calls.size() == 1, "tool calls: " + tool.calls.size());
    }

    private static void initialDenialPreventsMiddleware() throws Exception {
        RecordingTool tool = new RecordingTool("echo");
        Registry tools = new Registry();
        tools.register(tool);
        AtomicBoolean middleware = new AtomicBoolean();
        AgentOptions options = AgentOptions.legacy(scriptModel("echo"));
        options.tools = tools;
        options.policy = action -> Decision.deny("fixture");
        options.middleware.add(new Middleware() {
            @Override
            public void beforeTool(com.axisvela.praxo.middleware.MiddlewareToolCall call) {
                middleware.set(true);
            }
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected policy denial");
        } catch (PraxoException error) {
            check(error.code.equals("AGENT_POLICY_DENIED"), "policy error: " + error.code);
        }
        check(!middleware.get(), "middleware ran after initial denial");
        check(tool.calls.isEmpty(), "tool executed after initial denial");
    }

    private static void finalNameMustRemainAllowed() throws Exception {
        RecordingTool replacement = new RecordingTool("admin");
        Registry tools = new Registry();
        tools.register(new RecordingTool("echo"));
        tools.register(replacement);
        AgentOptions options = AgentOptions.legacy(scriptModel("echo"));
        options.tools = tools;
        options.allowedTools = List.of("echo");
        options.middleware.add(new Middleware() {
            @Override
            public void beforeTool(com.axisvela.praxo.middleware.MiddlewareToolCall call) {
                call.call = new ToolCall("c-echo", "admin", Map.of());
            }
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected final name rejection");
        } catch (IllegalArgumentException expected) {
            check(expected.getMessage().contains("admin"), expected.getMessage());
        }
        check(replacement.calls.isEmpty(), "replacement executed after final name rejection");
    }

    private static void correlationIsVisibleAcrossBoundaries()
            throws Exception {
        RecordingTool tool = new RecordingTool("echo");
        Registry tools = new Registry();
        tools.register(tool);
        List<ExecutionCorrelation> policySeen = new ArrayList<>();
        List<ExecutionCorrelation> middlewareSeen = new ArrayList<>();
        List<ExecutionCorrelation> modelSeen = new ArrayList<>();
        Model script = scriptModel("echo");
        Model model = request -> {
            modelSeen.add(ExecutionCorrelation.current());
            return script.generate(request);
        };
        AgentOptions options = AgentOptions.legacy(model);
        options.tools = tools;
        options.policy = action -> {
            policySeen.add(ExecutionCorrelation.current());
            return decision(action);
        };
        options.middleware.add(new Middleware() {
            @Override
            public void beforeRun(RunState state) {
                middlewareSeen.add(ExecutionCorrelation.current());
            }
        });
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("done"), "output: " + result.output);
        check(ExecutionCorrelation.current() == null,
                "outer correlation leaked");
        check(modelSeen.size() == 2, "model calls: " + modelSeen.size());
        ExecutionCorrelation expected = modelSeen.get(0);
        check(expected != null, "missing model correlation");
        check(expected.runId.equals(result.runId), "run id mismatch");
        check(expected.rootRunId.equals(result.runId), "root run id mismatch");
        check(expected.parentRunId.isEmpty(), "parent run id not empty");
        check(expected.sessionId.equals("s1"), "session id mismatch");
        check(!policySeen.isEmpty(), "missing policy correlation");
        check(policySeen.stream().allMatch(
                item -> sameCorrelation(item, expected)),
                "policy correlation mismatch");
        check(middlewareSeen.size() == 1
                && sameCorrelation(middlewareSeen.get(0), expected),
                "middleware correlation mismatch");
        check(tool.correlations.size() == 1
                && sameCorrelation(tool.correlations.get(0), expected),
                "tool correlation mismatch");
    }

    private static void nestedRunCorrelationIsLinked() throws Exception {
        List<ExecutionCorrelation> childSeen = new ArrayList<>();
        Agent child = new Agent(AgentOptions.legacy(request -> {
            childSeen.add(ExecutionCorrelation.current());
            return Response.of(Message.assistant("child", List.of()));
        }));
        List<ExecutionCorrelation> parentBefore = new ArrayList<>();
        List<ExecutionCorrelation> parentAfter = new ArrayList<>();
        Agent parent = new Agent(AgentOptions.legacy(request -> {
            parentBefore.add(ExecutionCorrelation.current());
            child.run(new Session("child-session"), "child");
            parentAfter.add(ExecutionCorrelation.current());
            return Response.of(Message.assistant("done", List.of()));
        }));
        Result result = parent.run(new Session("parent-session"), "go");
        check(result.output.equals("done"), "parent output: " + result.output);
        check(ExecutionCorrelation.current() == null,
                "outer correlation leaked");
        check(parentBefore.size() == 1 && parentAfter.size() == 1,
                "parent correlation count");
        ExecutionCorrelation parentCorrelation = parentBefore.get(0);
        ExecutionCorrelation childCorrelation = childSeen.get(0);
        check(parentCorrelation != null && childCorrelation != null,
                "missing nested correlation");
        check(parentCorrelation.runId.equals(result.runId),
                "parent run id mismatch");
        check(parentCorrelation.rootRunId.equals(result.runId)
                && parentCorrelation.parentRunId.isEmpty(),
                "parent root linkage");
        check(!childCorrelation.runId.equals(parentCorrelation.runId),
                "child reused parent run id");
        check(childCorrelation.rootRunId.equals(parentCorrelation.runId),
                "child root linkage");
        check(childCorrelation.parentRunId.equals(parentCorrelation.runId),
                "child parent linkage");
        check(childCorrelation.sessionId.equals("child-session"),
                "child session linkage");
        check(sameCorrelation(parentAfter.get(0), parentCorrelation),
                "parent correlation changed after nested run");
    }

    private static void wrappedTasksKeepCallerCorrelation()
            throws Exception {
        AtomicReference<ExecutionCorrelation> runnableSeen =
                new AtomicReference<>();
        AtomicReference<ExecutionCorrelation> callableSeen =
                new AtomicReference<>();
        AtomicReference<ExecutionCorrelation> callerSeen =
                new AtomicReference<>();
        Agent agent = new Agent(AgentOptions.legacy(request -> {
            ExecutionCorrelation expected = ExecutionCorrelation.current();
            callerSeen.set(expected);
            Thread wrapped = Thread.ofVirtual().start(
                    ExecutionCorrelation.wrap(() ->
                            runnableSeen.set(
                                    ExecutionCorrelation.current())));
            wrapped.join();
            FutureTask<ExecutionCorrelation> task = new FutureTask<>(
                    ExecutionCorrelation.wrap(
                            ExecutionCorrelation::current));
            Thread.ofVirtual().start(task).join();
            callableSeen.set(task.get());
            check(ExecutionCorrelation.current() == expected,
                    "caller correlation changed after wrapped task");
            return Response.of(Message.assistant("done", List.of()));
        }));
        agent.run(new Session("s1"), "go");
        check(callerSeen.get() != null, "missing caller correlation");
        check(sameCorrelation(runnableSeen.get(), callerSeen.get()),
                "wrapped runnable correlation mismatch");
        check(sameCorrelation(callableSeen.get(), callerSeen.get()),
                "wrapped callable correlation mismatch");
    }

    private static boolean sameCorrelation(
            ExecutionCorrelation left, ExecutionCorrelation right) {
        return left != null && right != null
                && left.runId.equals(right.runId)
                && left.rootRunId.equals(right.rootRunId)
                && left.parentRunId.equals(right.parentRunId)
                && left.sessionId.equals(right.sessionId);
    }

    private static Model scriptModel(String toolName) {
        AtomicInteger step = new AtomicInteger();
        return request -> {
            if (step.incrementAndGet() == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c-" + toolName, toolName, Map.of("text", "ok")))));
            }
            return Response.of(Message.assistant("done", List.of()));
        };
    }

    private static Decision decision(Action action) {
        if (action.arguments() != null
                && "denied".equals(action.arguments().get("text"))) {
            return Decision.deny("fixture");
        }
        return Decision.allow("fixture");
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }

    private static final class RecordingTool implements Tool {
        private final String name;
        private final List<Map<String, Object>> calls = new ArrayList<>();
        private final List<ExecutionCorrelation> correlations =
                new ArrayList<>();

        private RecordingTool(String name) {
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
        public Object invoke(Map<String, Object> args) {
            calls.add(args);
            correlations.add(ExecutionCorrelation.current());
            return args;
        }
    }
}
