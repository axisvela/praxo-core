package com.axisvela.praxo.agent;

public enum LifecycleOutcome {
    COMPLETED("completed"),
    POLICY_DENIED("policy-denied"),
    FAILED("failed"),
    CANCELLED("cancelled"),
    TIMEOUT("timeout"),
    UNKNOWN("unknown");

    private final String wire;

    LifecycleOutcome(String wire) {
        this.wire = wire;
    }

    public String wire() {
        return wire;
    }
}
