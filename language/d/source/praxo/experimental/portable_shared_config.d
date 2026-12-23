module praxo.experimental.portable_shared_config;

import std.algorithm : canFind;

import praxo.agent : AgentOptions, Model, Registry, Tool;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, get, getBool, hasKey;
import praxo.models : Action, Decision;
import praxo.experimental.portable_shared_validation;

alias Policy = Decision delegate(Action);

class PortableSharedError : PraxoError {
    Diagnostic[] diagnostics;

    this(Diagnostic[] diagnostics) {
        super(diagnostics.length > 0 ? diagnostics[0].code : "CONFIG_INVALID",
            "portable config rejected");
        this.diagnostics = diagnostics;
    }
}

struct ModelHints {
    string baseUrl;
    string credentialEnv;
    long timeoutMs;
}

struct ExtensionPlan {
    string id;
    string version_;
    string digest;
    string[] permissions;
}

struct MCPServerBinding {
    string id;
    string binding;
    string[] capabilities;
}

struct SharedBindings {
    Model delegate(string adapter, string model) model;
    Model delegate(string adapter, string model, ModelHints hints) modelWithHints;
    Tool delegate(string name, string binding) tool;
    Policy delegate(string binding) policy;
    string[] capabilities;
    string[] extensions;
    bool delegate(string id, JSONValue config) extension;
    ExtensionPlan delegate(string id, JSONValue config) extensionPlan;
    bool delegate(ExtensionPlan plan) extensionInstall;
    bool delegate(ExtensionPlan plan) extensionActivate;
    bool delegate(ExtensionPlan plan) extensionCleanup;
    MCPServerBinding delegate(string id, string binding) mcpServer;
}

struct SharedLoadOptions {
    long maxStepsCeiling = 0;
    bool hostAllowNoPolicy = false;
}

private Diagnostic configDiag(string stage, string code, string path) {
    return Diagnostic(stage, code, path);
}

private void fail(Diagnostic[] diagnostics) {
    throw new PortableSharedError(diagnostics);
}

private bool hasExtensionSupport(SharedBindings bindings) {
    return bindings.extensionPlan !is null || bindings.extensions.length > 0 ||
        bindings.extension !is null;
}

private struct PendingExtension {
    string id;
    JSONValue config;
    bool hasPlan;
    ExtensionPlan plan;
}

