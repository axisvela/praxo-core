module praxo.experimental.portable_config;

import std.json : JSONException;
import std.string : indexOf;

import praxo.json : JSONType, JSONValue, get, hasKey, parse;

enum PortableStatus {
    ok,
    invalidJson,
    invalidSchema,
    invalidSemantics,
}

struct PortableReport {
    string code;
    string path;
}

struct PortableConfig {
    JSONValue root;
    string localId;
    string appName;
    string appDescription;
    string modelId;
    string logLevel;
    string profileMode;
    string profileEffort;
}

struct LoadResult {
    PortableStatus status;
    PortableConfig config;
    PortableReport report;
}

struct Scanner {
    string text;
    size_t pos;
    string[][] objects;
}

private bool isDigit(char ch) {
    return ch >= '0' && ch <= '9';
}

private bool isAlnum(char ch) {
    return isDigit(ch) || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');
}

private void skipWhitespace(ref Scanner scanner) {
    while (scanner.pos < scanner.text.length) {
        const char ch = scanner.text[scanner.pos];
        if (ch != ' ' && ch != '\t' && ch != '\n' && ch != '\r') {
            break;
        }
        scanner.pos++;
    }
}

private bool scanString(ref Scanner scanner, out string output) {
    if (scanner.pos >= scanner.text.length || scanner.text[scanner.pos] != '"') {
        return false;
    }
    scanner.pos++;
    output = "";
    while (scanner.pos < scanner.text.length) {
        const char ch = scanner.text[scanner.pos];
        scanner.pos++;
        if (ch == '"') {
            return true;
        }
        if (ch != '\\') {
            output ~= ch;
            continue;
        }
        if (scanner.pos >= scanner.text.length) {
            return false;
        }
        const char escape = scanner.text[scanner.pos];
        scanner.pos++;
        if (escape == 'u') {
            if (scanner.pos + 4 > scanner.text.length) {
                return false;
            }
            foreach (index; 0 .. 4) {
                const char digit = scanner.text[scanner.pos + index];
                const bool hex = (digit >= '0' && digit <= '9')
                    || (digit >= 'a' && digit <= 'f')
                    || (digit >= 'A' && digit <= 'F');
                if (!hex) {
                    return false;
                }
            }
            output ~= scanner.text[scanner.pos .. scanner.pos + 4];
            scanner.pos += 4;
        } else if (escape == '"' || escape == '\\' || escape == '/'
                || escape == 'b' || escape == 'f' || escape == 'n'
                || escape == 'r' || escape == 't') {
            output ~= escape;
        } else {
            return false;
        }
    }
    return false;
}

private bool scanValue(ref Scanner scanner);

private bool scanObject(ref Scanner scanner) {
    scanner.pos++;
    scanner.objects ~= string[].init;
    skipWhitespace(scanner);
    if (scanner.pos < scanner.text.length && scanner.text[scanner.pos] == '}') {
        scanner.pos++;
        scanner.objects.length--;
        return true;
    }
    while (true) {
        skipWhitespace(scanner);
        string key;
        if (!scanString(scanner, key)) {
            return false;
        }
        foreach (existing; scanner.objects[$ - 1]) {
            if (existing == key) {
                return false;
            }
        }
        scanner.objects[$ - 1] ~= key;
        skipWhitespace(scanner);
        if (scanner.pos >= scanner.text.length || scanner.text[scanner.pos] != ':') {
            return false;
        }
        scanner.pos++;
        if (!scanValue(scanner)) {
            return false;
        }
        skipWhitespace(scanner);
        if (scanner.pos >= scanner.text.length) {
            return false;
        }
        if (scanner.text[scanner.pos] == ',') {
            scanner.pos++;
            continue;
        }
        if (scanner.text[scanner.pos] == '}') {
            scanner.pos++;
            scanner.objects.length--;
            return true;
        }
        return false;
    }
}

