#include "portable_shared.hpp"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace praxo::portable {
namespace {

Diagnostic make_diag(const char* stage, const char* code, const char* path) {
    return Diagnostic{stage, code, path};
}

SharedLoadResult fail(const char* stage, const char* code, const char* path) {
    SharedLoadResult out;
    out.diagnostics.push_back(make_diag(stage, code, path));
    return out;
}

SharedLoadResult fail(std::vector<Diagnostic> diagnostics) {
    SharedLoadResult out;
    out.diagnostics = std::move(diagnostics);
    return out;
}

bool capability_known(const std::vector<std::string>& capabilities,
                      const std::string& id) {
    for (const std::string& capability : capabilities) {
        if (capability == id) {
            return true;
        }
    }
    return false;
}

void cleanup_extensions(const SharedBindings& bindings,
                        const std::vector<ExtensionPlan>& plans) {
    if (!bindings.extension_cleanup) {
        return;
    }
    for (auto it = plans.rbegin(); it != plans.rend(); ++it) {
        try {
            (void)bindings.extension_cleanup(*it);
        } catch (...) {
        }
    }
}

std::string declared_binding(const Json& tools, const std::string& name) {
    if (!tools.is_array()) {
        return {};
    }
    for (const Json& tool : tools.as_array()) {
        if (text_at(tool, "name") == name) {
            return text_at(tool, "binding");
        }
    }
    return {};
}

}  // namespace

std::string text_at(const Json& object, const std::string& key) {
    if (!object.is_object() || !object.contains(key)) return {};
    const Json& value = object.at(key);
    return value.is_string() ? value.as_string() : std::string();
}

