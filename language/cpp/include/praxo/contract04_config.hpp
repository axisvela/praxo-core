#pragma once

#include <memory>
#include <string>
#include <vector>
#include <functional>

#include "praxo/agent.hpp"

namespace praxo::contract04 {

struct ConfigDiagnostic {
    std::string stage;
    std::string code;
    std::string path;
};

struct ModelHints {
    std::string base_url;
    std::string credential_env;
    int timeout_ms = 0;
};

using ConfigPolicy = std::function<Decision(const Action&)>;

struct McpServerBinding {
    std::string id;
    std::string binding;
    std::vector<std::string> capabilities;
    bool owned = false;
};

enum class McpLookupStatus { Found, Absent, Error };

struct McpResolution {
    McpLookupStatus status = McpLookupStatus::Absent;
    McpServerBinding info;
};

struct ExtensionPlan {
    std::string id;
    std::string version;
    std::string digest;
};

struct ConfigBindings {
    std::function<std::shared_ptr<Model>(const std::string& adapter,
                                         const std::string& model,
                                         const ModelHints& hints)> model;
    std::function<std::shared_ptr<Tool>(const std::string& name,
                                        const std::string& binding)> tool;
    std::function<ConfigPolicy(const std::string& binding)> policy;
    std::vector<std::string> capabilities;
    std::function<McpResolution(const std::string& id,
                                const std::string& binding)> mcp_server;
    std::function<std::shared_ptr<void>(const std::string& id,
                                        const std::string& binding)> open_transport;
    std::function<bool(const std::shared_ptr<void>& resource)> close_transport;
    std::function<bool(const std::string& id)> extension_supported;
    std::function<std::shared_ptr<ExtensionPlan>(const std::string& id,
                                                 const Json& config)> extension_plan;
    std::function<bool(const ExtensionPlan& plan)> extension_verify;
    std::function<std::shared_ptr<void>(const ExtensionPlan& plan)> extension_install;
    std::function<bool(const ExtensionPlan& plan,
                       const std::shared_ptr<void>& installed)> extension_activate;
    std::function<bool(const ExtensionPlan& plan,
                       const std::shared_ptr<void>& installed)> extension_cleanup;
};

struct ConfigLoadOptions {
    bool host_allow_no_policy = false;
    int max_steps_ceiling = 0;
    int open_timeout_ms = 5000;
    int cleanup_timeout_ms = 1000;
};

struct ConfigReport {
    std::string revision;
    std::vector<std::string> mcp_servers;
    std::vector<std::string> skipped_mcp_servers;
    std::vector<std::string> extensions;
    std::vector<std::string> skipped_extensions;
};

namespace detail {
struct ConfigAssemblyState;
}

class ConfigAssembly {
public:
    explicit ConfigAssembly(std::shared_ptr<detail::ConfigAssemblyState> state);
    ~ConfigAssembly();
    ConfigAssembly(const ConfigAssembly&) = delete;
    ConfigAssembly& operator=(const ConfigAssembly&) = delete;

    const ConfigReport& report() const;
    std::string revision() const;
    AgentOptions options() const;
    RunResult run(const Session& session, const std::string& prompt) const;
    RunResult run(const std::string& session_id, const std::string& prompt) const;
    std::vector<ConfigDiagnostic> release();
    void close();
    bool released() const;

private:
    std::shared_ptr<detail::ConfigAssemblyState> state_;
};

struct ConfigLoadResult {
    std::shared_ptr<ConfigAssembly> assembly;
    std::vector<ConfigDiagnostic> diagnostics;

    bool ok() const noexcept { return assembly != nullptr; }
};

std::vector<ConfigDiagnostic> parse(const std::string& text, Json* out = nullptr);
std::vector<ConfigDiagnostic> validate(const std::string& text,
                                       bool host_allow_no_policy = false);
std::vector<ConfigDiagnostic> validate_document(const Json& root,
                                                bool host_allow_no_policy = false);
ConfigLoadResult assemble(const std::string& text, const ConfigBindings& bindings,
                          const ConfigLoadOptions& options = {});
ConfigLoadResult load(const std::string& text, const ConfigBindings& bindings,
                      const ConfigLoadOptions& options = {});
std::string config_decision_for_code(const std::string& code);
std::string config_decision(const std::vector<ConfigDiagnostic>& diagnostics);

}
