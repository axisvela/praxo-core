module praxo.contract04.config_schema;

import std.algorithm : sort;
import std.conv : to;
import std.string : split, startsWith;

import praxo.json : JSONType, JSONValue, get, hasKey;
import praxo.contract04.meta : CONTRACT04_API_VERSION;

enum long CONTRACT04_MAX_PORTABLE_INT = 2147483647L;

struct Contract04Diagnostic {
    string stage;
    string code;
    string[] path;
    string message;

    string pair() const {
        return stage ~ "/" ~ code;
    }

    string toString() const {
        string joined;
        foreach (i, part; path) {
            if (i > 0) joined ~= ".";
            joined ~= part;
        }
        return stage ~ "/" ~ code ~ " " ~ joined ~ ": " ~ message;
    }
}

private Contract04Diagnostic diag(string stage, string code, string[] path, string message) {
    return Contract04Diagnostic(stage, code, path.dup, message);
}

private int stageRank(string stage) {
    switch (stage) {
        case "parse": return 0;
        case "schema": return 1;
        case "semantics": return 2;
        case "binding": return 3;
        case "run": return 4;
        default: return 9;
    }
}

bool compareDiagnostics(Contract04Diagnostic left, Contract04Diagnostic right) {
    if (stageRank(left.stage) != stageRank(right.stage)) {
        return stageRank(left.stage) < stageRank(right.stage);
    }
    const minLen = left.path.length < right.path.length ? left.path.length : right.path.length;
    foreach (i; 0 .. minLen) {
        if (left.path[i] != right.path[i]) return left.path[i] < right.path[i];
    }
    if (left.path.length != right.path.length) return left.path.length < right.path.length;
    return left.code < right.code;
}

Contract04Diagnostic[] sortDiagnostics(Contract04Diagnostic[] items) {
    sort!compareDiagnostics(items);
    return items;
}

bool isPortableInt(JSONValue value, long minValue = 0) {
    if (value.type == JSONType.integer) {
        return value.integer >= minValue && value.integer <= CONTRACT04_MAX_PORTABLE_INT;
    }
    if (value.type == JSONType.uinteger) {
        return minValue <= 0 && value.uinteger <= cast(ulong) CONTRACT04_MAX_PORTABLE_INT;
    }
    return false;
}

private bool nonEmptyString(JSONValue value) {
    return value.type == JSONType.string && value.str.length > 0;
}

private bool isDigits(string text) {
    if (text.length == 0) return false;
    foreach (ch; text) if (ch < '0' || ch > '9') return false;
    return true;
}

private bool isSemverText(string text) {
    auto parts = text.split(".");
    return parts.length == 3 && isDigits(parts[0]) && isDigits(parts[1]) && isDigits(parts[2]);
}

private bool lowerAlnumDash(string text, bool firstMustBeLetter, bool firstMustBeLower) {
    if (text.length == 0) return false;
    const c0 = text[0];
    if (firstMustBeLetter) {
        if (c0 < 'a' || c0 > 'z') return false;
    } else if (firstMustBeLower) {
        if (!((c0 >= 'a' && c0 <= 'z') || (c0 >= '0' && c0 <= '9'))) return false;
    }
    foreach (ch; text) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-')) return false;
    }
    return true;
}

private bool versionedId(string text, bool extensionId) {
    auto parts = text.split(".");
    if (extensionId) {
        if (parts.length < 3) return false;
    } else if (parts.length < 2) return false;
    const last = parts[$ - 1];
    if (last.length < 2 || last[0] != 'v' || !isDigits(last[1 .. $])) return false;
    if (!lowerAlnumDash(parts[0], true, false)) return false;
    foreach (part; parts[1 .. $ - 1]) {
        if (!lowerAlnumDash(part, false, true)) return false;
    }
    return true;
}

