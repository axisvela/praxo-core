package com.axisvela.praxo.agent;

import java.util.concurrent.Callable;

public final class ExecutionCorrelation {
    private static final ThreadLocal<ExecutionCorrelation> CURRENT =
            new ThreadLocal<>();

    public final String runId;
    public final String rootRunId;
    public final String parentRunId;
    public final String sessionId;

    ExecutionCorrelation(
            String runId, String rootRunId, String parentRunId,
            String sessionId) {
        this.runId = runId;
        this.rootRunId = rootRunId;
        this.parentRunId = parentRunId;
        this.sessionId = sessionId;
    }

    public static ExecutionCorrelation current() {
        return CURRENT.get();
    }

    public static Runnable wrap(Runnable task) {
        ExecutionCorrelation correlation = CURRENT.get();
        return () -> runWith(correlation, task);
    }

    public static <T> Callable<T> wrap(Callable<T> task) {
        ExecutionCorrelation correlation = CURRENT.get();
        return () -> callWith(correlation, task);
    }

    static Scope enter(String runId, String sessionId) {
        ExecutionCorrelation parent = CURRENT.get();
        String rootRunId = parent != null && !parent.rootRunId.isEmpty()
                ? parent.rootRunId : runId;
        String parentRunId = parent != null ? parent.runId : "";
        return set(new ExecutionCorrelation(
                runId, rootRunId, parentRunId, sessionId));
    }

    static Scope set(ExecutionCorrelation correlation) {
        ExecutionCorrelation previous = CURRENT.get();
        CURRENT.set(correlation);
        return new Scope(previous);
    }

    private static void runWith(
            ExecutionCorrelation correlation, Runnable task) {
        try (Scope ignored = set(correlation)) {
            task.run();
        }
    }

    private static <T> T callWith(
            ExecutionCorrelation correlation, Callable<T> task)
            throws Exception {
        try (Scope ignored = set(correlation)) {
            return task.call();
        }
    }

    static final class Scope implements AutoCloseable {
        private final ExecutionCorrelation previous;

        private Scope(ExecutionCorrelation previous) {
            this.previous = previous;
        }

        @Override
        public void close() {
            CURRENT.set(previous);
        }
    }
}
