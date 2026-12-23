module portable_shared_config_tests;

import std.algorithm : canFind;
import std.array : replicate;
import std.file : exists, read;
import std.string : replace;

import praxo.agent : Agent, AgentOptions, FuncTool, Model, Tool;
import praxo.errors : PraxoError, errorCode;
import praxo.json : JSONValue, get, getArray, getBool, getString, hasKey, parse;
import praxo.models : Action, Decision, Message, Request, Response, Session, ToolCall, Usage;
import praxo.experimental.portable_shared_config;
import praxo.experimental.portable_shared_validation;

private void check(bool condition, string message) {
    if (!condition) throw new Error(message);
}

private string proposalRoot() {
    if (exists("../../spec/proposals/portable-config")) {
        return "../../spec/proposals/portable-config";
    }
    return "spec/proposals/portable-config";
}

private string readBytes(string path) {
    return cast(string) cast(char[]) read(path);
}

private class ScriptedModel : Model {
    Message[] steps;
    size_t index;

    this(Message[] steps) {
        this.steps = steps;
    }

    Response generate(Request request) {
        auto step = steps[index++];
        return Response(step, Usage());
    }
}

private void testFixtureManifest() {
    const root = proposalRoot();
    foreach (manifestName; ["manifest.json", "mcp-manifest.json"]) {
        auto manifest = parse(readBytes(root ~ "/fixtures/" ~ manifestName));
        foreach (entry; getArray(manifest, "cases")) {
            const file = getString(entry, "file");
            const text = readBytes(root ~ "/" ~ file);
            const allowNoPolicy = hasKey(entry, "hostAllowNoPolicy") &&
                getBool(entry, "hostAllowNoPolicy");
            auto diagnostics = validateText(text, allowNoPolicy);
            if (getBool(entry, "valid")) {
                check(diagnostics.length == 0, file ~ " should be valid, got " ~
                    (diagnostics.length > 0 ? diagnostics[0].code : ""));
            } else {
                check(diagnostics.length > 0, file ~ " should be invalid");
                foreach (expected; getArray(entry, "expect")) {
                    const stage = getString(expected, "stage");
                    const code = getString(expected, "code");
                    bool found;
                    foreach (diagnostic; diagnostics) {
                        if (diagnostic.stage == stage && diagnostic.code == code) found = true;
                    }
                    check(found, file ~ " missing " ~ stage ~ "/" ~ code ~ ", got " ~
                        diagnostics[0].stage ~ "/" ~ diagnostics[0].code);
                }
            }
        }
    }
}

private void expectLoadError(string text, SharedBindings bindings, string code) {
    try {
        load(text, bindings);
        check(false, "expected " ~ code);
    } catch (PortableSharedError error) {
        bool found;
        foreach (diagnostic; error.diagnostics) {
            if (diagnostic.code == code) found = true;
        }
        check(found, "expected " ~ code ~ ", got " ~
            (error.diagnostics.length > 0 ? error.diagnostics[0].code : ""));
    }
}

private void testLoadAndRun() {
    const root = proposalRoot();
    const text = readBytes(root ~ "/example.catalog-read.json");
    long calls;
    auto tool = new FuncTool("catalog.lookup", "lookup",
        delegate JSONValue(JSONValue arguments) {
            calls++;
            return parse(`{"ok":true}`);
        });
    auto model = new ScriptedModel([
        Message.assistant("", [
            ToolCall("call-1", "catalog.lookup", parse(`{"id":"x"}`))
        ]),
        Message.assistant("done")
    ]);
    Decision delegate(Action) allowPolicy = delegate Decision(Action action) {
        return Decision(true, "");
    };
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.tool = delegate Tool(string name, string binding) { return tool; };
    bindings.policy = delegate Policy(string binding) {
        return allowPolicy;
    };
    bindings.capabilities = ["final-tool-reauthorization"];
    auto options = load(text, bindings);
    check(options.maxSteps == 8, "default maxSteps");
    check(options.allowedTools.length == 1 &&
        options.allowedTools[0] == "catalog.lookup", "named scope");
    auto result = (new Agent(options)).run(Session("s"), "go");
    check(result.output == "done", "agent output");
    check(calls == 1, "tool called once");
}

private void testPolicyDenialDoesNotCallTool() {
    const root = proposalRoot();
    const text = readBytes(root ~ "/example.catalog-read.json");
    long calls;
    auto tool = new FuncTool("catalog.lookup", "lookup",
        delegate JSONValue(JSONValue arguments) {
            calls++;
            return parse(`{"ok":true}`);
        });
    auto model = new ScriptedModel([
        Message.assistant("", [
            ToolCall("call-1", "catalog.lookup", parse(`{"id":"x"}`))
        ])
    ]);
    Decision delegate(Action) denyPolicy = delegate Decision(Action action) {
        return Decision(false, "denied");
    };
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.tool = delegate Tool(string name, string binding) { return tool; };
    bindings.policy = delegate Policy(string binding) {
        return denyPolicy;
    };
    bindings.capabilities = ["final-tool-reauthorization"];
    auto options = load(text, bindings);
    try {
        (new Agent(options)).run(Session("s"), "go");
        check(false, "expected policy denial");
    } catch (PraxoError error) {
        check(errorCode(error) == "POLICY_ERROR", "policy denial code");
    }
    check(calls == 0, "denied tool not called");
}