private bool scanArray(ref Scanner scanner) {
    scanner.pos++;
    skipWhitespace(scanner);
    if (scanner.pos < scanner.text.length && scanner.text[scanner.pos] == ']') {
        scanner.pos++;
        return true;
    }
    while (true) {
        if (!scanValue(scanner)) {
            return false;
        }
        skipWhitespace(scanner);
        if (scanner.pos >= scanner.text.length) {
            return false;
        }
        if (scanner.text[scanner.pos] == ',') {
            scanner.pos++;
            continue;
        }
        if (scanner.text[scanner.pos] == ']') {
            scanner.pos++;
            return true;
        }
        return false;
    }
}

private bool scanValue(ref Scanner scanner) {
    skipWhitespace(scanner);
    if (scanner.pos >= scanner.text.length) {
        return false;
    }
    const char ch = scanner.text[scanner.pos];
    if (ch == '"') {
        string ignored;
        return scanString(scanner, ignored);
    }
    if (ch == '{') {
        return scanObject(scanner);
    }
    if (ch == '[') {
        return scanArray(scanner);
    }
    if (ch == 't') {
        if (scanner.pos + 4 > scanner.text.length
                || scanner.text[scanner.pos .. scanner.pos + 4] != "true") {
            return false;
        }
        scanner.pos += 4;
        return true;
    }
    if (ch == 'f') {
        if (scanner.pos + 5 > scanner.text.length
                || scanner.text[scanner.pos .. scanner.pos + 5] != "false") {
            return false;
        }
        scanner.pos += 5;
        return true;
    }
    if (ch == 'n') {
        if (scanner.pos + 4 > scanner.text.length
                || scanner.text[scanner.pos .. scanner.pos + 4] != "null") {
            return false;
        }
        scanner.pos += 4;
        return true;
    }
    const size_t start = scanner.pos;
    if (ch == '-') {
        scanner.pos++;
    }
    while (scanner.pos < scanner.text.length && isDigit(scanner.text[scanner.pos])) {
        scanner.pos++;
    }
    if (scanner.pos < scanner.text.length && scanner.text[scanner.pos] == '.') {
        scanner.pos++;
        while (scanner.pos < scanner.text.length && isDigit(scanner.text[scanner.pos])) {
            scanner.pos++;
        }
    }
    if (scanner.pos < scanner.text.length
            && (scanner.text[scanner.pos] == 'e' || scanner.text[scanner.pos] == 'E')) {
        scanner.pos++;
        if (scanner.pos < scanner.text.length
                && (scanner.text[scanner.pos] == '+' || scanner.text[scanner.pos] == '-')) {
            scanner.pos++;
        }
        while (scanner.pos < scanner.text.length && isDigit(scanner.text[scanner.pos])) {
            scanner.pos++;
        }
    }
    return scanner.pos > start;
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
        if (extra == 1 && code < 0x80) {
            return false;
        }
        if (extra == 2 && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF))) {
            return false;
        }
        if (extra == 3 && (code < 0x10000 || code > 0x10FFFF)) {
            return false;
        }
    }
    return true;
}

private bool onlyKeys(JSONValue object, string[] allowed) {
    foreach (key, _; object.object) {
        bool found;
        foreach (candidate; allowed) {
            if (key == candidate) {
                found = true;
                break;
            }
        }
        if (!found) {
            return false;
        }
    }
    return true;
}

private string textAt(JSONValue object, string key) {
    const value = get(object, key);
    return value.type == JSONType.string ? value.str : "";
}

private bool tokenText(string text) {
    if (text.length == 0) {
        return false;
    }
    const char first = text[0];
    const char last = text[$ - 1];
    return !(first == ' ' || first == '\t' || first == '\n' || first == '\r')
        && !(last == ' ' || last == '\t' || last == '\n' || last == '\r');
}

private bool identSegment(string text, size_t start, size_t length) {
    if (length == 0) {
        return false;
    }
    foreach (index; 0 .. length) {
        const char ch = text[start + index];
        if (!isAlnum(ch) && ch != '_') {
            return false;
        }
    }
    return true;
}