SharedLoadResult load(const std::string& text,
                      const SharedBindings& bindings,
                      const SharedLoadOptions& options) {
    ParsedDocument parsed = parse_text(text);
    if (!parsed.diagnostics.empty()) {
        return fail(std::move(parsed.diagnostics));
    }
    const Json& root = parsed.root;
    std::vector<Diagnostic> validation =
        validate_document(root, options.host_allow_no_policy);
    if (!validation.empty()) {
        return fail(std::move(validation));
    }
    if (text_at(root, "contractVersion") != kContractVersion) {
        return fail("assembly", "CONFIG_CONTRACT_UNSUPPORTED",
                    "contractVersion");
    }

    const Json& agent = root.at("agent");
    long long steps = kDefaultMaxSteps;
    if (agent.contains("limits")) {
        const std::optional<long long> configured =
            int_at(agent.at("limits"), "maxSteps");
        if (configured) {
            steps = *configured;
        }
    }
    if (options.max_steps_ceiling > 0 && steps > options.max_steps_ceiling) {
        return fail("assembly", "CONFIG_MAX_STEPS_CEILING",
                    "agent.limits.maxSteps");
    }
    AssemblyReport report;
    if (root.contains("mcpServers")) {
        for (const Json& server : root.at("mcpServers").as_array()) {
            const std::string id = text_at(server, "id");
            const std::string binding = text_at(server, "binding");
            const bool required = !server.contains("required")
                || server.at("required").as_bool();
            const std::optional<MCPServerBinding> instance =
                bindings.mcp_server ? bindings.mcp_server(id, binding) : std::nullopt;
            if (!instance || instance->id != id || instance->binding != binding) {
                if (required)
                    return fail("binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
                report.skipped_mcp_servers.push_back(id);
                continue;
            }
            bool missing = false;
            if (server.contains("capabilities")) {
                for (const Json& cap : server.at("capabilities").as_array()) {
                    if (std::find(instance->capabilities.begin(),
                                  instance->capabilities.end(),
                                  cap.as_string()) == instance->capabilities.end()) {
                        missing = true;
                        break;
                    }
                }
            }
            if (missing) {
                if (required)
                    return fail("binding", "CONFIG_BINDING_UNRESOLVED",
                                "mcpServers.capabilities");
                report.skipped_mcp_servers.push_back(id);
                continue;
            }
            report.mcp_servers.push_back(id);
        }
    }
    if (agent.contains("requirements")) {
        for (const Json& requirement : agent.at("requirements").as_array()) {
            if (!capability_known(bindings.capabilities,
                                  requirement.as_string())) {
                return fail("assembly", "CONFIG_CAPABILITY_UNSUPPORTED",
                            "agent.requirements");
            }
        }
    }
    struct ResolvedExtension {
        std::string id;
        Json config;
        bool hasPlan = false;
        ExtensionPlan plan;
    };
    std::vector<ResolvedExtension> resolved;
    if (root.contains("extensions")) {
        for (const Json& extension : root.at("extensions").as_array()) {
            const std::string id = text_at(extension, "id");
            const bool required = !extension.contains("required")
                || extension.at("required").as_bool();
            if (bindings.extension_plan) {
                ExtensionPlan plan;
                try {
                    plan = bindings.extension_plan(id, extension.at("config"));
                } catch (...) {
                    if (required) {
                        return fail("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                                    "extensions");
                    }
                    report.skipped_extensions.push_back(id);
                    continue;
                }
                if (plan.id != id) {
                    return fail("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                                "extensions");
                }
                ResolvedExtension entry;
                entry.id = id;
                entry.config = extension.at("config");
                entry.hasPlan = true;
                entry.plan = std::move(plan);
                resolved.push_back(std::move(entry));
                continue;
            }
            const bool supported = bindings.extension_supported
                && bindings.extension_supported(id);
            if (!supported) {
                if (required) {
                    return fail("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                                "extensions");
                }
                report.skipped_extensions.push_back(id);
                continue;
            }
            ResolvedExtension entry;
            entry.id = id;
            entry.config = extension.at("config");
            resolved.push_back(std::move(entry));
        }
    }

    const Json& model_node = agent.at("model");
    std::shared_ptr<Model> model;
    if (bindings.model) {
        model = bindings.model(text_at(model_node, "adapter"),
                               text_at(model_node, "model"));
    }
    if (!model) {
        return fail("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
    }

    const Json& governance = agent.at("governance");
    const Json& policy_node = governance.at("policy");
    const std::string policy_mode = text_at(policy_node, "mode");
    Policy policy;
    if (policy_mode == "required") {
        if (!bindings.policy) {
            return fail("assembly", "CONFIG_BINDING_UNRESOLVED",
                        "agent.governance.policy");
        }
        policy = bindings.policy(text_at(policy_node, "binding"));
        if (!policy) {
            return fail("assembly", "CONFIG_BINDING_UNRESOLVED",
                        "agent.governance.policy");
        }
    } else if (policy_mode == "none") {
        if (!options.host_allow_no_policy) {
            return fail("semantics", "CONFIG_POLICY_NOT_PERMITTED",
                        "agent.governance.policy");
        }
    } else {
        return fail("assembly", "CONFIG_SCHEMA_INVALID",
                    "agent.governance.policy");
    }

    std::vector<std::string> declared;
    if (agent.contains("tools")) {
        for (const Json& tool : agent.at("tools").as_array()) {
            declared.push_back(text_at(tool, "name"));
        }
    }
    const Json& scope = governance.at("toolScope");
    const std::string scope_mode = text_at(scope, "mode");
    std::vector<std::string> allowed;
    if (scope_mode == "named") {
        for (const Json& name : scope.at("names").as_array()) {
            allowed.push_back(name.as_string());
        }
    } else if (scope_mode == "all-registered") {
        allowed = declared;
    } else if (scope_mode != "none") {
        return fail("assembly", "CONFIG_SCHEMA_INVALID",
                    "agent.governance.toolScope");
    }

    std::shared_ptr<ToolRegistry> registry = std::make_shared<ToolRegistry>();
    for (const std::string& name : allowed) {
        if (!bindings.tool) {
            return fail("assembly", "CONFIG_BINDING_UNRESOLVED",
                        "agent.tools");
        }
        std::shared_ptr<Tool> tool =
            bindings.tool(name, declared_binding(agent.at("tools"), name));
        if (!tool || tool->name() != name) {
            return fail("assembly", "CONFIG_BINDING_UNRESOLVED",
                        "agent.tools");
        }
        registry->register_tool(std::move(tool));
    }

    std::vector<std::string> scope_names = allowed;
    if (scope_names.empty()) {
        scope_names.push_back(kEmptyScopeSentinel);
    }

    AgentOptions agent_options(std::move(model));
    agent_options.tools = std::move(registry);
    agent_options.policy = std::move(policy);
    agent_options.max_steps = static_cast<int>(steps);
    agent_options.allowed_tools = std::move(scope_names);
    agent_options.require_policy = policy_mode == "required";
    agent_options.require_tool_scope = true;

    std::vector<ExtensionPlan> activated;
    for (const ResolvedExtension& entry : resolved) {
        if (entry.hasPlan) {
            if (!bindings.extension_install || !bindings.extension_install(entry.plan)) {
                cleanup_extensions(bindings, activated);
                return fail("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                            "extensions");
            }
            if (!bindings.extension_activate || !bindings.extension_activate(entry.plan)) {
                activated.push_back(entry.plan);
                cleanup_extensions(bindings, activated);
                return fail("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                            "extensions");
            }
            activated.push_back(entry.plan);
        } else if (bindings.extension_resolve
                   && !bindings.extension_resolve(entry.id, entry.config)) {
            return fail("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                        "extensions");
        }
        report.extensions.push_back(entry.id);
    }

    SharedLoadResult out;
    out.options.emplace(std::move(agent_options));
    out.report = std::move(report);
    return out;
}

}  // namespace praxo::portable
