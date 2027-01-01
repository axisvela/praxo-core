package com.axisvela.praxo.correlation;

public final class CorrelationCorSelfTest {
    private CorrelationCorSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        int total = CorrelationCorRunner.runAll(
                CorrelationVectorRunner.contractDirectory());
        if (total != 24) {
            throw new AssertionError("expected 24 COR scenarios, got " + total);
        }
        System.out.println("correlation COR scenarios ok: " + total);
    }
}
