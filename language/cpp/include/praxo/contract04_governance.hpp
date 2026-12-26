#pragma once

#include <string>

#include "praxo/agent.hpp"

namespace praxo::contract04 {

AgentOptions governed_options(AgentOptions options,
                              const std::vector<std::string>& tools,
                              bool allow_no_policy = false);

}
