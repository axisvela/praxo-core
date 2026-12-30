package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.ExecutionCorrelation;
import com.axisvela.praxo.agent.Result;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.portableconfig.Contract04Manager;
import com.axisvela.praxo.portableconfig.Contract04Node;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

final class RuntimeTests {
    private RuntimeTests() {}
    static void run() throws Exception {
        concurrentReservation();
        realConcurrentAgents();
        delegatedCorrelationInheritsParentRun();
        queuedCancelReleasesCapacity();
        lateOutputAfterCancelIsSuppressed();
        queuedCancelAndDrain();
        queueFull();
        strictInputs();
        malformedPolicyDecisions();
        System.out.println("contract04 runtime: reservation race, real Agents, queue/cancel/drain and strict inputs passed");
    }

    private static void concurrentReservation() throws Exception {
        AtomicBoolean allowed = new AtomicBoolean(true);
        CountTool tool = new CountTool("read");
        Contract04Node root = Contract04Node.newRoot(
                request -> Response.of(Message.of(Message.ASSISTANT, "done")), List.of(tool), List.of("read"), List.of("read"),
                action -> allowed.get() ? Decision.allow("") : Decision.deny("fixture"), new Contract04.Limits(1, 1, 1, 1));
        CountDownLatch start = new CountDownLatch(1);
        List<CompletableFuture<Contract04.Reservation>> attempts = new ArrayList<>();
        for (int i = 0; i < 32; i++) {
            CompletableFuture<Contract04.Reservation> result = new CompletableFuture<>();
            attempts.add(result);
            Thread.ofVirtual().start(() -> {
                try { start.await(); result.complete(root.reserve("toolCalls", "read")); }
                catch (Contract04.DelegationError error) {
                    if ("budget-denied".equals(error.reason())) result.complete(null);
                    else result.completeExceptionally(error);
                } catch (Throwable error) { result.completeExceptionally(error); }
            });
        }
        start.countDown();
        List<Contract04.Reservation> ready = new ArrayList<>();
        for (var result : attempts) {
            Contract04.Reservation call = result.get(5, TimeUnit.SECONDS);
            if (call != null) ready.add(call);
        }
        check(ready.size() == 1 && tool.effects.get() == 0, "reservation race");
        allowed.set(false);
        try { ready.get(0).dispatch(); throw new AssertionError("no final reauthorization"); }
        catch (Contract04.DelegationError error) { check("policy-denied".equals(error.reason()), "reauthorization reason"); }
        allowed.set(true);
        root.reserve("toolCalls", "read").dispatch();
        check(tool.effects.get() == 1 && root.usage().get("toolCalls") == 1, "shared consumed budget");
        root.cancel();
    }

    private static void realConcurrentAgents() throws Exception {
        CountTool read = new CountTool("read");
        ReadModel source = new ReadModel();
        Contract04Node root = Contract04Node.newRoot(source, List.of(read), List.of("read"), List.of("read"),
                action -> Decision.allow(""), new Contract04.Limits(2, 4, 1, 1));
        Contract04Manager manager = new Contract04Manager(root, 2, 4);
        try {
            var first = manager.launch(manager.root(), "one", List.of("read"), null);
            var second = manager.launch(manager.root(), "two", List.of("read"), null);
            var a = manager.waitFor(first, 5000);
            var b = manager.waitFor(second, 5000);
            check("completed".equals(a.status()) || "completed".equals(b.status()), "no real child completed");
            check(read.effects.get() == 1 && root.usage().get("toolCalls") == 1, "native Agent shared tool budget");
            check(root.usage().get("childRuns") == 2, "native child admission budget");
        } finally { check(manager.close(5000), "native manager close"); }
    }

    private static void delegatedCorrelationInheritsParentRun()
            throws Exception {
        AtomicReference<ExecutionCorrelation> rootSeen =
                new AtomicReference<>();
        AtomicReference<ExecutionCorrelation> childSeen =
                new AtomicReference<>();
        Contract04Node node = Contract04Node.newRoot(request -> {
            childSeen.set(ExecutionCorrelation.current());
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        }, List.of(), List.of(), List.of(), action -> Decision.allow(""),
                new Contract04.Limits(2, 2, 0, 1));
        Contract04Manager manager = new Contract04Manager(node, 1, 2);
        try {
            AtomicBoolean launched = new AtomicBoolean();
            AgentOptions options = AgentOptions.legacy(request -> {
                rootSeen.set(ExecutionCorrelation.current());
                if (launched.compareAndSet(false, true)) {
                    var handle = manager.launch(
                            manager.root(), "child", List.of(), null);
                    var task = manager.waitFor(handle, 5000);
                    check("completed".equals(task.status()),
                            "delegated status: " + task.status());
                }
                return Response.of(Message.of(Message.ASSISTANT, "done"));
            });
            Result result = new Agent(options)
                    .run(new Session("parent"), "go");
            check(result.output.equals("done"), "parent output");
            ExecutionCorrelation root = rootSeen.get();
            ExecutionCorrelation child = childSeen.get();
            check(root != null && child != null,
                    "missing delegation correlation");
            check(child.rootRunId.equals(root.runId),
                    "delegated root linkage");
            check(child.parentRunId.equals(root.runId),
                    "delegated parent linkage");
            check(!child.runId.equals(root.runId),
                    "delegated run reused parent id");
            check(child.sessionId.equals("child-1"),
                    "delegated session linkage");
        } finally {
            check(manager.close(5000), "delegation correlation close");
        }
    }

