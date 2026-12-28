package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.ToolResult;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

public final class AgentConcurrencySelfTest {
    private AgentConcurrencySelfTest() {
    }

    public static void main(String[] args) throws Exception {
        AtomicBoolean virtual = new AtomicBoolean();
        Model model = request -> {
            virtual.set(Thread.currentThread().isVirtual());
            return Response.of(Message.assistant("ok", List.of()));
        };
        Result result = new Agent(AgentOptions.legacy(model))
                .run(new Session("s1"), "hi");
        check(result.output.equals("ok"), "output");
        check(virtual.get(), "model did not run on a virtual thread");
        parallelToolsStartTogether();
        runIdsAreUnique();
        concurrentRunsKeepDistinctCorrelations();

        Model slow = request -> {
            Thread.sleep(5000);
            return Response.of(Message.assistant("late", List.of()));
        };
        CancellationToken token = new CancellationToken();
        AgentOptions options = AgentOptions.legacy(slow);
        options.cancellation = token;
        Thread canceller = Thread.ofVirtual().start(() -> {
            try {
                Thread.sleep(100);
            } catch (InterruptedException ignored) {
                return;
            }
            token.cancel();
        });
        long start = System.nanoTime();
        try {
            new Agent(options).run(new Session("s1"), "hi");
            throw new AssertionError("expected abort");
        } catch (PraxoException error) {
            check(error.code.equals("AGENT_ABORTED"),
                    "errorCode: " + error.code);
        }
        long elapsedMs = (System.nanoTime() - start) / 1_000_000;
        check(elapsedMs < 3000, "abort took too long: " + elapsedMs + "ms");
        canceller.join();
        System.out.println("agent concurrency ok");
    }

    private static void parallelToolsStartTogether() throws Exception {
        AtomicInteger started = new AtomicInteger();
        CyclicBarrier barrier = new CyclicBarrier(2);
        Tool tool = new Tool() {
            @Override
            public String name() {
                return "barrier";
            }

            @Override
            public String description() {
                return "waits for both calls";
            }

            @Override
            public Object invoke(Map<String, Object> args) throws Exception {
                started.incrementAndGet();
                barrier.await(2, TimeUnit.SECONDS);
                return args;
            }
        };
        Registry tools = new Registry();
        tools.register(tool);
        AtomicInteger step = new AtomicInteger();
        Model model = request -> {
            if (step.incrementAndGet() == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("c1", "barrier", Map.of("value", 1)),
                        new ToolCall("c2", "barrier", Map.of("value", 2)))));
            }
            return Response.of(Message.assistant("done", List.of()));
        };
        List<String> order = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(model);
        options.tools = tools;
        options.maxParallelTools = 2;
        options.middleware.add(new Middleware() {
            @Override
            public void afterTool(
                    com.axisvela.praxo.middleware.MiddlewareToolCall call,
                    ToolResult result) {
                order.add(call.call.id());
            }
        });
        Result result = new Agent(options).run(new Session("s1"), "go");
        check(result.output.equals("done"), "parallel output");
        check(started.get() == 2, "tools started: " + started.get());
        check(order.equals(List.of("c1", "c2")), "result order: " + order);
    }

    private static void runIdsAreUnique() throws Exception {
        java.util.Set<String> ids =
                java.util.concurrent.ConcurrentHashMap.newKeySet();
        AgentOptions options = AgentOptions.legacy(
                request -> Response.of(Message.assistant("ok", List.of())));
        options.events = event -> {
            if (event.type().equals("run.started") && !ids.add(event.runId())) {
                throw new IllegalStateException(
                        "duplicate run id: " + event.runId());
            }
        };
        Agent agent = new Agent(options);
        int runs = 2000;
        try (var executor =
                java.util.concurrent.Executors.newVirtualThreadPerTaskExecutor()) {
            List<java.util.concurrent.Future<?>> futures = new ArrayList<>();
            for (int index = 0; index < runs; index++) {
                futures.add(executor.submit(
                        () -> agent.run(new Session("s1"), "hi")));
            }
            for (var future : futures) {
                future.get();
            }
        }
        check(ids.size() == runs, "unique run ids: " + ids.size());
    }

    private static void concurrentRunsKeepDistinctCorrelations()
            throws Exception {
        CountDownLatch[] started = {
                new CountDownLatch(1), new CountDownLatch(1)};
        CountDownLatch[] release = {
                new CountDownLatch(1), new CountDownLatch(1)};
        List<AtomicReference<ExecutionCorrelation>> seen = List.of(
                new AtomicReference<>(), new AtomicReference<>());
        List<AtomicReference<ExecutionCorrelation>> after = List.of(
                new AtomicReference<>(), new AtomicReference<>());
        List<AtomicReference<Result>> results = List.of(
                new AtomicReference<>(), new AtomicReference<>());
        Agent[] agents = new Agent[2];
        String[] sessions = {"a", "b"};
        for (int index = 0; index < 2; index++) {
            int slot = index;
            agents[index] = new Agent(AgentOptions.legacy(request -> {
                seen.get(slot).set(ExecutionCorrelation.current());
                started[slot].countDown();
                try {
                    if (!release[slot].await(5, TimeUnit.SECONDS)) {
                        throw new IllegalStateException("release timed out");
                    }
                } catch (InterruptedException error) {
                    Thread.currentThread().interrupt();
                    throw error;
                }
                return Response.of(Message.assistant("done", List.of()));
            }));
        }
        Thread[] threads = new Thread[2];
        for (int index = 0; index < 2; index++) {
            int slot = index;
            threads[index] = Thread.ofVirtual().start(() -> {
                try {
                    results.get(slot).set(
                            agents[slot].run(new Session(sessions[slot]), "go"));
                    after.get(slot).set(ExecutionCorrelation.current());
                } catch (Exception error) {
                    throw new RuntimeException(error);
                }
            });
        }
        check(started[0].await(5, TimeUnit.SECONDS), "first run did not start");
        check(started[1].await(5, TimeUnit.SECONDS), "second run did not start");
        release[1].countDown();
        threads[1].join(5000);
        release[0].countDown();
        threads[0].join(5000);
        check(!threads[0].isAlive() && !threads[1].isAlive(),
                "runs did not finish");
        for (int index = 0; index < 2; index++) {
            Result result = results.get(index).get();
            ExecutionCorrelation correlation = seen.get(index).get();
            check(result != null && correlation != null,
                    "missing run result or correlation");
            check(correlation.runId.equals(result.runId),
                    "run id mismatch: " + index);
            check(correlation.rootRunId.equals(result.runId),
                    "root run id mismatch: " + index);
            check(correlation.parentRunId.isEmpty(),
                    "unexpected parent run id: " + index);
            check(correlation.sessionId.equals(sessions[index]),
                    "session id mismatch: " + index);
            check(after.get(index).get() == null,
                    "correlation leaked after run: " + index);
        }
        check(!seen.get(0).get().runId.equals(seen.get(1).get().runId),
                "concurrent runs shared a run id");
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
