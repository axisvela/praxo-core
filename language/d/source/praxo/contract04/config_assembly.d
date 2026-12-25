module praxo.contract04.config_assembly;

import std.algorithm : canFind, sort;
import core.time : Duration, seconds;
import std.conv : to;

import praxo.agent : Model, Registry, SpecProvider, Tool;
import praxo.candidate : Options, Runner;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, get, getBool, getInt, hasKey, stringify;
import praxo.models : Action, Decision, ToolSpec;
import praxo.contract04.meta : CONTRACT04_SPEC_VERSION, sha256HexBytes, sha256HexText;
import praxo.contract04.json_strict : copyContractJson, parseStrictDocumentBytes,
    Contract04JsonException, CONTRACT04_MAX_INPUT_BYTES, emptyJsonObject;
import praxo.contract04.config_schema : Contract04Diagnostic, isPortableInt;
import praxo.contract04.config_validate : validateDocument;
import praxo.contract04.config_types : Contract04Bindings, Contract04McpAbsentException,
    Contract04McpPlan, Contract04ExtensionInstaller, Contract04ExtensionPlan,
    Contract04ModelHints, Contract04ConfigException, Contract04AssemblyReport,
    Contract04AssemblyHandle, Contract04PartialResourceException, Contract04Policy;
import praxo.contract04.config_lifecycle : Contract04ResourceLifetime;

private struct McpOpenEntry04 {
    string serverId;
    string[] path;
    Object delegate() open;
    void delegate(Object) close;
}

private struct ExtensionItem04 {
    Contract04ExtensionPlan plan;
}

private class Plan04 {
    Model model;
    SnapshotRegistry04 registry;
    Contract04Policy policy;
    string[] scopeNames;
    long maxSteps;
    McpOpenEntry04[] mcpEntries;
    Contract04ExtensionInstaller installer;
    ExtensionItem04[] extensions;
}

class SnapshotRegistry04 : Registry {
    private Tool[string] bound;
    private ToolSpec[] snapshotSpecs;

    this(Tool[string] bound, ToolSpec[] specs) {
        foreach (k, v; bound) this.bound[k] = v;
        this.snapshotSpecs = specs.dup;
    }

    override void register(Tool tool) {
        throw new PraxoError("AGENT_INVALID_OPTIONS",
            "contract04 tool registry is frozen at assembly");
    }

    override Tool get(string name) {
        if (name !in bound) throw new PraxoError("TOOL_NOT_FOUND", "tool not found: " ~ name);
        return bound[name];
    }

    override ToolSpec[] specs() {
        return snapshotSpecs.dup;
    }
}

private JSONValue mapOrEmpty(JSONValue value) {
    return value.type == JSONType.object ? value : emptyJsonObject();
}

private string strOf(JSONValue obj, string key, string fallback = "") {
    auto v = get(obj, key);
    return v.type == JSONType.string ? v.str : fallback;
}

private bool isBool(JSONValue v) {
    return v.type == JSONType.true_ || v.type == JSONType.false_;
}

class Contract04Assembler {
    static Contract04ConfigException refusal(string code, string[] path, string stage = "binding") {
        return new Contract04ConfigException([
            Contract04Diagnostic(stage, code, path.dup,
                "candidate preparation rejected the definition or host binding")
        ]);
    }

    private static bool cancelled(bool delegate() cancelFn) {
        if (cancelFn is null) return false;
        try {
            return cancelFn();
        } catch (Exception) {
            return true;
        }
    }

    private static Contract04Policy failClosedPolicy(Contract04Policy inner) {
        return delegate Decision(Action action) {
            try {
                return inner(action);
            } catch (PraxoError praxoFailure) {
                throw praxoFailure;
            } catch (Exception) {
                throw new PraxoError("POLICY_ERROR", "policy backend unavailable");
            }
        };
    }

