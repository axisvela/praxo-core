module spec04.support;

import std.algorithm : canFind;
import std.conv : to;
import std.file : exists, getcwd, read, readText;
import std.path : dirName;
import std.process : environment;
import std.string : replace, split;

import praxo.agent : FuncTool, Model, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, equals, get, getArray, getBool, getInt,
    getString, hasKey, parse, stringify;
import praxo.models : Action, Decision, Message, Request, Response, Session,
    ToolCall, Usage;
import praxo.contract04.config_schema : Contract04Diagnostic;
import praxo.contract04.config_types : Contract04Bindings, Contract04ConfigException,
    Contract04ExtensionInstaller, Contract04ExtensionPlan, Contract04McpPlan,
    Contract04McpServerBinding, Contract04ModelBinding, Contract04ModelHints,
    Contract04Policy, Contract04PolicyBinding, Contract04ToolBinding;
import praxo.contract04.json_strict : copyContractJson, mergeJsonObject;

immutable string GOVERNANCE_FIXTURE_FILE = "governance.json";
immutable string CONFIGURATION_FIXTURE_FILE = "configuration.json";
immutable string CONFIG_MANIFEST_FIXTURE_FILE = "config-manifest.json";
immutable string DELEGATION_FIXTURE_FILE = "delegation.json";

private string specRootOverrideValue;

void setSpecRootOverride(string root) {
    specRootOverrideValue = root;
}

void check04(bool condition, string message) {
    if (!condition) throw new Exception("SPEC04 check failed: " ~ message);
}

bool isSpecRoot(string path) {
    return path.length > 0 && exists(path ~ "/contract-0.4.0/" ~ GOVERNANCE_FIXTURE_FILE);
}

string specRoot04() {
    if (specRootOverrideValue.length > 0) {
        if (isSpecRoot(specRootOverrideValue)) return specRootOverrideValue;
        if (isSpecRoot(specRootOverrideValue ~ "/spec")) return specRootOverrideValue ~ "/spec";
        throw new Exception("configured PRAXO spec root missing: " ~ specRootOverrideValue);
    }
    auto envRoot = environment.get("PRAXO_SPEC_ROOT", "");
    if (envRoot.length > 0) {
        if (isSpecRoot(envRoot)) return envRoot;
        if (isSpecRoot(envRoot ~ "/spec")) return envRoot ~ "/spec";
        throw new Exception("PRAXO_SPEC_ROOT missing contract-0.4.0: " ~ envRoot);
    }
    string cur = getcwd();
    foreach (i; 0 .. 10) {
        if (isSpecRoot(cur ~ "/spec")) return cur ~ "/spec";
        if (isSpecRoot(cur)) return cur;
        auto parent = dirName(cur);
        if (parent == cur) break;
        cur = parent;
    }
    throw new Exception("active spec fixtures not found from cwd " ~ getcwd());
}

string portableRoot04() {
    return specRoot04() ~ "/portable-config";
}

string readText04(string path) {
    return readText(path);
}

const(ubyte)[] readBytes04(string path) {
    return cast(const(ubyte)[]) read(path);
}

JSONValue fixture04(string relativePath) {
    return parse(readText04(specRoot04() ~ "/" ~ relativePath));
}

JSONValue governanceFixture() {
    return fixture04("contract-0.4.0/" ~ GOVERNANCE_FIXTURE_FILE);
}

JSONValue configurationFixture() {
    return fixture04("contract-0.4.0/" ~ CONFIGURATION_FIXTURE_FILE);
}

JSONValue configManifestFixture() {
    return fixture04("contract-0.4.0/" ~ CONFIG_MANIFEST_FIXTURE_FILE);
}

JSONValue delegationFixture() {
    return fixture04("contract-0.4.0/" ~ DELEGATION_FIXTURE_FILE);
}

JSONValue copy04(JSONValue value) {
    return copyContractJson(value);
}

bool equal04(JSONValue left, JSONValue right, string message) {
    check04(equals(left, right), message ~ ": actual=" ~ stringify(left) ~
        " expected=" ~ stringify(right));
    return true;
}

string promote04(string text) {
    return text.replace("\"contractVersion\": \"0.3.0\"",
        "\"contractVersion\": \"0.4.0\"");
}

string[] strArray(JSONValue value) {
    string[] outList;
    if (value.type == JSONType.array) {
        foreach (item; value.array) {
            if (item.type == JSONType.string) outList ~= item.str;
        }
    }
    return outList;
}

string[] getStrArray(JSONValue node, string key) {
    return strArray(get(node, key));
}

string optString(JSONValue node, string key, string fallback = null) {
    auto value = get(node, key);
    return value.type == JSONType.string ? value.str : fallback;
}

class ScriptModel04 : Model {
    JSONValue[] script;
    Message[][] history;
    Request[] requests;
    size_t calls = 0;

    this(JSONValue scriptValue) {
        if (scriptValue.type != JSONType.array) throw new Exception("script must be array");
        foreach (item; scriptValue.array) script ~= copy04(item);
    }

    Response generate(Request request) {
        history ~= request.messages.dup;
        requests ~= request;
        if (calls >= script.length) throw new Exception("script exhausted");
        auto item = script[calls++];
        ToolCall[] callsList;
        foreach (raw; getArray(item, "toolCalls")) {
            callsList ~= ToolCall(getString(raw, "id"), getString(raw, "name"),
                copy04(get(raw, "arguments")));
        }
        auto content = getString(item, "content");
        return Response(Message.assistant(content is null ? "" : content, callsList), Usage());
    }
}

