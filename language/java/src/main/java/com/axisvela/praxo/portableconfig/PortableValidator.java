package com.axisvela.praxo.portableconfig;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

final class PortableValidator {
    static final String API_VERSION = "praxo.config/v1";
    static final long MAX_PORTABLE_INT = 2147483647L;
    private static final Pattern SEMVER = Pattern.compile("^[0-9]+\\.[0-9]+\\.[0-9]+$");
    private static final Pattern ENV_NAME = Pattern.compile("^[A-Za-z_][A-Za-z0-9_]*$");
    private static final Pattern REQUIREMENT = Pattern.compile("^[a-z0-9][a-z0-9.-]*$");
    private static final Pattern EXTENSION_ID =
            Pattern.compile("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$");
    private static final Pattern MCP_ID =
            Pattern.compile("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$");

    private PortableValidator() {
    }

    static List<PortableDiagnostic> validate(Map<String, Object> document, boolean allowNoPolicy) {
        List<PortableDiagnostic> out = new ArrayList<>();
        schema(document, out);
        semantics(document, allowNoPolicy, out);
        out.sort(Comparator
                .comparingInt((PortableDiagnostic item) -> stageOrder(item.stage()))
                .thenComparing(item -> String.join(".", item.path()))
                .thenComparing(PortableDiagnostic::code));
        return out;
    }

    static Map<String, Object> map(Object value) {
        if (value instanceof Map<?, ?> raw) {
            @SuppressWarnings("unchecked")
            Map<String, Object> map = (Map<String, Object>) raw;
            return map;
        }
        return null;
    }

    static List<Object> list(Object value) {
        if (value instanceof List<?> raw) {
            @SuppressWarnings("unchecked")
            List<Object> list = (List<Object>) raw;
            return list;
        }
        return null;
    }

    static String string(Object value) {
        return value instanceof String text ? text : null;
    }

    static Long integer(Object value) {
        return value instanceof Long number ? number : null;
    }

    static boolean nonEmpty(String value) {
        return value != null && !value.isEmpty();
    }

    private static int stageOrder(String stage) {
        return switch (stage) {
            case "parse" -> 0;
            case "schema" -> 1;
            case "semantics" -> 2;
            case "binding" -> 3;
            default -> 4;
        };
    }

    private static List<String> append(List<String> path, String item) {
        List<String> out = new ArrayList<>(path);
        out.add(item);
        return out;
    }