private PendingExtension[] collectExtensions(JSONValue root, SharedBindings bindings) {
    PendingExtension[] pending;
    if (!hasKey(root, "extensions") || !hasExtensionSupport(bindings)) return pending;
    foreach (extension; get(root, "extensions").array) {
        const id = textAt(extension, "id");
        const required = getBool(extension, "required", true);
        const config = get(extension, "config");
        if (bindings.extensionPlan !is null) {
            ExtensionPlan plan;
            bool planFailed;
            try {
                plan = bindings.extensionPlan(id, config);
            } catch (Exception error) {
                planFailed = true;
            }
            if (planFailed) {
                if (required) {
                    fail([configDiag("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                        "extensions")]);
                }
                continue;
            }
            if (plan.id != id) {
                fail([configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                    "extensions")]);
            }
            pending ~= PendingExtension(id, config, true, plan);
            continue;
        }
        if (!bindings.extensions.canFind(id)) {
            if (required) {
                fail([configDiag("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                    "extensions")]);
            }
            continue;
        }
        pending ~= PendingExtension(id, config);
    }
    return pending;
}

private void cleanupExtensions(ExtensionPlan[] plans, SharedBindings bindings) {
    if (bindings.extensionCleanup is null) return;
    foreach_reverse (plan; plans) {
        cast(void) bindings.extensionCleanup(plan);
    }
}

private void runExtensions(PendingExtension[] pending, SharedBindings bindings) {
    ExtensionPlan[] activated;
    foreach (entry; pending) {
        if (entry.hasPlan) {
            if (bindings.extensionInstall is null || !bindings.extensionInstall(entry.plan)) {
                cleanupExtensions(activated, bindings);
                fail([configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                    "extensions")]);
            }
            if (bindings.extensionActivate is null ||
                    !bindings.extensionActivate(entry.plan)) {
                activated ~= entry.plan;
                cleanupExtensions(activated, bindings);
                fail([configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                    "extensions")]);
            }
            activated ~= entry.plan;
        } else if (bindings.extension !is null && !bindings.extension(entry.id, entry.config)) {
            fail([configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED", "extensions")]);
        }
    }
}

AgentOptions load(string text, SharedBindings bindings,
                  SharedLoadOptions options = SharedLoadOptions.init) {
    auto parsed = parseText(text);
    if (parsed.diagnostics.length > 0) fail(parsed.diagnostics);
    auto root = parsed.root;
    auto validation = validateDocument(root, options.hostAllowNoPolicy);
    if (validation.length > 0) fail(validation);
    if (textAt(root, "contractVersion") != SharedContractVersion) {
        fail([configDiag("assembly", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion")]);
    }

    auto agent = get(root, "agent");
    long steps = SharedDefaultMaxSteps;
    if (hasKey(agent, "limits") && hasKey(get(agent, "limits"), "maxSteps")) {
        steps = intAt(get(agent, "limits"), "maxSteps");
    }
    if (options.maxStepsCeiling > 0 && steps > options.maxStepsCeiling) {
        fail([configDiag("assembly", "CONFIG_MAX_STEPS_CEILING",
            "agent.limits.maxSteps")]);
    }

    if (hasKey(agent, "requirements")) {
        foreach (requirement; get(agent, "requirements").array) {
            if (!bindings.capabilities.canFind(requirement.str)) {
                fail([configDiag("assembly", "CONFIG_CAPABILITY_UNSUPPORTED",
                    "agent.requirements")]);
            }
        }
    }

    if (hasKey(root, "mcpServers")) {
        foreach (server; get(root, "mcpServers").array) {
            const identifier = textAt(server, "id");
            const serverBinding = textAt(server, "binding");
            const required = getBool(server, "required", true);
            MCPServerBinding instance;
            if (bindings.mcpServer !is null) {
                instance = bindings.mcpServer(identifier, serverBinding);
            }
            if (instance.id.length == 0 || instance.id != identifier ||
                    instance.binding != serverBinding) {
                if (required) {
                    fail([configDiag("binding", "CONFIG_BINDING_UNRESOLVED",
                        "mcpServers")]);
                }
                continue;
            }
            bool missing;
            if (hasKey(server, "capabilities")) {
                foreach (capability; get(server, "capabilities").array) {
                    if (!instance.capabilities.canFind(capability.str)) {
                        missing = true;
                        break;
                    }
                }
            }
            if (missing) {
                if (required) {
                    fail([configDiag("binding", "CONFIG_BINDING_UNRESOLVED",
                        "mcpServers.capabilities")]);
                }
                continue;
            }
        }
    }

    auto pendingExtensions = collectExtensions(root, bindings);

    auto modelNode = get(agent, "model");
    ModelHints hints;
    hints.baseUrl = textAt(modelNode, "baseUrl");
    hints.credentialEnv = textAt(get(modelNode, "credentials"), "apiKeyEnv");
    if (hasKey(modelNode, "timeoutMs")) hints.timeoutMs = intAt(modelNode, "timeoutMs");
    Model model;
    if (bindings.modelWithHints !is null) {
        model = bindings.modelWithHints(textAt(modelNode, "adapter"),
            textAt(modelNode, "model"), hints);
    } else if (bindings.model !is null) {
        model = bindings.model(textAt(modelNode, "adapter"), textAt(modelNode, "model"));
    }
    if (model is null) {
        fail([configDiag("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model")]);
    }

    string[string] bindingByName;
    string[] declaredNames;
    if (hasKey(agent, "tools")) {
        foreach (tool; get(agent, "tools").array) {
            const name = textAt(tool, "name");
            declaredNames ~= name;
            bindingByName[name] = textAt(tool, "binding");
        }
    }

    auto scopeNode = get(get(agent, "governance"), "toolScope");
    const scopeMode = textAt(scopeNode, "mode");
    string[] allowed;
    if (scopeMode == "named") {
        foreach (name; get(scopeNode, "names").array) allowed ~= name.str;
    } else if (scopeMode == "all-registered") {
        allowed = declaredNames;
    } else if (scopeMode != "none") {
        fail([configDiag("assembly", "CONFIG_SCHEMA_INVALID",
            "agent.governance.toolScope")]);
    }

    auto registry = new Registry();
    foreach (name; allowed) {
        string binding;
        if (name in bindingByName) binding = bindingByName[name];
        Tool tool;
        if (bindings.tool !is null) tool = bindings.tool(name, binding);
        if (tool is null || tool.getName() != name) {
            fail([configDiag("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools")]);
        }
        registry.register(tool);
    }

    auto policyNode = get(get(agent, "governance"), "policy");
    const policyMode = textAt(policyNode, "mode");
    Policy policy;
    if (policyMode == "required") {
        if (bindings.policy !is null) {
            policy = bindings.policy(textAt(policyNode, "binding"));
        }
        if (policy is null) {
            fail([configDiag("assembly", "CONFIG_BINDING_UNRESOLVED",
                "agent.governance.policy")]);
        }
    } else if (policyMode == "none" && !options.hostAllowNoPolicy) {
        fail([configDiag("semantics", "CONFIG_POLICY_NOT_PERMITTED",
            "agent.governance.policy")]);
    }

    auto result = new AgentOptions(model);
    result.tools = registry;
    result.maxSteps = steps;
    result.policy = policy;
    result.allowedTools = allowed;
    result.requirePolicy = policyMode == "required";
    result.requireToolScope = allowed.length > 0;
    runExtensions(pendingExtensions, bindings);
    return result;
}
