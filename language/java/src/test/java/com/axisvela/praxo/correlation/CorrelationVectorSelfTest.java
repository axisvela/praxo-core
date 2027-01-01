package com.axisvela.praxo.correlation;

public final class CorrelationVectorSelfTest {
    private CorrelationVectorSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        int total = CorrelationVectorRunner.runAll(
                CorrelationVectorRunner.contractDirectory());
        if (total != 56) {
            throw new AssertionError("expected 56 hand vectors, got " + total);
        }
        System.out.println("correlation vectors ok: " + total);
    }
}