    private static McpOpenEntry04[] preflightMcp(JSONValue document,
            Contract04Bindings bindings, Contract04AssemblyReport report) {
        McpOpenEntry04[] outEntries;
        auto servers = get(document, "mcpServers");
        if (servers.type != JSONType.array) return outEntries;
        foreach (index, rawServer; servers.array) {
            auto server = mapOrEmpty(rawServer);
            auto id = strOf(server, "id");
            auto bindingId = strOf(server, "binding");
            bool required = getBool(server, "required", true);
            string[] path = ["mcpServers", index.to!string];
            Contract04McpPlan plan = null;
            bool absent = false;
            if (bindings.mcpPlanner !is null) {
                try {
                    plan = bindings.mcpPlanner(id, bindingId);
                } catch (Contract04McpAbsentException) {
                    absent = true;
                } catch (Exception) {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", path);
                }
            } else {
                string key;
                bool found = false;
                if (bindingId in bindings.mcpServers) {
                    key = bindingId;
                    found = true;
                } else if (id in bindings.mcpServers) {
                    key = id;
                    found = true;
                }
                if (!found) {
                    absent = true;
                } else {
                    plan = bindings.mcpServers[key];
                }
            }
            if (absent) {
                if (required) throw refusal("CONFIG_BINDING_UNRESOLVED", path);
                report.skippedMcpServers ~= id;
                continue;
            }
            if (plan is null || plan.binding is null || plan.binding.id != id ||
                    plan.binding.binding != bindingId) {
                throw refusal("CONFIG_BINDING_UNRESOLVED", path);
            }
            auto caps = get(server, "capabilities");
            if (caps.type == JSONType.array) {
                foreach (cap; caps.array) {
                    if (cap.type == JSONType.string && !plan.binding.capabilities.canFind(cap.str)) {
                        throw refusal("CONFIG_BINDING_UNRESOLVED", path ~ "capabilities");
                    }
                }
            }
            outEntries ~= McpOpenEntry04(id, path, plan.open, plan.close);
            report.mcpServers ~= id;
        }
        return outEntries;
    }

