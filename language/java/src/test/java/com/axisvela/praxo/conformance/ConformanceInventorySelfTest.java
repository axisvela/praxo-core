package com.axisvela.praxo.conformance;

import com.axisvela.praxo.Version;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;

public final class ConformanceInventorySelfTest {
    private static final Set<String> GROUPS = Set.of(
            "agent-loop", "checkpoint", "context", "event", "jsonschema",
            "memory", "middleware", "plugin", "policy", "stream", "toolcall");

    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("praxo-conformance-");
        try {
            Files.createDirectories(root.resolve("spec").resolve("vectors"));
            Files.writeString(root.resolve("spec").resolve("SPEC_VERSION"), Version.SPEC_VERSION);
            Files.writeString(root.resolve("spec").resolve("contract-versions.json"),
                    "{\"schema\":1,\"versions\":{\"" + Version.SPEC_VERSION + "\":{\"status\":\"active\",\"vectors\":\"vectors\"}}}");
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
            checkContractSelection();
            System.out.println("conformance inventory self-test passed");
        } finally {
            delete(root);
        }
    }

    private static void write(Path path, String group) throws Exception {
        Files.writeString(path,
                "{\"specVersion\":\"" + Version.SPEC_VERSION + "\",\"group\":\"" + group + "\",\"vectors\":[]}");
    }

    private static void checkContractSelection() throws Exception {
        Path root = Files.createTempDirectory("praxo-contract-");
        try {
            check(!Run.runAll(root).isEmpty(), "missing catalog accepted");
            Path spec = root.resolve("spec");
            Path vectors = spec.resolve("vectors");
            Path newVectors = spec.resolve("new-vectors");
            Files.createDirectories(vectors);
            Files.createDirectories(newVectors);
            for (Path file : ConformanceUtil.vectorFiles(ConformanceUtil.repoRoot(), "0.2.0")) {
                Files.copy(file, vectors.resolve(file.getFileName()));
            }
            for (Path file : ConformanceUtil.vectorFiles(ConformanceUtil.repoRoot())) {
                Files.copy(file, newVectors.resolve(file.getFileName()));
            }
            Files.writeString(spec.resolve("SPEC_VERSION"), Version.SPEC_VERSION);
            String api = ApiSnapshot.snapshot(root, Path.of("target", "classes"));
            check(api.contains("# SPEC_VERSION " + Version.SPEC_VERSION + "\n"), "API snapshot followed global version");
            Map<String, Object> versions = new java.util.LinkedHashMap<>();
            versions.put(Version.SPEC_VERSION, Map.of("status", "active", "vectors", "new-vectors"));
            versions.put("0.2.0", Map.of("status", "supported", "vectors", "vectors"));
            writeCatalog(spec, versions);
            check(Run.runAll(root, "0.2.0").isEmpty(), "old contract followed global active version");
            check(Run.runAll(root).isEmpty(), "active contract failed");
            Path fixture = newVectors.resolve("toolcall.json");
            Map<String, Object> original = com.axisvela.praxo.util.Json.object(Files.readString(fixture));
            for (String mutation : List.of("version", "empty", "duplicate")) {
                Map<String, Object> data = com.axisvela.praxo.util.Json.object(
                        com.axisvela.praxo.util.Json.stringify(original));
                switch (mutation) {
                    case "version" -> data.put("specVersion", "9.0.0");
                    case "empty" -> data.put("vectors", List.of());
                    case "duplicate" -> {
                        var items = new java.util.ArrayList<>(ConformanceUtil.array(data.get("vectors")));
                        items.add(items.get(0));
                        data.put("vectors", items);
                    }
                    default -> throw new AssertionError(mutation);
                }
                Files.writeString(fixture, com.axisvela.praxo.util.Json.stringify(data));
                check(!Run.runAll(root).isEmpty(), "accepted mutation: " + mutation);
            }
            for (Map<String, Object> entry : List.of(
                    Map.<String, Object>of("status", "proposed"),
                    Map.<String, Object>of("status", "supported", "vectors", ""),
                    Map.<String, Object>of("status", "supported", "vectors", ".."))) {
                versions.put("0.2.0", entry);
                writeCatalog(spec, versions);
                check(Run.runAll(root, "0.2.0").get(0).startsWith("contract:"), "invalid contract accepted");
            }
            versions.remove("0.2.0");
            writeCatalog(spec, versions);
            check(Run.runAll(root, "0.2.0").get(0).startsWith("contract:"), "unknown SDK version accepted");
            Files.writeString(spec.resolve("SPEC_VERSION"), "9.0.0");
            check(Run.runAll(root).get(0).startsWith("contract:"), "catalog mismatch accepted");
        } finally {
            delete(root);
        }
    }

    private static void writeCatalog(Path spec, Map<String, Object> versions) throws Exception {
        Files.writeString(spec.resolve("contract-versions.json"),
                com.axisvela.praxo.util.Json.stringify(Map.of("schema", 1, "versions", versions)));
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
