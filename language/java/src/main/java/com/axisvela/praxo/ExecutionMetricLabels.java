package com.axisvela.praxo;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class ExecutionMetricLabels {
    public static final List<String> FIELDS = List.of("code", "category", "operation");

    private ExecutionMetricLabels() {
    }

    public static Map<String, String> project(Map<String, String> labels) {
        if (labels == null) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: metric labels must not be null");
        }
        for (String key : labels.keySet()) {
            if (!FIELDS.contains(key)) {
                throw new PraxoException("AGENT_INVALID_OPTIONS",
                        "execution: unbounded metric label: " + key);
            }
        }
        Map<String, String> out = new LinkedHashMap<>();
        for (String field : FIELDS) {
            String value = labels.get(field);
            if (value == null || value.isEmpty()) {
                throw new PraxoException("AGENT_INVALID_OPTIONS",
                        "execution: missing metric label: " + field);
            }
            out.put(field, value);
        }
        return out;
    }

    public static Map<String, String> fromError(ErrorClassifier.ErrorClass failure) {
        return project(Map.of(
                "code", failure.code(),
                "category", failure.category(),
                "operation", failure.operation()));
    }
}
