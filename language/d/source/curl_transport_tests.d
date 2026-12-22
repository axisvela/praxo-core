module curl_transport_tests;

import core.thread : Thread;
import core.time : Duration, msecs, seconds;
import std.conv : to;
import std.file : mkdir, rmdirRecurse, tempDir, write;
import std.path : buildPath;
import std.process : environment;
import std.random : uniform;
import std.socket : Address, InternetAddress, TcpSocket;
import std.string : indexOf;

import praxo.errors : PraxoError;
import praxo.harmovela : HarmovelaSink;
import praxo.json : parse;
import praxo.kelivela : curlTransport;
import praxo.mcp : HttpMcpTransport, McpClient;
import praxo.models : Event;
import praxo.otel : OtelSink;
import praxo.provider : postJSON;

private void check(bool condition, string message) {
    if (!condition) throw new Error(message);
}

private string closedLoopbackUrl() {
    auto probe = new TcpSocket();
    scope(exit) probe.close();
    probe.bind(new InternetAddress("127.0.0.1", InternetAddress.PORT_ANY));
    auto port = (cast(InternetAddress) probe.localAddress).port;
    return "http://127.0.0.1:" ~ port.to!string ~ "/target";
}

private void withRedirectServer(void delegate(string baseUrl) run) {
    auto targetUrl = closedLoopbackUrl();
    auto listener = new TcpSocket();
    listener.bind(new InternetAddress("127.0.0.1", InternetAddress.PORT_ANY));
    listener.listen(1);
    auto port = (cast(InternetAddress) listener.localAddress).port;
    auto baseUrl = "http://127.0.0.1:" ~ port.to!string;
    auto thread = new Thread(delegate void() {
        try {
            auto accepted = listener.accept();
            if (accepted !is null) {
                ubyte[8192] requestBuffer;
                auto ignored = accepted.receive(requestBuffer);
                auto response = "HTTP/1.1 302 Found\r\nLocation: " ~ targetUrl
                    ~ "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                ignored = accepted.send(response);
                accepted.close();
            }
        } catch (Exception) {}
        try listener.close(); catch (Exception) {}
    });
    thread.start();
    try run(baseUrl);
    finally thread.join();
}

private void withCurlrc(void delegate() action) {
    auto directory = buildPath(tempDir(),
        "praxo-curlrc-" ~ uniform(0, 2_000_000_000).to!string);
    mkdir(directory);
    write(buildPath(directory, "_curlrc"), "location\n");
    auto oldCurlHome = environment.get("CURL_HOME");
    auto oldHome = environment.get("HOME");
    auto oldUserProfile = environment.get("USERPROFILE");
    environment["CURL_HOME"] = directory;
    environment["HOME"] = directory;
    environment["USERPROFILE"] = directory;
    void restore() {
        if (oldCurlHome is null) environment.remove("CURL_HOME");
        else environment["CURL_HOME"] = oldCurlHome;
        if (oldHome is null) environment.remove("HOME");
        else environment["HOME"] = oldHome;
        if (oldUserProfile is null) environment.remove("USERPROFILE");
        else environment["USERPROFILE"] = oldUserProfile;
        try {
            rmdirRecurse(directory);
        } catch (Exception) {}
    }
    scope(exit) restore();
    action();
}

void runCurlTransportTests() {
    withCurlrc({
        withRedirectServer(delegate void(string baseUrl) {
            string message;
            try {
                postJSON(baseUrl, "/chat/completions", parse(`{}`),
                    ["content-type": "application/json"]);
            } catch (PraxoError error) {
                check(error.code == "PROVIDER_HTTP", "provider curlrc code");
                message = error.message.to!string;
            }
            check(message.indexOf("302") >= 0, "provider curlrc redirect rejected");
        });
    });

    Event event = Event("tool.call", "s1", "run-1", parse(`{"name":"echo"}`));

    withCurlrc({
        withRedirectServer(delegate void(string baseUrl) {
            string message;
            try {
                auto sink = new HarmovelaSink(baseUrl ~ "/aep/api");
                sink.emit(event);
            } catch (PraxoError error) {
                check(error.code == "HARMOVELA_HTTP", "harmovela curlrc code");
                message = error.message.to!string;
            }
            check(message.indexOf("302") >= 0, "harmovela curlrc redirect rejected");
        });
    });

    withCurlrc({
        withRedirectServer(delegate void(string baseUrl) {
            string message;
            try {
                auto sink = new OtelSink(baseUrl ~ "/v1/traces");
                sink.emit(event);
            } catch (PraxoError error) {
                check(error.code == "OTEL_HTTP", "otel curlrc code");
                message = error.message.to!string;
            }
            check(message.indexOf("302") >= 0, "otel curlrc redirect rejected");
        });
    });

    withCurlrc({
        withRedirectServer(delegate void(string baseUrl) {
            string message;
            try {
                auto client = new McpClient(
                    new HttpMcpTransport(baseUrl ~ "/mcp"),
                    "2025-03-26", "0.6.0", 2.seconds);
                client.start();
            } catch (PraxoError error) {
                check(error.code == "MCP_TRANSPORT", "mcp curlrc code");
                message = error.message.to!string;
            }
            check(message.indexOf("302") >= 0, "mcp curlrc redirect rejected");
        });
    });

    withCurlrc({
        withRedirectServer(delegate void(string baseUrl) {
            auto response = curlTransport("GET", baseUrl ~ "/sandbox/v1/info",
                ["Authorization": "Bearer token", "Idempotency-Key": "key"], "");
            check(response.status == 302, "kelivela curlrc redirect status");
        });
    });
}
