package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.event.Sink;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.MiddlewareToolCall;
import com.axisvela.praxo.middleware.ToolResult;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public final class AgentLifecycleContractSelfTest {
    private AgentLifecycleContractSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        completionDeliveryFailureHasSingleTerminalEvent();
        primaryErrorSurvivesCleanupFailure();
        laterBatchOutcomesAreObserved();
        System.out.println("agent lifecycle contract ok");
    }

    private static void completionDeliveryFailureHasSingleTerminalEvent() {
        FailingSink sink = new FailingSink(true);
        CountingMiddleware middleware = new CountingMiddleware(false);
        AgentOptions options = AgentOptions.legacy(new ContentModel());
        options.events = sink;
        options.middleware.add(middleware);
        Throwable error = capture(options);
        check(error instanceof IllegalStateException, "completion sink error");
        check(sink.types.equals(List.of("run.started", "run.completed")), "single terminal event");
        check(middleware.calls == 1, "after-run called once");
    }

    private static void primaryErrorSurvivesCleanupFailure() {
        FailingSink sink = new FailingSink(false);
        CountingMiddleware middleware = new CountingMiddleware(true);
        AgentOptions options = AgentOptions.legacy(new FailingModel());
        options.events = sink;
        options.middleware.add(middleware);
        Throwable error = capture(options);
        check(error instanceof PraxoException praxo && praxo.code.equals("PRIMARY"),
                "primary error preserved");
        check(sink.types.equals(List.of("run.started", "run.failed")), "failure terminal event");
    }

    private static void laterBatchOutcomesAreObserved() {
        int[] boomCalls = {0};
        int[] okCalls = {0};
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "boom";
            }

            @Override
            public String description() {
                return "boom";
            }

            @Override
            public Object invoke(Map<String, Object> arguments) {
                boomCalls[0] += 1;
                throw new IllegalStateException("tool failed");
            }
        });
        tools.register(new Tool() {
            @Override
            public String name() {
                return "ok";
            }

            @Override
            public String description() {
                return "ok";
            }

            @Override
            public Object invoke(Map<String, Object> arguments) {
                okCalls[0] += 1;
                return arguments;
            }
        });
        RecordingAfterTool middleware = new RecordingAfterTool();
        AgentOptions options = AgentOptions.legacy(new TwoCallModel());
        options.tools = tools;
        options.maxParallelTools = 2;
        options.middleware.add(middleware);
        capture(options);
        check(boomCalls[0] == 1 && okCalls[0] == 1, "both tools invoked");
        check(middleware.names.equals(List.of("boom", "ok")), "later outcome observed");
    }

    private static Throwable capture(AgentOptions options) {
        try {
            new Agent(options).run(new Session("s1"), "go");
        } catch (Throwable error) {
            return error;
        }
        throw new AssertionError("expected an exception");
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }

    private static final class ContentModel implements Model {
        @Override
        public Response generate(Request request) {
            return Response.of(Message.assistant("done", List.of()));
        }
    }

    private static final class FailingModel implements Model {
        @Override
        public Response generate(Request request) {
            throw new PraxoException("PRIMARY", "primary failed");
        }
    }

    private static final class FailingSink implements Sink {
        private final boolean failTerminal;
        final List<String> types = new ArrayList<>();

        FailingSink(boolean failTerminal) {
            this.failTerminal = failTerminal;
        }

        @Override
        public void emit(Event event) {
            types.add(event.type());
            if (failTerminal && event.type().equals("run.completed")) {
                throw new IllegalStateException("sink unavailable");
            }
        }
    }

    private static final class TwoCallModel implements Model {
        private int step;

        @Override
        public Response generate(Request request) {
            step += 1;
            if (step == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c1", "boom", Map.of()),
                        new ToolCall("c2", "ok", Map.of()))));
            }
            return Response.of(Message.assistant("final", List.of()));
        }
    }

    private static final class RecordingAfterTool implements Middleware {
        private final List<String> names = new ArrayList<>();

        @Override
        public void afterTool(MiddlewareToolCall call, ToolResult result) {
            names.add(call.call.name());
        }
    }

    private static final class CountingMiddleware implements Middleware {
        private final boolean fail;
        int calls;

        CountingMiddleware(boolean fail) {
            this.fail = fail;
        }

        @Override
        public void afterRun(Object result, Throwable error) {
            calls += 1;
            if (fail) {
                throw new IllegalStateException("cleanup failed");
            }
        }
    }
}