private bool envName(string text) {
    if (text.length == 0) return false;
    const c0 = text[0];
    if (!((c0 >= 'A' && c0 <= 'Z') || (c0 >= 'a' && c0 <= 'z') || c0 == '_')) return false;
    foreach (ch; text) {
        if (!((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
                (ch >= '0' && ch <= '9') || ch == '_')) return false;
    }
    return true;
}

private bool requirementId(string text) {
    if (text.length == 0) return false;
    const c0 = text[0];
    if (!((c0 >= 'a' && c0 <= 'z') || (c0 >= '0' && c0 <= '9'))) return false;
    foreach (ch; text) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '.' || ch == '-')) {
            return false;
        }
    }
    return true;
}

private bool validHttpBaseUrl(string value) {
    string rest;
    if (value.startsWith("http://")) rest = value[7 .. $];
    else if (value.startsWith("https://")) rest = value[8 .. $];
    else return false;
    foreach (ch; value) {
        if (ch <= 0x20 || ch == 0x7F) return false;
    }
    size_t end = rest.length;
    foreach (i, ch; rest) {
        if (ch == '/' || ch == '?' || ch == '#') {
            end = i;
            break;
        }
    }
    return end > 0;
}

private bool uniqueNonEmptyStrings(JSONValue values) {
    if (values.type != JSONType.array || values.array.length == 0) return false;
    string[] seen;
    foreach (item; values.array) {
        if (!nonEmptyString(item)) return false;
        foreach (s; seen) if (s == item.str) return false;
        seen ~= item.str;
    }
    return true;
}

private void checkKeys(JSONValue obj, string[] allowed, string[] required,
        string[] path, ref Contract04Diagnostic[] outDiags) {
    foreach (key; required) {
        if (!hasKey(obj, key)) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path ~ key, "required field is missing");
        }
    }
    foreach (key, _; obj.object) {
        bool ok = false;
        foreach (a; allowed) if (a == key) { ok = true; break; }
        if (!ok) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path ~ key, "unknown field");
        }
    }
}

private string[] child(string[] base, string seg) {
    return base ~ seg;
}

private string[] indexPath(string[] base, size_t index) {
    return base ~ index.to!string;
}

private void checkModel(JSONValue model, ref Contract04Diagnostic[] outDiags) {
    auto path = ["agent", "model"];
    if (model.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "model must be an object");
        return;
    }
    checkKeys(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"],
        ["adapter", "model"], path, outDiags);
    foreach (field; ["adapter", "model"]) {
        if (!nonEmptyString(get(model, field))) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, field),
                field ~ " must be a non-empty string");
        }
    }
    if (hasKey(model, "baseUrl")) {
        auto base = get(model, "baseUrl");
        if (base.type != JSONType.string || !validHttpBaseUrl(base.str)) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "baseUrl"),
                "baseUrl must be an HTTP(S) URI");
        }
    }
    if (hasKey(model, "credentials")) {
        auto credPath = child(path, "credentials");
        auto cred = get(model, "credentials");
        if (cred.type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", credPath, "credentials must be an object");
        } else {
            checkKeys(cred, ["apiKeyEnv"], ["apiKeyEnv"], credPath, outDiags);
            auto env = get(cred, "apiKeyEnv");
            if (env.type != JSONType.string || !envName(env.str)) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(credPath, "apiKeyEnv"),
                    "apiKeyEnv must be an environment variable name");
            }
        }
    }
    if (hasKey(model, "timeoutMs") && !isPortableInt(get(model, "timeoutMs"), 1)) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "timeoutMs"),
            "timeoutMs is outside the portable range");
    }
}

private void checkPolicy(JSONValue policy, string[] path, ref Contract04Diagnostic[] outDiags) {
    if (policy.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "policy must be an object");
        return;
    }
    checkKeys(policy, ["mode", "binding"], ["mode"], path, outDiags);
    auto modeVal = get(policy, "mode");
    bool isRequired = modeVal.type == JSONType.string && modeVal.str == "required";
    bool isNone = modeVal.type == JSONType.string && modeVal.str == "none";
    if (!isRequired && !isNone) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "mode"), "unsupported policy mode");
    }
    if (hasKey(policy, "binding") && !nonEmptyString(get(policy, "binding"))) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "binding"),
            "binding must be a non-empty string");
    }
    if (isRequired && !hasKey(policy, "binding")) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "binding"),
            "required policy needs a binding");
    } else if (!isRequired && hasKey(policy, "binding")) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "binding"),
            "binding is not permitted for this policy mode");
    }
}

