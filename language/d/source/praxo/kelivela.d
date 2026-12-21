module praxo.kelivela;

import core.thread : Thread;
import core.time : msecs, seconds;
import std.algorithm : startsWith;
import std.array : join;
import std.base64 : Base64;
import std.conv : to;
import std.datetime : Clock, UTC;
import std.file : remove, write;
import std.json : JSONType, JSONValue;
import std.process : Config, execute;
import std.string : indexOf, lastIndexOf, split, strip, stripRight;
import std.uri : encode;
import std.uuid : randomUUID;

import praxo.agent : FuncTool, Tool;
import praxo.errors : PraxoError;
import praxo.json : get, getArray, getBool, getInt, getString, parse, stringify;
import praxo.provider : secureTempPath;

struct KelivelaResponse {
    int status;
    string body;
}

alias KelivelaTransport = KelivelaResponse delegate(string method, string url,
    string[string] headers, string body);

struct KelivelaConfig {
    string endpoint;
    string token;
    string templateId;
    string templateVersion;
    int ttlSeconds = 60;
    string[] capabilities = ["files.read", "files.write", "commands.execute"];
    string network = "deny";
    string isolation = "none";
    string cleanup = "destroy";
    KelivelaTransport transport;
    string delegate() idempotencyKey;
    double timeoutSeconds = 30;

    this(string endpoint, string token, string templateId, string templateVersion) {
        this.endpoint = endpoint;
        this.token = token;
        this.templateId = templateId;
        this.templateVersion = templateVersion;
        this.transport = (string method, string url,
            string[string] headers, string body) {
            return curlTransport(method, url, headers, body);
        };
        this.idempotencyKey = () => defaultKey();
    }
}

class KelivelaSession {
    KelivelaConfig config;
    string id;
    JSONValue sandbox;

    this(KelivelaConfig config, string id, JSONValue sandbox) {
        this.config = config;
        this.id = id;
        this.sandbox = sandbox;
    }

    string read(string path) { return kelivelaRead(this, path); }
    JSONValue write(string path, string content) { return kelivelaWrite(this, path, content); }
    JSONValue[] list(string path = "") { return kelivelaList(this, path); }
    void remove(string path, bool recursive = false) { kelivelaDelete(this, path, recursive); }
    JSONValue execute(string[] argv, string cwd = "", int timeoutMs = 30000) {
        return kelivelaExecute(this, argv, cwd, timeoutMs);
    }
    Tool[] tools() { return kelivelaTools(this); }
    JSONValue close() { return kelivelaClose(this); }
}

string defaultKey() {
    return randomUUID().toString;
}

KelivelaResponse curlTransport(string method, string url,
    string[string] headers, string body) {
    string[] command = ["curl", "-q", "-sS", "-X", method];
    foreach (key, value; headers) {
        command ~= ["-H", key ~ ": " ~ value];
    }
    string input;
    scope(exit) {
        if (input.length > 0) remove(input);
    }
    if (body.length > 0) {
        input = secureTempPath("praxo-kelivela");
        write(input, body);
        command ~= ["--data-binary", "@" ~ input];
    }
    command ~= ["--connect-timeout", "10", "--max-time", "30",
        "--max-filesize", (16 * 1024 * 1024).to!string,
        "-w", "\n%{http_code}", url];
    auto result = execute(command, null, Config.none, 16 * 1024 * 1024 + 64);
    auto text = result.output;
    auto index = text.lastIndexOf('\n');
    int status = 0;
    string responseBody = text;
    if (index >= 0) {
        try {
            status = strip(text[index + 1 .. $]).to!int;
        } catch (Exception) {
            status = 0;
        }
        responseBody = text[0 .. index];
    }
    if (responseBody.length > 16 * 1024 * 1024) {
        throw new PraxoError("KELIVELA_HTTP",
            "kelivela: response exceeds size limit");
    }
    return KelivelaResponse(status, responseBody);
}

JSONValue emptyObject() {
    JSONValue[string] value;
    return JSONValue(value);
}

string endpointHost(string endpoint) {
    auto scheme = endpoint.indexOf("://");
    if (scheme < 0) return "";
    auto start = scheme + 3;
    if (start < endpoint.length && endpoint[start] == '[') {
        auto close = endpoint.indexOf(']', start);
        if (close < 0) return "";
        return endpoint[start .. close + 1];
    }
    auto end = start;
    while (end < endpoint.length && endpoint[end] != '/' &&
           endpoint[end] != ':' && endpoint[end] != '?' &&
           endpoint[end] != '#') {
        end++;
    }
    return endpoint[start .. end];
}

