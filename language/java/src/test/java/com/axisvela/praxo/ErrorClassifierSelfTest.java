package com.axisvela.praxo;

import java.util.concurrent.CancellationException;

public final class ErrorClassifierSelfTest {
    private ErrorClassifierSelfTest() {
    }

    public static void main(String[] args) {
        check(ErrorClassifier.classify(PraxoException.maxSteps(), "run.execute").code(), "AGENT_MAX_STEPS");
        check(ErrorClassifier.classify(PraxoException.approvalDenied("x"), "run.execute").code(), "AGENT_APPROVAL_DENIED");
        check(ErrorClassifier.classify(PraxoException.policy("x"), "run.execute").code(), "POLICY_ERROR");
        check(ErrorClassifier.classify(PraxoException.toolNotFound("x"), "run.execute").operation(), "tool.resolve");
        check(ErrorClassifier.classify(PraxoException.mcpTimeout("x"), "run.execute").operation(), "mcp.call");

        ErrorClassifier.ErrorClass accepted = ErrorClassifier.classify(new CancellationException(), "tool.invoke");
        check(accepted.code(), "AGENT_CANCELLED");
        check(accepted.operation(), "tool.invoke");
        check(ErrorClassifier.classify(new CancellationException(), "policy.authorize").code(), "AGENT_POLICY_FAILED");

        check(ErrorClassifier.classify(new IllegalStateException("x"), "model.generate").code(), "AGENT_MODEL_FAILED");
        check(ErrorClassifier.classify(new IllegalStateException("x"), "tool.validate").code(), "TOOL_ARGUMENTS_INVALID");
        check(ErrorClassifier.classify(new IllegalStateException("x"), "unknown").code(), "EXECUTION_INTERNAL");
        System.out.println("error classifier ok");
    }

    private static void check(String actual, String expected) {
        if (!actual.equals(expected)) {
            throw new AssertionError(actual + " != " + expected);
        }
    }
}
