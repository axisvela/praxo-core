module praxo.experimental.portable_shared_validation;

import std.algorithm : canFind, startsWith, endsWith;
import std.array : split;
import std.json : JSONException;
import std.string : indexOf;

import praxo.json : JSONType, JSONValue, get, hasKey, parse;

enum SharedApiVersion = "praxo.config/v1";
enum SharedContractVersion = "0.3.0";
enum SharedDefaultMaxSteps = 8;
enum SharedMaxInputBytes = 1_048_576;
enum SharedMaxDepth = 64;

struct Diagnostic {
    string stage;
    string code;
    string path;

    this(string stage, string code, string path) {
        this.stage = stage;
        this.code = code;
        this.path = path;
    }
}

struct ParsedDocument {
    JSONValue root;
    Diagnostic[] diagnostics;
}

private Diagnostic diag(string stage, string code, string path) {
    return Diagnostic(stage, code, path);
}

private bool onlyKeys(JSONValue node, string[] allowed) {
    if (node.type != JSONType.object) return false;
    foreach (key, value; node.object) {
        if (!allowed.canFind(key)) return false;
    }
    return true;
}

string textAt(JSONValue node, string key) {
    if (node.type != JSONType.object || key !in node.object) return null;
    auto value = node.object[key];
    return value.type == JSONType.string ? value.str : null;
}

long intAt(JSONValue node, string key, long fallback = -1) {
    if (node.type != JSONType.object || key !in node.object) return fallback;
    auto value = node.object[key];
    if (value.type == JSONType.integer) return value.integer;
    if (value.type == JSONType.uinteger) return cast(long) value.uinteger;
    return fallback;
}

private bool hasAt(string text, string prefix, size_t index) {
    if (index + prefix.length > text.length) return false;
    return text[index .. index + prefix.length] == prefix;
}

private bool validUtf8(string text) {
    size_t index = 0;
    while (index < text.length) {
        const ubyte first = cast(ubyte) text[index];
        if (first < 0x80) {
            index++;
            continue;
        }
        int extra;
        uint code;
        if ((first & 0xE0) == 0xC0) {
            extra = 1;
            code = first & 0x1F;
        } else if ((first & 0xF0) == 0xE0) {
            extra = 2;
            code = first & 0x0F;
        } else if ((first & 0xF8) == 0xF0) {
            extra = 3;
            code = first & 0x07;
        } else {
            return false;
        }
        index++;
        foreach (step; 0 .. extra) {
            if (index >= text.length || (cast(ubyte) text[index] & 0xC0) != 0x80) {
                return false;
            }
            code = (code << 6) | (cast(ubyte) text[index] & 0x3F);
            index++;
        }
        if ((extra == 1 && code < 0x80) || (extra == 2 && code < 0x800) ||
                (extra == 3 && code < 0x10000) || code > 0x10FFFF ||
                (code >= 0xD800 && code <= 0xDFFF)) {
            return false;
        }
    }
    return true;
}

private long scanStringEnd(string text, size_t start) {
    size_t index = start + 1;
    while (index < text.length) {
        if (text[index] == '\\') {
            if (index + 1 >= text.length) return -1;
            index += 2;
        } else if (text[index] == '"') {
            return cast(long) index + 1;
        } else {
            index++;
        }
    }
    return -1;
}

private long jsonEnd(string text, size_t start) {
    size_t index = start;
    while (index < text.length && (text[index] == ' ' || text[index] == '\t'
            || text[index] == '\n' || text[index] == '\r')) {
        index++;
    }
    if (index >= text.length) return -1;
    if (text[index] == '"') return scanStringEnd(text, index);
    if (text[index] == '{' || text[index] == '[') {
        int depth = 0;
        while (index < text.length) {
            const char ch = text[index];
            if (ch == '"') {
                auto next = scanStringEnd(text, index);
                if (next < 0) return -1;
                index = cast(size_t) next;
                continue;
            }
            if (ch == '{' || ch == '[') depth++;
            if (ch == '}' || ch == ']') {
                depth--;
                if (depth == 0) return cast(long) index + 1;
            }
            index++;
        }
        return -1;
    }
    while (index < text.length && text[index] != ' ' && text[index] != '\t'
            && text[index] != '\n' && text[index] != '\r' && text[index] != ','
            && text[index] != ']' && text[index] != '}') {
        index++;
    }
    return cast(long) index;
}

