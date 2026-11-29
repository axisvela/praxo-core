#include <cstdlib>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>

#include "praxo/plugin_process.hpp"

int main() {
    const char *configured = std::getenv("PRAXO_PYTHON");
#ifdef _WIN32
    const std::string python = configured ? configured : "python";
#else
    const std::string python = configured ? configured : "python3";
#endif
    std::string fixture = "language/cpp/tests/fixtures/process_plugin.py";
    if (!std::ifstream(fixture).good()) {
        fixture = "tests/fixtures/process_plugin.py";
    }
    praxo::ProcessPluginConfig config{
        "com.example.echo", python, fixture, ""};
    praxo::ProcessPluginHost host(std::move(config));
    host.start();
    try {
        const std::string response =
            host.invoke("tool.provider", "echo", "{\"text\":\"hi\"}");
        if (response != "{\"text\":\"hi\"}") {
            throw std::runtime_error("unexpected response: " + response);
        }
        bool malformed_rejected = false;
        try {
            host.invoke("tool.provider", "malformed");
        } catch (const std::exception &) {
            malformed_rejected = true;
        }
        if (!malformed_rejected) {
            throw std::runtime_error("truncated JSON response was accepted");
        }
        std::cout << "cpp plugin process tests passed\n";
    } catch (...) {
        host.stop();
        throw;
    }
    host.stop();
    return 0;
}
