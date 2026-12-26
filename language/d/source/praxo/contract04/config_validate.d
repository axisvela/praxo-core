module praxo.contract04.config_validate;

import std.string : indexOf, split;

import praxo.json : JSONType, JSONValue, get, hasKey;
import praxo.contract04.json_strict : parseStrictDocumentBytes,
    Contract04JsonException, emptyJsonObject;
import praxo.contract04.config_schema : Contract04Diagnostic,
    schemaDiagnostics, sortDiagnostics;
import praxo.contract04.meta : CONTRACT04_SPEC_VERSION, CONTRACT04_API_VERSION;

immutable string CONTRACT04_SUPPORTED_CONTRACT = "0.4.0";
immutable string CONTRACT04_LEGACY_CONTRACT = "0.3.0";

private Contract04Diagnostic diag(string stage, string code, string[] path, string message) {
    return Contract04Diagnostic(stage, code, path.dup, message);
}

private bool isSemverText(string text) {
    auto parts = text.split(".");
    if (parts.length != 3) return false;
    foreach (part; parts) {
        if (part.length == 0) return false;
        foreach (ch; part) if (ch < '0' || ch > '9') return false;
    }
    return true;
}

private JSONValue mappingOrEmpty(JSONValue value) {
    return value.type == JSONType.object ? value : emptyJsonObject();
}

private bool bindingSafe(string value) {
    if (value.length == 0 || value[0] == '.') return false;
    return indexOf(value, "://") < 0 && indexOf(value, "/") < 0 &&
        indexOf(value, "\\") < 0 && indexOf(value, " ") < 0 &&
        indexOf(value, "\t") < 0 && indexOf(value, "\n") < 0;
}

Contract04Diagnostic[] semanticDiagnostics(JSONValue document, bool hostAllowNoPolicy = false) {
    Contract04Diagnostic[] outDiags;
    void add(string code, string[] path, string message) {
        outDiags ~= diag("semantics", code, path, message);
    }

    auto versionVal = get(document, "contractVersion");
    if (versionVal.type == JSONType.string && isSemverText(versionVal.str) &&
            versionVal.str != CONTRACT04_SPEC_VERSION) {
        add("CONFIG_CONTRACT_UNSUPPORTED", ["contractVersion"],
            "execution contract must match the installed release");
    }

    auto agent = mappingOrEmpty(get(document, "agent"));
    auto governance = mappingOrEmpty(get(agent, "governance"));
    if (!hasKey(governance, "policy") || get(governance, "policy").type == JSONType.null_) {
        add("CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"],
            "policy must be explicitly configured or explicitly opted out");
    }
    auto policy = mappingOrEmpty(get(governance, "policy"));
    auto modeVal = get(policy, "mode");
    if (modeVal.type == JSONType.string && modeVal.str == "none" && !hostAllowNoPolicy) {
        add("CONFIG_POLICY_NOT_PERMITTED", ["agent", "governance", "policy", "mode"],
            "no-policy mode requires a trusted host opt-in");
    }
    auto policyBinding = get(policy, "binding");
    if (policyBinding.type == JSONType.string && !bindingSafe(policyBinding.str)) {
        add("CONFIG_BINDING_INVALID", ["agent", "governance", "policy", "binding"],
            "binding must be a stable identifier, not a URL or path");
    }

    string[] declaredTools;
    string[] duplicateTools;
    auto tools = get(agent, "tools");
    if (tools.type == JSONType.array) {
        foreach (index, item; tools.array) {
            auto entry = mappingOrEmpty(item);
            auto nameVal = get(entry, "name");
            if (nameVal.type == JSONType.string) {
                const name = nameVal.str;
                bool seen = false;
                foreach (s; declaredTools) if (s == name) seen = true;
                if (seen) {
                    bool alreadyDup = false;
                    foreach (s; duplicateTools) if (s == name) alreadyDup = true;
                    if (!alreadyDup) duplicateTools ~= name;
                } else {
                    declaredTools ~= name;
                }
            }
            auto binding = get(entry, "binding");
            if (binding.type == JSONType.string && !bindingSafe(binding.str)) {
                import std.conv : to;
                add("CONFIG_BINDING_INVALID",
                    ["agent", "tools", index.to!string, "binding"],
                    "binding must be a stable identifier, not a URL or path");
            }
        }
    }
    foreach (name; duplicateTools) {
        add("CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name");
    }

    auto scopeNode = mappingOrEmpty(get(governance, "toolScope"));
    auto scopeMode = get(scopeNode, "mode");
    if (scopeMode.type == JSONType.string && scopeMode.str == "named") {
        auto names = get(scopeNode, "names");
        if (names.type == JSONType.array) {
            import std.conv : to;
            foreach (index, nameVal; names.array) {
                if (nameVal.type == JSONType.string) {
                    bool found = false;
                    foreach (decl; declaredTools) if (decl == nameVal.str) found = true;
                    if (!found) {
                        add("CONFIG_SCOPE_UNKNOWN_TOOL",
                            ["agent", "governance", "toolScope", "names", index.to!string],
                            "named scope references undeclared tool");
                    }
                }
            }
        }
    }

    bool duplicateExtension = false;
    string[] declaredExtensions;
    auto extensions = get(document, "extensions");
    if (extensions.type == JSONType.array) {
        foreach (item; extensions.array) {
            auto id = get(mappingOrEmpty(item), "id");
            if (id.type == JSONType.string) {
                bool seen = false;
                foreach (s; declaredExtensions) if (s == id.str) seen = true;
                if (seen) duplicateExtension = true;
                else declaredExtensions ~= id.str;
            }
        }
    }
    if (duplicateExtension) {
        add("CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id");
    }

    bool duplicateServer = false;
    string[] declaredServers;
    auto servers = get(document, "mcpServers");
    if (servers.type == JSONType.array) {
        foreach (index, item; servers.array) {
            auto server = mappingOrEmpty(item);
            auto id = get(server, "id");
            if (id.type == JSONType.string) {
                bool seen = false;
                foreach (s; declaredServers) if (s == id.str) seen = true;
                if (seen) duplicateServer = true;
                else declaredServers ~= id.str;
            }
            auto binding = get(server, "binding");
            if (binding.type == JSONType.string && binding.str.length > 0 && !bindingSafe(binding.str)) {
                import std.conv : to;
                add("CONFIG_BINDING_INVALID", ["mcpServers", index.to!string, "binding"],
                    "binding must be a stable identifier, not a URL or path");
            }
        }
    }
    if (duplicateServer) {
        add("CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"], "duplicate MCP server id");
    }
    return outDiags;
}

