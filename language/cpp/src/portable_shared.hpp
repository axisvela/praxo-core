#pragma once

#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/json.hpp"

namespace praxo::portable {

inline constexpr const char* kApiVersion = "praxo.config/v1";
inline constexpr const char* kContractVersion = "0.3.0";
inline constexpr int kDefaultMaxSteps = 8;
inline constexpr std::size_t kMaxInputBytes = 1048576;
inline constexpr int kMaxDepth = 64;
inline constexpr const char* kEmptyScopeSentinel =
    "\x01praxo.portable.empty-scope";

using Policy = std::function<Decision(const Action&)>;

struct Diagnostic {
    std::string stage;
    std::string code;
    std::string path;
};

struct ParsedDocument {
    Json root;
    std::vector<Diagnostic> diagnostics;
};

struct ExtensionPlan {
    std::string id;
    std::string version;
    std::string digest;
    std::vector<std::string> permissions;
};

struct MCPServerBinding {
    std::string id;
    std::string binding;
    std::vector<std::string> capabilities;
};

struct SharedBindings {
    std::function<std::shared_ptr<Model>(const std::string& adapter,
                                         const std::string& model)>
        model;
    std::function<std::shared_ptr<Tool>(const std::string& name,
                                        const std::string& binding)>
        tool;
    std::function<Policy(const std::string& binding)> policy;
    std::vector<std::string> capabilities;
    std::function<bool(const std::string& id)> extension_supported;
    std::function<bool(const std::string& id, const Json& config)>
        extension_resolve;
    std::function<ExtensionPlan(const std::string& id, const Json& config)>
        extension_plan;
    std::function<bool(const ExtensionPlan& plan)> extension_install;
    std::function<bool(const ExtensionPlan& plan)> extension_activate;
    std::function<bool(const ExtensionPlan& plan)> extension_cleanup;
    std::function<std::optional<MCPServerBinding>(
        const std::string& id, const std::string& binding)>
        mcp_server;
};

struct SharedLoadOptions {
    int max_steps_ceiling = 0;
    bool host_allow_no_policy = false;
};

struct AssemblyReport {
    std::vector<std::string> extensions;
    std::vector<std::string> skipped_extensions;
    std::vector<std::string> mcp_servers;
    std::vector<std::string> skipped_mcp_servers;
};

struct SharedLoadResult {
    std::optional<AgentOptions> options;
    AssemblyReport report;
    std::vector<Diagnostic> diagnostics;

    bool ok() const noexcept { return options.has_value(); }
};

std::string text_at(const Json& object, const std::string& key);
std::optional<long long> int_at(const Json& object, const std::string& key);

ParsedDocument parse_text(const std::string& text);
std::vector<Diagnostic> validate_document(const Json& root,
                                          bool host_allow_no_policy = false);
std::vector<Diagnostic> validate_text(const std::string& text,
                                      bool host_allow_no_policy = false);
SharedLoadResult load(const std::string& text,
                      const SharedBindings& bindings,
                      const SharedLoadOptions& options = {});

}  // namespace praxo::portable
