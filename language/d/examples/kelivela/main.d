module main;

import std.base64 : Base64;
import std.json : JSONValue, parseJSON;
import std.stdio : writeln;
import std.string : endsWith, indexOf, split;

import praxo.agent : Tool;
import praxo.json : getInt, getString;
import praxo.kelivela;

private string[string] files;
private bool closed;

private KelivelaResponse transport(string method, string url,
    string[string] headers, string body) {
    string path = url;
    string query;
    auto queryStart = path.indexOf('?');
    if (queryStart >= 0) {
        query = path[queryStart + 1 .. $];
        path = path[0 .. queryStart];
    }
    auto base = path.indexOf("/sandbox/v1");
    if (base >= 0) path = path[base .. $];
    string target;
    foreach (part; query.split("&")) {
        if (part.length > 5 && part[0 .. 5] == "path=") target = part[5 .. $];
    }
    if (method == "POST" && path == "/sandbox/v1/sandboxes") {
        return KelivelaResponse(201, `{"id":"sbx-demo","state":"creating"}`);
    }
    if (method == "GET" && path == "/sandbox/v1/sandboxes/sbx-demo") {
        return KelivelaResponse(200, closed
            ? `{"id":"sbx-demo","state":"closed"}`
            : `{"id":"sbx-demo","state":"ready"}`);
    }
    if (method == "PUT" && path.endsWith("/files")) {
        files[target] = getString(parseJSON(body), "contentBase64");
        return KelivelaResponse(200,
            `{"path":"` ~ target ~ `","name":"` ~ target ~ `","size":19}`);
    }
    if (method == "GET" && path.endsWith("/files")) {
        auto encoded = target in files ? files[target] : "";
        return KelivelaResponse(200,
            `{"path":"` ~ target ~ `","name":"` ~ target ~ `","contentBase64":"` ~ encoded ~ `"}`);
    }
    if (method == "GET" && path.endsWith("/entries")) {
        return KelivelaResponse(200, `{"entries":[]}`);
    }
    if (method == "POST" && path.endsWith("/operations")) {
        return KelivelaResponse(202, `{"id":"op-demo","state":"queued"}`);
    }
    if (method == "GET" && path.startsWith("/sandbox/v1/operations/")) {
        return KelivelaResponse(200,
            `{"id":"op-demo","state":"succeeded","exitCode":0,"stdout":"ok\n","stderr":""}`);
    }
    return KelivelaResponse(404, `{"error":{"code":"NOT_FOUND"}}`);
}

private Tool tool(Tool[] tools, string name) {
    foreach (item; tools) {
        if (item.getName == name) return item;
    }
    throw new Error("missing tool " ~ name);
}

void main() {
    auto config = KelivelaConfig(
        "http://127.0.0.1:18080", "demo-token", "d", "2.111");
    config.transport = &transport;
    config.idempotencyKey = () => "demo-key";
    auto session = kelivelaOpen(config, "open-demo");
    auto tools = session.tools();
    if (tools.length != 5) throw new Error("tool surface");
    auto write = tool(tools, "fs.write");
    write.invoke(parseJSON(`{"path":"notes.txt","content":"hello from KELIVELA"}`));
    auto read = tool(tools, "fs.read");
    auto value = read.invoke(parseJSON(`{"path":"notes.txt"}`));
    if (getString(value, "content") != "hello from KELIVELA") {
        throw new Error("read");
    }
    auto execute = tool(tools, "fs.execute");
    auto result = execute.invoke(parseJSON(`{"command":["sh","-c","printf ok"]}`));
    if (getString(result, "stdout") != "ok\n") throw new Error("execute");
    session.close();
    writeln("kelivela example: ok");
}
