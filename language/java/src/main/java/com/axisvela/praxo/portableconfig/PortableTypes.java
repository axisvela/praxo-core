package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;

record PortableDiagnostic(String stage, String code, List<String> path, String message) {
    PortableDiagnostic {
        path = path == null ? List.of() : List.copyOf(path);
    }
}

record PortableModelHints(String baseUrl, String credentialEnv, Long timeoutMs) {
}

record PortableExtensionPlan(String id, String version, String digest, List<String> permissions) {
    PortableExtensionPlan {
        permissions = permissions == null ? List.of() : List.copyOf(permissions);
    }
}

interface PortableExtensionInstaller {
    PortableExtensionPlan plan(String id, Map<String, Object> config);

    void install(PortableExtensionPlan plan);

    void activate(PortableExtensionPlan plan);

    default void cleanup(PortableExtensionPlan plan) {
    }
}

interface PortableBindings {
    Model model(String adapter, String name);

    default Model modelWithHints(String adapter, String name, PortableModelHints hints) {
        return model(adapter, name);
    }

    Tool tool(String name, String binding);

    Hook policy(String binding);

    boolean supportsCapability(String id);

    boolean supportsExtension(String id);

    void extension(String id, Map<String, Object> config);

    default Map<String, PortableMCPServerBinding> mcpServers() {
        return Map.of();
    }
}

record PortableMCPServerBinding(String id, String binding, Set<String> capabilities) {
    PortableMCPServerBinding {
        capabilities = capabilities == null ? Set.of() : Set.copyOf(capabilities);
    }
}

final class PortableAssemblyReport {
    final List<String> extensions = new ArrayList<>();
    final List<String> skippedExtensions = new ArrayList<>();
    final List<String> mcpServers = new ArrayList<>();
    final List<String> skippedMcpServers = new ArrayList<>();
}

final class PortableConfigException extends RuntimeException {
    private final List<PortableDiagnostic> diagnostics;

    PortableConfigException(List<PortableDiagnostic> diagnostics) {
        super(diagnostics.stream()
                .map(PortableDiagnostic::code)
                .reduce((left, right) -> left + "; " + right)
                .orElse("invalid configuration"));
        this.diagnostics = List.copyOf(diagnostics);
    }

    List<PortableDiagnostic> diagnostics() {
        return diagnostics;
    }
}