void validateConfig(KelivelaConfig config) {
    auto endpoint = config.endpoint;
    bool https = endpoint.startsWith("https://");
    bool http = endpoint.startsWith("http://");
    if (!https && !http) {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: endpoint must use https or loopback http");
    }
    if (http) {
        auto host = endpointHost(endpoint);
        bool loopback = host == "localhost" || host == "::1" || host == "[::1]";
        if (!loopback && startsWith(host, "127.")) {
            loopback = true;
            foreach (character; host) {
                if (!((character >= '0' && character <= '9') || character == '.')) {
                    loopback = false;
                }
            }
        }
        if (!loopback) {
            throw new PraxoError("KELIVELA_INVALID_CONFIG",
                "kelivela: plain http is limited to loopback");
        }
    }
    auto authorityStart = endpoint.indexOf("://") + 3;
    auto authorityEnd = endpoint.indexOf('/', authorityStart);
    if (authorityEnd < 0) authorityEnd = endpoint.length;
    if (endpoint[authorityStart .. authorityEnd].indexOf('@') >= 0 ||
        endpoint.indexOf('?') >= 0 || endpoint.indexOf('#') >= 0) {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: endpoint must not contain credentials, query, or fragment");
    }
    if (config.token.length == 0 || config.templateId.length == 0 ||
        config.templateVersion.length == 0) {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: token, template id and version are required");
    }
    if (config.ttlSeconds <= 0 || config.ttlSeconds > 86400) {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: ttl must be within (0, 86400]");
    }
    if (config.cleanup != "destroy" && config.cleanup != "detach") {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: cleanup must be destroy or detach");
    }
    if (config.capabilities.length == 0) {
        throw new PraxoError("KELIVELA_INVALID_CONFIG",
            "kelivela: at least one capability is required");
    }
}

string errorCode(string code) {
    switch (code) {
        case "": return "KELIVELA_HTTP";
        case "NOT_FOUND": return "KELIVELA_NOT_FOUND";
        case "PERMISSION_DENIED": return "KELIVELA_PERMISSION_DENIED";
        case "DEADLINE_EXCEEDED": return "KELIVELA_DEADLINE_EXCEEDED";
        case "CONFLICT": return "KELIVELA_CONFLICT";
        case "UNAUTHENTICATED": return "KELIVELA_UNAUTHENTICATED";
        case "INVALID_ARGUMENT": return "KELIVELA_INVALID_ARGUMENT";
        default: return "KELIVELA_ERROR";
    }
}

PraxoError apiError(int status, string body) {
    string code;
    string message;
    try {
        auto value = parse(body);
        auto error = get(value, "error");
        code = getString(error, "code");
        message = getString(error, "message");
    } catch (Exception) {
    }
    if (code.length == 0) {
        return new PraxoError("KELIVELA_HTTP", "kelivela: HTTP " ~ status.to!string);
    }
    if (message.length == 0) message = "request failed";
    return new PraxoError(errorCode(code),
        "kelivela: " ~ code ~ ": " ~ message);
}

JSONValue kelivelaRequest(KelivelaConfig config, string method, string path,
    string[string] query = null, JSONValue body = JSONValue(null), string key = "") {
    auto url = config.endpoint.stripRight("/") ~ "/sandbox/v1" ~ path;
    if (query.length > 0) {
        string[] parts;
        foreach (name, value; query) {
            parts ~= encode(name) ~ "=" ~ encode(value);
        }
        url ~= "?" ~ parts.join("&");
    }
    string[string] headers;
    headers["Authorization"] = "Bearer " ~ config.token;
    if (key.length > 0) headers["Idempotency-Key"] = key;
    string payload;
    if (body.type != JSONType.null_) {
        headers["Content-Type"] = "application/json";
        payload = stringify(body);
    }
    auto response = config.transport(method, url, headers, payload);
    if (response.status < 200 || response.status >= 300) {
        throw apiError(response.status, response.body);
    }
    if (response.body.strip.length == 0) return emptyObject();
    try {
        return parse(response.body);
    } catch (Exception) {
        throw new PraxoError("KELIVELA_RESPONSE", "kelivela: invalid response");
    }
}

