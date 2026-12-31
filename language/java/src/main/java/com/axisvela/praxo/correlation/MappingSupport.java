package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

final class MappingSupport {
    static final Map<String, Map<String, String>> PRODUCT_TYPES = Map.of(
            "nomivela", Map.of(
                    "registryAgent", "registryAgent",
                    "namespace", "namespace",
                    "instance", "instance",
                    "evidence", "external"),
            "eidovela", Map.of("verifiedContext", "principal"),
            "symbivela", Map.of(
                    "approval", "approval",
                    "humanDecision", "humanDecision"),
            "rheovela", Map.of("process", "process", "event", "event"),
            "aegivela", Map.of(
                    "policyEvaluation", "policyEvaluation",
                    "policyDecision", "policyDecision",
                    "approval", "approval",
                    "grant", "grant",
                    "evidence", "external"),
            "harmovela", Map.of(
                    "envelope", "correlation", "event", "event"),
            "kelivela", Map.of("sandbox", "sandbox", "operation", "operation"),
            "ontovela", Map.of(
                    "twin", "twin",
                    "assertion", "assertion",
                    "snapshot", "snapshot",
                    "effect", "effect",
                    "receipt", "receipt"));

    private MappingSupport() {
    }

    static Map<String, Object> obj(Object value, String label) {
        return CorrelationJson.asObject(value, label + " must be an object");
    }

    static String text(Map<String, Object> record, String key) {
        return text(record, key, key);
    }

    static String text(Map<String, Object> record, String key, String label) {
        Object value = record.get(key);
        if (!(value instanceof String text) || text.isEmpty()
                || !text.equals(text.strip())
                || CorrelationValidation.hasControl(text)) {
            throw CorrelationException.invalid(
                    label + " must be a non-empty trimmed string");
        }
        return text;
    }

    static int intValue(Map<String, Object> record, String key, String label) {
        Object value = record.get(key);
        if (!(value instanceof Integer || value instanceof Long)) {
            throw CorrelationException.invalid(label + " must be an integer");
        }
        long number = ((Number) value).longValue();
        if (number < 1) {
            throw CorrelationException.invalid(label + " must be an integer >= 1");
        }
        return (int) number;
    }

    static boolean bool(Map<String, Object> record, String key) {
        Object value = record.get(key);
        if (!(value instanceof Boolean flag)) {
            throw CorrelationException.invalid(key + " must be boolean");
        }
        return flag;
    }

    static Object camelFirst(Map<String, Object> record, String camel, String snake) {
        return record.containsKey(camel) ? record.get(camel) : record.get(snake);
    }

    record Alias(String key, Object value) {
    }

    static Alias snakeCamel(
            Map<String, Object> record, String snake, String camel) {
        if (record.containsKey(snake) && record.containsKey(camel)
                && !Objects.equals(record.get(snake), record.get(camel))) {
            throw CorrelationException.invalid(
                    "conflicting " + snake + "/" + camel + " fields");
        }
        if (record.containsKey(snake)) {
            return new Alias(snake, record.get(snake));
        }
        if (record.containsKey(camel)) {
            return new Alias(camel, record.get(camel));
        }
        return new Alias("", null);
    }

    static boolean truthy(Object value) {
        if (value == null) {
            return false;
        }
        if (value instanceof Boolean flag) {
            return flag;
        }
        if (value instanceof String text) {
            return !text.isEmpty();
        }
        if (value instanceof Number number) {
            return number.doubleValue() != 0;
        }
        if (value instanceof java.util.Collection<?> collection) {
            return !collection.isEmpty();
        }
        if (value instanceof Map<?, ?> map) {
            return !map.isEmpty();
        }
        return true;
    }

    static Object firstTruthy(Object... values) {
        for (Object value : values) {
            if (truthy(value)) {
                return value;
            }
        }
        return null;
    }

    static Map<String, Object> refMap(
            String source, String type, String id, boolean verified) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("source", source);
        out.put("type", type);
        out.put("id", id);
        out.put("verified", verified);
        return out;
    }

    static Map<String, Object> map(Object... entries) {
        Map<String, Object> out = new LinkedHashMap<>();
        for (int index = 0; index < entries.length; index += 2) {
            out.put((String) entries[index], entries[index + 1]);
        }
        return out;
    }

    static void validateObserved(
            Map<String, Object> record, String label) {
        Object sourceVerified = MappingSupport.camelFirst(
                record, "sourceVerified", "source_verified");
        Object sourceClass = MappingSupport.camelFirst(
                record, "sourceClass", "source_class");
        Object evidence = MappingSupport.camelFirst(
                record, "evidenceRef", "evidence_ref");
        if (!Boolean.TRUE.equals(sourceVerified)) {
            throw CorrelationException.invalid(
                    label + ": observed state requires sourceVerified");
        }
        if (!"independent-observer".equals(sourceClass)) {
            throw CorrelationException.invalid(
                    label + ": observed state requires independent-observer");
        }
        if (!(evidence instanceof Map<?, ?> map) || map.isEmpty()) {
            throw CorrelationException.invalid(
                    label + ": observed state requires evidenceRef");
        }
        CorrelationJson.decodeRef(evidence, null, false);
    }

}
