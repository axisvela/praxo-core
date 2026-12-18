package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

public final class AgentCancellationSelfTest {
    @FunctionalInterface
    private interface Body {
        Object invoke(Map<String, Object> arguments) throws Exception;
    }

    public static void main(String[] args) throws Exception {
        cancelsEverySibling();
        cancelledWaitersDoNotInvoke();
        failureCancelsSibling();
        cleanupIsBounded();
        callerInterruptionIsPreserved();
        preservesCompletedLaterResultAndObservesUnknownOnce();
        System.out.println("agent cancellation ok");
    }

    private static void cancelsEverySibling() throws Exception {
        CountDownLatch started = new CountDownLatch(2);
        CountDownLatch cleaned = new CountDownLatch(2);
        AtomicInteger invoked = new AtomicInteger();
        AgentOptions options = options(arguments -> {
            invoked.incrementAndGet();
            started.countDown();
            try {
                new CountDownLatch(1).await();
                return null;
            } finally {
                cleaned.countDown();
            }
        }, 3);
        FutureTask<Throwable> run = start(options);
        await(started, "parallel siblings did not start");
        options.cancellation.cancel();
        aborted(run.get(3, TimeUnit.SECONDS));
        await(cleaned, "sibling cleanup did not run");
        check(invoked.get() == 2, "queued sibling ran after cancellation");
    }

    private static void cancelledWaitersDoNotInvoke() throws Exception {
        CancellationToken token = new CancellationToken();
        CountDownLatch started = new CountDownLatch(2);
        AtomicInteger invoked = new AtomicInteger();
        AgentOptions options = options(arguments -> {
            invoked.incrementAndGet();
            started.countDown();
            await(started, "initial tools did not start");
            token.cancel();
            return "done";
        }, 20);
        options.cancellation = token;
        aborted(start(options).get(3, TimeUnit.SECONDS));
        check(invoked.get() == 2, "semaphore waiter invoked after token cancellation");
    }

    private static void failureCancelsSibling() throws Exception {
        CountDownLatch started = new CountDownLatch(2);
        CountDownLatch cleaned = new CountDownLatch(1);
        AgentOptions options = options(arguments -> {
            started.countDown();
            await(started, "failure siblings did not start");
            if (((Number) arguments.get("index")).intValue() == 0) {
                throw new IllegalStateException("tool failed");
            }
            try {
                new CountDownLatch(1).await();
                return null;
            } finally {
                cleaned.countDown();
            }
        }, 2);
        Throwable error = start(options).get(3, TimeUnit.SECONDS);
        check(error instanceof IllegalStateException, "tool error was replaced: " + error);
        await(cleaned, "failure did not cancel sibling");
    }

    private static void cleanupIsBounded() throws Exception {
        CountDownLatch started = new CountDownLatch(2);
        CountDownLatch release = new CountDownLatch(1);
        CountDownLatch cleaned = new CountDownLatch(2);
        AgentOptions options = options(arguments -> {
            started.countDown();
            try {
                while (release.getCount() != 0) {
                    try {
                        release.await();
                    } catch (InterruptedException ignored) {
                    }
                }
                return null;
            } finally {
                cleaned.countDown();
            }
        }, 2);
        FutureTask<Throwable> run = start(options);
        try {
            await(started, "non-cooperative tools did not start");
            options.cancellation.cancel();
            aborted(run.get(2, TimeUnit.SECONDS));
            check(cleaned.getCount() == 2, "fixture unexpectedly cooperated");
        } finally {
            release.countDown();
            await(cleaned, "non-cooperative fixture did not finish");
        }
    }

    private static void callerInterruptionIsPreserved() throws Exception {
        CountDownLatch started = new CountDownLatch(2);
        CountDownLatch cleaned = new CountDownLatch(2);
        AgentOptions options = options(arguments -> {
            started.countDown();
            try {
                new CountDownLatch(1).await();
                return null;
            } finally {
                cleaned.countDown();
            }
        }, 2);
        FutureTask<Boolean> run = new FutureTask<>(() -> {
            try {
                new Agent(options).run(new Session("interrupt"), "go");
                throw new AssertionError("expected abort");
            } catch (PraxoException error) {
                aborted(error);
                return Thread.currentThread().isInterrupted();
            }
        });
        Thread caller = Thread.ofVirtual().start(run);
        await(started, "interrupt siblings did not start");
        caller.interrupt();
        check(run.get(3, TimeUnit.SECONDS), "caller interrupt cleared");
        await(cleaned, "interrupted caller did not cancel siblings");
    }

