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
import com.axisvela.praxo.model.StreamingModel;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.function.Consumer;

public final class AgentLifecycleContractSelfTest {
    private AgentLifecycleContractSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        completionDeliveryFailureHasSingleTerminalEvent();
        primaryErrorSurvivesCleanupFailure();
        laterBatchOutcomesAreObserved();
        historyRecordsFinalEffectiveArguments();
        cancellationDuringAfterRunStopsCompletion();
        cancellationDuringToolExecutionHasSingleTerminalEvent();
        streamingUsesModelMiddlewareOrder();
        toolPrimaryErrorSurvivesObserverFailureOnce();
        observerCanIntentionallyConvertToolError();
        usageBudgetRequiresMeasuredUsage();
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
        CountDownLatch okStarted = new CountDownLatch(1);
        CountDownLatch boomFailed = new CountDownLatch(1);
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
            public Object invoke(Map<String, Object> arguments) throws Exception {
                boomCalls[0] += 1;
                okStarted.await();
                boomFailed.countDown();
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
            public Object invoke(Map<String, Object> arguments) throws Exception {
                okCalls[0] += 1;
                okStarted.countDown();
                boomFailed.await();
                Thread.sleep(100);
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

    private static void historyRecordsFinalEffectiveArguments() throws Exception {
        List<Map<String, Object>> invoked = new ArrayList<>();
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "echo";
            }

            @Override
            public String description() {
                return "echo";
            }

            @Override
            public Object invoke(Map<String, Object> arguments) {
                invoked.add(new java.util.LinkedHashMap<>(arguments));
                return arguments;
            }
        });
        HistoryModel model = new HistoryModel();
        AgentOptions options = AgentOptions.legacy(model);
        options.tools = tools;
        options.middleware.add(new PatchMiddleware());
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("final"), "history output");
        check(invoked.size() == 1, "echo invoked");
        check("edited".equals(invoked.get(0).get("value")), "invoked effective args");
        check(model.observed != null && "edited".equals(model.observed.get("value")),
                "history effective args");
    }

    private static void cancellationDuringAfterRunStopsCompletion() {
        CancellationToken token = new CancellationToken();
        FailingSink sink = new FailingSink(false);
        AgentOptions options = AgentOptions.legacy(new ContentModel());
        options.cancellation = token;
        options.events = sink;
        options.middleware.add(new CancelAfterRun(token));
        Throwable error = capture(options);
        check(error instanceof PraxoException praxo && praxo.code.equals("AGENT_ABORTED"),
                "cancellation error");
        check(sink.types.equals(List.of("run.started", "run.failed")),
                "single failed terminal");
    }

    private static void cancellationDuringToolExecutionHasSingleTerminalEvent() {
        CancellationToken token = new CancellationToken();
        FailingSink sink = new FailingSink(false);
        int[] invoked = {0};
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "cancel";
            }

            @Override
            public String description() {
                return "cancel";
            }

            @Override
            public Object invoke(Map<String, Object> arguments) {
                invoked[0] += 1;
                token.cancel();
                return Map.of();
            }
        });
        AgentOptions options = AgentOptions.legacy(new CancelToolModel());
        options.cancellation = token;
        options.tools = tools;
        options.events = sink;
        Throwable error = capture(options);
        check(error instanceof PraxoException praxo && praxo.code.equals("AGENT_ABORTED"),
                "tool cancellation error");
        check(invoked[0] == 1, "cancel tool invoked once");
        check(sink.types.equals(List.of("run.started", "tool.call", "run.failed")),
                "single failed terminal after tool cancellation");
    }

    private static void streamingUsesModelMiddlewareOrder() throws Exception {
        List<String> order = new ArrayList<>();
        List<String> deltas = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(new StreamingOrderModel(order));
        options.onDelta = deltas::add;
        options.modelMiddleware.add(next -> request -> {
            order.add("outer-before");
            Response response = next.handle(request);
            order.add("outer-after");
            return response;
        });
        options.modelMiddleware.add(next -> request -> {
            order.add("inner-before");
            Response response = next.handle(request);
            order.add("inner-after");
            return response;
        });
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("streamed"), "stream output");
        check(String.join(",", order).equals(
                "outer-before,inner-before,model,inner-after,outer-after"),
                "streaming middleware order");
        check(String.join(",", deltas).equals("he,llo"), "stream deltas");
    }

    private static void toolPrimaryErrorSurvivesObserverFailureOnce() {
        RuntimeException primary = new RuntimeException("tool primary");
        RuntimeException secondary = new RuntimeException("observer secondary");
        int[] observations = {0};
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
                throw primary;
            }
        });
        AgentOptions options = AgentOptions.legacy(new TwoCallModel());
        options.tools = tools;
        options.middleware.add(new Middleware() {
            @Override
            public void afterTool(MiddlewareToolCall call, ToolResult result) {
                observations[0] += 1;
                throw secondary;
            }
        });
        Throwable error = capture(options);
        check(error == primary, "primary tool error was replaced: " + error);
        check(error.getSuppressed().length == 1
                        && error.getSuppressed()[0] == secondary,
                "observer failure was not secondary");
        check(observations[0] == 1,
                "observer count: " + observations[0]);
    }

    private static void observerCanIntentionallyConvertToolError() throws Exception {
        int[] observations = {0};
        List<String> seen = new ArrayList<>();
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
                throw new IllegalStateException("tool boom");
            }
        });
        AgentOptions options = AgentOptions.legacy(new Model() {
            private int step;

            @Override
            public Response generate(Request request) {
                step += 1;
                if (step == 1) {
                    return Response.of(Message.assistant("", List.of(
                            new ToolCall("c1", "boom", Map.of()))));
                }
                for (int index = request.messages().size() - 1;
                        index >= 0; index--) {
                    Message message = request.messages().get(index);
                    if (message.role().equals(Message.TOOL)) {
                        seen.add(message.content());
                        break;
                    }
                }
                return Response.of(Message.assistant("final", List.of()));
            }
        });
        options.tools = tools;
        options.middleware.add(new Middleware() {
            @Override
            public void afterTool(MiddlewareToolCall call, ToolResult result) {
                observations[0] += 1;
                result.error = null;
                result.value = Map.of("converted", true);
            }
        });
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("final"), "converted output");
        check(seen.size() == 1 && seen.get(0).contains("\"converted\":true"),
                "converted tool message: " + seen);
        check(observations[0] == 1, "observer count: " + observations[0]);
    }

    private static void usageBudgetRequiresMeasuredUsage() {
        AgentOptions unknown = AgentOptions.legacy(
                request -> new Response(
                        Message.assistant("done", List.of()), null, null));
        unknown.maxTokens = 5;
        Throwable error = capture(unknown);
        check(error instanceof PraxoException praxo
                        && praxo.code.equals("AGENT_MAX_TOKENS")
                        && praxo.getMessage().contains("usage unavailable"),
                "unknown usage budget error: " + error);
        AgentOptions unbudgeted = AgentOptions.legacy(
                request -> new Response(
                        Message.assistant("done", List.of()), null, null));
        try {
            Result result = new Agent(unbudgeted)
                    .run(new Session("s1"), "go");
            check(result.usage == null, "unknown usage was reported as zero");
        } catch (Exception failure) {
            throw new AssertionError(failure);
        }

        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "echo";
            }

            @Override
            public String description() {
                return "echo";
            }

            @Override
            public Object invoke(Map<String, Object> arguments) {
                return arguments;
            }
        });
        int[] step = {0};
        AgentOptions measured = AgentOptions.legacy(request -> {
            step[0] += 1;
            if (step[0] == 1) {
                return new Response(
                        Message.assistant("", List.of(
                                new ToolCall("c1", "echo", Map.of()))),
                        new com.axisvela.praxo.model.Usage(4, 4, 0), null);
            }
            return new Response(
                    Message.assistant("done", List.of()),
                    new com.axisvela.praxo.model.Usage(1, 2, 0), null);
        });
        measured.tools = tools;
        measured.maxTokens = 10;
        Throwable budget = capture(measured);
        check(budget instanceof PraxoException praxo
                        && praxo.code.equals("AGENT_MAX_TOKENS"),
                "cumulative budget error: " + budget);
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

    private static final class StreamingOrderModel implements StreamingModel {
        private final List<String> order;

        StreamingOrderModel(List<String> order) {
            this.order = order;
        }

        @Override
        public Response generate(Request request) {
            return Response.of(Message.assistant("nonstream", List.of()));
        }

        @Override
        public Response generateStream(Request request, Consumer<String> onDelta) {
            order.add("model");
            onDelta.accept("he");
            onDelta.accept("llo");
            return Response.of(Message.assistant("streamed", List.of()));
        }
    }

    private static final class CancelToolModel implements Model {
        private int step;

        @Override
        public Response generate(Request request) {
            step += 1;
            if (step == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c1", "cancel", Map.of()))));
            }
            return Response.of(Message.assistant("done", List.of()));
        }
    }

    private static final class RecordingAfterTool implements Middleware {
        private final List<String> names = new ArrayList<>();

        @Override
        public void afterTool(MiddlewareToolCall call, ToolResult result) {
            names.add(call.call.name());
        }
    }

    private static final class HistoryModel implements Model {
        private int step;
        private Map<String, Object> observed;

        @Override
        public Response generate(Request request) {
            step += 1;
            if (step == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c1", "echo", Map.of("value", "original")))));
            }
            for (int index = request.messages().size() - 1; index >= 0; index -= 1) {
                Message message = request.messages().get(index);
                if (!message.toolCalls().isEmpty()) {
                    observed = message.toolCalls().get(0).arguments();
                    break;
                }
            }
            return Response.of(Message.assistant("final", List.of()));
        }
    }

    private static final class PatchMiddleware implements Middleware {
        @Override
        public void beforeTool(MiddlewareToolCall call) {
            call.call = new ToolCall(
                    call.call.id(), call.call.name(), Map.of("value", "edited"));
        }
    }

    private static final class CancelAfterRun implements Middleware {
        private final CancellationToken token;

        CancelAfterRun(CancellationToken token) {
            this.token = token;
        }

        @Override
        public void afterRun(Object result, Throwable error) {
            token.cancel();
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
