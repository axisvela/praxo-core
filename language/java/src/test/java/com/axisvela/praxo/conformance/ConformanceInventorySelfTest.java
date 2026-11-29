package com.axisvela.praxo.conformance;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Set;

public final class ConformanceInventorySelfTest {
    private static final Set<String> GROUPS = Set.of(
            "agent-loop", "checkpoint", "context", "event", "jsonschema",
            "memory", "middleware", "plugin", "policy", "stream", "toolcall");

    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("praxo-conformance-");
        try {
            Files.createDirectories(root.resolve("spec").resolve("vectors"));
            Files.writeString(root.resolve("spec").resolve("SPEC_VERSION"), "0.2.0");
            List<String> missing = Run.runAll(root);
            check(missing.stream().anyMatch(item -> item.startsWith("missing required group:")),
                    "missing group was not rejected");

            for (String group : GROUPS) {
                write(root.resolve("spec").resolve("vectors").resolve(group + ".json"), group);
            }
            List<String> empty = Run.runAll(root);
            check(empty.stream().anyMatch(item -> item.endsWith(": empty vector group")),
                    "empty group was not rejected");

            write(root.resolve("spec").resolve("vectors").resolve("unknown.json"), "unknown");
            List<String> unknown = Run.runAll(root);
            check(unknown.stream().anyMatch(item -> item.equals("unknown: unknown group")),
                    "unknown group was not rejected");
            System.out.println("conformance inventory self-test passed");
        } finally {
            delete(root);
        }
    }

    private static void write(Path path, String group) throws Exception {
        Files.writeString(path,
                "{\"specVersion\":\"0.2.0\",\"group\":\"" + group + "\",\"vectors\":[]}");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void delete(Path path) throws Exception {
        if (!Files.exists(path)) {
            return;
        }
        try (var stream = Files.walk(path)) {
            stream.sorted(java.util.Comparator.reverseOrder()).forEach(item -> {
                try {
                    Files.deleteIfExists(item);
                } catch (Exception ignored) {
                    // best effort cleanup
                }
            });
        }
    }
}
