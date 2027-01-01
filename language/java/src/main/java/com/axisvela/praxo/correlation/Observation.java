package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;

public final class Observation {
    public String traceId = "";
    public String spanId = "";
    public String flags = "00";
    public boolean sampled;
    public String traceState;

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("traceId", traceId);
        out.put("spanId", spanId);
        out.put("flags", flags);
        out.put("sampled", sampled);
        out.put("tracestate", traceState);
        return out;
    }
}
