package com.axisvela.praxo.agent;

public enum LifecycleKind {
    RUN("run"),
    POLICY("policy"),
    MODEL_ACTION("modelAction"),
    MODEL_ATTEMPT("modelAttempt"),
    TOOL_ACTION("toolAction"),
    TOOL_ATTEMPT("toolAttempt");

    private final String wire;

    LifecycleKind(String wire) {
        this.wire = wire;
    }

    public String wire() {
        return wire;
    }
}
