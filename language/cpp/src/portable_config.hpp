#pragma once

#include "praxo/json.hpp"

#include <functional>
#include <string>
#include <vector>

namespace praxo::detail {

enum class PortableStatus {
    ok,
    invalid_json,
    invalid_schema,
    invalid_semantics,
    binding_unresolved,
};

struct PortableReport {
    std::string code;
    std::string path;
};

struct PortableConfig {
    Json root;
    std::string local_id;
    std::string app_name;
    std::string app_description;
    std::string model_id;
    std::string log_level;
    std::string profile_mode;
    std::string profile_effort;
};

struct PortableBindings {
    std::function<Json(const Json& messages, const Json& tools)> model_generate;
    std::function<Json(const std::string& name, const Json& arguments)> tool_invoke;
    std::function<bool(const std::string& action)> policy;
};

struct PortableBindingSpec {
    std::string kind;
    std::string name;
};

using ExtensionKnown = std::function<bool(const std::string&)>;

PortableStatus validate(const std::string& text, const ExtensionKnown& known,
                        PortableReport& report);
PortableStatus load(const std::string& text, const ExtensionKnown& known,
                    PortableConfig& out, PortableReport& report);
PortableStatus bind(const PortableConfig& config,
                    const PortableBindings& bindings,
                    const std::vector<PortableBindingSpec>& specs,
                    PortableReport& report);
bool allows_tool(const PortableConfig& config, const std::string& name);

}  // namespace praxo::detail
