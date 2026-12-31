package com.axisvela.praxo.correlation;

import com.axisvela.praxo.PraxoException;

public final class CorrelationException extends PraxoException {
    public static final String INVALID_CODE = "AGENT_CORRELATION_INVALID";
    public static final String CONFLICT_CODE = "AGENT_CORRELATION_CONFLICT";

    public CorrelationException(String code, String message) {
        super(code, message);
    }

    public static CorrelationException invalid(String detail) {
        return new CorrelationException(
                INVALID_CODE,
                detail == null || detail.isEmpty()
                        ? INVALID_CODE : INVALID_CODE + ": " + detail);
    }

    public static CorrelationException conflict(String detail) {
        return new CorrelationException(
                CONFLICT_CODE,
                detail == null || detail.isEmpty()
                        ? CONFLICT_CODE : CONFLICT_CODE + ": " + detail);
    }
}