private Diagnostic preScan(string text) {
    if (text.length > SharedMaxInputBytes) {
        return diag("parse", "CONFIG_INPUT_TOO_LARGE", "config");
    }
    if (!validUtf8(text)) {
        return diag("parse", "CONFIG_JSON_INVALID_UTF8", "config");
    }
    const long endIndex = jsonEnd(text, 0);
    if (endIndex >= 0) {
        size_t rest = cast(size_t) endIndex;
        while (rest < text.length && (text[rest] == ' ' || text[rest] == '\t'
                || text[rest] == '\n' || text[rest] == '\r')) {
            rest++;
        }
        if (rest < text.length) return diag("parse", "CONFIG_JSON_TRAILING", "config");
    }
    string[][] objects;
    int depth = 0;
    size_t index = 0;
    while (index < text.length) {
        const char ch = text[index];
        if (ch == '"') {
            const long next = scanStringEnd(text, index);
            if (next < 0) return diag("parse", "CONFIG_JSON_INVALID", "config");
            if (objects.length > 0) {
                size_t after = cast(size_t) next;
                while (after < text.length && (text[after] == ' ' || text[after] == '\t'
                        || text[after] == '\n' || text[after] == '\r')) {
                    after++;
                }
                if (after < text.length && text[after] == ':') {
                    const string key = text[index + 1 .. cast(size_t) next - 1];
                    foreach (existing; objects[$ - 1]) {
                        if (existing == key) {
                            return diag("parse", "CONFIG_JSON_DUPLICATE_KEY", "config");
                        }
                    }
                    objects[$ - 1] ~= key;
                }
            }
            index = cast(size_t) next;
            continue;
        }
        switch (ch) {
            case '{':
                depth++;
                objects ~= string[].init;
                if (depth > SharedMaxDepth) {
                    return diag("parse", "CONFIG_INPUT_TOO_DEEP", "config");
                }
                break;
            case '[':
                depth++;
                if (depth > SharedMaxDepth) {
                    return diag("parse", "CONFIG_INPUT_TOO_DEEP", "config");
                }
                break;
            case '}', ']':
                if (depth > 0) depth--;
                if (ch == '}' && objects.length > 0) objects.length--;
                break;
            case 'N', 'I':
                if (hasAt(text, "NaN", index) || hasAt(text, "Infinity", index)) {
                    return diag("parse", "CONFIG_JSON_INVALID", "config");
                }
                break;
            case '-':
                if (hasAt(text, "-Infinity", index)) {
                    return diag("parse", "CONFIG_JSON_INVALID", "config");
                }
                break;
            default:
                break;
        }
        index++;
    }
    return Diagnostic.init;
}

ParsedDocument parseText(string text) {
    auto pre = preScan(text);
    if (pre.code.length > 0) return ParsedDocument(JSONValue.init, [pre]);
    try {
        auto root = parse(text);
        if (root.type != JSONType.object) {
            return ParsedDocument(JSONValue.init,
                [diag("parse", "CONFIG_JSON_NOT_OBJECT", "config")]);
        }
        return ParsedDocument(root, []);
    } catch (JSONException) {
        return ParsedDocument(JSONValue.init,
            [diag("parse", "CONFIG_JSON_INVALID", "config")]);
    } catch (Exception) {
        return ParsedDocument(JSONValue.init,
            [diag("parse", "CONFIG_JSON_INVALID", "config")]);
    }
}