ScriptModel04 oneTool04(string name) {
    auto script = parse(`[{"toolCalls":[{"id":"c1","name":"read","arguments":{"text":"hello"}}]},{"content":"done"}]`);
    script.array[0].object["toolCalls"].array[0].object["name"] = JSONValue(name);
    return new ScriptModel04(script);
}

Decision allow04(Action action) {
    return Decision(true, "");
}

Decision denyTools04(Action action) {
    return Decision(action.kind != "tool.invoke", "denied");
}

Contract04Policy allowPolicy04() {
    Contract04Policy policy = (Action action) { return allow04(action); };
    return policy;
}

Contract04Policy denyToolsPolicy04() {
    Contract04Policy policy = (Action action) { return denyTools04(action); };
    return policy;
}

class ResBox04 {
    string label;

    this(string label) {
        this.label = label;
    }
}

class EventLog {
    private Object lockObj = new Object;
    string[] items;

    void add(string text) {
        synchronized (lockObj) {
            items ~= text;
        }
    }

    string[] snapshot() {
        synchronized (lockObj) {
            return items.dup;
        }
    }
}

Contract04ExtensionInstaller installer04(EventLog log = null,
        bool failActivate = false, bool failCleanup = false) {
    auto inst = new Contract04ExtensionInstaller();
    inst.plan = (string id, JSONValue config) {
        if (log !is null) log.add("plan:" ~ id);
        return new Contract04ExtensionPlan(id);
    };
    inst.verify = (Contract04ExtensionPlan plan) {
        if (log !is null) log.add("verify:" ~ plan.id);
        return true;
    };
    inst.install = (Contract04ExtensionPlan plan) {
        if (log !is null) log.add("install:" ~ plan.id);
        return cast(Object) new ResBox04(plan.id);
    };
    inst.activate = (Object resource) {
        auto box = cast(ResBox04) resource;
        auto text = box !is null ? box.label : "?";
        if (log !is null) log.add("activate:" ~ text);
        if (failActivate) throw new Exception("activation failed");
    };
    inst.cleanup = (Object resource) {
        auto box = cast(ResBox04) resource;
        auto text = box !is null ? box.label : "?";
        if (log !is null) log.add("cleanup:" ~ text);
        if (failCleanup) throw new Exception("cleanup failed");
    };
    return inst;
}

class EffectsBox {
    long value = 0;
    long inc() { return ++value; }
}

Contract04Bindings bindings04(Model model = null,
        Contract04Policy policy = null,
        Contract04ToolBinding tool = null,
        Contract04McpPlan delegate(string, string) mcpPlanner = null,
        Contract04McpPlan[string] mcpServers = null,
        string[] capabilities = null,
        Contract04ExtensionInstaller installer = null,
        string[] effects = null) {
    auto b = new Contract04Bindings();
    Model boundModel = model;
    if (boundModel is null) boundModel = new StaticModel04("done");
    b.model = (string adapter, string name, Contract04ModelHints hints) { return boundModel; };
    if (tool !is null) {
        b.tool = tool;
    } else {
        b.tool = (string name, string binding) {
            return cast(Tool) new FuncTool(name, name, (JSONValue args) { return args; });
        };
    }
    auto chosenPolicy = policy;
    b.policy = (string binding) {
        if (chosenPolicy !is null) return chosenPolicy;
        return allowPolicy04();
    };
    b.capabilities = capabilities is null ? ["final-tool-reauthorization"] : capabilities.dup;
    if (mcpPlanner !is null) {
        b.mcpPlanner = mcpPlanner;
    } else if (mcpServers !is null) {
        b.mcpServers = mcpServers;
    } else {
        b.mcpPlanner = (string id, string binding) {
            return new Contract04McpPlan(new Contract04McpServerBinding(id, binding,
                ["tools.list", "tools.call", "tools.read"]));
        };
    }
    b.supportsExtension = (string id) { return true; };
    b.extensionInstaller = installer is null ? installer04() : installer;
    return b;
}

class StaticModel04 : Model {
    private string content;
    this(string content) { this.content = content; }
    Response generate(Request request) {
        return Response(Message.assistant(content), Usage());
    }
}

JSONValue minimal04(string[] tools = null) {
    JSONValue[string] model;
    model["adapter"] = JSONValue("fixture");
    model["model"] = JSONValue("fixture");
    JSONValue[string] policy;
    policy["mode"] = JSONValue("required");
    policy["binding"] = JSONValue("policy.read.v1");
    JSONValue[string] scopeObj;
    scopeObj["mode"] = JSONValue("all-registered");
    JSONValue[string] governance;
    governance["policy"] = JSONValue(policy);
    governance["toolScope"] = JSONValue(scopeObj);
    JSONValue[] toolDefs;
    foreach (name; tools) {
        JSONValue[string] def;
        def["name"] = JSONValue(name);
        def["binding"] = JSONValue("tool." ~ name ~ ".v1");
        toolDefs ~= JSONValue(def);
    }
    JSONValue[string] agent;
    agent["model"] = JSONValue(model);
    agent["governance"] = JSONValue(governance);
    agent["tools"] = JSONValue(toolDefs);
    JSONValue[string] doc;
    doc["apiVersion"] = JSONValue("praxo.config/v1");
    doc["contractVersion"] = JSONValue("0.4.0");
    doc["agent"] = JSONValue(agent);
    return JSONValue(doc);
}

string[] limitKeys() {
    return ["childRuns", "modelCalls", "toolCalls"];
}

JSONValue requireObject(JSONValue value, string label) {
    check04(value.type == JSONType.object, label ~ " must be object");
    return value;
}
