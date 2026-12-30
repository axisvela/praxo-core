package com.axisvela.praxo.agent.delegation;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;

public final class DelegationSelfTest {
    private DelegationSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        SubagentManager manager = new SubagentManager(
                request -> new SubagentResult("", "", "done", null));
        SubagentTask task = manager.launch(request());
        check("parent".equals(task.parentSessionId()), "parent session");
        check("child".equals(task.agentId()), "agent id");
        check(task.mode() == SubagentMode.FORK, "mode");
        SubagentTask completed = manager.wait(task.id(), Duration.ofSeconds(2));
        check(completed.status() == SubagentStatus.COMPLETED, "completed");
        check("done".equals(completed.output()), "output");

        SubagentManager failing = new SubagentManager(request -> {
            throw new IllegalStateException("boom");
        });
        SubagentTask failed = failing.wait(
                failing.launch(request()).id(),
                Duration.ofSeconds(2));
        check(failed.status() == SubagentStatus.FAILED, "failed");
        check(failed.error().contains("boom"), "failure detail");

        CountDownLatch release = new CountDownLatch(1);
        SubagentManager blocking = new SubagentManager(request -> {
            release.await();
            return new SubagentResult("", "", "released", null);
        });
        SubagentTask running = blocking.launch(request());
        awaitStatus(blocking, running.id(), SubagentStatus.RUNNING);
        blocking.cancel(running.id());
        check(blocking.check(running.id()).status() == SubagentStatus.RUNNING,
                "cancel request completed before the runner exited");
        try {
            blocking.wait(running.id(), Duration.ofMillis(100));
            throw new AssertionError("wait returned before runner exit");
        } catch (TimeoutException expected) {
        }
        release.countDown();
        SubagentTask canceled = blocking.wait(running.id(), Duration.ofSeconds(2));
        check(canceled.status() == SubagentStatus.CANCELED, "canceled");
        check(canceled.output().isEmpty(), "late success output was published");
        check(canceled.error().isEmpty(), "late success produced an error");

        CountDownLatch cooperativeStarted = new CountDownLatch(1);
        CountDownLatch cooperativeObserved = new CountDownLatch(1);
        SubagentManager cooperative = new SubagentManager(new SubagentRunner() {
            @Override
            public SubagentResult run(SubagentRequest request) throws Exception {
                return run(request, () -> false);
            }

            @Override
            public SubagentResult run(
                    SubagentRequest request,
                    java.util.function.BooleanSupplier cancelled) throws Exception {
                cooperativeStarted.countDown();
                while (!cancelled.getAsBoolean()) {
                    Thread.sleep(5);
                }
                cooperativeObserved.countDown();
                throw new InterruptedException("cancelled");
            }
        });
        SubagentTask cooperativeTask = cooperative.launch(request());
        check(cooperativeStarted.await(2, java.util.concurrent.TimeUnit.SECONDS),
                "cooperative runner started");
        cooperative.cancel(cooperativeTask.id());
        check(cooperativeObserved.await(2, java.util.concurrent.TimeUnit.SECONDS),
                "cooperative cancellation observed");
        check(cooperative.wait(cooperativeTask.id(), Duration.ofSeconds(2)).status()
                == SubagentStatus.CANCELED, "cooperative canceled");

        List<String> updates = new ArrayList<>();
        CountDownLatch updateRelease = new CountDownLatch(1);
        SubagentManager controllable = new SubagentManager(new ControllableRunner() {
            @Override
            public SubagentResult run(SubagentRequest request) throws Exception {
                updateRelease.await();
                return new SubagentResult("", "", "released", null);
            }

            @Override
            public void update(String taskId, String prompt) {
                updates.add(taskId + ":" + prompt);
            }
        });
        SubagentTask controlled = controllable.launch(request());
        awaitStatus(controllable, controlled.id(), SubagentStatus.RUNNING);
        controllable.update(controlled.id(), "steer");
        check(updates.equals(List.of(controlled.id() + ":steer")), "update");
        updateRelease.countDown();
        check(
                controllable.wait(controlled.id(), Duration.ofSeconds(2)).status()
                        == SubagentStatus.COMPLETED,
                "controlled completion");

