package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;

public final class RetryDecision {
    public boolean allowRetry;
    public String reason = "";

    public RetryDecision() {
    }

    public RetryDecision(boolean allowRetry, String reason) {
        this.allowRetry = allowRetry;
        this.reason = reason == null ? "" : reason;
    }

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("allowRetry", allowRetry);
        out.put("reason", reason);
        return out;
    }
}
