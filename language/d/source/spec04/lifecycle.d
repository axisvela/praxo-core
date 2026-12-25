module spec04.lifecycle;

import core.thread : Thread;
import core.time : msecs, Duration;
import std.algorithm : canFind;
import std.array : replicate;
import std.conv : to;
import std.stdio : writeln;
import std.string : replace;

import praxo.agent : FuncTool, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Session;
import praxo.contract04.config_assembly : Contract04Assembler;
import praxo.contract04.config_schema : Contract04Diagnostic;
import praxo.contract04.config_types : Contract04AssemblyHandle,
    Contract04Bindings, Contract04ConfigException, Contract04McpPlan,
    Contract04McpServerBinding, Contract04PartialResourceException;
import praxo.contract04.config_validate : validateContract04;

import spec04.support;

private JSONValue withServers04(string[] ids) {
    auto document = minimal04();
    JSONValue[] servers;
    foreach (id; ids) {
        JSONValue[string] server;
        server["id"] = JSONValue(id ~ ".v1");
        server["binding"] = JSONValue("mcp." ~ id ~ ".v1");
        server["transport"] = JSONValue("host-bound");
        server["capabilities"] = JSONValue([JSONValue("tools.list"), JSONValue("tools.call")]);
        servers ~= JSONValue(server);
    }
    document.object["mcpServers"] = JSONValue(servers);
    return document;
}

private Contract04McpPlan mcpPlan(EventLog log, string id, bool failOpen = false,
        bool closeFail = false) {
    return new Contract04McpPlan(
        new Contract04McpServerBinding(id ~ ".v1", "mcp." ~ id ~ ".v1",
            ["tools.list", "tools.call"]),
        () {
            log.add("open:" ~ id);
            if (failOpen) throw new Contract04PartialResourceException(cast(Object) new ResBox04(id));
            return cast(Object) new ResBox04(id);
        },
        (Object resource) {
            auto box = cast(ResBox04) resource;
            log.add("close:" ~ (box !is null ? box.label : "?"));
            if (closeFail) throw new Exception("close failed");
        });
}

