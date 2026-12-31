package com.axisvela.praxo.agent;

import com.axisvela.praxo.ErrorClassifier;
import com.axisvela.praxo.PraxoException;

import java.time.Instant;
import java.util.concurrent.CancellationException;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicLong;

final class LifecycleSupport {
    static final class Context {
        final String runId;
        final String rootRunId;
        final String parentRunId;
        final String sessionId;
        final String actionId;
        final String attemptId;
        final AtomicLong sequence;

        Context(
                String runId,
                String rootRunId,
                String parentRunId,
                String sessionId,
                String actionId,
                String attemptId,
                AtomicLong sequence) {
            this.runId = runId == null ? "" : runId;
            this.rootRunId = rootRunId == null ? "" : rootRunId;
            this.parentRunId = parentRunId == null ? "" : parentRunId;
            this.sessionId = sessionId == null ? "" : sessionId;
            this.actionId = actionId == null ? "" : actionId;
            this.attemptId = attemptId == null ? "" : attemptId;
            this.sequence = sequence == null ? new AtomicLong() : sequence;
        }

        Context withAction(String actionId) {
            return new Context(runId, rootRunId, parentRunId, sessionId,
                    actionId, "", sequence);
        }

        Context nextAttempt(String attemptKind) {
            if (actionId.isEmpty()) {
                return this;
            }
            String next = actionId + ":" + attemptKind + ":"
                    + sequence.incrementAndGet();
            return new Context(runId, rootRunId, parentRunId, sessionId,
                    actionId, next, sequence);
        }
    }

    static final class Scope implements AutoCloseable {
        private final Context previous;
        private final boolean active;

        private Scope(Context previous, boolean active) {
            this.previous = previous;
            this.active = active;
        }

        @Override
        public void close() {
            if (active) {
                CURRENT.set(previous);
            }
        }
    }

    private static final ThreadLocal<Context> CURRENT = new ThreadLocal<>();

    private LifecycleSupport() {
    }

    static Scope enterRun() {
        ExecutionCorrelation correlation = ExecutionCorrelation.current();
        if (correlation == null) {
            return new Scope(null, false);
        }
        return set(new Context(
                correlation.runId,
                correlation.rootRunId,
                correlation.parentRunId,
                correlation.sessionId,
                "",
                "",
                new AtomicLong()));
    }

    static Scope withAction(String actionId) {
        Context current = CURRENT.get();
        if (current == null) {
            return new Scope(null, false);
        }
        return set(current.withAction(actionId));
    }

    private static Scope set(Context next) {
        Context previous = CURRENT.get();
        CURRENT.set(next);
        return new Scope(previous, true);
    }

    static Context current() {
        return CURRENT.get();
    }

    static void observe(
            LifecycleObserver observer,
            Context context,
            LifecycleKind kind,
            LifecyclePhase phase,
            Throwable error) {
        if (observer == null) {
            return;
        }
        Context actual = context == null
                ? new Context("", "", "", "", "", "", new AtomicLong())
                : context;
        LifecycleOutcome outcome = null;
        LifecycleError lifecycleError = null;
        if (error != null) {
            ErrorClassifier.ErrorClass classified =
                    ErrorClassifier.classify(error, operation(kind));
            outcome = outcome(error);
            lifecycleError = new LifecycleError(
                    classified.code(),
                    classified.category(),
                    classified.operation());
        } else if (phase == LifecyclePhase.END) {
            outcome = LifecycleOutcome.COMPLETED;
        }
        LifecycleEvent event = new LifecycleEvent(
                kind,
                phase,
                actual.runId,
                actual.rootRunId,
                actual.parentRunId,
                actual.actionId,
                actual.attemptId,
                actual.sessionId,
                Instant.now(),
                outcome,
                lifecycleError);
        try {
            observer.observeLifecycle(event);
        } catch (RuntimeException ignored) {
            // Telemetry observations must not affect execution.
        }
    }

    private static String operation(LifecycleKind kind) {
        return switch (kind) {
            case POLICY -> "policy.authorize";
            case MODEL_ACTION, MODEL_ATTEMPT -> "model.generate";
            case TOOL_ACTION, TOOL_ATTEMPT -> "tool.invoke";
            default -> "run.execute";
        };
    }

    private static LifecycleOutcome outcome(Throwable error) {
        if (error instanceof PraxoException praxo) {
            return switch (praxo.code) {
                case "AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED" ->
                        LifecycleOutcome.POLICY_DENIED;
                case "AGENT_ABORTED", "AGENT_CANCELLED" ->
                        LifecycleOutcome.CANCELLED;
                case "AGENT_DEADLINE_EXCEEDED" -> LifecycleOutcome.TIMEOUT;
                default -> LifecycleOutcome.FAILED;
            };
        }
        if (error instanceof CancellationException) {
            return LifecycleOutcome.CANCELLED;
        }
        if (error instanceof TimeoutException) {
            return LifecycleOutcome.TIMEOUT;
        }
        return LifecycleOutcome.FAILED;
    }
}
