package com.axisvela.praxo.conformance;

import com.axisvela.praxo.util.Json;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

final class ContractSelection {
    private ContractSelection() {
    }

    static Path vectors(Path root, String version) throws IOException {
        Path spec = root.resolve("spec");
        Map<String, Object> catalog = Json.object(
                Files.readString(spec.resolve("contract-versions.json")));
        if (!(catalog.get("schema") instanceof Number schema) || schema.doubleValue() != 1) {
            throw new IllegalArgumentException("unsupported contract catalog schema");
        }
        Map<String, Object> versions = Json.asObject(catalog.get("versions"));
        String active = Files.readString(spec.resolve("SPEC_VERSION")).trim();
        int count = 0;
        for (var item : versions.entrySet()) {
            if ("active".equals(Json.asObject(item.getValue()).get("status"))) {
                count++;
                if (!item.getKey().equals(active)) {
                    throw new IllegalArgumentException("contract catalog does not match SPEC_VERSION");
                }
            }
        }
        if (count != 1) {
            throw new IllegalArgumentException("contract catalog requires one active version");
        }
        Map<String, Object> entry = Json.asObject(versions.get(version));
        if (!"active".equals(entry.get("status")) && !"supported".equals(entry.get("status"))) {
            throw new IllegalArgumentException("SDK contract is not active or supported");
        }
        if (!(entry.get("vectors") instanceof String directory) || directory.isEmpty()) {
            throw new IllegalArgumentException("missing contract vector directory");
        }
        Path vectors = spec.resolve(directory).toRealPath();
        if (!vectors.startsWith(spec.toRealPath()) || !Files.isDirectory(vectors)) {
            throw new IllegalArgumentException("invalid contract vector directory");
        }
        return vectors;
    }
}
