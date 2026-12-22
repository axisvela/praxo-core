module praxo.provider;

import core.atomic : atomicOp;
import std.conv : to;
import std.file : exists, remove, tempDir, write;
import std.format : format;
import std.json : JSONType, JSONValue;
import std.path : buildPath;
import std.process : Config, execute;
import std.random : uniform;
import std.string : lastIndexOf, strip;

import praxo.errors : PraxoError;
import praxo.json : parse, stringify;

alias ProviderTransport = JSONValue delegate(string path, JSONValue payload);
alias ProviderStreamTransport = string delegate(string path, JSONValue payload);

private shared size_t tempCounter;

private immutable size_t maxRegularResponseBytes = 16 * 1024 * 1024;
private immutable size_t maxStreamResponseBytes = 64 * 1024 * 1024;
private immutable string curlConnectTimeout = "10";
private immutable string curlMaxTime = "60";

private void requireBodyLimit(string body, size_t limit, string message) {
    if (body.length > limit) throw new PraxoError("PROVIDER_HTTP", message);
}

package string secureTempPath(string prefix) {
    foreach (_; 0 .. 16) {
        auto candidate = buildPath(tempDir(),
            prefix ~ "-" ~ uniform(0, 2_000_000_000).to!string
            ~ "-" ~ atomicOp!"+="(tempCounter, 1).to!string ~ ".json");
        if (!exists(candidate)) return candidate;
    }
    throw new PraxoError("INTERNAL", "could not allocate a temporary file");
}

JSONValue postJSON(string baseUrl, string path, JSONValue payload, string[string] headers) {
    auto input = secureTempPath("praxo-provider");
    write(input, stringify(payload));
    scope(exit) remove(input);
    string[] command = ["curl", "-q", "-sS", "-X", "POST"];
    foreach (key, value; headers) {
        command ~= ["-H", key ~ ": " ~ value];
    }
    command ~= ["--connect-timeout", curlConnectTimeout,
        "--max-time", curlMaxTime,
        "--max-filesize", maxRegularResponseBytes.to!string,
        "--data-binary", "@" ~ input, "-w", "\n%{http_code}", baseUrl ~ path];
    auto result = execute(command, null, Config.none,
        maxRegularResponseBytes + 64);
    auto text = result.output;
    auto index = text.lastIndexOf('\n');
    int status = 0;
    string body = text;
    if (index >= 0) {
        body = text[0 .. index];
        try {
            status = strip(text[index + 1 .. $]).to!int;
        } catch (Exception) {
            status = 0;
        }
    }
    requireBodyLimit(body, maxRegularResponseBytes,
        "provider response exceeds size limit");
    if (status < 200 || status >= 300) {
        throw new PraxoError("PROVIDER_HTTP",
            "provider returned HTTP " ~ status.to!string ~ ": " ~ bounded(body));
    }
    try {
        return parse(body);
    } catch (Exception) {
        throw new PraxoError("PROVIDER_JSON", "provider returned invalid JSON");
    }
}

string postText(string baseUrl, string path, JSONValue payload, string[string] headers) {
    auto input = secureTempPath("praxo-provider");
    write(input, stringify(payload));
    scope(exit) remove(input);
    string[] command = ["curl", "-q", "-sS", "-N", "-X", "POST"];
    foreach (key, value; headers) {
        command ~= ["-H", key ~ ": " ~ value];
    }
    command ~= ["--connect-timeout", curlConnectTimeout,
        "--max-time", curlMaxTime,
        "--max-filesize", maxStreamResponseBytes.to!string,
        "--data-binary", "@" ~ input, "-w", "\n%{http_code}", baseUrl ~ path];
    auto result = execute(command, null, Config.none,
        maxStreamResponseBytes + 64);
    auto text = result.output;
    auto index = text.lastIndexOf('\n');
    int status = 0;
    string body = text;
    if (index >= 0) {
        body = text[0 .. index];
        try {
            status = strip(text[index + 1 .. $]).to!int;
        } catch (Exception) {
            status = 0;
        }
    }
    requireBodyLimit(body, maxStreamResponseBytes,
        "provider stream response exceeds size limit");
    if (status < 200 || status >= 300) {
        throw new PraxoError("PROVIDER_HTTP",
            "provider returned HTTP " ~ status.to!string ~ ": " ~ bounded(body));
    }
    return body;
}

string bounded(string body) {
    return body.length > 512 ? body[0 .. 512] : body;
}

JSONValue objectOf(JSONValue[string] value) {
    return JSONValue(value);
}

JSONValue emptyObject() {
    JSONValue[string] value;
    return JSONValue(value);
}

JSONValue arrayOf(JSONValue[] value) {
    return JSONValue(value);
}

JSONValue toolArguments(JSONValue value) {
    if (value.type == JSONType.object) return value;
    return emptyObject();
}

string contentText(JSONValue value) {
    if (value.type == JSONType.string) return value.str;
    return "";
}