private void checkToolScope(JSONValue scopeNode, string[] path, ref Contract04Diagnostic[] outDiags) {
    if (scopeNode.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "toolScope must be an object");
        return;
    }
    checkKeys(scopeNode, ["mode", "names"], ["mode"], path, outDiags);
    auto modeVal = get(scopeNode, "mode");
    string mode = modeVal.type == JSONType.string ? modeVal.str : "";
    bool knownMode = mode == "none" || mode == "named" || mode == "all-registered";
    if (!knownMode) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "mode"),
            "unsupported tool scope mode");
    }
    if (hasKey(scopeNode, "names") && !uniqueNonEmptyStrings(get(scopeNode, "names"))) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "names"),
            "names must be a non-empty unique string array");
    }
    if (mode == "named" && !hasKey(scopeNode, "names")) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "names"),
            "named scope requires names");
    } else if (mode != "named" && hasKey(scopeNode, "names")) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(path, "names"),
            "names are not permitted for this scope mode");
    }
}

private void checkTools(JSONValue tools, ref Contract04Diagnostic[] outDiags) {
    auto path = ["agent", "tools"];
    if (tools.type != JSONType.array) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "tools must be an array");
        return;
    }
    foreach (index, tool; tools.array) {
        auto entryPath = indexPath(path, index);
        if (tool.type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", entryPath, "tool entry must be an object");
            continue;
        }
        checkKeys(tool, ["name", "binding"], ["name", "binding"], entryPath, outDiags);
        foreach (field; ["name", "binding"]) {
            if (!nonEmptyString(get(tool, field))) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, field),
                    field ~ " must be a non-empty string");
            }
        }
    }
}

private void checkGovernance(JSONValue governance, ref Contract04Diagnostic[] outDiags) {
    auto path = ["agent", "governance"];
    if (governance.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "governance must be an object");
        return;
    }
    checkKeys(governance, ["policy", "toolScope"], ["toolScope"], path, outDiags);
    if (hasKey(governance, "policy")) checkPolicy(get(governance, "policy"), child(path, "policy"), outDiags);
    if (hasKey(governance, "toolScope")) checkToolScope(get(governance, "toolScope"), child(path, "toolScope"), outDiags);
}

private void checkAgent(JSONValue agent, ref Contract04Diagnostic[] outDiags) {
    auto path = ["agent"];
    if (agent.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "agent must be an object");
        return;
    }
    checkKeys(agent, ["model", "governance", "tools", "limits", "requirements"],
        ["model", "governance"], path, outDiags);
    if (hasKey(agent, "model")) checkModel(get(agent, "model"), outDiags);
    if (hasKey(agent, "governance")) checkGovernance(get(agent, "governance"), outDiags);
    if (hasKey(agent, "tools")) checkTools(get(agent, "tools"), outDiags);
    if (hasKey(agent, "limits")) {
        auto limits = get(agent, "limits");
        auto limitPath = child(path, "limits");
        if (limits.type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", limitPath, "limits must be an object");
        } else {
            checkKeys(limits, ["maxSteps"], [], limitPath, outDiags);
            if (hasKey(limits, "maxSteps") && !isPortableInt(get(limits, "maxSteps"), 1)) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(limitPath, "maxSteps"),
                    "maxSteps is outside the portable range");
            }
        }
    }
    if (hasKey(agent, "requirements")) {
        auto reqs = get(agent, "requirements");
        auto reqPath = child(path, "requirements");
        if (reqs.type != JSONType.array) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", reqPath, "requirements must be an array");
        } else {
            string[] seen;
            foreach (index, item; reqs.array) {
                bool duplicate = false;
                if (item.type == JSONType.string) {
                    foreach (s; seen) if (s == item.str) duplicate = true;
                    seen ~= item.str;
                }
                if (item.type != JSONType.string || !requirementId(item.str) || duplicate) {
                    outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", indexPath(reqPath, index),
                        "invalid capability identifier");
                }
            }
        }
    }
}