        try {
            controllable.update("missing", "steer");
            throw new AssertionError("expected unknown task");
        } catch (IllegalArgumentException expected) {
        }
        cancelRequestRejectsUpdate();
        queuedCancelSkipsRunner();
        lateFailureAfterCancelIsSuppressed();
        terminalTaskPreservesSnapshot();
        System.out.println("delegation ok");
    }

    private static void cancelRequestRejectsUpdate() throws Exception {
        CountDownLatch release = new CountDownLatch(1);
        SubagentManager manager = new SubagentManager(new ControllableRunner() {
            @Override
            public SubagentResult run(SubagentRequest request)
                    throws Exception {
                release.await();
                return new SubagentResult("", "", "late", null);
            }

            @Override
            public void update(String taskId, String prompt) {
            }
        });
        SubagentTask task = manager.launch(request());
        awaitStatus(manager, task.id(), SubagentStatus.RUNNING);
        manager.cancel(task.id());
        try {
            manager.update(task.id(), "steer");
            throw new AssertionError("update accepted after cancel request");
        } catch (IllegalStateException expected) {
        }
        release.countDown();
        check(manager.wait(task.id(), Duration.ofSeconds(2)).status()
                == SubagentStatus.CANCELED, "canceled after rejected update");
    }

    private static void queuedCancelSkipsRunner() throws Exception {
        ExecutorService executor = Executors.newSingleThreadExecutor();
        try {
            AtomicInteger secondCalls = new AtomicInteger();
            CountDownLatch firstStarted = new CountDownLatch(1);
            CountDownLatch releaseFirst = new CountDownLatch(1);
            SubagentManager manager = new SubagentManager(request -> {
                if ("second".equals(request.prompt())) {
                    secondCalls.incrementAndGet();
                    return new SubagentResult("", "", "second", null);
                }
                firstStarted.countDown();
                releaseFirst.await(5, TimeUnit.SECONDS);
                return new SubagentResult("", "", "first", null);
            }, executor);
            SubagentTask first = manager.launch(request());
            check(firstStarted.await(5, TimeUnit.SECONDS),
                    "first task did not start");
            SubagentTask second = manager.launch(new SubagentRequest(
                    "parent", "child", "second", Map.of(),
                    SubagentMode.FORK, List.of()));
            check(manager.check(second.id()).status()
                    == SubagentStatus.QUEUED, "second task not queued");
            manager.cancel(second.id());
            SubagentTask canceled = manager.wait(
                    second.id(), Duration.ofSeconds(2));
            check(canceled.status() == SubagentStatus.CANCELED,
                    "queued task not canceled");
            releaseFirst.countDown();
            check(manager.wait(first.id(), Duration.ofSeconds(2)).status()
                    == SubagentStatus.COMPLETED, "first task did not finish");
            check(secondCalls.get() == 0,
                    "queued cancel entered the runner");
        } finally {
            executor.shutdownNow();
            executor.awaitTermination(2, TimeUnit.SECONDS);
        }
    }

    private static void lateFailureAfterCancelIsSuppressed()
            throws Exception {
        CountDownLatch started = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        SubagentManager manager = new SubagentManager(request -> {
            started.countDown();
            release.await(5, TimeUnit.SECONDS);
            throw new IllegalStateException("late failure");
        });
        SubagentTask task = manager.launch(request());
        check(started.await(5, TimeUnit.SECONDS), "runner did not start");
        manager.cancel(task.id());
        release.countDown();
        SubagentTask finished = manager.wait(
                task.id(), Duration.ofSeconds(2));
        check(finished.status() == SubagentStatus.CANCELED,
                "late failure replaced canceled state");
        check(finished.error().isEmpty(),
                "late failure was published as error");
    }

    private static void terminalTaskPreservesSnapshot() throws Exception {
        SubagentManager manager = new SubagentManager(
                request -> new SubagentResult("", "", "done", null));
        SubagentTask completed = manager.launch(request());
        manager.wait(completed.id(), Duration.ofSeconds(2));
        manager.cancel(completed.id());
        SubagentTask preserved = manager.check(completed.id());
        check(preserved.status() == SubagentStatus.COMPLETED,
                "cancel changed completed state");
        check("done".equals(preserved.output()),
                "cancel cleared completed output");

        SubagentManager failing = new SubagentManager(request -> {
            throw new IllegalStateException("boom");
        });
        SubagentTask failed = failing.launch(request());
        failing.wait(failed.id(), Duration.ofSeconds(2));
        failing.cancel(failed.id());
        SubagentTask failedPreserved = failing.check(failed.id());
        check(failedPreserved.status() == SubagentStatus.FAILED,
                "cancel changed failed state");
        check(failedPreserved.error().contains("boom"),
                "cancel cleared failure detail");
    }

    private static SubagentRequest request() {
        return new SubagentRequest(
                "parent",
                "child",
                "do work",
                Map.of(),
                SubagentMode.FORK,
                List.of());
    }

    private static void awaitStatus(
            SubagentManager manager,
            String taskId,
            SubagentStatus status) throws Exception {
        for (int attempt = 0; attempt < 100; attempt++) {
            SubagentTask task = manager.check(taskId);
            if (task != null && task.status() == status) {
                return;
            }
            Thread.sleep(10);
        }
        throw new AssertionError("status did not become " + status);
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
