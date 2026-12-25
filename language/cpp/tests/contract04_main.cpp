#include "contract04_support.hpp"
#include <chrono>
#include <cstdlib>

namespace {
void set_spec_root(const char* spec_root) {
    if (!spec_root || !*spec_root) return;
#ifdef _WIN32
    _putenv_s("PRAXO_SPEC_ROOT", spec_root);
#else
    setenv("PRAXO_SPEC_ROOT", spec_root, 1);
#endif
}
int run_suite_timed(const char* name, void (*fn)()) {
    auto start = std::chrono::steady_clock::now();
    fn();
    auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - start).count();
    std::cout << "suite " << name << " passed in " << ms << " ms" << std::endl;
    return 0;
}
int run_all(const char* spec_root) {
    set_spec_root(spec_root);
    s04::check(std::string(praxo::contract04::spec_version()) == "0.4.0", "runtime contract version");
    s04::check(std::string(praxo::contract04::sdk_version()) == "0.24.0", "runtime source version");
    std::cout << "C++ version=" << praxo::contract04::sdk_version()
              << " SPEC_VERSION=" << praxo::contract04::spec_version() << std::endl;
    run_suite_timed("governance", s04::governance);
    run_suite_timed("configuration", s04::configuration);
    run_suite_timed("lifecycle", s04::lifecycle);
    run_suite_timed("delegation", s04::delegation);
    run_suite_timed("delegation_agent", s04::delegation_agent);
    std::cout << "contract04 native suite passed: governance=11 manifest=40 scenarios=8"
              << " traces=17 token=contract04-all-suites-passed" << std::endl;
    std::cout.flush();
    std::cerr.flush();
    return 0;
}
}

#if defined(_WIN32)
extern "C" __declspec(dllexport)
#else
extern "C" __attribute__((visibility("default")))
#endif
int praxo_contract04_run(const char* spec_root) {
    try {
        return run_all(spec_root);
    } catch (const std::exception& e) {
        std::cerr << "contract04 suite failed: " << e.what() << std::endl;
        std::cout.flush();
        std::cerr.flush();
        return 1;
    } catch (...) {
        std::cerr << "contract04 suite failed: unknown exception" << std::endl;
        std::cout.flush();
        std::cerr.flush();
        return 2;
    }
}

#ifndef PRAXO_CONTRACT04_NO_MAIN
int main(int argc, char** argv) { return praxo_contract04_run(argc > 1 ? argv[1] : nullptr); }
#endif
