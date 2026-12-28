package com.axisvela.praxo.agent;

import java.util.concurrent.Callable;

public final class ExecutionDeadline {
    private static final InheritableThreadLocal<Context> CURRENT = new InheritableThreadLocal<>();

    private record Context(long deadlineNanos, boolean owned) {
    }

    private ExecutionDeadline() {
    }

    public static Scope enter(long timeoutMillis) {
        Context previous = CURRENT.get();
        Context next = timeoutMillis > 0
                ? new Context(System.nanoTime()
                        + timeoutMillis * 1_000_000L, true)
                : null;
        CURRENT.set(next);
        return new Scope(previous);
    }

    public static boolean active() {
        return CURRENT.get() != null;
    }

    public static boolean expired() {
        Context context = CURRENT.get();
        return context != null
                && System.nanoTime() >= context.deadlineNanos();
    }

    public static boolean owned() {
        Context context = CURRENT.get();
        return context != null && context.owned();
    }

    public static Long currentDeadlineNanos() {
        Context context = CURRENT.get();
        return context == null ? null : context.deadlineNanos();
    }

    public static Long remainingMillis() {
        Context context = CURRENT.get();
        if (context == null) {
            return null;
        }
        long remaining = context.deadlineNanos() - System.nanoTime();
        return Math.max(0, remaining / 1_000_000L);
    }

    static <T> Callable<T> wrap(Callable<T> task) {
        Context captured = CURRENT.get();
        ExecutionCorrelation correlation =
                ExecutionCorrelation.current();
        return () -> {
            Context previous = CURRENT.get();
            CURRENT.set(captured);
            try (ExecutionCorrelation.Scope ignored =
                    ExecutionCorrelation.set(correlation)) {
                return task.call();
            } finally {
                CURRENT.set(previous);
            }
        };
    }

    public static final class Scope implements AutoCloseable {
        private final Context previous;

        private Scope(Context previous) {
            this.previous = previous;
        }

        @Override
        public void close() {
            CURRENT.set(previous);
        }
    }
}