void lifecycleSuite() {
    int tests = 0;
    auto log = new EventLog();

    // 1. Partial open rollback with cleanup failure preserving primary error.
    log = new EventLog();
    auto doc = withServers04(["a", "b"]);
    auto finalLog1 = log;
    Contract04McpPlan[string] plans1;
    plans1["mcp.a.v1"] = mcpPlan(log, "a");
    plans1["mcp.b.v1"] = mcpPlan(log, "b", true, true);
    try {
        Contract04Assembler.assembleBytes(cast(const(ubyte)[]) stringify(doc),
            bindings04(mcpServers: plans1));
        check04(false, "partial assembly escaped");
    } catch (Contract04ConfigException error) {
        check04(error.primaryCode() == "CONFIG_BINDING_UNRESOLVED", "partial primary code");
        bool cleanupFailed = false;
        foreach (diag; error.cleanupDiagnostics) {
            if (diag.code == "CONFIG_CLEANUP_FAILED") cleanupFailed = true;
        }
        check04(cleanupFailed, "primary preserved through rollback failure");
    }
    string[] expectedEventNames = ["open:a", "open:b", "close:b", "close:a"];
    auto actualEvents = log.snapshot();
    check04(actualEvents.length == expectedEventNames.length,
        "partial rollback event count " ~ to!string(actualEvents));
    foreach (i, text; expectedEventNames) {
        check04(actualEvents[i] == text, "partial rollback event " ~ to!string(i) ~ ": " ~ actualEvents[i]);
    }
    tests++;

    // 2. Extension activation failure triggers reverse cleanup after preflight.
    log = new EventLog();
    auto extDocument = withServers04(["a", "b"]);
    JSONValue[string] extEntry;
    extEntry["id"] = JSONValue("middleware.test.v1");
    extDocument.object["extensions"] = JSONValue([JSONValue(extEntry)]);
    auto finalLog2 = log;
    Contract04McpPlan[string] plans2;
    plans2["mcp.a.v1"] = mcpPlan(log, "a");
    plans2["mcp.b.v1"] = mcpPlan(log, "b");
    try {
        Contract04Assembler.assembleBytes(cast(const(ubyte)[]) stringify(extDocument),
            bindings04(mcpServers: plans2, installer: installer04(log, true, false)));
        check04(false, "extension activation failure escaped");
    } catch (Contract04ConfigException error) {
        check04(error.primaryCode() == "CONFIG_EXTENSION_UNRESOLVED",
            "activation primary code: " ~ error.primaryCode());
    }
    auto extEvents = log.snapshot();
    string[] expectedExt = ["plan:middleware.test.v1", "verify:middleware.test.v1",
        "open:a", "open:b", "install:middleware.test.v1", "activate:middleware.test.v1",
        "cleanup:middleware.test.v1", "close:b", "close:a"];
    check04(extEvents.length == expectedExt.length, "extension event count " ~ to!string(extEvents));
    foreach (i, text; expectedExt) {
        check04(extEvents[i] == text, "extension event " ~ to!string(i) ~ ": " ~ extEvents[i]);
    }
    tests++;

    // 3. Unsupported required extension preflight before any open.
    log = new EventLog();
    Contract04McpPlan[string] plans3;
    plans3["mcp.a.v1"] = mcpPlan(log, "a");
    plans3["mcp.b.v1"] = mcpPlan(log, "b");
    auto unsupportedBindings = bindings04(mcpServers: plans3);
    unsupportedBindings.supportsExtension = (string id) { return false; };
    try {
        Contract04Assembler.assembleBytes(cast(const(ubyte)[]) stringify(extDocument),
            unsupportedBindings);
        check04(false, "missing extension not rejected");
    } catch (Contract04ConfigException error) {
        check04(error.primaryCode() == "CONFIG_EXTENSION_UNSUPPORTED",
            "preflight missing extension: " ~ error.primaryCode());
    }
    check04(log.snapshot().length == 0, "no transports opened before complete preflight");
    tests++;

    // 4. Borrowed resources untouched; repeated/concurrent releases close once.
    log = new EventLog();
    Contract04McpPlan[string] plans4;
    plans4["mcp.a.v1"] = mcpPlan(log, "a");
    plans4["mcp.b.v1"] = new Contract04McpPlan(
        new Contract04McpServerBinding("b.v1", "mcp.b.v1",
            ["tools.list", "tools.call"], new Object()));
    auto successful = Contract04Assembler.assembleBytes(
        cast(const(ubyte)[]) stringify(doc), bindings04(mcpServers: plans4));
    check04(successful.revision.length == 64 && successful.definitionDigest.length == 64,
        "run revision pinned");
    check04(successful.run(Session("revision"), "go").output == "done", "assembly runs");
    successful.close();
    successful.release();
    successful.dispose();
    check04(log.snapshot().length == 2 &&
        log.snapshot()[0] == "open:a" && log.snapshot()[1] == "close:a",
        "borrowed untouched; repeated release closes once: " ~ to!string(log.snapshot()));
    bool closedRejected = false;
    try {
        successful.run(Session("closed"), "go");
    } catch (PraxoError error) {
        closedRejected = error.code == "AGENT_INVALID_OPTIONS";
    }
    check04(closedRejected, "released handle cannot run");
    tests++;

    // 5. Bounded open timeout; late resource still closed once.
    log = new EventLog();
    Contract04McpPlan[string] plans5;
    plans5["mcp.a.v1"] = new Contract04McpPlan(
        new Contract04McpServerBinding("a.v1", "mcp.a.v1", ["tools.list", "tools.call"]),
        () {
            Thread.sleep(40.msecs);
            return cast(Object) new ResBox04("late");
        },
        (Object resource) {
            auto box = cast(ResBox04) resource;
            log.add("late-close:" ~ (box !is null ? box.label : "?"));
        });
    try {
        Contract04Assembler.assembleBytes(
            cast(const(ubyte)[]) stringify(withServers04(["a"])),
            bindings04(mcpServers: plans5), false, false, null, 0,
            5.msecs, 5.msecs);
        check04(false, "unbounded open not rejected");
    } catch (Contract04ConfigException error) {
        check04(error.primaryCode() == "CONFIG_BINDING_UNRESOLVED", "open timeout primary");
        bool incomplete = false;
        foreach (diag; error.cleanupDiagnostics) {
            if (diag.code == "CONFIG_CLEANUP_INCOMPLETE") incomplete = true;
        }
        check04(incomplete, "bounded open and cleanup timeout");
    }
    Thread.sleep(90.msecs);
    auto lateEvents = log.snapshot();
    check04(lateEvents.length == 1 && lateEvents[0] == "late-close:late",
        "late owned resource reaped once: " ~ to!string(lateEvents));
    tests++;

    // 6. Bounded teardown never duplicates close.
    log = new EventLog();
    Contract04McpPlan[string] plans6;
    plans6["mcp.a.v1"] = new Contract04McpPlan(
        new Contract04McpServerBinding("a.v1", "mcp.a.v1", ["tools.list", "tools.call"]),
        () { return cast(Object) new ResBox04("a"); },
        (Object resource) {
            log.add("close");
            Thread.sleep(40.msecs);
        });
    auto bounded = Contract04Assembler.assembleBytes(
        cast(const(ubyte)[]) stringify(withServers04(["a"])),
        bindings04(mcpServers: plans6), false, false, null, 0,
        1000.msecs, 5.msecs);
    auto diag1 = bounded.close();
    bool teardownIncomplete = false;
    foreach (diag; diag1) if (diag.code == "CONFIG_CLEANUP_INCOMPLETE") teardownIncomplete = true;
    check04(teardownIncomplete, "bounded teardown diagnostics");
    auto diag2 = bounded.close();
    Thread.sleep(90.msecs);
    check04(log.snapshot().length == 1 && log.snapshot()[0] == "close",
        "timed out close never duplicated: " ~ to!string(log.snapshot()));
    tests++;

    // 7. Assembly-time tool identity snapshot.
    long original = 0;
    long replaced = 0;
    auto registry = new Registry();
    Tool currentTool = new FuncTool("read", "", (JSONValue args) {
        original++;
        return JSONValue("old");
    });
    registry.register(currentTool);
    auto frozen = Contract04Assembler.assembleBytes(
        cast(const(ubyte)[]) stringify(minimal04(["read"])),
        bindings04(model: oneTool04("read"), tool: (string name, string binding) {
            return currentTool;
        }));
    currentTool = new FuncTool("read", "", (JSONValue args) {
        replaced++;
        return JSONValue("new");
    });
    frozen.run(Session("frozen"), "go");
    check04(original == 1 && replaced == 0, "assembly-time tool identity snapshot");
    frozen.close();
    tests++;

    // 8. Strict numeric validation and nested non-finite rejection.
    foreach (field; ["maxSteps", "timeoutMs"]) {
        foreach (token; ["true", "0", "-1", "1.5", "2147483648"]) {
            auto definition = minimal04();
            string raw = stringify(definition);
            if (field == "maxSteps") {
                raw = raw.replace("\"governance\":", "\"limits\":{\"maxSteps\":" ~ token ~ "},\"governance\":");
            } else {
                raw = raw.replace("\"adapter\":", "\"timeoutMs\":" ~ token ~ ",\"adapter\":");
            }
            auto diagnostics = validateContract04(raw);
            bool schemaInvalid = false;
            foreach (diag; diagnostics) if (diag.code == "CONFIG_SCHEMA_INVALID") schemaInvalid = true;
            check04(schemaInvalid, "strict numeric " ~ field ~ "/" ~ token);
        }
    }
    foreach (token; ["NaN", "Infinity", "-Infinity", "1e999", "999999999999999999999999"]) {
        auto definition = minimal04();
        string raw = stringify(definition);
        string injected = "\"extensions\":[{\"id\":\"middleware.test.v1\",\"config\":{\"nested\":[" ~ token ~ "]}],\"agent\":";
        raw = raw.replace("\"agent\":", injected);
        auto diagnostics = validateContract04(raw);
        bool jsonInvalid = false;
        foreach (diag; diagnostics) if (diag.code == "CONFIG_JSON_INVALID") jsonInvalid = true;
        check04(jsonInvalid, "nested invalid numeric token " ~ token);
    }
    string oversizedText = replicate(" ", 1 << 20).idup ~ " ";
    auto oversized = validateContract04(oversizedText);
    bool tooLarge = false;
    foreach (diag; oversized) if (diag.code == "CONFIG_JSON_TOO_LARGE") tooLarge = true;
    check04(tooLarge, "bounded UTF-8 input");
    tests++;

    writeln("SPEC04 config lifecycle/strictness tests=", tests, " passed");
}
