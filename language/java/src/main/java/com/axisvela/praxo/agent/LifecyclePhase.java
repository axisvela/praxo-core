package com.axisvela.praxo.agent;

public enum LifecyclePhase {
    START("start"),
    END("end");

    private final String wire;

    LifecyclePhase(String wire) {
        this.wire = wire;
    }

    public String wire() {
        return wire;
    }
}
