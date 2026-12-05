package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.event.Sink;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;

import java.util.ArrayList;
import java.util.List;

public final class AgentLifecycleContractSelfTest {
    private AgentLifecycleContractSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        completionDeliveryFailureHasSingleTerminalEvent();
        primaryErrorSurvivesCleanupFailure();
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
