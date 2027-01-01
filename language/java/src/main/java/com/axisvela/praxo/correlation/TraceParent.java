package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;

public final class TraceParent {
    public String version = "00";
    public String traceId = "";
    public String spanId = "";
    public String flags = "01";
    public boolean sampled;

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("version", version);
        out.put("traceId", traceId);
        out.put("spanId", spanId);
        out.put("flags", flags);
        out.put("sampled", sampled);
        return out;
    }
}
