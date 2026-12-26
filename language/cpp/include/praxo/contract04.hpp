#pragma once

#include "praxo/contract04_config.hpp"
#include "praxo/contract04_delegation.hpp"
#include "praxo/contract04_governance.hpp"

namespace praxo::contract04 {

inline constexpr const char* kSpecVersion = "0.4.0";

const char* spec_version();
const char* sdk_version();

}
