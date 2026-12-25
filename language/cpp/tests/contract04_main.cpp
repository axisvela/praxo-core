#include "contract04_support.hpp"

int main() {
    try {
        s04::check(std::string(praxo::contract04::spec_version()) == "0.4.0", "runtime contract version");
        s04::check(std::string(praxo::contract04::sdk_version()) == "0.24.0", "runtime source version");
        std::cout << "C++ version=" << praxo::contract04::sdk_version()
                  << " SPEC_VERSION=" << praxo::contract04::spec_version() << '\n';
        s04::governance();
        s04::configuration();
        s04::lifecycle();
        s04::delegation();
        s04::delegation_agent();
        std::cout << "contract04 native suite passed\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
