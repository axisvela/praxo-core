package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;

public final class TraceStateMember {
    public String key = "";
    public String value = "";

    public TraceStateMember() {
    }

    public TraceStateMember(String key, String value) {
        this.key = key == null ? "" : key;
        this.value = value == null ? "" : value;
    }

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("key", key);
        out.put("value", value);
        return out;
    }
}