private bool isSemver(string text) {
    auto parts = text.split(".");
    if (parts.length != 3) return false;
    foreach (part; parts) {
        if (part.length == 0) return false;
        foreach (ch; part) {
            if (ch < '0' || ch > '9') return false;
        }
    }
    return true;
}

private bool validEnvName(string text) {
    if (text.length == 0) return false;
    if (!((text[0] >= 'A' && text[0] <= 'Z') || (text[0] >= 'a' && text[0] <= 'z')
            || text[0] == '_')) return false;
    foreach (ch; text) {
        if (!((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
                || (ch >= '0' && ch <= '9') || ch == '_')) return false;
    }
    return true;
}

private bool validRequirement(string text) {
    if (text.length == 0) return false;
    if (!((text[0] >= 'a' && text[0] <= 'z') || (text[0] >= '0' && text[0] <= '9'))) {
        return false;
    }
    foreach (ch; text) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '.' || ch == '-')) return false;
    }
    return true;
}

private bool isBindingText(string text) {
    if (text.length == 0) return false;
    if (text.indexOf("://") >= 0 || text.startsWith("/") || text.startsWith(".")) {
        return false;
    }
    return true;
}

private bool extensionId(string text) {
    auto parts = text.split(".");
    if (parts.length < 2) return false;
    const last = parts[$ - 1];
    if (last.length < 2 || last[0] != 'v') return false;
    foreach (ch; last[1 .. $]) {
        if (ch < '0' || ch > '9') return false;
    }
    foreach (index, part; parts[0 .. $ - 1]) {
        if (part.length == 0) return false;
        if (index == 0 && (part[0] < 'a' || part[0] > 'z')) return false;
        foreach (ch; part) {
            if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-')) {
                return false;
            }
        }
    }
    return true;
}

private void schemaInvalid(ref Diagnostic[] diagnostics, string path) {
    diagnostics ~= diag("schema", "CONFIG_SCHEMA_INVALID", path);
}

