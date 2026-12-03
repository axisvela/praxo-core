module kelivela_tests;

import std.algorithm : endsWith, startsWith;
import std.stdio : writeln;
import std.string : indexOf, split;

import praxo.agent : Tool;
import praxo.errors : PraxoError;
import praxo.json : get, getArray, getString, parse;
import praxo.kelivela;

private void check(bool condition, string message) {
    if (!condition) throw new Error(message);
}

private void expectCode(void delegate() action, string code) {
    try {
        action();
    } catch (PraxoError error) {
        check(error.code == code, "expected " ~ code ~ ", got " ~ error.code);
        return;
    }
    throw new Error("expected error " ~ code);
}

void runKelivelaTests() {
    struct Captured {
        string method;
        string url;
        string[string] headers;
        string body;
    }

    Captured[] requests;
    string[string] files;
    bool closed;
    bool failOperation;
    bool denied;

    KelivelaResponse transport(string method, string url,
        string[string] headers, string body) {
        requests ~= Captured(method, url, headers, body);
        if (denied) {
            return KelivelaResponse(403,
                `{"error":{"code":"PERMISSION_DENIED","message":"denied"}}`);
        }
        auto path = url;
        auto queryStart = path.indexOf('?');
        string query;
        if (queryStart >= 0) {
            query = path[queryStart + 1 .. $];
            path = path[0 .. queryStart];
        }
        auto base = path.indexOf("/sandbox/v1");
        if (base >= 0) path = path[base .. $];
        string target;
        foreach (part; query.split("&")) {
            if (part.startsWith("path=")) target = part[5 .. $];
        }
        if (method == "POST" && path == "/sandbox/v1/sandboxes") {
            return KelivelaResponse(201, `{"id":"sbx-1","state":"creating"}`);
        }
        if (method == "GET" && path == "/sandbox/v1/sandboxes/sbx-1") {
            return KelivelaResponse(200, closed
                ? `{"id":"sbx-1","state":"closed"}`
                : `{"id":"sbx-1","state":"ready"}`);
        }
        if (method == "POST" && path == "/sandbox/v1/sandboxes/sbx-3/attach") {
            return KelivelaResponse(200, `{"id":"sbx-3","state":"ready"}`);
        }
        if (method == "PUT" && path.endsWith("/files")) {
            auto payload = parse(body);
            files[target] = getString(payload, "contentBase64");
            return KelivelaResponse(200,
                `{"path":"notes.txt","name":"notes.txt","version":"1"}`);
        }
        if (method == "GET" && path.endsWith("/files")) {
            auto encoded = target in files ? files[target] : "";
            return KelivelaResponse(200,
                `{"path":"` ~ target ~ `","contentBase64":"` ~ encoded ~ `"}`);
        }
        if (method == "DELETE" && path.endsWith("/files")) {
            files.remove(target);
            return KelivelaResponse(204, "");
        }
        if (method == "GET" && path.endsWith("/entries")) {
            return KelivelaResponse(200,
                `{"entries":[{"path":"notes.txt","name":"notes.txt"}]}`);
        }
        if (method == "POST" && path.endsWith("/operations")) {
            return KelivelaResponse(201, `{"id":"op-1","state":"queued"}`);
        }
        if (method == "GET" && path == "/sandbox/v1/operations/op-1") {
            if (failOperation) {
                return KelivelaResponse(200,
                    `{"id":"op-1","state":"failed","error":{"code":"UNAVAILABLE"}}`);
            }
            return KelivelaResponse(200,
                `{"id":"op-1","state":"succeeded","exitCode":0,"stdout":"ok","stderr":""}`);
        }
        if (method == "POST" && path.endsWith("/close")) {
            closed = true;
            return KelivelaResponse(200, `{"id":"sbx-1","state":"closing"}`);
        }
        return KelivelaResponse(404, `{"error":{"code":"NOT_FOUND"}}`);
    }

    auto config = KelivelaConfig("https://kelivela.test", "token", "reference", "1");
    config.transport = &transport;
    config.idempotencyKey = () => "test-key";
    auto session = kelivelaOpen(config, "create-1");
    check(session.id == "sbx-1", "kelivela id");
    auto tools = kelivelaTools(session);
    check(tools.length == 5, "kelivela tools");
    Tool tool(string name) {
        foreach (item; tools) {
            if (item.getName() == name) return item;
        }
        throw new Error("missing tool " ~ name);
    }

    auto written = tool("fs.write").invoke(
        parse(`{"path":"notes.txt","content":"hello"}`));
    check(getString(written, "version") == "1", "kelivela write");
    auto read = tool("fs.read").invoke(parse(`{"path":"notes.txt"}`));
    check(getString(read, "content") == "hello", "kelivela read");
    auto listed = tool("fs.list").invoke(parse("{}"));
    check(getArray(listed, "entries").length == 1, "kelivela list");
    auto executed = tool("fs.execute").invoke(
        parse(`{"command":["echo","ok"]}`));
    check(getString(executed, "stdout") == "ok", "kelivela execute");
    tool("fs.delete").invoke(parse(`{"path":"notes.txt"}`));
    check("notes.txt" !in files, "kelivela delete");
    auto closedSandbox = kelivelaClose(session);
    check(getString(closedSandbox, "state") == "closed", "kelivela close");

    auto create = requests[0];
    check(create.headers["Idempotency-Key"] == "create-1", "create key");
    check(create.headers["Authorization"] == "Bearer token", "authorization");
    auto payload = parse(create.body);
    check(getString(payload, "templateId") == "reference", "template");
    check(getArray(payload, "capabilities").length == 3, "capabilities");
    check(getString(get(payload, "requirements"), "network") == "deny", "network");

    Captured submit;
    Captured closeRequest;
    foreach (request; requests) {
        if (request.method == "POST" && request.url.endsWith("/operations")) {
            submit = request;
        }
        if (request.method == "POST" && request.url.endsWith("/close")) {
            closeRequest = request;
        }
    }
    check(submit.headers["Idempotency-Key"].length > 0, "operation key");
    check(closeRequest.headers["Idempotency-Key"].length > 0, "close key");

    auto attached = kelivelaAttach(config, "sbx-3");
    check(attached.id == "sbx-3", "attach");

    auto deniedConfig = KelivelaConfig("https://kelivela.test", "token", "reference", "1");
    deniedConfig.transport = &transport;
    denied = true;
    expectCode(() { kelivelaOpen(deniedConfig, "key"); },
        "KELIVELA_PERMISSION_DENIED");
    denied = false;

    auto invalidConfig = KelivelaConfig("http://example.com", "token", "reference", "1");
    invalidConfig.transport = (string method, string url,
        string[string] headers, string body) {
        throw new Error("kelivela invalid transport called");
    };
    expectCode(() { kelivelaOpen(invalidConfig, "key"); },
        "KELIVELA_INVALID_CONFIG");

    auto failingConfig = KelivelaConfig("https://kelivela.test", "token", "reference", "1");
    failingConfig.transport = &transport;
    failingConfig.idempotencyKey = () => "test-key";
    closed = false;
    auto failingSession = kelivelaOpen(failingConfig, "create-3");
    failOperation = true;
    expectCode(() { kelivelaExecute(failingSession, ["false"]); },
        "KELIVELA_OPERATION_FAILED");
    failOperation = false;

    int detachRequests = 0;
    auto detachConfig = KelivelaConfig("https://kelivela.test", "token", "reference", "1");
    detachConfig.cleanup = "detach";
    detachConfig.transport = (string method, string url,
        string[string] headers, string body) {
        detachRequests++;
        if (method == "POST" && url.endsWith("/sandboxes")) {
            return KelivelaResponse(201, `{"id":"sbx-4","state":"ready"}`);
        }
        return KelivelaResponse(200, `{"id":"sbx-4","state":"ready"}`);
    };
    auto detachSession = kelivelaOpen(detachConfig, "create-4");
    auto before = detachRequests;
    kelivelaClose(detachSession);
    check(detachRequests == before, "detach does not close");

    writeln("D KELIVELA adapter tests passed");
}
