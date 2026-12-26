#include "praxo/contract04_governance.hpp"
#include "praxo/contract04.hpp"
#include "praxo/errors.hpp"

namespace praxo::contract04 {

const char* spec_version() { return kSpecVersion; }
const char* sdk_version() { return "0.24.0"; }

AgentOptions governed_options(AgentOptions options,
                              const std::vector<std::string>& tools,
                              bool allow_no_policy) {
    if (!options.policy && !allow_no_policy)
        throw PraxoError("AGENT_INVALID_OPTIONS", "explicit policy required");
    auto frozen = std::make_shared<ToolRegistry>();
    for (const auto& name : tools) {
        if (!options.tools)
            throw PraxoError("AGENT_INVALID_OPTIONS", "missing tool registry");
        frozen->register_tool(options.tools->get(name));
    }
    options.tools = frozen;
    options.allowed_tools = tools;
    if (tools.empty()) options.allowed_tools = {"\x01praxo.config04.empty-scope"};
    options.require_policy = !allow_no_policy;
    options.require_tool_scope = true;
    return options;
}

}