struct Contract04ParseResult {
    bool hasDocument = false;
    JSONValue document;
    Contract04Diagnostic[] diagnostics;

    bool isValid() const {
        return hasDocument && diagnostics.length == 0;
    }
}

Contract04Diagnostic[] validateDocument(JSONValue document, bool hostAllowNoPolicy = false) {
    auto combined = schemaDiagnostics(document) ~ semanticDiagnostics(document, hostAllowNoPolicy);
    return sortDiagnostics(combined);
}

Contract04ParseResult parseContract04Bytes(const(ubyte)[] bytes, bool hostAllowNoPolicy = false) {
    JSONValue document;
    try {
        document = parseStrictDocumentBytes(bytes);
    } catch (Contract04JsonException error) {
        Contract04ParseResult failed;
        failed.diagnostics = [diag("parse", error.code, [], error.msg)];
        return failed;
    }
    Contract04ParseResult result;
    result.hasDocument = true;
    result.document = document;
    result.diagnostics = validateDocument(document, hostAllowNoPolicy);
    return result;
}

Contract04ParseResult parseContract04(string text, bool hostAllowNoPolicy = false) {
    return parseContract04Bytes(cast(const(ubyte)[]) text, hostAllowNoPolicy);
}

Contract04Diagnostic[] validateContract04Bytes(const(ubyte)[] bytes, bool hostAllowNoPolicy = false) {
    return parseContract04Bytes(bytes, hostAllowNoPolicy).diagnostics;
}

Contract04Diagnostic[] validateContract04(string text, bool hostAllowNoPolicy = false) {
    return parseContract04Bytes(cast(const(ubyte)[]) text, hostAllowNoPolicy).diagnostics;
}