private void testInvalidDoesNotBind() {
    const text = readBytes(proposalRoot() ~ "/semantics/named-undeclared-tool.json");
    long modelCalls;
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) {
        modelCalls++;
        return new ScriptedModel([]);
    };
    expectLoadError(text, bindings, "CONFIG_SCOPE_UNKNOWN_TOOL");
    check(modelCalls == 0, "invalid config does not bind model");
}

private void testContractAndCeiling() {
    const root = proposalRoot();
    const text = readBytes(root ~ "/example.catalog-read.json");
    expectLoadError(text.replace("0.3.0", "9.9.9"), SharedBindings.init,
        "CONFIG_CONTRACT_UNSUPPORTED");
    const noLimits = readBytes(root ~ "/valid/all-registered.json");
    SharedLoadOptions options;
    options.maxStepsCeiling = 4;
    try {
        load(noLimits, SharedBindings.init, options);
        check(false, "expected ceiling rejection");
    } catch (PortableSharedError error) {
        check(error.diagnostics[0].code == "CONFIG_MAX_STEPS_CEILING", "ceiling code");
    }
}

private void testInputBounds() {
    auto large = validateText(replicate(" ", SharedMaxInputBytes + 1));
    check(large.length == 1 && large[0].code == "CONFIG_INPUT_TOO_LARGE",
        "input size limit");
    auto deep = validateText(replicate("[", SharedMaxDepth + 1) ~
        replicate("]", SharedMaxDepth + 1));
    check(deep.length == 1 && deep[0].code == "CONFIG_INPUT_TOO_DEEP", "depth limit");
}

private void testModelHintsForwarded() {
    const text = readBytes(proposalRoot() ~ "/example.catalog-read.json");
    auto model = new ScriptedModel([]);
    ModelHints captured;
    bool used;
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.modelWithHints = delegate Model(string adapter, string name,
            ModelHints hints) {
        captured = hints;
        used = true;
        return model;
    };
    bindings.tool = delegate Tool(string name, string binding) {
        return new FuncTool(name, "lookup",
            delegate JSONValue(JSONValue arguments) { return parse(`{}`); });
    };
    bindings.policy = delegate Policy(string binding) {
        return delegate Decision(Action action) { return Decision(true, ""); };
    };
    bindings.capabilities = ["final-tool-reauthorization"];
    load(text, bindings);
    check(used, "modelWithHints used");
    check(captured.baseUrl == "https://models.example.com/v1", "base url hint");
    check(captured.credentialEnv == "PRAXO_API_KEY", "credential hint");
    check(captured.timeoutMs == 30000, "timeout hint");
}

private void testExtensionInstallerOrder() {
    const text = readBytes(proposalRoot() ~ "/valid/with-extensions.json");
    auto model = new ScriptedModel([]);
    string[] events;
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.policy = delegate Policy(string binding) {
        return delegate Decision(Action action) { return Decision(true, ""); };
    };
    bindings.extensionPlan = delegate ExtensionPlan(string id, JSONValue config) {
        events ~= "plan:" ~ id;
        return ExtensionPlan(id, "1.0.0", "sha256:test", []);
    };
    bindings.extensionInstall = delegate bool(ExtensionPlan plan) {
        events ~= "install:" ~ plan.id;
        return true;
    };
    bindings.extensionActivate = delegate bool(ExtensionPlan plan) {
        events ~= "activate:" ~ plan.id;
        return true;
    };
    load(text, bindings);
    check(events == [
        "plan:middleware.pii-redaction.v1",
        "plan:memory.vector.v1",
        "install:middleware.pii-redaction.v1",
        "activate:middleware.pii-redaction.v1",
        "install:memory.vector.v1",
        "activate:memory.vector.v1"
    ], "all plans then install then activate");
}

private void testExtensionFailureCleanup() {
    const text = readBytes(proposalRoot() ~ "/valid/with-extensions.json");
    auto model = new ScriptedModel([]);
    string[] events;
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.policy = delegate Policy(string binding) {
        return delegate Decision(Action action) { return Decision(true, ""); };
    };
    bindings.extensionPlan = delegate ExtensionPlan(string id, JSONValue config) {
        events ~= "plan:" ~ id;
        return ExtensionPlan(id, "1.0.0", "sha256:test", []);
    };
    bindings.extensionInstall = delegate bool(ExtensionPlan plan) {
        events ~= "install:" ~ plan.id;
        return plan.id != "memory.vector.v1";
    };
    bindings.extensionActivate = delegate bool(ExtensionPlan plan) {
        events ~= "activate:" ~ plan.id;
        return true;
    };
    bindings.extensionCleanup = delegate bool(ExtensionPlan plan) {
        events ~= "cleanup:" ~ plan.id;
        return true;
    };
    expectLoadError(text, bindings, "CONFIG_EXTENSION_UNRESOLVED");
    check(events.canFind("cleanup:middleware.pii-redaction.v1"),
        "failed extension cleans up activated value");
}