private bool idText(string text) {
    if (text.length < 3) {
        return false;
    }
    ptrdiff_t versionIndex = -1;
    foreach (index; 0 .. text.length - 2) {
        if (text[index] == '.' && text[index + 1] == 'v' && isDigit(text[index + 2])) {
            versionIndex = cast(ptrdiff_t) index;
        }
    }
    if (versionIndex <= 0) {
        return false;
    }
    const ptrdiff_t dot = text.indexOf('.');
    if (dot < 0 || dot >= versionIndex) {
        return false;
    }
    foreach (index; cast(size_t) versionIndex + 2 .. text.length) {
        if (!isDigit(text[index])) {
            return false;
        }
    }
    size_t start = 0;
    foreach (index; 0 .. cast(size_t) versionIndex + 1) {
        if (index == cast(size_t) versionIndex || text[index] == '.') {
            if (!identSegment(text, start, index - start)) {
                return false;
            }
            start = index + 1;
        }
    }
    return true;
}

private bool modelText(string text) {
    if (text.length == 0 || !isAlnum(text[0])) {
        return false;
    }
    foreach (index; 1 .. text.length) {
        const char ch = text[index];
        if (!isAlnum(ch) && ch != '.' && ch != '_' && ch != ':' && ch != '/' && ch != '-') {
            return false;
        }
    }
    return true;
}

private bool toolText(string text) {
    if (text.length == 0) {
        return false;
    }
    foreach (ch; text) {
        if (!isAlnum(ch) && ch != '_' && ch != '.' && ch != ':' && ch != '-') {
            return false;
        }
    }
    return true;
}

private bool enumText(string text, string[] values) {
    foreach (value; values) {
        if (text == value) {
            return true;
        }
    }
    return false;
}

private bool schemaFail(ref PortableReport report, string path) {
    report.code = "INVALID_SCHEMA";
    report.path = path;
    return false;
}

private bool schemaApp(JSONValue root, ref PortableReport report) {
    const app = get(root, "app");
    if (app.type != JSONType.object || !onlyKeys(app, ["name", "description"])) {
        return schemaFail(report, "app");
    }
    if (!tokenText(textAt(app, "name"))) {
        return schemaFail(report, "app.name");
    }
    if (hasKey(app, "description") && get(app, "description").type != JSONType.string) {
        return schemaFail(report, "app.description");
    }
    return true;
}

private bool schemaModel(JSONValue root, ref PortableReport report) {
    const model = get(root, "model");
    if (model.type != JSONType.object || !onlyKeys(model, ["id", "params"])) {
        return schemaFail(report, "model");
    }
    if (!modelText(textAt(model, "id"))) {
        return schemaFail(report, "model.id");
    }
    if (hasKey(model, "params")) {
        const params = get(model, "params");
        if (params.type != JSONType.object) {
            return schemaFail(report, "model.params");
        }
        foreach (key, value; params.object) {
            if (value.type == JSONType.object || value.type == JSONType.array
                    || value.type == JSONType.null_) {
                return schemaFail(report, "model.params");
            }
        }
    }
    return true;
}

private bool schemaTools(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "tools")) {
        return true;
    }
    const tools = get(root, "tools");
    if (tools.type != JSONType.array) {
        return schemaFail(report, "tools");
    }
    foreach (tool; tools.array) {
        if (tool.type != JSONType.object
                || !onlyKeys(tool, ["name", "description", "inputSchema", "approval"])) {
            return schemaFail(report, "tools");
        }
        if (!toolText(textAt(tool, "name"))) {
            return schemaFail(report, "tools[].name");
        }
        if (hasKey(tool, "description") && get(tool, "description").type != JSONType.string) {
            return schemaFail(report, "tools[].description");
        }
        if (hasKey(tool, "inputSchema")) {
            const schema = get(tool, "inputSchema");
            if (schema.type != JSONType.object && schema.type != JSONType.array
                    && schema.type != JSONType.true_ && schema.type != JSONType.false_) {
                return schemaFail(report, "tools[].inputSchema");
            }
        }
        if (hasKey(tool, "approval") && get(tool, "approval").type != JSONType.object) {
            return schemaFail(report, "tools[].approval");
        }
    }
    return true;
}