    private static void schema(Map<String, Object> document, List<PortableDiagnostic> out) {
        unknown(document, Set.of("apiVersion", "contractVersion", "agent", "extensions", "mcpServers"),
                List.of(), out);
        if (PortableJson.hasNull(document)) {
            add(out, List.of(), "null is not a supported value");
        }
        if (!API_VERSION.equals(string(document.get("apiVersion")))) {
            add(out, List.of("apiVersion"), "unsupported apiVersion");
        }
        String contract = string(document.get("contractVersion"));
        if (contract == null || !SEMVER.matcher(contract).matches()) {
            add(out, List.of("contractVersion"), "contractVersion must be a semantic version");
        }
        Map<String, Object> agent = map(document.get("agent"));
        if (agent == null) {
            add(out, List.of("agent"), "agent is required");
            return;
        }
        unknown(agent, Set.of("model", "governance", "tools", "limits", "requirements"), List.of("agent"), out);

        Map<String, Object> model = map(agent.get("model"));
        if (model == null) {
            add(out, List.of("agent", "model"), "model is required");
            model = Map.of();
        }
        unknown(model, Set.of("adapter", "model", "baseUrl", "credentials", "timeoutMs"),
                List.of("agent", "model"), out);
        if (!nonEmpty(string(model.get("adapter")))) {
            add(out, List.of("agent", "model", "adapter"), "adapter is required");
        }
        if (!nonEmpty(string(model.get("model")))) {
            add(out, List.of("agent", "model", "model"), "model is required");
        }
        if (model.containsKey("baseUrl")) {
            String base = string(model.get("baseUrl"));
            if (base == null || !(base.startsWith("http://") || base.startsWith("https://"))) {
                add(out, List.of("agent", "model", "baseUrl"), "baseUrl must be an HTTP(S) URL");
            }
        }
        if (model.containsKey("credentials")) {
            Map<String, Object> credentials = map(model.get("credentials"));
            if (credentials == null) {
                add(out, List.of("agent", "model", "credentials"), "credentials must be an object");
            } else {
                unknown(credentials, Set.of("apiKeyEnv"), List.of("agent", "model", "credentials"), out);
                String env = string(credentials.get("apiKeyEnv"));
                if (env == null || !ENV_NAME.matcher(env).matches()) {
                    add(out, List.of("agent", "model", "credentials", "apiKeyEnv"),
                            "apiKeyEnv must be an environment variable name");
                }
            }
        }
        if (model.containsKey("timeoutMs")) {
            Long timeout = integer(model.get("timeoutMs"));
            if (timeout == null || timeout < 1 || timeout > MAX_PORTABLE_INT) {
                add(out, List.of("agent", "model", "timeoutMs"), "timeoutMs is outside the portable range");
            }
        }

        Map<String, Object> governance = map(agent.get("governance"));
        if (governance == null) {
            add(out, List.of("agent", "governance"), "governance is required");
            governance = Map.of();
        }
        unknown(governance, Set.of("policy", "toolScope"), List.of("agent", "governance"), out);
        if (governance.containsKey("policy")) {
            Map<String, Object> policy = map(governance.get("policy"));
            if (policy == null) {
                add(out, List.of("agent", "governance", "policy"), "policy must be an object");
            } else {
                unknown(policy, Set.of("mode", "binding"), List.of("agent", "governance", "policy"), out);
                String mode = string(policy.get("mode"));
                if ("required".equals(mode)) {
                    if (!nonEmpty(string(policy.get("binding")))) {
                        add(out, List.of("agent", "governance", "policy", "binding"),
                                "required policy needs a binding");
                    }
                } else if ("none".equals(mode)) {
                    String binding = string(policy.get("binding"));
                    if (nonEmpty(binding)) {
                        add(out, List.of("agent", "governance", "policy", "binding"),
                                "no-policy mode must not set a binding");
                    }
                } else {
                    add(out, List.of("agent", "governance", "policy", "mode"),
                            "unsupported policy mode");
                }
            }
        }
        Map<String, Object> scope = map(governance.get("toolScope"));
        if (scope == null) {
            add(out, List.of("agent", "governance", "toolScope"), "toolScope is required");
            scope = Map.of();
        }
        unknown(scope, Set.of("mode", "names"), List.of("agent", "governance", "toolScope"), out);
        String scopeMode = string(scope.get("mode"));
        List<Object> names = list(scope.get("names"));
        if ("none".equals(scopeMode) || "all-registered".equals(scopeMode)) {
            if (names != null && !names.isEmpty()) {
                add(out, List.of("agent", "governance", "toolScope", "names"),
                        "names are not valid for this scope mode");
            }
        } else if ("named".equals(scopeMode)) {
            boolean valid = names != null
                    && !names.isEmpty()
                    && names.stream().allMatch(item -> nonEmpty(string(item)));
            if (!valid) {
                add(out, List.of("agent", "governance", "toolScope", "names"),
                        "named scope needs non-empty names");
            } else if (names.stream().map(PortableValidator::string).distinct().count() != names.size()) {
                add(out, List.of("agent", "governance", "toolScope", "names"),
                        "named scope names must be unique");
            }
        } else {
            add(out, List.of("agent", "governance", "toolScope", "mode"),
                    "unsupported tool scope mode");
        }

        if (agent.containsKey("tools")) {
            List<Object> tools = list(agent.get("tools"));
            if (tools == null) {
                add(out, List.of("agent", "tools"), "tools must be an array");
            } else {
                for (int index = 0; index < tools.size(); index++) {
                    String indexText = Integer.toString(index);
                    Map<String, Object> tool = map(tools.get(index));
                    if (tool == null) {
                        add(out, List.of("agent", "tools", indexText), "tool entry must be an object");
                        continue;
                    }
                    unknown(tool, Set.of("name", "binding"), List.of("agent", "tools", indexText), out);
                    if (!nonEmpty(string(tool.get("name")))) {
                        add(out, List.of("agent", "tools", indexText, "name"), "tool name is required");
                    }
                    if (!nonEmpty(string(tool.get("binding")))) {
                        add(out, List.of("agent", "tools", indexText, "binding"), "tool binding is required");
                    }
                }
            }
        }
        if (agent.containsKey("limits")) {
            Map<String, Object> limits = map(agent.get("limits"));
            if (limits == null) {
                add(out, List.of("agent", "limits"), "limits must be an object");
            } else {
                unknown(limits, Set.of("maxSteps"), List.of("agent", "limits"), out);
                if (limits.containsKey("maxSteps")) {
                    Long maxSteps = integer(limits.get("maxSteps"));
                    if (maxSteps == null || maxSteps < 1 || maxSteps > MAX_PORTABLE_INT) {
                        add(out, List.of("agent", "limits", "maxSteps"),
                                "maxSteps is outside the portable range");
                    }
                }
            }
        }
        if (agent.containsKey("requirements")) {
            List<Object> requirements = list(agent.get("requirements"));
            if (requirements == null) {
                add(out, List.of("agent", "requirements"), "requirements must be an array");
            } else {
                Set<String> seen = new HashSet<>();
                for (int index = 0; index < requirements.size(); index++) {
                    String indexText = Integer.toString(index);
                    String requirement = string(requirements.get(index));
                    if (requirement == null || !REQUIREMENT.matcher(requirement).matches()) {
                        add(out, List.of("agent", "requirements", indexText), "invalid capability identifier");
                        continue;
                    }
                    if (!seen.add(requirement)) {
                        add(out, List.of("agent", "requirements", indexText), "duplicate capability identifier");
                    }
                }
            }
        }
        if (document.containsKey("extensions")) {
            List<Object> extensions = list(document.get("extensions"));
            if (extensions == null) {
                add(out, List.of("extensions"), "extensions must be an array");
            } else {
                for (int index = 0; index < extensions.size(); index++) {
                    String indexText = Integer.toString(index);
                    Map<String, Object> extension = map(extensions.get(index));
                    if (extension == null) {
                        add(out, List.of("extensions", indexText), "extension entry must be an object");
                        continue;
                    }
                    unknown(extension, Set.of("id", "required", "config"),
                            List.of("extensions", indexText), out);
                    String id = string(extension.get("id"));
                    if (id == null || !EXTENSION_ID.matcher(id).matches()) {
                        add(out, List.of("extensions", indexText, "id"),
                                "extension id must be a versioned stable identifier");
                    }
                    if (extension.containsKey("required") && !(extension.get("required") instanceof Boolean)) {
                        add(out, List.of("extensions", indexText, "required"), "required must be a boolean");
                    }
                    if (extension.containsKey("config") && map(extension.get("config")) == null) {
                        add(out, List.of("extensions", indexText, "config"),
                                "extension config must be a JSON object");
                    }
                }
            }
        }
        if (document.containsKey("mcpServers")) {
            List<Object> servers = list(document.get("mcpServers"));
            if (servers == null) {
                add(out, List.of("mcpServers"), "mcpServers must be an array");
            } else {
                Set<String> allowedCapabilities = Set.of("tools.list", "tools.call", "tools.read");
                for (int index = 0; index < servers.size(); index++) {
                    String indexText = Integer.toString(index);
                    Map<String, Object> server = map(servers.get(index));
                    if (server == null) {
                        add(out, List.of("mcpServers", indexText), "MCP server entry must be an object");
                        continue;
                    }
                    unknown(server, Set.of("id", "transport", "required", "capabilities", "binding"),
                            List.of("mcpServers", indexText), out);
                    String id = string(server.get("id"));
                    if (id == null || !("0.4.0".equals(document.get("contractVersion")) ? MCP_ID : EXTENSION_ID).matcher(id).matches()) {
                        add(out, List.of("mcpServers", indexText, "id"),
                                "MCP server id must be a versioned stable identifier");
                    }
                    if (!"host-bound".equals(string(server.get("transport")))) {
                        add(out, List.of("mcpServers", indexText, "transport"),
                                "only host-bound MCP transport is supported");
                    }
                    if (server.containsKey("required") && !(server.get("required") instanceof Boolean)) {
                        add(out, List.of("mcpServers", indexText, "required"), "required must be a boolean");
                    }
                    if (!nonEmpty(string(server.get("binding")))) {
                        add(out, List.of("mcpServers", indexText, "binding"), "MCP server binding is required");
                    }
                    if (server.containsKey("capabilities")) {
                        List<Object> capabilities = list(server.get("capabilities"));
                        if (capabilities == null) {
                            add(out, List.of("mcpServers", indexText, "capabilities"),
                                    "capabilities must be an array");
                        } else {
                            Set<String> seenCaps = new HashSet<>();
                            for (int capIndex = 0; capIndex < capabilities.size(); capIndex++) {
                                String capText = Integer.toString(capIndex);
                                String capability = string(capabilities.get(capIndex));
                                if (capability == null || !allowedCapabilities.contains(capability)) {
                                    add(out, List.of("mcpServers", indexText, "capabilities", capText),
                                            "unsupported MCP capability");
                                } else if (!seenCaps.add(capability)) {
                                    add(out, List.of("mcpServers", indexText, "capabilities", capText),
                                            "duplicate MCP capability");
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private static void semantics(Map<String, Object> document, boolean allowNoPolicy, List<PortableDiagnostic> out) {
        Map<String, Object> agent = map(document.get("agent"));
        if (agent == null) {
            agent = Map.of();
        }
        Map<String, Object> governance = map(agent.get("governance"));
        if (governance == null) {
            governance = Map.of();
        }
        Map<String, Object> policy = map(governance.get("policy"));
        if (policy == null) {
            semanticsAdd(out, "CONFIG_POLICY_REQUIRED", List.of("agent", "governance", "policy"),
                    "policy must be explicitly configured or explicitly opted out");
        } else {
            if ("none".equals(string(policy.get("mode"))) && !allowNoPolicy) {
                semanticsAdd(out, "CONFIG_POLICY_NOT_PERMITTED",
                        List.of("agent", "governance", "policy", "mode"),
                        "no-policy mode requires a trusted host opt-in");
            }
            String binding = string(policy.get("binding"));
            if (nonEmpty(binding) && !bindingSafe(binding)) {
                semanticsAdd(out, "CONFIG_BINDING_INVALID",
                        List.of("agent", "governance", "policy", "binding"),
                        "binding must be a stable identifier, not a URL or path");
            }
        }

        Set<String> declared = new HashSet<>();
        Set<String> duplicates = new HashSet<>();
        List<Object> tools = list(agent.get("tools"));
        if (tools != null) {
            for (int index = 0; index < tools.size(); index++) {
                Map<String, Object> tool = map(tools.get(index));
                if (tool == null) {
                    continue;
                }
                String name = string(tool.get("name"));
                if (name != null && !declared.add(name)) {
                    duplicates.add(name);
                }
                String binding = string(tool.get("binding"));
                if (nonEmpty(binding) && !bindingSafe(binding)) {
                    semanticsAdd(out, "CONFIG_BINDING_INVALID",
                            List.of("agent", "tools", Integer.toString(index), "binding"),
                            "binding must be a stable identifier, not a URL or path");
                }
            }
        }
        duplicates.stream().sorted().forEach(name ->
                semanticsAdd(out, "CONFIG_DUPLICATE_TOOL", List.of("agent", "tools"), "duplicate tool name"));

        Map<String, Object> scope = map(governance.get("toolScope"));
        if (scope != null && "named".equals(string(scope.get("mode")))) {
            List<Object> names = list(scope.get("names"));
            if (names != null) {
                for (int index = 0; index < names.size(); index++) {
                    String name = string(names.get(index));
                    if (name != null && !declared.contains(name)) {
                        semanticsAdd(out, "CONFIG_SCOPE_UNKNOWN_TOOL",
                                List.of("agent", "governance", "toolScope", "names", Integer.toString(index)),
                                "named scope references an undeclared tool");
                    }
                }
            }
        }

        Set<String> declaredExtensions = new HashSet<>();
        boolean duplicateExtension = false;
        List<Object> extensions = list(document.get("extensions"));
        if (extensions != null) {
            for (Object item : extensions) {
                Map<String, Object> extension = map(item);
                String id = extension == null ? null : string(extension.get("id"));
                if (id != null && !declaredExtensions.add(id)) {
                    duplicateExtension = true;
                }
            }
        }
        if (duplicateExtension) {
            semanticsAdd(out, "CONFIG_DUPLICATE_EXTENSION", List.of("extensions"), "duplicate extension id");
        }

        Set<String> declaredServers = new HashSet<>();
        boolean duplicateServer = false;
        List<Object> servers = list(document.get("mcpServers"));
        if (servers != null) {
            for (int index = 0; index < servers.size(); index++) {
                Map<String, Object> server = map(servers.get(index));
                if (server == null) {
                    continue;
                }
                String id = string(server.get("id"));
                if (id != null && !declaredServers.add(id)) {
                    duplicateServer = true;
                }
                String binding = string(server.get("binding"));
                if (nonEmpty(binding) && !bindingSafe(binding)) {
                    semanticsAdd(out, "CONFIG_BINDING_INVALID",
                            List.of("mcpServers", Integer.toString(index), "binding"),
                            "binding must be a stable identifier, not a URL or path");
                }
            }
        }
        if (duplicateServer) {
            semanticsAdd(out, "CONFIG_DUPLICATE_MCP_SERVER", List.of("mcpServers"),
                    "duplicate MCP server id");
        }
    }

    private static boolean bindingSafe(String value) {
        return !value.isEmpty()
                && !value.startsWith(".")
                && !value.contains("://")
                && !value.contains("/")
                && !value.contains("\\")
                && !value.contains(" ")
                && !value.contains("\t")
                && !value.contains("\n");
    }

    private static void unknown(Map<String, Object> value, Set<String> allowed,
                                List<String> path, List<PortableDiagnostic> out) {
        for (String key : value.keySet()) {
            if (!allowed.contains(key)) {
                add(out, append(path, key), "unknown field");
            }
        }
    }

    private static void add(List<PortableDiagnostic> out, List<String> path, String message) {
        out.add(new PortableDiagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message));
    }

    private static void semanticsAdd(List<PortableDiagnostic> out, String code,
                                     List<String> path, String message) {
        out.add(new PortableDiagnostic("semantics", code, path, message));
    }
}