private void testExtensionRequiredOptional() {
    const text = readBytes(proposalRoot() ~ "/valid/with-extensions.json");
    auto model = new ScriptedModel([]);
    {
        SharedBindings bindings;
        bindings.model = delegate Model(string adapter, string name) { return model; };
        bindings.policy = delegate Policy(string binding) {
            return delegate Decision(Action action) { return Decision(true, ""); };
        };
        bindings.extensionPlan = delegate ExtensionPlan(string id, JSONValue config) {
            if (id == "middleware.pii-redaction.v1")
                throw new Exception("plan failed");
            return ExtensionPlan(id, "", "", []);
        };
        bindings.extensionInstall = delegate bool(ExtensionPlan plan) { return true; };
        bindings.extensionActivate = delegate bool(ExtensionPlan plan) { return true; };
        expectLoadError(text, bindings, "CONFIG_EXTENSION_UNSUPPORTED");
    }
    {
        string[] events;
        SharedBindings bindings;
        bindings.model = delegate Model(string adapter, string name) { return model; };
        bindings.policy = delegate Policy(string binding) {
            return delegate Decision(Action action) { return Decision(true, ""); };
        };
        bindings.extensionPlan = delegate ExtensionPlan(string id, JSONValue config) {
            if (id == "memory.vector.v1") throw new Exception("plan failed");
            return ExtensionPlan(id, "", "", []);
        };
        bindings.extensionInstall = delegate bool(ExtensionPlan plan) {
            events ~= "install:" ~ plan.id;
            return true;
        };
        bindings.extensionActivate = delegate bool(ExtensionPlan plan) {
            events ~= "activate:" ~ plan.id;
            return true;
        };
        load(text, bindings);
        check(events == [
            "install:middleware.pii-redaction.v1",
            "activate:middleware.pii-redaction.v1"
        ], "optional plan failure skipped");
    }
    {
        string[] resolved;
        SharedBindings bindings;
        bindings.model = delegate Model(string adapter, string name) { return model; };
        bindings.policy = delegate Policy(string binding) {
            return delegate Decision(Action action) { return Decision(true, ""); };
        };
        bindings.extensions = [
            "middleware.pii-redaction.v1",
            "memory.vector.v1"
        ];
        bindings.extension = delegate bool(string id, JSONValue config) {
            resolved ~= id;
            return true;
        };
        load(text, bindings);
        check(resolved == [
            "middleware.pii-redaction.v1",
            "memory.vector.v1"
        ], "resolver fallback when installer absent");
    }
}

private void testMcpBinding() {
    const root = proposalRoot();
    const text = readBytes(root ~ "/valid/with-mcp-servers.json");
    auto model = new ScriptedModel([]);
    Decision delegate(Action) allowPolicy = delegate Decision(Action action) {
        return Decision(true, "");
    };
    SharedBindings bindings;
    bindings.model = delegate Model(string adapter, string name) { return model; };
    bindings.tool = delegate Tool(string name, string binding) {
        return new FuncTool(name, "lookup",
            delegate JSONValue(JSONValue arguments) { return parse(`{}`); });
    };
    bindings.policy = delegate Policy(string binding) { return allowPolicy; };
    bindings.capabilities = ["final-tool-reauthorization"];
    expectLoadError(text, bindings, "CONFIG_BINDING_UNRESOLVED");
    bool matched;
    bindings.mcpServer = delegate MCPServerBinding(string id, string binding) {
        if (id == "calendar.calendar-read.v1" && binding == "calendar.remote.v1") {
            matched = true;
            return MCPServerBinding(id, binding, ["tools.list", "tools.call"]);
        }
        return MCPServerBinding.init;
    };
    load(text, bindings);
    check(matched, "MCP binding factory should be called");
    const optional = readBytes(root ~ "/valid/with-mcp-servers.json")
        .replace("\"required\": true", "\"required\": false");
    SharedBindings optionalBindings = bindings;
    optionalBindings.mcpServer = null;
    load(optional, optionalBindings);
}

void runPortableSharedConfigTests() {
    testFixtureManifest();
    testMcpBinding();
    testLoadAndRun();
    testPolicyDenialDoesNotCallTool();
    testInvalidDoesNotBind();
    testContractAndCeiling();
    testInputBounds();
    testModelHintsForwarded();
    testExtensionInstallerOrder();
    testExtensionFailureCleanup();
    testExtensionRequiredOptional();
}