private void checkExtensions(JSONValue extensions, ref Contract04Diagnostic[] outDiags) {
    auto path = ["extensions"];
    if (extensions.type != JSONType.array) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "extensions must be an array");
        return;
    }
    foreach (index, item; extensions.array) {
        auto entryPath = indexPath(path, index);
        if (item.type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", entryPath, "extension entry must be an object");
            continue;
        }
        checkKeys(item, ["id", "required", "config"], ["id"], entryPath, outDiags);
        auto id = get(item, "id");
        if (id.type != JSONType.string || !versionedId(id.str, true)) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "id"),
                "extension id must be a versioned stable identifier");
        }
        if (hasKey(item, "required")) {
            auto req = get(item, "required");
            if (req.type != JSONType.true_ && req.type != JSONType.false_) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "required"),
                    "required must be a boolean");
            }
        }
        if (hasKey(item, "config") && get(item, "config").type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "config"),
                "extension config must be a JSON object");
        }
    }
}

private void checkMcpServers(JSONValue servers, ref Contract04Diagnostic[] outDiags) {
    auto path = ["mcpServers"];
    if (servers.type != JSONType.array) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", path, "mcpServers must be an array");
        return;
    }
    foreach (index, item; servers.array) {
        auto entryPath = indexPath(path, index);
        if (item.type != JSONType.object) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", entryPath, "MCP server entry must be an object");
            continue;
        }
        checkKeys(item, ["id", "transport", "required", "capabilities", "binding"],
            ["id", "transport", "binding"], entryPath, outDiags);
        auto id = get(item, "id");
        if (id.type != JSONType.string || !versionedId(id.str, false)) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "id"), "invalid MCP server id");
        }
        auto transport = get(item, "transport");
        if (transport.type != JSONType.string || transport.str != "host-bound") {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "transport"),
                "transport must be host-bound");
        }
        if (hasKey(item, "required")) {
            auto req = get(item, "required");
            if (req.type != JSONType.true_ && req.type != JSONType.false_) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "required"),
                    "required must be a boolean");
            }
        }
        if (!nonEmptyString(get(item, "binding"))) {
            outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "binding"),
                "binding must be a non-empty string");
        }
        if (hasKey(item, "capabilities")) {
            auto caps = get(item, "capabilities");
            bool valid = caps.type == JSONType.array;
            string[] seen;
            if (valid) {
                foreach (cap; caps.array) {
                    if (cap.type != JSONType.string ||
                            (cap.str != "tools.list" && cap.str != "tools.call" && cap.str != "tools.read")) {
                        valid = false;
                        break;
                    }
                    foreach (s; seen) if (s == cap.str) valid = false;
                    seen ~= cap.str;
                }
            }
            if (!valid) {
                outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", child(entryPath, "capabilities"),
                    "unsupported or duplicate MCP capability");
            }
        }
    }
}

Contract04Diagnostic[] schemaDiagnostics(JSONValue document) {
    Contract04Diagnostic[] outDiags;
    if (document.type != JSONType.object) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", [], "configuration must be an object");
        return outDiags;
    }
    checkKeys(document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"],
        ["apiVersion", "contractVersion", "agent"], [], outDiags);
    auto api = get(document, "apiVersion");
    if (api.type != JSONType.string || api.str != CONTRACT04_API_VERSION) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", ["apiVersion"], "unsupported apiVersion");
    }
    auto contract = get(document, "contractVersion");
    if (contract.type != JSONType.string || !isSemverText(contract.str)) {
        outDiags ~= diag("schema", "CONFIG_SCHEMA_INVALID", ["contractVersion"],
            "contractVersion must be a semantic version string");
    }
    if (hasKey(document, "agent")) checkAgent(get(document, "agent"), outDiags);
    if (hasKey(document, "extensions")) checkExtensions(get(document, "extensions"), outDiags);
    if (hasKey(document, "mcpServers")) checkMcpServers(get(document, "mcpServers"), outDiags);
    return outDiags;
}