private void checkModel(JSONValue model, ref Diagnostic[] diagnostics) {
    if (!onlyKeys(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"])) {
        schemaInvalid(diagnostics, "agent.model");
        return;
    }
    const adapter = textAt(model, "adapter");
    const name = textAt(model, "model");
    if (adapter.length == 0 || name.length == 0) {
        schemaInvalid(diagnostics, "agent.model");
    }
    if (hasKey(model, "baseUrl")) {
        const url = textAt(model, "baseUrl");
        if (!url.startsWith("http://") && !url.startsWith("https://")) {
            schemaInvalid(diagnostics, "agent.model.baseUrl");
        }
    }
    if (hasKey(model, "credentials")) {
        auto credentials = get(model, "credentials");
        if (credentials.type != JSONType.object ||
                !onlyKeys(credentials, ["apiKeyEnv"])) {
            schemaInvalid(diagnostics, "agent.model.credentials");
        } else if (!validEnvName(textAt(credentials, "apiKeyEnv"))) {
            schemaInvalid(diagnostics, "agent.model.credentials.apiKeyEnv");
        }
    }
    if (hasKey(model, "timeoutMs")) {
        const timeout = intAt(model, "timeoutMs");
        if (timeout < 1 || timeout > 2_147_483_647L) {
            schemaInvalid(diagnostics, "agent.model.timeoutMs");
        }
    }
}

private void checkPolicy(JSONValue policy, ref Diagnostic[] diagnostics) {
    if (!onlyKeys(policy, ["mode", "binding"])) {
        schemaInvalid(diagnostics, "agent.governance.policy");
        return;
    }
    const mode = textAt(policy, "mode");
    if (mode != "required" && mode != "none") {
        schemaInvalid(diagnostics, "agent.governance.policy.mode");
    } else if (mode == "required" && textAt(policy, "binding").length == 0) {
        schemaInvalid(diagnostics, "agent.governance.policy.binding");
    } else if (mode == "none" && hasKey(policy, "binding")) {
        schemaInvalid(diagnostics, "agent.governance.policy.binding");
    }
}

private void checkToolScope(JSONValue scopeNode, ref Diagnostic[] diagnostics) {
    if (!onlyKeys(scopeNode, ["mode", "names"])) {
        schemaInvalid(diagnostics, "agent.governance.toolScope");
        return;
    }
    const mode = textAt(scopeNode, "mode");
    if (mode != "none" && mode != "named" && mode != "all-registered") {
        schemaInvalid(diagnostics, "agent.governance.toolScope.mode");
        return;
    }
    if (mode == "named") {
        if (!hasKey(scopeNode, "names") || get(scopeNode, "names").type != JSONType.array ||
                get(scopeNode, "names").array.length == 0) {
            schemaInvalid(diagnostics, "agent.governance.toolScope.names");
            return;
        }
        string[] names;
        foreach (name; get(scopeNode, "names").array) {
            if (name.type != JSONType.string || name.str.length == 0 ||
                    names.canFind(name.str)) {
                schemaInvalid(diagnostics, "agent.governance.toolScope.names");
                return;
            }
            names ~= name.str;
        }
    } else if (hasKey(scopeNode, "names")) {
        schemaInvalid(diagnostics, "agent.governance.toolScope.names");
    }
}

private void checkTools(JSONValue tools, ref Diagnostic[] diagnostics) {
    if (tools.type != JSONType.array) {
        schemaInvalid(diagnostics, "agent.tools");
        return;
    }
    foreach (tool; tools.array) {
        if (tool.type != JSONType.object ||
                !onlyKeys(tool, ["name", "binding"])) {
            schemaInvalid(diagnostics, "agent.tools");
            return;
        }
        if (textAt(tool, "name").length == 0 || textAt(tool, "binding").length == 0) {
            schemaInvalid(diagnostics, "agent.tools");
            return;
        }
    }
}

private void checkLimits(JSONValue limits, ref Diagnostic[] diagnostics) {
    if (!onlyKeys(limits, ["maxSteps"])) {
        schemaInvalid(diagnostics, "agent.limits");
        return;
    }
    if (hasKey(limits, "maxSteps")) {
        const steps = intAt(limits, "maxSteps");
        if (steps < 1 || steps > 2_147_483_647L) {
            schemaInvalid(diagnostics, "agent.limits.maxSteps");
        }
    }
}

private void checkExtensions(JSONValue extensions, ref Diagnostic[] diagnostics) {
    if (extensions.type != JSONType.array) {
        schemaInvalid(diagnostics, "extensions");
        return;
    }
    foreach (extension; extensions.array) {
        if (extension.type != JSONType.object ||
                !onlyKeys(extension, ["id", "required", "config"])) {
            schemaInvalid(diagnostics, "extensions");
            return;
        }
        if (!extensionId(textAt(extension, "id"))) {
            schemaInvalid(diagnostics, "extensions[].id");
            return;
        }
        if (hasKey(extension, "required") &&
                get(extension, "required").type != JSONType.true_ &&
                get(extension, "required").type != JSONType.false_) {
            schemaInvalid(diagnostics, "extensions[].required");
        }
        if (hasKey(extension, "config") &&
                get(extension, "config").type != JSONType.object) {
            schemaInvalid(diagnostics, "extensions[].config");
        }
    }
}

private void checkMcpServers(JSONValue servers, ref Diagnostic[] diagnostics) {
    if (servers.type != JSONType.array) {
        schemaInvalid(diagnostics, "mcpServers");
        return;
    }
    foreach (server; servers.array) {
        if (server.type != JSONType.object ||
                !onlyKeys(server, ["id", "transport", "required", "capabilities", "binding"])) {
            schemaInvalid(diagnostics, "mcpServers");
            return;
        }
        if (!extensionId(textAt(server, "id"))) {
            schemaInvalid(diagnostics, "mcpServers[].id");
            return;
        }
        if (textAt(server, "transport") != "host-bound") {
            schemaInvalid(diagnostics, "mcpServers[].transport");
        }
        if (hasKey(server, "required") &&
                get(server, "required").type != JSONType.true_ &&
                get(server, "required").type != JSONType.false_) {
            schemaInvalid(diagnostics, "mcpServers[].required");
        }
        if (textAt(server, "binding").length == 0) {
            schemaInvalid(diagnostics, "mcpServers[].binding");
        }
        if (hasKey(server, "capabilities")) {
            auto capabilities = get(server, "capabilities");
            if (capabilities.type != JSONType.array) {
                schemaInvalid(diagnostics, "mcpServers[].capabilities");
            } else {
                string[] seen;
                foreach (capability; capabilities.array) {
                    if (capability.type != JSONType.string ||
                            (capability.str != "tools.list" &&
                             capability.str != "tools.call" &&
                             capability.str != "tools.read") ||
                            seen.canFind(capability.str)) {
                        schemaInvalid(diagnostics, "mcpServers[].capabilities");
                    } else {
                        seen ~= capability.str;
                    }
                }
            }
        }
    }
}

private void schemaDocument(JSONValue root, ref Diagnostic[] diagnostics) {
    if (root.type != JSONType.object ||
            !onlyKeys(root, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"])) {
        schemaInvalid(diagnostics, "config");
        return;
    }
    if (textAt(root, "apiVersion") != SharedApiVersion) {
        schemaInvalid(diagnostics, "apiVersion");
    }
    if (!isSemver(textAt(root, "contractVersion"))) {
        schemaInvalid(diagnostics, "contractVersion");
    }
    if (!hasKey(root, "agent") || get(root, "agent").type != JSONType.object) {
        schemaInvalid(diagnostics, "agent");
        return;
    }
    auto agent = get(root, "agent");
    if (!onlyKeys(agent, ["model", "governance", "tools", "limits", "requirements"])) {
        schemaInvalid(diagnostics, "agent");
        return;
    }
    if (!hasKey(agent, "model") || get(agent, "model").type != JSONType.object) {
        schemaInvalid(diagnostics, "agent.model");
    } else {
        checkModel(get(agent, "model"), diagnostics);
    }
    if (!hasKey(agent, "governance") ||
            get(agent, "governance").type != JSONType.object) {
        schemaInvalid(diagnostics, "agent.governance");
    } else {
        auto governance = get(agent, "governance");
        if (!onlyKeys(governance, ["policy", "toolScope"])) {
            schemaInvalid(diagnostics, "agent.governance");
        } else {
            if (hasKey(governance, "policy")) {
                if (get(governance, "policy").type != JSONType.object) {
                    schemaInvalid(diagnostics, "agent.governance.policy");
                } else {
                    checkPolicy(get(governance, "policy"), diagnostics);
                }
            }
            if (!hasKey(governance, "toolScope") ||
                    get(governance, "toolScope").type != JSONType.object) {
                schemaInvalid(diagnostics, "agent.governance.toolScope");
            } else {
                checkToolScope(get(governance, "toolScope"), diagnostics);
            }
        }
    }
    if (hasKey(agent, "tools")) checkTools(get(agent, "tools"), diagnostics);
    if (hasKey(agent, "limits")) {
        if (get(agent, "limits").type != JSONType.object) {
            schemaInvalid(diagnostics, "agent.limits");
        } else {
            checkLimits(get(agent, "limits"), diagnostics);
        }
    }
    if (hasKey(agent, "requirements")) {
        auto requirements = get(agent, "requirements");
        if (requirements.type != JSONType.array) {
            schemaInvalid(diagnostics, "agent.requirements");
        } else {
            string[] seen;
            foreach (requirement; requirements.array) {
                if (requirement.type != JSONType.string ||
                        !validRequirement(requirement.str) ||
                        seen.canFind(requirement.str)) {
                    schemaInvalid(diagnostics, "agent.requirements");
                } else {
                    seen ~= requirement.str;
                }
            }
        }
    }
    if (hasKey(root, "extensions")) checkExtensions(get(root, "extensions"), diagnostics);
    if (hasKey(root, "mcpServers")) checkMcpServers(get(root, "mcpServers"), diagnostics);
}

private void semanticsDocument(JSONValue root, bool hostAllowNoPolicy,
                               ref Diagnostic[] diagnostics) {
    if (root.type != JSONType.object || !hasKey(root, "agent") ||
            get(root, "agent").type != JSONType.object) return;
    auto agent = get(root, "agent");
    if (!hasKey(agent, "governance") ||
            get(agent, "governance").type != JSONType.object) return;
    auto governance = get(agent, "governance");
    if (!hasKey(governance, "policy")) {
        diagnostics ~= diag("semantics", "CONFIG_POLICY_REQUIRED", "agent.governance.policy");
    } else if (textAt(get(governance, "policy"), "mode") == "none" && !hostAllowNoPolicy) {
        diagnostics ~= diag("semantics", "CONFIG_POLICY_NOT_PERMITTED",
            "agent.governance.policy");
    }
    string[] names;
    if (hasKey(agent, "tools") && get(agent, "tools").type == JSONType.array) {
        foreach (tool; get(agent, "tools").array) {
            const name = textAt(tool, "name");
            if (names.canFind(name)) {
                diagnostics ~= diag("semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools");
            }
            names ~= name;
        }
    }
    if (hasKey(governance, "toolScope") &&
            textAt(get(governance, "toolScope"), "mode") == "named") {
        foreach (name; get(get(governance, "toolScope"), "names").array) {
            if (!names.canFind(name.str)) {
                diagnostics ~= diag("semantics", "CONFIG_SCOPE_UNKNOWN_TOOL",
                    "agent.governance.toolScope.names");
            }
        }
    }
    string[] bindings;
    if (hasKey(governance, "policy")) bindings ~= textAt(get(governance, "policy"), "binding");
    if (hasKey(agent, "tools") && get(agent, "tools").type == JSONType.array) {
        foreach (tool; get(agent, "tools").array) bindings ~= textAt(tool, "binding");
    }
    foreach (binding; bindings) {
        if (binding.length > 0 && !isBindingText(binding)) {
            diagnostics ~= diag("semantics", "CONFIG_BINDING_INVALID", "binding");
        }
    }
    if (hasKey(root, "extensions") && get(root, "extensions").type == JSONType.array) {
        string[] identifiers;
        foreach (extension; get(root, "extensions").array) {
            const identifier = textAt(extension, "id");
            if (identifiers.canFind(identifier)) {
                diagnostics ~= diag("semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions");
            }
            identifiers ~= identifier;
        }
    }
    if (hasKey(root, "mcpServers") && get(root, "mcpServers").type == JSONType.array) {
        string[] identifiers;
        bool duplicate;
        foreach (server; get(root, "mcpServers").array) {
            const identifier = textAt(server, "id");
            if (identifiers.canFind(identifier)) {
                duplicate = true;
            } else {
                identifiers ~= identifier;
            }
            const binding = textAt(server, "binding");
            if (binding.length > 0 && !isBindingText(binding)) {
                diagnostics ~= diag("semantics", "CONFIG_BINDING_INVALID", "mcpServers");
            }
        }
        if (duplicate) {
            diagnostics ~= diag("semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers");
        }
    }
}

Diagnostic[] validateDocument(JSONValue root, bool hostAllowNoPolicy = false) {
    Diagnostic[] diagnostics;
    schemaDocument(root, diagnostics);
    if (diagnostics.length == 0) semanticsDocument(root, hostAllowNoPolicy, diagnostics);
    return diagnostics;
}

Diagnostic[] validateText(string text, bool hostAllowNoPolicy = false) {
    auto parsed = parseText(text);
    if (parsed.diagnostics.length > 0) return parsed.diagnostics;
    return validateDocument(parsed.root, hostAllowNoPolicy);
}
