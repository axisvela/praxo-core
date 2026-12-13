package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

record PortableDiagnostic(String stage, String code, List<String> path, String message) {
    PortableDiagnostic {
        path = path == null ? List.of() : List.copyOf(path);
    }
}

record PortableModelHints(String baseUrl, String credentialEnv, Long timeoutMs) {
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
}

final class PortableAssemblyReport {
    final List<String> extensions = new ArrayList<>();
    final List<String> skippedExtensions = new ArrayList<>();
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