    private static void queuedCancelReleasesCapacity() throws Exception {
        CountDownLatch started = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        AtomicInteger calls = new AtomicInteger();
        Contract04Node root = Contract04Node.newRoot(request -> {
            if (calls.incrementAndGet() == 1) {
                started.countDown();
                boolean interrupted = false;
                while (release.getCount() != 0) {
                    try {
                        release.await();
                    } catch (InterruptedException error) {
                        interrupted = true;
                    }
                }
                if (interrupted) Thread.currentThread().interrupt();
            }
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        }, List.of(), List.of(), List.of(), action -> Decision.allow(""),
                new Contract04.Limits(4, 4, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 1);
        try {
            var first = manager.launch(manager.root(), "first", List.of(), null);
            check(started.await(5, TimeUnit.SECONDS), "first start");
            var second = manager.launch(manager.root(), "second", List.of(), null);
            manager.cancel(second);
            check("canceled".equals(
                    manager.waitFor(second, 5000).status()), "queued cancel");
            var third = manager.launch(manager.root(), "third", List.of(), null);
            release.countDown();
            check("completed".equals(
                    manager.waitFor(first, 5000).status()), "first completion");
            check("completed".equals(
                    manager.waitFor(third, 5000).status()), "third completion");
            check(root.usage().get("childRuns") == 3, "child admission");
            check(root.usage().get("modelCalls") == 2, "model budget");
        } finally {
            check(manager.close(5000), "capacity close");
        }
    }

    private static void lateOutputAfterCancelIsSuppressed()
            throws Exception {
        CountDownLatch started = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        Contract04Node root = Contract04Node.newRoot(request -> {
            started.countDown();
            boolean interrupted = false;
            while (release.getCount() != 0) {
                try {
                    release.await();
                } catch (InterruptedException error) {
                    interrupted = true;
                }
            }
            if (interrupted) Thread.currentThread().interrupt();
            return Response.of(Message.of(Message.ASSISTANT, "late"));
        }, List.of(), List.of(), List.of(), action -> Decision.allow(""),
                new Contract04.Limits(2, 2, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 2);
        try {
            var handle = manager.launch(
                    manager.root(), "late", List.of(), null);
            check(started.await(5, TimeUnit.SECONDS), "late model start");
            manager.cancel(handle);
            release.countDown();
            var task = manager.waitFor(handle, 5000);
            check("canceled".equals(task.status()), "late status");
            check(task.output().isEmpty(), "late output published");
        } finally {
            check(manager.close(5000), "late close");
        }
    }

    private static void queuedCancelAndDrain() throws Exception {
        CountDownLatch started = new CountDownLatch(1), finish = new CountDownLatch(1);
        AtomicInteger calls = new AtomicInteger();
        Contract04Node root = Contract04Node.newRoot(request -> {
            calls.incrementAndGet(); started.countDown();
            boolean interrupted = false;
            while (finish.getCount() != 0) {
                try { finish.await(); }
                catch (InterruptedException error) { interrupted = true; }
            }
            if (interrupted) Thread.currentThread().interrupt();
            return Response.of(Message.of(Message.ASSISTANT, "done"));
        }, List.of(), List.of(), List.of(), action -> Decision.allow(""), new Contract04.Limits(2, 2, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 4);
        try {
            var first = manager.launch(manager.root(), "first", List.of(), null);
            check(started.await(5, TimeUnit.SECONDS), "native model did not start");
            var queued = manager.launch(manager.root(), "queued", List.of(), null);
            manager.cancel(queued);
            check("canceled".equals(manager.waitFor(queued, 5000).status()), "queued cancellation");
            try { manager.launch(manager.root(), "third", List.of(), null); throw new AssertionError("admission refunded"); }
            catch (Contract04.DelegationError error) { check("budget-denied".equals(error.reason()), "admission budget reason"); }
            Contract04Manager other = new Contract04Manager(Contract04Node.newRoot(
                    request -> Response.of(Message.of(Message.ASSISTANT, "")), List.of(), List.of(), List.of(),
                    action -> Decision.allow(""), new Contract04.Limits(0, 0, 0, 0)), 1, 1);
            try {
                try { manager.cancel(other.root()); throw new AssertionError("foreign handle"); }
                catch (Contract04.DelegationError error) { check("parent-denied".equals(error.reason()), "foreign ownership reason"); }
            } finally { check(other.close(5000), "other close"); }
            check(!manager.close(20), "started native operation abandoned");
            check(calls.get() == 1 && root.usage().get("modelCalls") == 1, "cancel refunded started operation");
            finish.countDown();
            check("canceled".equals(manager.waitFor(first, 5000).status()), "running cancellation");
        } finally { finish.countDown(); check(manager.close(5000), "drain retry"); }
    }

    private static void malformedPolicyDecisions() throws Exception {
        AtomicReference<Decision> decision = new AtomicReference<>(null);
        CountTool tool = new CountTool("read");
        Contract04Node root = Contract04Node.newRoot(
                request -> Response.of(Message.of(Message.ASSISTANT, "done")),
                List.of(tool), List.of("read"), List.of("read"),
                action -> decision.get(), new Contract04.Limits(2, 2, 2, 1));
        try {
            root.reserve("toolCalls", "read");
            throw new AssertionError("null decision allowed");
        } catch (Contract04.DelegationError error) {
            check("policy-error".equals(error.reason()), "null decision policy-error");
        }
        check(tool.effects.get() == 0 && root.usage().get("toolCalls") == 0,
                "null decision zero effects");

        decision.set(Decision.allow(""));
        Contract04.Reservation prepared = root.reserve("toolCalls", "read");
        decision.set(null);
        try {
            prepared.dispatch();
            throw new AssertionError("malformed final decision allowed");
        } catch (Contract04.DelegationError error) {
            check("policy-error".equals(error.reason()), "final malformed decision policy-error");
        }
        check(tool.effects.get() == 0 && root.usage().get("toolCalls") == 0,
                "final malformed decision zero effects");

        AtomicReference<Decision> throwing = new AtomicReference<>(Decision.allow(""));
        Contract04Node failing = Contract04Node.newRoot(
                request -> Response.of(Message.of(Message.ASSISTANT, "done")),
                List.of(tool), List.of("read"), List.of("read"),
                action -> {
                    if (action.toolName() != null) throw new IllegalStateException("backend");
                    return throwing.get();
                }, new Contract04.Limits(2, 2, 2, 1));
        try {
            failing.reserve("toolCalls", "read");
            throw new AssertionError("policy exception allowed");
        } catch (Contract04.DelegationError error) {
            check("policy-error".equals(error.reason()), "policy exception policy-error");
        }
        check(tool.effects.get() == 0, "policy exception zero effects");
        root.cancel();
        failing.cancel();
    }

    private static void queueFull() throws Exception {
        CountDownLatch started = new CountDownLatch(1), finish = new CountDownLatch(1);
        Contract04Node root = Contract04Node.newRoot(request -> {
            started.countDown(); finish.await(); return Response.of(Message.of(Message.ASSISTANT, "done"));
        }, List.of(), List.of(), List.of(), action -> Decision.allow(""), new Contract04.Limits(3, 3, 0, 1));
        Contract04Manager manager = new Contract04Manager(root, 1, 1);
        try {
            manager.launch(manager.root(), "one", List.of(), null);
            check(started.await(5, TimeUnit.SECONDS), "queue model start");
            manager.launch(manager.root(), "two", List.of(), null);
            try { manager.launch(manager.root(), "three", List.of(), null); throw new AssertionError("queue unbounded"); }
            catch (Contract04.DelegationError error) { check("queue-full".equals(error.reason()), "queue reason"); }
            check(root.usage().get("childRuns") == 2, "queue rejection consumed admission");
        } finally { manager.cancel(manager.root()); finish.countDown(); check(manager.close(5000), "queue close"); }
    }

    private static void strictInputs() {
        for (String value : List.of(
                "{\"prompt\":\"one\",\"prompt\":\"two\",\"tools\":[]}",
                "{\"prompt\":\"x\",\"tools\":[],\"depth\":0}", "{\"prompt\":\"x\",\"tools\":[],\"unknown\":1}")) {
            try { Contract04.parseLaunch(bytes(value)); throw new AssertionError("unsafe launch envelope"); }
            catch (Contract04.DelegationError expected) {}
        }
        for (String value : List.of(
                "{\"childRuns\":true,\"modelCalls\":0,\"toolCalls\":0,\"maxDepth\":1}",
                "{\"childRuns\":1,\"modelCalls\":0,\"toolCalls\":0,\"maxDepth\":1,\"unknown\":0}")) {
            try { Contract04.parseLimits(bytes(value)); throw new AssertionError("unsafe limits envelope"); }
            catch (Contract04.DelegationError expected) {}
        }
    }
}
