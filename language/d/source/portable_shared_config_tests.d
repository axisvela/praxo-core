module portable_shared_config_tests;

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
    auto manifest = parse(readBytes(root ~ "/fixtures/manifest.json"));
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

void runPortableSharedConfigTests() {
    testFixtureManifest();
    testLoadAndRun();
    testPolicyDenialDoesNotCallTool();
    testInvalidDoesNotBind();
    testContractAndCeiling();
    testInputBounds();
}
