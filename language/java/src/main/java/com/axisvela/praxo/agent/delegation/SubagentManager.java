package com.axisvela.praxo.agent.delegation;

import java.time.Duration;
import java.time.Instant;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executor;
import java.util.concurrent.ForkJoinPool;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public final class SubagentManager {
    private final SubagentRunner runner;
    private final Executor executor;
    private final ConcurrentHashMap<String, TaskState> tasks =
            new ConcurrentHashMap<>();
    private final AtomicInteger sequence = new AtomicInteger();

    public SubagentManager(SubagentRunner runner) {
        this(runner, ForkJoinPool.commonPool());
    }

    SubagentManager(SubagentRunner runner, Executor executor) {
        this.runner = runner;
        this.executor = executor == null
                ? ForkJoinPool.commonPool() : executor;
    }

    public SubagentTask launch(SubagentRequest request) {
        if (runner == null) {
            throw new IllegalArgumentException(
                    "agent: subagent runner is required");
        }
        if (request == null || isBlank(request.parentSessionId())
                || isBlank(request.agentId())) {
            throw new IllegalArgumentException(
                    "agent: subagent parent session and agent id are required");
        }
        String id = "subagent-" + sequence.incrementAndGet();
        Instant now = Instant.now();
        SubagentTask task = new SubagentTask(
                id,
                request.parentSessionId(),
                request.agentId(),
                request.mode(),
                SubagentStatus.QUEUED,
                "",
                "",
                now,
                now);
        TaskState state = new TaskState(task);
        tasks.put(id, state);
        state.job = CompletableFuture.runAsync(
                () -> execute(request, state), executor);
        return state.task;
    }

    public SubagentTask check(String taskId) {
        TaskState state = tasks.get(taskId);
        return state == null ? null : state.task;
    }

    public SubagentTask wait(String taskId) throws Exception {
        TaskState state = require(taskId);
        state.done.get();
        return state.task;
    }

    public SubagentTask wait(String taskId, Duration timeout) throws Exception {
        TaskState state = require(taskId);
        state.done.get(timeout.toMillis(), TimeUnit.MILLISECONDS);
        return state.task;
    }

    public void update(String taskId, String prompt) throws Exception {
        if (!(runner instanceof ControllableRunner controllable)) {
            throw new SubagentUpdateUnsupportedException();
        }
        TaskState state = require(taskId);
        synchronized (state) {
            if (state.task.status() != SubagentStatus.RUNNING
                    || state.cancelRequested) {
                throw new IllegalStateException(
                        "agent: subagent task \"" + taskId
                                + "\" is not running");
            }
        }
        controllable.update(taskId, prompt);
    }

    public void cancel(String taskId) {
        TaskState state = require(taskId);
        CompletableFuture<Void> job;
        synchronized (state) {
            if (state.task.status().terminal() || state.cancelRequested) {
                return;
            }
            state.cancelRequested = true;
            state.cancelled.set(true);
            job = state.job;
            if (state.task.status() == SubagentStatus.QUEUED) {
                state.task = copy(
                        state.task,
                        SubagentStatus.CANCELED,
                        "",
                        "");
                state.done.complete(null);
            }
        }
        if (job != null) {
            job.cancel(true);
        }
    }

    private void execute(SubagentRequest request, TaskState state) {
        synchronized (state) {
            if (state.task.status().terminal()) {
                state.done.complete(null);
                return;
            }
            if (state.cancelRequested) {
                state.task = copy(
                        state.task,
                        SubagentStatus.CANCELED,
                        "",
                        "");
                state.done.complete(null);
                return;
            }
            state.task = copy(
                    state.task,
                    SubagentStatus.RUNNING,
                    "",
                    "");
        }
        SubagentResult result = null;
        Throwable failure = null;
        try {
            result = runner.run(request, state.cancelled::get);
            if (result == null) {
                failure = new IllegalStateException(
                        "agent: subagent runner returned null");
            }
        } catch (Throwable error) {
            failure = error;
        }
        synchronized (state) {
            if (state.task.status().terminal()) {
                return;
            }
            if (state.cancelRequested) {
                state.task = copy(
                        state.task,
                        SubagentStatus.CANCELED,
                        "",
                        "");
            } else if (failure != null) {
                state.task = copy(
                        state.task,
                        SubagentStatus.FAILED,
                        "",
                        failure.getMessage() == null
                                ? failure.toString()
                                : failure.getMessage());
            } else {
                state.task = copy(
                        state.task,
                        SubagentStatus.COMPLETED,
                        result.output() == null ? "" : result.output(),
                        "");
            }
            state.done.complete(null);
        }
    }

    public int prune(Duration olderThan) {
        Instant cutoff = Instant.now()
                .minus(olderThan == null ? Duration.ZERO : olderThan);
        int removed = 0;
        for (var entry : tasks.entrySet()) {
            TaskState state = entry.getValue();
            if (state.task.status().terminal()
                    && !state.task.updatedAt().isAfter(cutoff)
                    && tasks.remove(entry.getKey(), state)) {
                removed++;
            }
        }
        return removed;
    }

    private TaskState require(String taskId) {
        TaskState state = tasks.get(taskId);
        if (state == null) {
            throw new IllegalArgumentException(
                    "agent: unknown subagent task \"" + taskId + "\"");
        }
        return state;
    }

    private static SubagentTask copy(
            SubagentTask task,
            SubagentStatus status,
            String output,
            String error) {
        return new SubagentTask(
                task.id(),
                task.parentSessionId(),
                task.agentId(),
                task.mode(),
                status,
                output,
                error,
                task.createdAt(),
                Instant.now());
    }

    private static boolean isBlank(String value) {
        return value == null || value.isEmpty();
    }

    private static final class TaskState {
        private volatile SubagentTask task;
        private final CompletableFuture<Void> done =
                new CompletableFuture<>();
        private volatile CompletableFuture<Void> job;
        private final AtomicBoolean cancelled = new AtomicBoolean();
        private boolean cancelRequested;

        private TaskState(SubagentTask task) {
            this.task = task;
        }
    }
}