private bool schemaMcp(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "mcp_servers")) {
        return true;
    }
    const servers = get(root, "mcp_servers");
    if (servers.type != JSONType.object) {
        return schemaFail(report, "mcp_servers");
    }
    foreach (key, entry; servers.object) {
        if (entry.type != JSONType.object || !onlyKeys(entry, ["ref", "transport"])) {
            return schemaFail(report, "mcp_servers");
        }
        if (!tokenText(textAt(entry, "ref"))) {
            return schemaFail(report, "mcp_servers[].ref");
        }
        if (hasKey(entry, "transport")) {
            const transport = get(entry, "transport");
            if (transport.type != JSONType.string
                    || !enumText(transport.str, ["stdio", "http", "sse"])) {
                return schemaFail(report, "mcp_servers[].transport");
            }
        }
    }
    return true;
}

private bool schemaPolicy(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "policy")) {
        return true;
    }
    const policy = get(root, "policy");
    if (policy.type != JSONType.object || !onlyKeys(policy, ["file"])) {
        return schemaFail(report, "policy");
    }
    if (hasKey(policy, "file") && get(policy, "file").type != JSONType.string) {
        return schemaFail(report, "policy.file");
    }
    return true;
}

private bool schemaObservability(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "observability")) {
        return true;
    }
    const observability = get(root, "observability");
    if (observability.type != JSONType.object || !onlyKeys(observability, ["log_level"])) {
        return schemaFail(report, "observability");
    }
    if (hasKey(observability, "log_level")) {
        const level = get(observability, "log_level");
        if (level.type != JSONType.string
                || !enumText(level.str, ["debug", "info", "warn", "error"])) {
            return schemaFail(report, "observability.log_level");
        }
    }
    return true;
}

private bool schemaProfile(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "profile")) {
        return true;
    }
    const profile = get(root, "profile");
    if (profile.type != JSONType.object || !onlyKeys(profile, ["mode", "effort"])) {
        return schemaFail(report, "profile");
    }
    if (hasKey(profile, "mode")) {
        const mode = get(profile, "mode");
        if (mode.type != JSONType.string
                || !enumText(mode.str, ["neutral", "react", "reflexion"])) {
            return schemaFail(report, "profile.mode");
        }
    }
    if (hasKey(profile, "effort")) {
        const effort = get(profile, "effort");
        if (effort.type != JSONType.string
                || !enumText(effort.str, ["low", "medium", "high"])) {
            return schemaFail(report, "profile.effort");
        }
    }
    return true;
}

private bool schemaExtensions(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "extensions")) {
        return true;
    }
    const extensions = get(root, "extensions");
    if (extensions.type != JSONType.array) {
        return schemaFail(report, "extensions");
    }
    foreach (extension; extensions.array) {
        if (extension.type != JSONType.object
                || !onlyKeys(extension, ["id", "required", "config"])) {
            return schemaFail(report, "extensions");
        }
        if (!idText(textAt(extension, "id"))) {
            return schemaFail(report, "extensions[].id");
        }
        if (hasKey(extension, "required")) {
            const required = get(extension, "required");
            if (required.type != JSONType.true_ && required.type != JSONType.false_) {
                return schemaFail(report, "extensions[].required");
            }
        }
    }
    return true;
}

private bool schemaRoot(JSONValue root, ref PortableReport report) {
    if (root.type != JSONType.object
            || !onlyKeys(root, ["localId", "core_config_version", "app", "model",
                    "tools", "policy", "mcp_servers", "observability",
                    "extensions", "profile"])) {
        return schemaFail(report, "config");
    }
    if (!tokenText(textAt(root, "localId"))) {
        return schemaFail(report, "localId");
    }
    if (textAt(root, "core_config_version") != "1.0") {
        return schemaFail(report, "core_config_version");
    }
    return schemaApp(root, report) && schemaModel(root, report)
        && schemaTools(root, report) && schemaMcp(root, report)
        && schemaPolicy(root, report) && schemaObservability(root, report)
        && schemaProfile(root, report) && schemaExtensions(root, report);
}

