module spec04.configuration;

import std.algorithm : canFind;
import std.conv : to;
import std.file : read;
import std.stdio : writeln;
import std.string : replace;

import praxo.agent : FuncTool, Model, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Session;
import praxo.contract04.config_assembly : Contract04Assembler;
import praxo.contract04.config_schema : Contract04Diagnostic;
import praxo.contract04.config_types : Contract04AssemblyHandle,
    Contract04ConfigException, Contract04McpAbsentException, Contract04McpPlan,
    Contract04McpServerBinding, Contract04Policy;
import praxo.contract04.config_validate : validateContract04;
import praxo.contract04.json_strict : mergeJsonObject;
import praxo.experimental.portable_shared_config : legacyLoad = load,
    PortableSharedError, SharedBindings;
import praxo.experimental.portable_shared_validation : validateText;

import spec04.support;

void configurationSuite() {
    auto manifest = configManifestFixture();
    int count = 0;
    int behavioral = 0;
    string[] requiredPairs;
    string[] observedPairs;
    foreach (item; getArray(manifest, "cases")) {
        string file = getString(item, "file");
        string path = specRoot04() ~ "/portable-config/" ~ file;
        string raw = cast(string) cast(char[]) read(path);
        string promoted = promote04(raw);
        const(ubyte)[] bytes = cast(const(ubyte)[]) promoted;
        bool allowNoPolicy = getBool(item, "hostAllowNoPolicy", false);
        Contract04AssemblyHandle handle;
        Contract04Diagnostic[] diagnostics;
        try {
            handle = Contract04Assembler.assembleBytes(bytes, bindings04(), allowNoPolicy);
        } catch (Contract04ConfigException error) {
            diagnostics = error.diagnostics.dup;
        }
        string[] keys;
        foreach (diag; diagnostics) keys ~= diag.stage ~ "/" ~ diag.code;
        observedPairs ~= keys;
        check04((handle !is null) == getBool(item, "valid", false),
            file ~ " assembly mismatch " ~ (keys.length > 0 ? keys[0] : ""));
        foreach (expected; getArray(item, "expect")) {
            string key = getString(expected, "stage") ~ "/" ~ getString(expected, "code");
            requiredPairs ~= key;
            check04(keys.canFind(key), file ~ " missing " ~ key);
        }
        if (handle !is null) {
            auto runResult = handle.run(Session("manifest"), "go");
            check04(runResult.output == "done", file ~ " valid native run");
            handle.close();

            auto document = parse(promoted);
            auto agentSpec = get(document, "agent");
            string[] declaredNames;
            foreach (toolDef; getArray(agentSpec, "tools")) {
                declaredNames ~= getString(toolDef, "name");
            }
            auto scopeNode = get(get(agentSpec, "governance"), "toolScope");
            auto mode = getString(scopeNode, "mode");
            string[] allowed;
            if (mode == "named") allowed = getStrArray(scopeNode, "names");
            else if (mode == "none") allowed = [];
            else allowed = declaredNames;
            if (allowed.length > 0) {
                foreach (deny; [false, true]) {
                    auto docCopy = parse(promoted);
                    auto policySpec = get(get(agentSpec, "governance"), "policy");
                    string bindingId = getString(policySpec, "binding");
                    if (bindingId is null) bindingId = "policy.read.v1";
                    JSONValue[string] policyObj;
                    policyObj["mode"] = JSONValue("required");
                    policyObj["binding"] = JSONValue(bindingId);
                    JSONValue[string] govPatch;
                    govPatch["policy"] = JSONValue(policyObj);
                    JSONValue[string] agentPatch;
                    agentPatch["governance"] = JSONValue(govPatch);
                    JSONValue[string] patch;
                    patch["agent"] = JSONValue(agentPatch);
                    mergeJsonObject(docCopy, JSONValue(patch));
                    auto effectsBox = new EffectsBox();
                    Contract04Policy chosen = deny ? denyToolsPolicy04() : allowPolicy04();
                    auto host = bindings04(
                        model: oneTool04(allowed[0]),
                        policy: chosen,
                        tool: (string name, string binding) {
                            return cast(Tool) new FuncTool(name, name,
                                (JSONValue args) {
                                    effectsBox.inc();
                                    return JSONValue("ok");
                                });
                        });
                    auto loaded = Contract04Assembler.assembleBytes(
                        cast(const(ubyte)[]) stringify(docCopy), host);
                    string code;
                    try {
                        loaded.run(Session("allow-deny"), "go");
                    } catch (PraxoError error) {
                        code = error.code;
                    }
                    check04(effectsBox.value == (deny ? 0 : 1) &&
                        (deny ? code == "AGENT_POLICY_DENIED" : code is null),
                        "manifest real allow/deny");
                    loaded.close();
                    behavioral++;
                }
            }
        }
        count++;
    }
    check04(count == 40, "manifest case count");
    foreach (required; requiredPairs) {
        check04(observedPairs.canFind(required), "missing observed diagnostic " ~ required);
    }

    auto sharedFixture = configurationFixture();
    int scenarios = 0;
    foreach (item; getArray(sharedFixture, "cases")) {
        auto document = copy04(get(sharedFixture, "document"));
        auto server = copy04(getArray(document, "mcpServers")[0]);
        if (hasKey(item, "required")) server.object["required"] = copy04(get(item, "required"));
        if (hasKey(item, "inlineCommand")) server.object["command"] = copy04(get(item, "inlineCommand"));
        JSONValue[] servers = [server];
        document.object["mcpServers"] = JSONValue(servers);
        auto bindingObj = get(sharedFixture, "binding");
        string bindingId = getString(bindingObj, "id");
        string bindingValue = getString(bindingObj, "binding");
        string[] bindingCaps = getStrArray(bindingObj, "capabilities");
        string mode = getString(item, "bindings");
        auto mcpPlanner = (string id, string binding) {
            if (mode == "absent") throw new Contract04McpAbsentException();
            string bind = mode == "mismatched" ? "mcp.other.v1" : bindingValue;
            string[] caps = mode == "missing-capability" ? ["tools.list"] : bindingCaps;
            return new Contract04McpPlan(new Contract04McpServerBinding(bindingId, bind, caps));
        };
        auto scenarioBindings = bindings04(mcpPlanner: mcpPlanner);
        if (hasKey(item, "hostCapabilities")) {
            scenarioBindings.capabilities = getStrArray(item, "hostCapabilities");
        }
        string installed = hasKey(item, "installedContract")
            ? getString(item, "installedContract") : null;
        string decision = "accepted";
        string[] skipped;
        try {
            auto handle = Contract04Assembler.assembleBytes(
                cast(const(ubyte)[]) stringify(document),
                scenarioBindings, false, false, installed);
            skipped = handle.report.skippedMcpServers.dup;
            handle.close();
        } catch (Contract04ConfigException error) {
            switch (error.primaryCode()) {
                case "CONFIG_SCHEMA_INVALID":
                    decision = "schema-denied";
                    break;
                case "CONFIG_CONTRACT_UNSUPPORTED":
                    decision = "contract-denied";
                    break;
                case "CONFIG_CAPABILITY_UNSUPPORTED":
                    decision = "capability-denied";
                    break;
                default:
                    decision = "binding-denied";
                    break;
            }
        }
        JSONValue[string] observed;
        observed["decision"] = JSONValue(decision);
        JSONValue[] skippedValues;
        foreach (s; skipped) skippedValues ~= JSONValue(s);
        observed["skipped"] = JSONValue(skippedValues);
        equal04(JSONValue(observed), get(item, "expect"), getString(item, "id"));
        scenarios++;
    }
    check04(scenarios == 8, "configuration scenario count");

    string minimalText = stringify(minimal04());
    string oldText = minimalText.replace("0.4.0", "0.3.0");
    check04(validateText(oldText, false).length == 0,
        "legacy 0.3.0 schema accepts 0.3.0 document");
    long legacyModelCalls = 0;
    SharedBindings legacyBindings;
    legacyBindings.model = (string adapter, string name) {
        legacyModelCalls++;
        return cast(Model) new StaticModel04("done");
    };
    legacyBindings.tool = (string name, string binding) {
        return cast(Tool) new FuncTool(name, name, (JSONValue args) { return args; });
    };
    legacyBindings.policy = (string binding) { return allowPolicy04(); };
    legacyBindings.capabilities = ["final-tool-reauthorization"];
    auto legacyOptions = legacyLoad(oldText, legacyBindings);
    check04(legacyOptions !is null && legacyModelCalls == 1,
        "legacy 0.3.0 loader accepts 0.3.0 document");
    legacyModelCalls = 0;
    bool legacyRejected = false;
    try {
        legacyLoad(minimalText, legacyBindings);
    } catch (PortableSharedError error) {
        legacyRejected = error.code == "CONFIG_CONTRACT_UNSUPPORTED";
        foreach (diag; error.diagnostics) {
            if (diag.code == "CONFIG_CONTRACT_UNSUPPORTED") legacyRejected = true;
        }
    }
    check04(legacyRejected && legacyModelCalls == 0,
        "legacy 0.3.0 loader rejects 0.4.0 before model resolution");
    bool newRejected = false;
    try {
        Contract04Assembler.assembleBytes(cast(const(ubyte)[]) oldText, bindings04(),
            false, false, "0.3.0");
    } catch (Contract04ConfigException error) {
        newRejected = error.primaryCode() == "CONFIG_CONTRACT_UNSUPPORTED";
    }
    check04(newRejected, "new 0.4.0 loader rejects legacy contract");

    writeln("SPEC04 config manifest=", count, " scenarios=", scenarios,
        " manifest allow/deny runs=", behavioral, " legacy-isolation=1 passed");
}