    private static ExtensionItem04[] preflightExtensions(JSONValue document,
            Contract04Bindings bindings, Contract04AssemblyReport report) {
        ExtensionItem04[] items;
        auto extensions = get(document, "extensions");
        if (extensions.type != JSONType.array || extensions.array.length == 0) return items;
        auto installer = bindings.extensionInstaller;
        foreach (rawExt; extensions.array) {
            auto ext = mapOrEmpty(rawExt);
            auto id = strOf(ext, "id");
            bool required = getBool(ext, "required", true);
            bool supported = installer !is null;
            if (bindings.supportsExtension !is null) {
                try {
                    supported = bindings.supportsExtension(id);
                } catch (Exception) {
                    supported = false;
                }
            }
            if (!supported) {
                if (required) throw refusal("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"], "semantics");
                report.skippedExtensions ~= id;
                continue;
            }
            if (installer is null || !installer.isComplete()) {
                throw refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ["extensions"]);
            }
            auto configNode = get(ext, "config");
            auto configCopy = configNode.type == JSONType.object
                ? copyContractJson(configNode) : emptyJsonObject();
            Contract04ExtensionPlan plan;
            try {
                plan = installer.plan(id, configCopy);
            } catch (Exception) {
                plan = null;
            }
            if (plan is null) {
                if (required) throw refusal("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"], "semantics");
                report.skippedExtensions ~= id;
                continue;
            }
            if (plan.id != id) {
                throw refusal("CONFIG_EXTENSION_UNRESOLVED", ["extensions"]);
            }
            bool verified = false;
            try {
                verified = installer.verify(plan);
            } catch (Exception) {
                verified = false;
            }
            if (!verified) {
                throw refusal("CONFIG_EXTENSION_UNRESOLVED", ["extensions"]);
            }
            items ~= ExtensionItem04(plan);
        }
        return items;
    }

    private static Plan04 preflight(JSONValue document, Contract04Bindings bindings,
            Contract04AssemblyReport report, long maxStepsCeiling, bool hostAllowNoPolicy) {
        auto plan = new Plan04;
        auto agentSpec = mapOrEmpty(get(document, "agent"));
        auto limits = mapOrEmpty(get(agentSpec, "limits"));
        plan.maxSteps = isPortableInt(get(limits, "maxSteps"), 1)
            ? getInt(limits, "maxSteps") : 8;
        if (maxStepsCeiling != 0) {
            if (maxStepsCeiling < 1 || maxStepsCeiling > 2147483647L) {
                throw refusal("CONFIG_HOST_LIMIT_INVALID", ["agent", "limits", "maxSteps"], "semantics");
            }
            if (plan.maxSteps > maxStepsCeiling) {
                throw refusal("CONFIG_LIMIT_EXCEEDS_CEILING", ["agent", "limits", "maxSteps"], "semantics");
            }
        }

        plan.mcpEntries = preflightMcp(document, bindings, report);

        auto requirements = get(agentSpec, "requirements");
        if (requirements.type == JSONType.array) {
            foreach (req; requirements.array) {
                if (req.type != JSONType.string) continue;
                bool supported = bindings.capabilities.canFind(req.str);
                if (bindings.supportsCapability !is null) {
                    try {
                        supported = bindings.supportsCapability(req.str);
                    } catch (Exception) {
                        supported = false;
                    }
                }
                if (!supported) {
                    throw refusal("CONFIG_CAPABILITY_UNSUPPORTED", ["agent", "requirements"], "semantics");
                }
            }
        }

        plan.installer = bindings.extensionInstaller;
        plan.extensions = preflightExtensions(document, bindings, report);

        Tool[string] toolsByName;
        string[] declaredNames;
        auto tools = get(agentSpec, "tools");
        if (tools.type == JSONType.array) {
            foreach (item; tools.array) {
                auto entry = mapOrEmpty(item);
                auto name = strOf(entry, "name");
                auto bindingId = strOf(entry, "binding");
                Tool tool;
                try {
                    if (bindings.tool !is null) tool = bindings.tool(name, bindingId);
                } catch (Exception) {
                    tool = null;
                }
                if (tool is null || tool.getName() != name) {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "tools"]);
                }
                toolsByName[name] = tool;
                declaredNames ~= name;
            }
        }
        ToolSpec[] specs;
        foreach (name, tool; toolsByName) {
            ToolSpec spec = ToolSpec(tool.getName(), tool.getDescription());
            if (auto provider = cast(SpecProvider) tool) {
                spec = provider.getSpec();
                spec.name = tool.getName();
                spec.parameters = copyContractJson(spec.parameters);
            }
            specs ~= spec;
        }
        sort!((a, b) => a.name < b.name)(specs);
        plan.registry = new SnapshotRegistry04(toolsByName, specs);

        auto governance = mapOrEmpty(get(agentSpec, "governance"));
        auto policySpec = mapOrEmpty(get(governance, "policy"));
        const mode = strOf(policySpec, "mode");
        if (mode == "required") {
            Contract04Policy resolved;
            try {
                if (bindings.policy !is null) resolved = bindings.policy(strOf(policySpec, "binding"));
            } catch (Exception) {
                resolved = null;
            }
            if (resolved is null) {
                throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "governance", "policy"]);
            }
            plan.policy = failClosedPolicy(resolved);
        } else if (!hostAllowNoPolicy) {
            throw refusal("CONFIG_POLICY_NOT_PERMITTED", ["agent", "governance", "policy", "mode"], "semantics");
        }

        auto modelSpec = mapOrEmpty(get(agentSpec, "model"));
        auto credentials = mapOrEmpty(get(modelSpec, "credentials"));
        auto hints = new Contract04ModelHints;
        hints.baseUrl = strOf(modelSpec, "baseUrl");
        hints.credentialEnv = strOf(credentials, "apiKeyEnv");
        hints.timeoutMs = isPortableInt(get(modelSpec, "timeoutMs"), 1)
            ? getInt(modelSpec, "timeoutMs") : 0;
        Model model;
        try {
            if (bindings.model !is null) {
                model = bindings.model(strOf(modelSpec, "adapter"), strOf(modelSpec, "model"), hints);
            }
        } catch (Exception) {
            model = null;
        }
        if (model is null) {
            throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "model"]);
        }
        plan.model = model;

        auto scopeSpec = mapOrEmpty(get(governance, "toolScope"));
        const scopeMode = strOf(scopeSpec, "mode");
        if (scopeMode == "named") {
            auto names = get(scopeSpec, "names");
            if (names.type == JSONType.array) {
                foreach (n; names.array) if (n.type == JSONType.string) plan.scopeNames ~= n.str;
            }
        } else if (scopeMode == "all-registered") {
            plan.scopeNames = declaredNames.dup;
        } else {
            plan.scopeNames = [];
        }
        return plan;
    }

    static Contract04AssemblyHandle assembleBytes(const(ubyte)[] bytes,
            Contract04Bindings bindings, bool hostAllowNoPolicy = false,
            bool allowNoPolicy = false, string installedContract = null,
            long maxStepsCeiling = 0, Duration openTimeout = 5.seconds,
            Duration cleanupTimeout = 1.seconds, bool delegate() cancelFn = null) {
        if (openTimeout <= Duration.zero || cleanupTimeout <= Duration.zero) {
            throw new Contract04ConfigException([
                Contract04Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", [],
                    "candidate preparation bounds are unavailable")
            ]);
        }
        if (bytes.length > CONTRACT04_MAX_INPUT_BYTES) {
            throw new Contract04ConfigException([
                Contract04Diagnostic("parse", "CONFIG_JSON_TOO_LARGE", [], "input limit exceeded")
            ]);
        }
        auto revision = sha256HexBytes(bytes);
        auto lifetime = new Contract04ResourceLifetime(cleanupTimeout);
        auto report = new Contract04AssemblyReport(() => lifetime.release(), revision);

        try {
            JSONValue document;
            try {
                document = parseStrictDocumentBytes(bytes);
            } catch (Contract04JsonException error) {
                throw new Contract04ConfigException([
                    Contract04Diagnostic("parse", error.code, [], error.msg)
                ]);
            }
            bool effectiveNoPolicy = hostAllowNoPolicy || allowNoPolicy;
            auto diagnostics = validateDocument(document, effectiveNoPolicy);
            if (diagnostics.length > 0) {
                throw new Contract04ConfigException(diagnostics);
            }
            const expectedContract = installedContract is null ? CONTRACT04_SPEC_VERSION : installedContract;
            if (expectedContract != CONTRACT04_SPEC_VERSION ||
                    strOf(document, "contractVersion") != expectedContract) {
                throw new Contract04ConfigException([
                    Contract04Diagnostic("semantics", "CONFIG_CONTRACT_UNSUPPORTED",
                        ["contractVersion"], "execution contract is not supported by this implementation")
                ]);
            }
            if (cancelled(cancelFn)) throw refusal("CONFIG_BINDING_UNRESOLVED", []);
            auto plan = preflight(document, bindings, report, maxStepsCeiling, effectiveNoPolicy);
            Object[string] mcpResources;

            foreach (entry; plan.mcpEntries) {
                if (entry.open is null) continue;
                if (cancelled(cancelFn)) throw refusal("CONFIG_BINDING_UNRESOLVED", entry.path);
                auto resource = lifetime.openOwned(entry.path, openTimeout, entry.open, entry.close);
                mcpResources[entry.serverId] = resource;
            }

            auto installer = plan.installer;
            foreach (item; plan.extensions) {
                if (cancelled(cancelFn)) {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", ["extensions"]);
                }
                auto extPlan = item.plan;
                lifetime.openOwned(["extensions"], openTimeout, delegate Object() {
                    Object installed;
                    try {
                        installed = installer.install(extPlan);
                    } catch (Exception e) {
                        throw new Contract04PartialResourceException(null, e.msg);
                    }
                    if (installed is null) {
                        throw new Exception("extension install returned no owned resource");
                    }
                    try {
                        installer.activate(installed);
                    } catch (Exception e) {
                        throw new Contract04PartialResourceException(installed, e.msg);
                    }
                    return installed;
                }, delegate void(Object resource) {
                    installer.cleanup(resource);
                }, "binding", "CONFIG_EXTENSION_UNRESOLVED");
                report.extensions ~= extPlan.id;
            }

            if (cancelled(cancelFn)) throw refusal("CONFIG_BINDING_UNRESOLVED", []);

            auto options = new Options(plan.model);
            options.tools = plan.registry;
            options.policy = plan.policy;
            options.maxSteps = plan.maxSteps;
            options.toolScopeProvided = true;
            options.toolScope = plan.scopeNames.dup;
            options.allowAllTools = false;
            options.requirePolicy = plan.policy !is null;
            options.allowNoPolicy = plan.policy is null;
            Runner runner;
            try {
                runner = new Runner(options);
            } catch (Exception) {
                throw new Contract04ConfigException([
                    Contract04Diagnostic("binding", "CONFIG_ASSEMBLY_FAILED", ["agent"],
                        "governed assembly rejected the resolved configuration")
                ]);
            }
            auto digest = sha256HexText(stringify(document));
            return new Contract04AssemblyHandle(options, runner, report, revision,
                digest, mcpResources);
        } catch (Contract04ConfigException error) {
            auto cleanup = lifetime.release();
            throw new Contract04ConfigException(error.diagnostics ~ cleanup, report, cleanup);
        } catch (Exception) {
            auto cleanup = lifetime.release();
            throw new Contract04ConfigException([
                Contract04Diagnostic("binding", "CONFIG_ASSEMBLY_FAILED", ["agent"],
                    "candidate preparation failed")
            ] ~ cleanup, report, cleanup);
        }
    }

    static Contract04AssemblyHandle assemble(string text, Contract04Bindings bindings,
            bool hostAllowNoPolicy = false, bool allowNoPolicy = false,
            string installedContract = null, long maxStepsCeiling = 0,
            Duration openTimeout = 5.seconds, Duration cleanupTimeout = 1.seconds,
            bool delegate() cancelFn = null) {
        return assembleBytes(cast(const(ubyte)[]) text, bindings, hostAllowNoPolicy,
            allowNoPolicy, installedContract, maxStepsCeiling, openTimeout,
            cleanupTimeout, cancelFn);
    }
}

Contract04AssemblyHandle assembleConfig(string text, Contract04Bindings bindings,
        bool hostAllowNoPolicy = false, string installedContract = null) {
    return Contract04Assembler.assemble(text, bindings, hostAllowNoPolicy,
        false, installedContract);
}

Contract04AssemblyHandle assembleConfigBytes(const(ubyte)[] bytes,
        Contract04Bindings bindings, bool hostAllowNoPolicy = false) {
    return Contract04Assembler.assembleBytes(bytes, bindings, hostAllowNoPolicy);
}
