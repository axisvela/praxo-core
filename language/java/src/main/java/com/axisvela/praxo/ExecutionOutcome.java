package com.axisvela.praxo;

public final class ExecutionOutcome {
    public enum EffectCertainty {
        COMMITTED("committed"),
        NO_EFFECT("no-effect"),
        UNKNOWN("unknown");

        private final String wire;

        EffectCertainty(String wire) {
            this.wire = wire;
        }

        public String wire() {
            return wire;
        }
    }

    public record EffectAssessment(EffectCertainty effectCertainty, boolean retryAuthorized) {
    }

    private final String state;
    private final String reason;
    private final EffectCertainty effectCertainty;
    private final boolean retryAuthorized;

    private ExecutionOutcome(String state, String reason,
            EffectCertainty effectCertainty, boolean retryAuthorized) {
        this.state = state;
        this.reason = reason;
        this.effectCertainty = effectCertainty;
        this.retryAuthorized = retryAuthorized;
    }

    public String state() {
        return state;
    }

    public String reason() {
        return reason;
    }

    public EffectCertainty effectCertainty() {
        return effectCertainty;
    }

    public boolean retryAuthorized() {
        return retryAuthorized;
    }

    public static EffectAssessment effects(boolean effectVerified,
            boolean preEffectVerified, boolean retrySafe) {
        if (effectVerified && preEffectVerified) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: contradictory effect evidence");
        }
        EffectCertainty certainty = effectVerified
                ? EffectCertainty.COMMITTED
                : preEffectVerified
                        ? EffectCertainty.NO_EFFECT
                        : EffectCertainty.UNKNOWN;
        return new EffectAssessment(certainty,
                retrySafe && certainty != EffectCertainty.UNKNOWN);
    }

    public static ExecutionOutcome fromEvidence(String state, String reason,
            boolean effectVerified, boolean preEffectVerified, boolean retrySafe) {
        if (!state.equals("succeeded") && !state.equals("failed")
                && !state.equals("cancelled")) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: invalid state: " + state);
        }
        if (reason == null || reason.isEmpty()) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: reason code required");
        }
        EffectAssessment assessment = effects(effectVerified, preEffectVerified, retrySafe);
        return new ExecutionOutcome(state, reason, assessment.effectCertainty(),
                assessment.retryAuthorized());
    }
}
