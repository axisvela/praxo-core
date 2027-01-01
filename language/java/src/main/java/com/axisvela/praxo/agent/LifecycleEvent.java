package com.axisvela.praxo.agent;

import java.time.Instant;

public record LifecycleEvent(
        LifecycleKind kind,
        LifecyclePhase phase,
        String runId,
        String rootRunId,
        String parentRunId,
        String actionId,
        String attemptId,
        String sessionId,
        Instant at,
        LifecycleOutcome outcome,
        LifecycleError error) {
    public LifecycleEvent(LifecycleKind kind, LifecyclePhase phase, String runId) {
        this(kind, phase, runId, runId, "", "", "", "",
                Instant.now(), null, null);
    }

    public LifecycleEvent(
            LifecycleKind kind,
            LifecyclePhase phase,
            String runId,
            String actionId,
            String attemptId) {
        this(kind, phase, runId, runId, "", actionId, attemptId, "",
                Instant.now(), null, null);
    }
}