private bool semanticsTools(JSONValue root, ref PortableReport report) {
    if (!hasKey(root, "tools")) {
        return true;
    }
    const tools = get(root, "tools");
    foreach (index, tool; tools.array) {
        foreach (prior; 0 .. index) {
            if (textAt(tools.array[prior], "name") == textAt(tool, "name")) {
                return schemaFail(report, "tools[].name");
            }
        }
    }
    return true;
}

private bool semanticsIdentity(JSONValue root, ref PortableReport report) {
    if (hasKey(root, "app")
            && textAt(get(root, "app"), "name") == textAt(root, "localId")) {
        report.code = "INVALID_SEMANTICS";
        report.path = "app.name";
        return false;
    }
    return true;
}

private bool semanticsExtensions(JSONValue root, bool function(string) known,
        ref PortableReport report) {
    if (!hasKey(root, "extensions")) {
        return true;
    }
    const extensions = get(root, "extensions");
    foreach (index, extension; extensions.array) {
        const identifier = textAt(extension, "id");
        foreach (prior; 0 .. index) {
            if (textAt(extensions.array[prior], "id") == identifier) {
                report.code = "INVALID_SEMANTICS";
                report.path = "extensions[].id";
                return false;
            }
        }
        const requiredValue = get(extension, "required");
        const required = requiredValue.type != JSONType.false_;
        if (required && (known is null || !known(identifier))) {
            report.code = "INVALID_SEMANTICS";
            report.path = "extensions[].id";
            return false;
        }
    }
    return true;
}

PortableStatus validate(string text, bool function(string) known, out PortableReport report) {
    report = PortableReport.init;
    if (!validUtf8(text)) {
        report = PortableReport("INVALID_JSON", "config");
        return PortableStatus.invalidJson;
    }
    Scanner scanner;
    scanner.text = text;
    if (!scanValue(scanner)) {
        report = PortableReport("INVALID_JSON", "config");
        return PortableStatus.invalidJson;
    }
    JSONValue root;
    try {
        root = parse(text);
    } catch (JSONException) {
        report = PortableReport("INVALID_JSON", "config");
        return PortableStatus.invalidJson;
    }
    if (!schemaRoot(root, report)) {
        return PortableStatus.invalidSchema;
    }
    if (!semanticsTools(root, report)) {
        return PortableStatus.invalidSchema;
    }
    if (!semanticsIdentity(root, report) || !semanticsExtensions(root, known, report)) {
        return PortableStatus.invalidSemantics;
    }
    return PortableStatus.ok;
}

LoadResult load(string text, bool function(string) known) {
    LoadResult result;
    result.status = validate(text, known, result.report);
    if (result.status != PortableStatus.ok) {
        return result;
    }
    try {
        result.config.root = parse(text);
    } catch (JSONException) {
        result.status = PortableStatus.invalidJson;
        return result;
    }
    const root = result.config.root;
    result.config.localId = textAt(root, "localId");
    result.config.appName = textAt(get(root, "app"), "name");
    result.config.appDescription = textAt(get(root, "app"), "description");
    result.config.modelId = textAt(get(root, "model"), "id");
    result.config.logLevel = textAt(get(root, "observability"), "log_level");
    result.config.profileMode = textAt(get(root, "profile"), "mode");
    result.config.profileEffort = textAt(get(root, "profile"), "effort");
    return result;
}

bool allowsTool(PortableConfig config, string name) {
    if (config.root.type != JSONType.object || !hasKey(config.root, "tools")) {
        return false;
    }
    foreach (tool; get(config.root, "tools").array) {
        if (textAt(tool, "name") == name) {
            return true;
        }
    }
    return false;
}
