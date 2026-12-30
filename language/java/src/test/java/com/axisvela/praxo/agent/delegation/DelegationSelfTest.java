package com.axisvela.praxo.agent.delegation;

import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.portableconfig.Contract04Manager;
import com.axisvela.praxo.portableconfig.Contract04Node;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public final class DelegationSelfTest {
    private DelegationSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        sharedDtos();
        governedDelegationCompletes();
        governedFailureAndPolicyDenial();
        governedCancellationAndClose();
        System.out.println("delegation ok");
    }

    private static void sharedDtos() throws Exception {
        SubagentRequest defaults = new SubagentRequest(
                "parent", "child", "do work", null, null, null);
        check(defaults.mode() == SubagentMode.ISOLATED, "default mode");
        check(defaults.context().isEmpty(), "default context");
        check(defaults.history().isEmpty(), "default history");
        check(SubagentMode.ISOLATED.wire().equals("isolated"), "isolated wire");
        check(SubagentMode.FORK.wire().equals("fork"), "fork wire");
        for (SubagentStatus status : SubagentStatus.values()) {
            check(status.wire().equals(status.name().toLowerCase()), "status wire");
            check(status.terminal() == (status == SubagentStatus.COMPLETED
                    || status == SubagentStatus.FAILED
                    || status == SubagentStatus.CANCELED), "status terminal");
        }
        SubagentRequest request = new SubagentRequest(
                "parent", "child", "do work", Map.of("k", "v"),
                SubagentMode.FORK, List.of(Message.of(Message.USER, "hi")));
        check(request.mode() == SubagentMode.FORK, "request mode");
        check(request.context().get("k").equals("v"), "request context");
        check(request.history().size() == 1, "request history");

        SubagentResult result = new SubagentResult("task", "child", "done", null);
        check(result.output().equals("done"), "result output");
        Instant now = Instant.now();
        SubagentTask task = new SubagentTask(
                "task", "parent", "child", SubagentMode.FORK,
                SubagentStatus.COMPLETED, null, null, now, now);
        check(task.output().isEmpty() && task.error().isEmpty(), "task defaults");
        check(new SubagentUpdateUnsupportedException().getMessage()
                .equals("agent: subagent update unsupported"),
                "update unsupported message");

        AtomicBoolean cancelledSeen = new AtomicBoolean();
        SubagentRunner runner = new SubagentRunner() {
            @Override
            public SubagentResult run(SubagentRequest input) {
                return new SubagentResult(input.parentSessionId(), input.agentId(), "ok", null);
            }

            @Override
            public SubagentResult run(SubagentRequest input,
                    java.util.function.BooleanSupplier cancelled) {
                cancelledSeen.set(cancelled.getAsBoolean());
                return run(input);
            }
        };
        check(runner.run(request, () -> true).output().equals("ok"), "runner default");
        check(cancelledSeen.get(), "runner cancellation supplier");
        AtomicInteger updates = new AtomicInteger();
        ControllableRunner controllable = new ControllableRunner() {
            @Override
            public SubagentResult run(SubagentRequest input) {
                return new SubagentResult("task", "child", "ok", null);
            }

            @Override
            public void update(String taskId, String prompt) {
                updates.incrementAndGet();
            }
        };
        controllable.update("task", "steer");
        check(updates.get() == 1, "controllable update");
    }

    private static void governedDelegationCompletes() throws Exception {
        Model model = request -> Response.of(Message.of(Message.ASSISTANT, "done"));
        Contract04Node root = Contract04Node.newRoot(
                model, List.of(), List.of(), List.of(),
                action -> Decision.allow(""), new Contract04.Limits(2, 2, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 2);
        try {
            try {
                manager.launch(manager.root(), "narrow", List.of("write"), null);
                throw new AssertionError("scope widening accepted");
            } catch (Contract04.DelegationError error) {
                check("scope-denied".equals(error.reason()), "scope reason");
            }
            Contract04Manager.Handle handle = manager.launch(
                    manager.root(), "run", List.of(), null);
            check(handle != manager.root(), "child handle");
            Contract04Manager.Task task = manager.waitFor(handle, 5000);
            check("completed".equals(task.status()), "completed status");
            check("done".equals(task.output()), "completed output");
            check(task.error().isEmpty(), "completed error");
            check(root.usage().get("childRuns") == 1, "child usage");
            check(root.usage().get("modelCalls") == 1, "model usage");
        } finally {
            check(manager.close(5000), "manager close");
        }
    }

    private static void governedFailureAndPolicyDenial() throws Exception {
        Model failing = request -> {
            throw new IllegalStateException("boom");
        };
        Contract04Node failedRoot = Contract04Node.newRoot(
                failing, List.of(), List.of(), List.of(),
                action -> Decision.allow(""), new Contract04.Limits(1, 1, 0, 1));
        Contract04Manager failedManager = new Contract04Manager(failedRoot, 1, 1);
        try {
            Contract04Manager.Handle handle = failedManager.launch(
                    failedManager.root(), "fail", List.of(), null);
            Contract04Manager.Task task = failedManager.waitFor(handle, 5000);
            check("failed".equals(task.status()), "failed status");
            check(task.output().isEmpty(), "failed output");
            check(!task.error().isEmpty(), "failed error");
        } finally {
            check(failedManager.close(5000), "failed manager close");
        }

        AtomicInteger modelCalls = new AtomicInteger();
        Model deniedModel = request -> {
            modelCalls.incrementAndGet();
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        };
        Contract04Node deniedRoot = Contract04Node.newRoot(
                deniedModel, List.of(), List.of(), List.of(),
                action -> Decision.deny("fixture"), new Contract04.Limits(1, 1, 0, 1));
        Contract04Manager deniedManager = new Contract04Manager(deniedRoot, 1, 1);
        try {
            Contract04Manager.Handle handle = deniedManager.launch(
                    deniedManager.root(), "deny", List.of(), null);
            Contract04Manager.Task task = deniedManager.waitFor(handle, 5000);
            check("failed".equals(task.status()), "denied status");
            check(modelCalls.get() == 0, "denied model effect");
        } finally {
            check(deniedManager.close(5000), "denied manager close");
        }
    }

    private static void governedCancellationAndClose() throws Exception {
        CountDownLatch started = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        Model blocking = request -> {
            started.countDown();
            release.await(5, TimeUnit.SECONDS);
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        };
        Contract04Node root = Contract04Node.newRoot(
                blocking, List.of(), List.of(), List.of(),
                action -> Decision.allow(""), new Contract04.Limits(3, 3, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 1);
        try {
            Contract04Manager.Handle first = manager.launch(
                    manager.root(), "first", List.of(), null);
            check(started.await(5, TimeUnit.SECONDS), "first task did not start");
            Contract04Manager.Handle second = manager.launch(
                    manager.root(), "second", List.of(), null);
            manager.cancel(second);
            Contract04Manager.Task canceled = manager.waitFor(second, 2000);
            check("canceled".equals(canceled.status()), "queued cancel status");
            check(canceled.output().isEmpty(), "queued cancel output");
            release.countDown();
            Contract04Manager.Task completed = manager.waitFor(first, 5000);
            check("completed".equals(completed.status()), "first completion");
        } finally {
            release.countDown();
            check(manager.close(5000), "manager close");
        }

        CountDownLatch closeStarted = new CountDownLatch(1);
        CountDownLatch closeRelease = new CountDownLatch(1);
        Model closeBlocking = request -> {
            closeStarted.countDown();
            closeRelease.await(5, TimeUnit.SECONDS);
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        };
        Contract04Node closeRoot = Contract04Node.newRoot(
                closeBlocking, List.of(), List.of(), List.of(),
                action -> Decision.allow(""), new Contract04.Limits(1, 1, 0, 1));
        Contract04Manager closing = new Contract04Manager(closeRoot, 1, 1);
        try {
            closing.launch(closing.root(), "close", List.of(), null);
            check(closeStarted.await(5, TimeUnit.SECONDS), "close task did not start");
            Thread.ofVirtual().start(() -> {
                try {
                    Thread.sleep(20);
                } catch (InterruptedException ignored) {
                    Thread.currentThread().interrupt();
                }
                closeRelease.countDown();
            });
            check(closing.close(5000), "close waited for running task");
        } finally {
            closeRelease.countDown();
        }
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
