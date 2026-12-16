package com.axisvela.praxo.agent.delegation;

import java.util.function.BooleanSupplier;

public interface SubagentRunner {
    SubagentResult run(SubagentRequest request) throws Exception;

    default SubagentResult run(SubagentRequest request, BooleanSupplier cancelled)
            throws Exception {
        return run(request);
    }
}