JSONValue waitSandbox(KelivelaConfig config, string id, double timeout = 30,
    bool closed = false) {
    auto deadline = Clock.currTime(UTC()) + msecs(cast(long) (timeout * 1000));
    while (true) {
        auto value = kelivelaRequest(config, "GET", "/sandboxes/" ~ encode(id));
        auto state = getString(value, "state");
        bool terminal = closed
            ? (state == "closed" || state == "failed" || state == "cleanup_unknown")
            : (state == "ready" || state == "closed" || state == "failed" ||
               state == "cleanup_unknown");
        if (terminal) return value;
        if (Clock.currTime(UTC()) >= deadline) {
            throw new PraxoError("KELIVELA_TIMEOUT",
                "kelivela: timed out waiting for sandbox");
        }
        Thread.sleep(50.msecs);
    }
}

JSONValue waitOperation(KelivelaConfig config, string id, double timeout = 30) {
    auto deadline = Clock.currTime(UTC()) + msecs(cast(long) (timeout * 1000));
    while (true) {
        auto value = kelivelaRequest(config, "GET", "/operations/" ~ encode(id));
        auto state = getString(value, "state");
        if (state == "succeeded" || state == "failed" || state == "canceled" ||
            state == "outcome_unknown") {
            return value;
        }
        if (Clock.currTime(UTC()) >= deadline) {
            throw new PraxoError("KELIVELA_TIMEOUT",
                "kelivela: timed out waiting for operation");
        }
        Thread.sleep(50.msecs);
    }
}

KelivelaSession kelivelaOpen(KelivelaConfig config, string idempotencyKey) {
    validateConfig(config);
    if (idempotencyKey.length == 0) {
        throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
            "kelivela: idempotency key is required");
    }
    JSONValue[string] body;
    body["templateId"] = JSONValue(config.templateId);
    body["templateVersion"] = JSONValue(config.templateVersion);
    body["ttlSeconds"] = JSONValue(cast(long) config.ttlSeconds);
    JSONValue[] capabilities;
    foreach (item; config.capabilities) capabilities ~= JSONValue(item);
    body["capabilities"] = JSONValue(capabilities);
    JSONValue[string] requirements;
    requirements["network"] = JSONValue(config.network);
    requirements["isolation"] = JSONValue(config.isolation);
    body["requirements"] = JSONValue(requirements);
    auto created = kelivelaRequest(config, "POST", "/sandboxes", null,
        JSONValue(body), idempotencyKey);
    auto id = getString(created, "id");
    if (id.length == 0) {
        throw new PraxoError("KELIVELA_RESPONSE",
            "kelivela: create response has no sandbox id");
    }
    auto sandbox = waitSandbox(config, id, 30, false);
    auto state = getString(sandbox, "state");
    if (state != "ready") {
        throw new PraxoError("KELIVELA_UNAVAILABLE",
            "kelivela: sandbox is " ~ state);
    }
    return new KelivelaSession(config, id, sandbox);
}

KelivelaSession kelivelaAttach(KelivelaConfig config, string sandboxId) {
    validateConfig(config);
    if (sandboxId.length == 0) {
        throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
            "kelivela: sandbox id is required");
    }
    auto sandbox = kelivelaRequest(config, "POST",
        "/sandboxes/" ~ encode(sandboxId) ~ "/attach");
    auto id = getString(sandbox, "id");
    if (id.length == 0) id = sandboxId;
    return new KelivelaSession(config, id, sandbox);
}

string kelivelaRead(KelivelaSession session, string path) {
    auto value = kelivelaRequest(session.config, "GET",
        "/sandboxes/" ~ encode(session.id) ~ "/files",
        ["path": path]);
    auto encoded = getString(value, "contentBase64");
    if (encoded is null) {
        throw new PraxoError("KELIVELA_RESPONSE",
            "kelivela: read response has no content");
    }
    return cast(string) Base64.decode(encoded);
}

JSONValue kelivelaWrite(KelivelaSession session, string path, string content) {
    JSONValue[string] body;
    body["contentBase64"] = JSONValue(
        cast(string) Base64.encode(cast(const(ubyte)[]) content));
    return kelivelaRequest(session.config, "PUT",
        "/sandboxes/" ~ encode(session.id) ~ "/files",
        ["path": path], JSONValue(body));
}

JSONValue[] kelivelaList(KelivelaSession session, string path = "") {
    auto value = kelivelaRequest(session.config, "GET",
        "/sandboxes/" ~ encode(session.id) ~ "/entries",
        ["path": path]);
    return getArray(value, "entries");
}

void kelivelaDelete(KelivelaSession session, string path, bool recursive = false) {
    string[string] query;
    query["path"] = path;
    if (recursive) query["recursive"] = "true";
    kelivelaRequest(session.config, "DELETE",
        "/sandboxes/" ~ encode(session.id) ~ "/files", query);
}

