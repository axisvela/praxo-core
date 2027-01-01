#include "correlation05_support.hpp"

#include <cstdlib>
#include <iostream>
#include <string>

namespace {

void setSpecRoot(const char* root) {
    if (!root || !*root) return;
#ifdef _WIN32
    _putenv_s("PRAXO_SPEC_ROOT", root);
#else
    setenv("PRAXO_SPEC_ROOT", root, 1);
#endif
}

int runAll(const char* root) {
    setSpecRoot(root);
    c05::check(std::string(praxo::correlation::kSpecVersion) == "0.5.0",
               "spec version constant");
    c05::check(std::string(praxo::correlation::kErrorInvalid) ==
                   "AGENT_CORRELATION_INVALID",
               "invalid error constant");
    c05::check(std::string(praxo::correlation::kErrorConflict) ==
                   "AGENT_CORRELATION_CONFLICT",
               "conflict error constant");
    std::cout << "C++ correlation05 SPEC_VERSION="
              << praxo::correlation::kSpecVersion << std::endl;
    c05::runVectorSuite();
    c05::runCorSuite();
    std::cout << "correlation05-all-suites-passed"
              << " token=correlation05-all-passed" << std::endl;
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    try {
        return runAll(argc > 1 ? argv[1] : nullptr);
    } catch (const std::exception& error) {
        std::cerr << "correlation05 suite failed: " << error.what()
                  << std::endl;
        return 1;
    } catch (...) {
        std::cerr << "correlation05 suite failed: unknown exception"
                  << std::endl;
        return 2;
    }
}
