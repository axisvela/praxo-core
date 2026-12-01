module praxo.plugin_process;

import core.time : Duration;
import std.array : appender;
import std.base64 : Base64;
import std.json : JSONValue;
import std.process : Config, Pipe, Pid, pipe, spawnProcess, wait;
import std.conv : to;
import std.stdio : File, stderr;
import std.string : strip;
import praxo.json;

enum PROTOCOL_VERSION = 1;
enum CONTROL_SERVICE = "host.control";
enum METHOD_HEALTH = "health";
enum METHOD_SHUTDOWN = "shutdown";
enum DEFAULT_TOKEN_ENV = "PRAXOVELA_PLUGIN_TOKEN";
enum MAX_FRAME_BYTES = 8 * 1024 * 1024;

private string readBoundedLine(File source, size_t maxBytes) {
    ubyte[1] one;
    auto buffer = appender!(ubyte[])();
    while (true) {
        auto got = source.rawRead(one);
        if (got.length == 0) break;
        if (one[0] == '\n') break;
        if (buffer.data.length >= maxBytes)
            throw new Exception("plugin: response exceeds maximum frame size");
        buffer.put(one[0]);
    }
    auto line = cast(string) buffer.data.idup;
    if (line.length > 0 && line[$ - 1] == '\r')
        line = line[0 .. $ - 1];
    return line;
}

version (Windows) {
    pragma(lib, "advapi32");
    private extern (Windows) @nogc nothrow {
        ubyte SystemFunction036(void* buffer, uint length);
    }
}

private void fillSecureRandom(ubyte[] buffer) {
    version (Windows) {
        if (SystemFunction036(buffer.ptr, cast(uint) buffer.length) == 0)
            throw new Exception("plugin: secure random unavailable");
    } else {
        File source = File("/dev/urandom", "rb");
        scope (exit) source.close();
        source.rawRead(buffer);
    }
}

private string randomToken() {
    ubyte[] bytes = new ubyte[32];
    fillSecureRandom(bytes);
    static immutable char[] digits = "0123456789abcdef";
    char[] encoded = new char[bytes.length * 2];
    foreach (i, b; bytes) {
        encoded[i * 2] = digits[b >> 4];
        encoded[i * 2 + 1] = digits[b & 0x0f];
    }
    return encoded.idup;
}

struct ProcessConfig {
    string pluginId;
    string path;
    string[] args;
    string token;
    Duration startTimeout;
    Duration invokeTimeout;
}

class ProcessHost {
    private ProcessConfig config;
    private Pipe inputPipe;
    private Pipe outputPipe;
    private File input;
    private File output;
    private Pid pid;
    private string token;
    private int seq;
    private bool started;
    bool active;

    this(ProcessConfig config) {
        if (config.pluginId.length == 0)
            throw new Exception("plugin: PluginID is required");
        if (config.path.length == 0)
            throw new Exception("plugin: path is required");
        this.config = config;
        this.token = config.token.length ? config.token : randomToken();
    }

    void start() {
        if (started)
            throw new Exception("plugin: host already started");
        inputPipe = pipe();
        outputPipe = pipe();
        string[string] env = [DEFAULT_TOKEN_ENV: token];
        pid = spawnProcess([config.path] ~ config.args,
            inputPipe.readEnd, outputPipe.writeEnd, stderr, env);
        inputPipe.readEnd.close();
        outputPipe.writeEnd.close();
        input = inputPipe.writeEnd;
        output = outputPipe.readEnd;
        started = true;
        try {
            call(CONTROL_SERVICE, METHOD_HEALTH, []);
        } catch (Exception error) {
            stop();
            throw error;
        }
        started = true;
        active = true;
    }

    ubyte[] invoke(string service, string method, string payload = "") {
        if (!active)
            throw new Exception("plugin: host is not active");
        return call(service, method, cast(const(ubyte)[]) payload);
    }

    ubyte[] call(string service, string method, const(ubyte)[] payload) {
        seq++;
        const requestId = "req-" ~ seq.to!string;
        JSONValue frame;
        frame["id"] = JSONValue(requestId);
        frame["version"] = JSONValue(PROTOCOL_VERSION);
        frame["plugin_id"] = JSONValue(config.pluginId);
        frame["service"] = JSONValue(service);
        frame["method"] = JSONValue(method);
        frame["token"] = JSONValue(token);
        frame["payload"] = JSONValue(Base64.encode(payload));
        input.writeln(stringify(frame));
        input.flush();
        const line = readBoundedLine(output, MAX_FRAME_BYTES);
        if (line.length == 0)
            throw new Exception("plugin: process closed the stream");
        auto response = parse(line.strip);
        if (getString(response, "id") != requestId)
            throw new Exception("plugin: response id mismatch");
        if (!getBool(response, "ok"))
            throw new Exception(fallbackMessage(response));
        auto encoded = getString(response, "payload");
        return encoded.length ? Base64.decode(encoded) : [];
    }

    void stop() {
        if (started && active) {
            try {
                call(CONTROL_SERVICE, METHOD_SHUTDOWN, []);
            } catch (Exception) {
            }
        }
        active = false;
        if (started) {
            input.close();
            output.close();
        }
        if (pid !is null)
            wait(pid);
        started = false;
        pid = null;
    }
}

private string fallbackMessage(JSONValue response) {
    auto message = getString(response, "message");
    if (message.length)
        return message;
    auto code = getString(response, "code");
    return code.length ? code : "plugin: call failed";
}