JSONValue kelivelaExecute(KelivelaSession session, string[] argv,
    string cwd = "", int timeoutMs = 30000) {
    if (argv.length == 0) {
        throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
            "kelivela: argv is required");
    }
    JSONValue[string] body;
    body["kind"] = JSONValue("command");
    JSONValue[] values;
    foreach (item; argv) values ~= JSONValue(item);
    body["argv"] = JSONValue(values);
    body["timeoutMs"] = JSONValue(cast(long) timeoutMs);
    if (cwd.length > 0) body["dir"] = JSONValue(cwd);
    auto operation = kelivelaRequest(session.config, "POST",
        "/sandboxes/" ~ encode(session.id) ~ "/operations", null,
        JSONValue(body), session.config.idempotencyKey());
    auto id = getString(operation, "id");
    if (id.length == 0) {
        throw new PraxoError("KELIVELA_RESPONSE",
            "kelivela: submit response has no operation id");
    }
    auto finished = waitOperation(session.config, id,
        (timeoutMs + 5000) / 1000.0);
    auto state = getString(finished, "state");
    if (state != "succeeded") {
        auto code = getString(get(finished, "error"), "code");
        auto suffix = code.length > 0 ? " (" ~ code ~ ")" : "";
        throw new PraxoError("KELIVELA_OPERATION_FAILED",
            "kelivela: operation ended " ~ state ~ suffix);
    }
    return finished;
}

JSONValue kelivelaClose(KelivelaSession session) {
    if (session.config.cleanup == "detach") return session.sandbox;
    kelivelaRequest(session.config, "POST",
        "/sandboxes/" ~ encode(session.id) ~ "/close", null,
        JSONValue(null), session.config.idempotencyKey());
    return waitSandbox(session.config, session.id, 30, true);
}

Tool[] kelivelaTools(KelivelaSession session) {
    return [
        new FuncTool("fs.read", "Read a UTF-8 file from the remote sandbox.",
            (JSONValue arguments) {
                auto path = getString(arguments, "path");
                if (path.length == 0) {
                    throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
                        "kelivela: path is required");
                }
                auto data = kelivelaRead(session, path);
                JSONValue[string] result;
                result["path"] = JSONValue(path);
                result["content"] = JSONValue(data);
                result["bytes"] = JSONValue(cast(long) data.length);
                return JSONValue(result);
            }),
        new FuncTool("fs.write", "Write a UTF-8 file in the remote sandbox.",
            (JSONValue arguments) {
                auto path = getString(arguments, "path");
                auto content = getString(arguments, "content");
                if (path.length == 0) {
                    throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
                        "kelivela: path is required");
                }
                return kelivelaWrite(session, path, content);
            }),
        new FuncTool("fs.list", "List files in a remote sandbox directory.",
            (JSONValue arguments) {
                auto path = getString(arguments, "path");
                JSONValue[string] result;
                result["entries"] = JSONValue(kelivelaList(session, path));
                return JSONValue(result);
            }),
        new FuncTool("fs.delete", "Delete a file or directory in the remote sandbox.",
            (JSONValue arguments) {
                auto path = getString(arguments, "path");
                if (path.length == 0) {
                    throw new PraxoError("KELIVELA_INVALID_ARGUMENT",
                        "kelivela: path is required");
                }
                kelivelaDelete(session, path, getBool(arguments, "recursive"));
                JSONValue[string] result;
                result["path"] = JSONValue(path);
                result["status"] = JSONValue("deleted");
                return JSONValue(result);
            }),
        new FuncTool("fs.execute", "Execute a command in the remote sandbox.",
            (JSONValue arguments) {
                auto values = getArray(arguments, "command");
                if (values.length == 0) values = getArray(arguments, "argv");
                string[] argv;
                foreach (value; values) {
                    argv ~= value.type == JSONType.string ? value.str : "";
                }
                auto cwd = getString(arguments, "cwd");
                auto timeoutMs = cast(int) getInt(arguments, "timeoutMs", 30000);
                auto operation = kelivelaExecute(session, argv, cwd, timeoutMs);
                auto stdout = getString(operation, "stdout");
                auto stderr = getString(operation, "stderr");
                JSONValue[string] result;
                result["exitCode"] = JSONValue(getInt(operation, "exitCode", 0));
                result["stdout"] = JSONValue(stdout.length > 0 ? stdout : "");
                result["stderr"] = JSONValue(stderr.length > 0 ? stderr : "");
                return JSONValue(result);
            }),
    ];
}
