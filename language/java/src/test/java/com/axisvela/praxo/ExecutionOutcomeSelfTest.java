package com.axisvela.praxo;

import java.util.Map;

public final class ExecutionOutcomeSelfTest {
    private ExecutionOutcomeSelfTest() {
    }

    public static void main(String[] args) {
        ExecutionOutcome.EffectAssessment unknown =
                ExecutionOutcome.effects(false, false, false);
        check(unknown.effectCertainty() == ExecutionOutcome.EffectCertainty.UNKNOWN,
                "unknown effect certainty");
        check(!ExecutionOutcome.effects(false, false, true).retryAuthorized(),
                "retry requires known effects");
        check(ExecutionOutcome.effects(true, false, true).retryAuthorized(),
                "verified effect authorizes explicit retry");
        check(ExecutionOutcome.effects(false, true, false).effectCertainty()
                == ExecutionOutcome.EffectCertainty.NO_EFFECT, "no-effect certainty");
        boolean threw = false;
        try {
            ExecutionOutcome.effects(true, true, false);
        } catch (PraxoException error) {
            threw = error.code.equals("AGENT_INVALID_OPTIONS");
        }
        check(threw, "contradictory evidence rejected");

        ExecutionOutcome outcome = ExecutionOutcome.fromEvidence(
                "failed", "AGENT_DEADLINE_EXCEEDED", true, false, true);
        check(outcome.state().equals("failed")
                && outcome.reason().equals("AGENT_DEADLINE_EXCEEDED")
                && outcome.effectCertainty() == ExecutionOutcome.EffectCertainty.COMMITTED
                && outcome.retryAuthorized(), "outcome fields independent");

        Map<String, String> labels = Map.of(
                "code", "AGENT_MAX_STEPS",
                "category", "resource",
                "operation", "run.execute");
        check(ExecutionMetricLabels.project(labels).equals(labels), "metric labels");
        exec05: {
            try {
                ExecutionMetricLabels.project(Map.of(
                        "code", "AGENT_MAX_STEPS",
                        "category", "resource",
                        "operation", "run.execute",
                        "run_id", "run-1"));
            } catch (PraxoException error) {
                break exec05;
            }
            throw new AssertionError("unbounded metric label accepted");
        }
        System.out.println("execution outcome self-test: ok");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
