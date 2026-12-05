package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.CallLimitMiddleware;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.ModelCall;
import com.axisvela.praxo.middleware.RunState;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.event.Sink;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

public final class AgentLifecycleSelfTest {
    private AgentLifecycleSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        startupFailureCleansEntered();
        startupEventFailureRunsAfterRun();
        callLimitReleasesFailedRun();
        cleanupContinuesAndPreservesRunError();
        cleanupErrorAfterSuccessFailsClosed();
        cancellationRunsAfterRun();
        toolCancellationRunsAfterRun();
        System.out.println("agent lifecycle ok");
    }

    private static void startupFailureCleansEntered() throws Exception {
        List<String> calls = new ArrayList<>();
        List<String> events = new ArrayList<>();
        Middleware first = new Middleware() {
            @Override
            public void beforeRun(RunState state) {
                calls.add("first.before");
            }

            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("first.after:" + (error == null ? "none" : error.getClass().getSimpleName()));
            }
        };
        Middleware second = new Middleware() {
            @Override
            public void beforeRun(RunState state) {
                calls.add("second.before");
                throw new IllegalStateException("startup failed");
            }

            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("second.after");
            }
        };
        Middleware third = new Middleware() {
            @Override
            public void beforeRun(RunState state) {
                calls.add("third.before");
            }

            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("third.after");
            }
        };
        AgentOptions options = AgentOptions.legacy(doneModel());
        options.events = event -> events.add(event.type());
        options.middleware.add(first);
        options.middleware.add(second);
        options.middleware.add(third);
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected startup failure");
        } catch (IllegalStateException expected) {
            check(expected.getMessage().equals("startup failed"), expected.getMessage());
        }
        check(calls.equals(List.of(
                "first.before", "second.before",
                "first.after:IllegalStateException", "second.after")),
                "calls: " + calls);
        check(events.isEmpty(), "events: " + events);
    }

    private static void startupEventFailureRunsAfterRun() throws Exception {
        List<String> calls = new ArrayList<>();
        List<String> events = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(request -> {
            throw new AssertionError("model must not run");
        });
        options.events = event -> {
            events.add(event.type());
            if (event.type().equals("run.started")) {
                throw new IllegalStateException("sink unavailable");
            }
        };
        options.middleware.add(new Middleware() {
            @Override
            public void beforeRun(RunState state) {
                calls.add("acquire");
            }

            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("release:" + error.getClass().getSimpleName());
            }
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected sink failure");
        } catch (IllegalStateException expected) {
            check(expected.getMessage().equals("sink unavailable"), expected.getMessage());
        }
        check(calls.equals(List.of("acquire", "release:IllegalStateException")),
                "calls: " + calls);
        check(events.equals(List.of("run.started", "run.failed")),
                "events: " + events);
    }

    private static void callLimitReleasesFailedRun() throws Exception {
        CallLimitMiddleware limits = new CallLimitMiddleware(1, 1);
        limits.beforeRun(new RunState("failed", null, ""));
        limits.beforeModel(new ModelCall("failed", "s1", null));
        limits.afterRun(null, new IllegalStateException("run failed"));
        limits.beforeModel(new ModelCall("failed", "s1", null));
    }

    private static void cleanupContinuesAndPreservesRunError() throws Exception {
        List<String> calls = new ArrayList<>();
        Middleware first = new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("first.after");
                throw new IllegalStateException("cleanup failed");
            }
        };
        Middleware second = new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("second.after");
            }
        };
        AgentOptions options = AgentOptions.legacy(request -> {
            throw new IllegalStateException("run failed");
        });
        options.middleware.add(first);
        options.middleware.add(second);
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected run failure");
        } catch (IllegalStateException expected) {
            check(expected.getMessage().equals("run failed"), expected.getMessage());
        }
        check(calls.equals(List.of("first.after", "second.after")),
                "calls: " + calls);
    }

    private static void cleanupErrorAfterSuccessFailsClosed() throws Exception {
        List<String> calls = new ArrayList<>();
        List<String> events = new ArrayList<>();
        Middleware first = new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("first.after");
                throw new IllegalStateException("cleanup failed");
            }
        };
        Middleware second = new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add("second.after");
            }
        };
        AgentOptions options = AgentOptions.legacy(doneModel());
        options.events = event -> events.add(event.type());
        options.middleware.add(first);
        options.middleware.add(second);
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected cleanup failure");
        } catch (IllegalStateException expected) {
            check(expected.getMessage().equals("cleanup failed"), expected.getMessage());
        }
        check(calls.equals(List.of("first.after", "second.after")),
                "calls: " + calls);
        check(events.equals(List.of("run.started", "run.failed")),
                "events: " + events);
    }

    private static void cancellationRunsAfterRun() throws Exception {
        List<String> calls = new ArrayList<>();
        List<String> events = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(request -> {
            Thread.sleep(5000);
            return Response.of(Message.assistant("late", List.of()));
        });
        CancellationToken token = new CancellationToken();
        options.cancellation = token;
        options.events = event -> events.add(event.type());
        options.middleware.add(new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add(error == null ? "none" : error.getClass().getSimpleName());
            }
        });
        Thread canceller = Thread.ofVirtual().start(() -> {
            try {
                Thread.sleep(100);
            } catch (InterruptedException ignored) {
                return;
            }
            token.cancel();
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected cancellation");
        } catch (PraxoException expected) {
            check(expected.code.equals("AGENT_ABORTED"), "error: " + expected.code);
        }
        canceller.join();
        check(calls.equals(List.of("PraxoException")), "calls: " + calls);
        check(events.equals(List.of("run.started", "run.failed")),
                "events: " + events);
    }

    private static void toolCancellationRunsAfterRun() throws Exception {
        List<String> calls = new ArrayList<>();
        List<String> events = new ArrayList<>();
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "wait";
            }

            @Override
            public String description() {
                return "wait";
            }

            @Override
            public Object invoke(Map<String, Object> args) throws Exception {
                Thread.sleep(5000);
                return "late";
            }
        });
        AtomicInteger step = new AtomicInteger();
        AgentOptions options = AgentOptions.legacy(request -> {
            if (step.incrementAndGet() == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c1", "wait", Map.of()))));
            }
            return Response.of(Message.assistant("done", List.of()));
        });
        CancellationToken token = new CancellationToken();
        options.tools = tools;
        options.cancellation = token;
        options.events = event -> events.add(event.type());
        options.middleware.add(new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                calls.add(error == null ? "none" : error.getClass().getSimpleName());
            }
        });
        Thread canceller = Thread.ofVirtual().start(() -> {
            try {
                Thread.sleep(100);
            } catch (InterruptedException ignored) {
                return;
            }
            token.cancel();
        });
        try {
            new Agent(options).run(new Session("s1"), "go");
            throw new AssertionError("expected tool cancellation");
        } catch (PraxoException expected) {
            check(expected.code.equals("AGENT_ABORTED"), "error: " + expected.code);
        }
        canceller.join();
        check(calls.equals(List.of("PraxoException")), "calls: " + calls);
        check(events.equals(List.of("run.started", "tool.call", "run.failed")),
                "events: " + events);
    }

    private static Model doneModel() {
        return request -> Response.of(Message.assistant("done", List.of()));
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