    private static void preservesCompletedLaterResultAndObservesUnknownOnce()
            throws Exception {
        CountDownLatch completed = new CountDownLatch(1);
        CountDownLatch releaseFirst = new CountDownLatch(1);
        CountDownLatch firstCleaned = new CountDownLatch(1);
        List<String> observed = new ArrayList<>();
        AgentOptions options = options(arguments -> {
            int index = ((Number) arguments.get("index")).intValue();
            if (index == 0) {
                try {
                    while (releaseFirst.getCount() != 0) {
                        try {
                            releaseFirst.await();
                        } catch (InterruptedException ignored) {
                        }
                    }
                    return null;
                } finally {
                    firstCleaned.countDown();
                }
            }
            completed.countDown();
            return "real-result-" + index;
        }, 2);
        options.maxParallelTools = 2;
        options.middleware.add(new com.axisvela.praxo.middleware.Middleware() {
            @Override
            public void afterTool(
                    com.axisvela.praxo.middleware.MiddlewareToolCall call,
                    com.axisvela.praxo.middleware.ToolResult result) {
                observed.add(call.call.id() + "," + result.value + ","
                        + (result.error == null ? "none"
                                : result.error.getMessage()));
            }
        });
        FutureTask<Throwable> run = start(options);
        try {
            await(completed, "later tool did not complete");
            Thread.sleep(50);
            options.cancellation.cancel();
            Throwable error = run.get(3, TimeUnit.SECONDS);
            aborted(error);
            check(observed.size() == 2,
                    "each started result should be observed once: " + observed);
            check(observed.contains("c1,real-result-1,none"),
                    "completed result was lost: " + observed);
            check(observed.stream().anyMatch(item ->
                            item.startsWith("c0,") && item.contains("outcome unknown")),
                    "in-flight result was not unknown: " + observed);
        } finally {
            releaseFirst.countDown();
            await(firstCleaned, "in-flight fixture did not finish");
        }

        CountDownLatch started = new CountDownLatch(2);
        CountDownLatch release = new CountDownLatch(1);
        CountDownLatch cleaned = new CountDownLatch(2);
        List<String> unknownObserved = new ArrayList<>();
        AgentOptions inFlight = options(arguments -> {
            started.countDown();
            try {
                while (release.getCount() != 0) {
                    try {
                        release.await();
                    } catch (InterruptedException ignored) {
                    }
                }
                return null;
            } finally {
                cleaned.countDown();
            }
        }, 2);
        inFlight.cancellation = new CancellationToken();
        inFlight.middleware.add(new com.axisvela.praxo.middleware.Middleware() {
            @Override
            public void afterTool(
                    com.axisvela.praxo.middleware.MiddlewareToolCall call,
                    com.axisvela.praxo.middleware.ToolResult result) {
                unknownObserved.add(call.call.id() + ":"
                        + (result.error == null ? "none"
                                : result.error.getMessage()));
            }
        });
        FutureTask<Throwable> inFlightRun = start(inFlight);
        try {
            await(started, "in-flight tools did not start");
            inFlight.cancellation.cancel();
            aborted(inFlightRun.get(2, TimeUnit.SECONDS));
            check(unknownObserved.size() == 2,
                    "started in-flight results observed once: " + unknownObserved);
            for (String item : unknownObserved) {
                check(item.contains("outcome unknown"),
                        "unfinished execution presented as certain: " + item);
            }
        } finally {
            release.countDown();
            await(cleaned, "in-flight fixtures did not finish");
        }
        Thread.sleep(50);
        check(unknownObserved.size() == 2,
                "observation repeated after cleanup: " + unknownObserved);
    }

    private static AgentOptions options(Body body, int count) {
        Registry tools = new Registry();
        tools.register(new Tool() {
            public String name() { return "work"; }
            public String description() { return "cancellation fixture"; }
            public Object invoke(Map<String, Object> arguments) throws Exception {
                return body.invoke(arguments);
            }
        });
        List<ToolCall> calls = java.util.stream.IntStream.range(0, count)
                .mapToObj(index -> new ToolCall("c" + index, "work", Map.of("index", index))).toList();
        AgentOptions options = AgentOptions.legacy(request ->
                Response.of(Message.assistant("", calls)));
        options.tools = tools;
        options.maxParallelTools = 2;
        options.cancellation = new CancellationToken();
        return options;
    }

    private static FutureTask<Throwable> start(AgentOptions options) {
        FutureTask<Throwable> task = new FutureTask<>(() -> {
            try {
                new Agent(options).run(new Session("cancel"), "go");
                return new AssertionError("run unexpectedly completed");
            } catch (Throwable error) {
                return error;
            }
        });
        Thread.ofVirtual().start(task);
        return task;
    }

    private static void aborted(Throwable error) {
        check(error instanceof PraxoException exception
                && exception.code.equals("AGENT_ABORTED"), "expected abort: " + error);
    }

    private static void await(CountDownLatch latch, String message) throws InterruptedException {
        check(latch.await(3, TimeUnit.SECONDS), message);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
