#include "contract04_assembly.hpp"
#include "praxo/contract04_governance.hpp"
#include <atomic>
#include <future>
#include <thread>

namespace praxo::contract04 {
namespace {
using namespace detail;
struct AssemblyFailure { std::string stage, code, path; };
void require(bool ok, const char* stage, const char* code, const char* path) {
    if (!ok) throw AssemblyFailure{stage, code, path};
}
std::shared_ptr<void> open(const ConfigBindings& b, const McpServerBinding& m, int ms) {
    if (!b.open_transport) return {};
    std::packaged_task<std::shared_ptr<void>()> task([b, m] { return b.open_transport(m.id, m.binding); });
    auto result = task.get_future();
    std::thread thread(std::move(task));
    if (result.wait_for(std::chrono::milliseconds(ms)) == std::future_status::ready) {
        thread.join();
        return result.get();
    }
    thread.detach();
    std::thread([r = std::move(result), b, m]() mutable {
        try {
            auto resource = r.get();
            if (resource && m.owned && b.close_transport) b.close_transport(resource);
        } catch (...) {}
    }).detach();
    throw AssemblyFailure{"assembly", "CONFIG_BINDING_UNRESOLVED", "mcpServers"};
}
}

ConfigLoadResult assemble(const std::string& text, const ConfigBindings& b,
                          const ConfigLoadOptions& opts) {
    ConfigLoadResult result;
    Json r;
    result.diagnostics = parse(text, &r);
    if (!result.diagnostics.empty()) return result;
    result.diagnostics = validate_document(r, opts.host_allow_no_policy);
    if (!result.diagnostics.empty()) return result;
    std::shared_ptr<detail::ConfigAssemblyState> s;
    try {
        require(opts.open_timeout_ms > 0 && opts.cleanup_timeout_ms > 0,
                "assembly", "CONFIG_BINDING_UNRESOLVED", "timeouts");
        require(text_at(r, "contractVersion") == kConfigContractVersion,
                "assembly", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion");
        const auto& a = r.at("agent");
        for (const auto& q : string_list(a.at("requirements")))
            require(contains_string(b.capabilities, q), "assembly",
                    "CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements");
        int steps = static_cast<int>(int_at(a.at("limits"), "maxSteps").value_or(8));
        require(opts.max_steps_ceiling <= 0 || steps <= opts.max_steps_ceiling,
                "assembly", "CONFIG_MAX_STEPS_CEILING", "agent.limits");
        ConfigReport report;
        static std::atomic<unsigned long long> revisions{0};
        report.revision = "config04-" + std::to_string(++revisions);
        std::vector<McpServerBinding> servers;
        if (r.contains("mcpServers")) for (const auto& m : r.at("mcpServers").as_array()) {
            auto id = text_at(m, "id"), binding = text_at(m, "binding");
            auto found = b.mcp_server ? b.mcp_server(id, binding) : McpResolution{};
            if (found.status == McpLookupStatus::Absent) {
                require(m.contains("required") && !m.at("required").as_bool(),
                        "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
                report.skipped_mcp_servers.push_back(id);
                continue;
            }
            require(found.status == McpLookupStatus::Found && found.info.id == id
                && found.info.binding == binding, "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
            for (const auto& cap : string_list(m.at("capabilities")))
                require(contains_string(found.info.capabilities, cap), "binding",
                        "CONFIG_BINDING_UNRESOLVED", "mcpServers.capabilities");
            require(!found.info.owned || (b.open_transport && b.close_transport),
                    "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers.ownership");
            servers.push_back(found.info);
            report.mcp_servers.push_back(id);
        }
        std::vector<std::shared_ptr<ExtensionPlan>> plans;
        if (r.contains("extensions")) for (const auto& x : r.at("extensions").as_array()) {
            auto id = text_at(x, "id");
            bool supported = b.extension_supported ? b.extension_supported(id) : bool(b.extension_plan);
            if (!supported) {
                require(x.contains("required") && !x.at("required").as_bool(),
                        "semantics", "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                report.skipped_extensions.push_back(id);
                continue;
            }
            auto p = b.extension_plan ? b.extension_plan(id, x.contains("config") ? x.at("config") : Json::object()) : nullptr;
            require(p && p->id == id && b.extension_verify && b.extension_verify(*p)
                    && b.extension_install && b.extension_activate && b.extension_cleanup,
                    "assembly", "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            plans.push_back(std::make_shared<ExtensionPlan>(*p));
        }
        const auto& m = a.at("model");
        ModelHints hints{text_at(m, "baseUrl"), text_at(m.at("credentials"), "apiKeyEnv"),
                         static_cast<int>(int_at(m, "timeoutMs").value_or(0))};
        auto model = b.model ? b.model(text_at(m, "adapter"), text_at(m, "model"), hints) : nullptr;
        require(bool(model), "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
        AgentOptions options(model);
        options.max_steps = steps;
        const auto& g = a.at("governance");
        bool no_policy = text_at(g.at("policy"), "mode") == "none";
        if (!no_policy) {
            options.policy = b.policy ? b.policy(text_at(g.at("policy"), "binding")) : ConfigPolicy{};
            require(bool(options.policy), "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.governance.policy");
        }
        options.tools = std::make_shared<ToolRegistry>();
        std::vector<std::string> names;
        auto mode = text_at(g.at("toolScope"), "mode");
        if (mode == "named") names = string_list(g.at("toolScope").at("names"));
        if (a.contains("tools")) for (const auto& t : a.at("tools").as_array()) {
            auto name = text_at(t, "name");
            auto tool = b.tool ? b.tool(name, text_at(t, "binding")) : nullptr;
            require(tool && tool->name() == name, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools");
            options.tools->register_tool(tool);
            if (mode == "all-registered") names.push_back(name);
        }
        options = governed_options(options, names, no_policy);
        s = std::make_shared<detail::ConfigAssemblyState>(options);
        s->report = report;
        s->cleanup_ms = opts.cleanup_timeout_ms;
        for (const auto& mcp : servers) {
            auto resource = open(b, mcp, opts.open_timeout_ms);
            require(!b.open_transport || bool(resource), "assembly", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
            if (mcp.owned && resource) s->cleanup.push_back([b, resource] { return b.close_transport(resource); });
        }
        for (const auto& plan : plans) {
            auto resource = b.extension_install(*plan);
            require(bool(resource), "assembly", "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            s->cleanup.push_back([b, plan, resource] { return b.extension_cleanup(*plan, resource); });
            require(b.extension_activate(*plan, resource), "assembly", "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            s->report.extensions.push_back(plan->id);
        }
        result.assembly = std::make_shared<ConfigAssembly>(s);
    } catch (const AssemblyFailure& e) {
        result.diagnostics.push_back({e.stage, e.code, e.path});
    } catch (...) {
        result.diagnostics.push_back({"assembly", "CONFIG_BINDING_UNRESOLVED", "host"});
    }
    if (!result.assembly && s) {
        s->closing = true;
        cleanup_state(s);
        result.diagnostics.insert(result.diagnostics.end(), s->cleanup_errors.begin(), s->cleanup_errors.end());
    }
    return result;
}
ConfigLoadResult load(const std::string& text, const ConfigBindings& b,
                      const ConfigLoadOptions& o) { return assemble(text, b, o); }
}
