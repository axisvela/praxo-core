#pragma once
#include "praxo/contract04.hpp"
#include "praxo/errors.hpp"
#include <atomic>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>

namespace s04 {
using namespace praxo;
using namespace praxo::contract04;
inline void check(bool v, const std::string& msg) { if (!v) throw std::runtime_error(msg); }
inline std::string text(const Json& v, const std::string& k) {
    return v.at(k).is_string() ? v.at(k).as_string() : "";
}
inline std::vector<std::string> list(const Json& v) {
    std::vector<std::string> out;
    if (v.is_array()) for (const auto& x : v.as_array()) out.push_back(x.as_string());
    return out;
}
inline std::string read(const std::filesystem::path& p) {
    std::ifstream f(p, std::ios::binary);
    check(bool(f), "fixture missing: " + p.string());
    return {std::istreambuf_iterator<char>(f), {}};
}
inline std::filesystem::path spec() {
    if (auto p = std::getenv("PRAXO_SPEC_ROOT")) return p;
    return "../../spec";
}
inline Json fixture(const std::string& f) { return Json::parse(read(spec() / "contract-0.4.0" / f)); }
inline std::string promote(std::string s) {
    std::string old = "\"contractVersion\": \"0.3.0\"", now = "\"contractVersion\": \"0.4.0\"";
    for (std::size_t pos = 0; (pos = s.find(old, pos)) != std::string::npos; pos += now.size())
        s.replace(pos, old.size(), now);
    return s;
}
class ScriptModel : public Model {
public:
    Json script;
    std::vector<Request> requests;
    explicit ScriptModel(Json value) : script(std::move(value)) {}
    Response generate(const Request& r) override {
        requests.push_back(r);
        check(requests.size() <= script.size(), "script exhausted");
        const auto& s = script.as_array()[requests.size() - 1];
        Response out;
        out.message = assistant_message(text(s, "content"));
        if (s.contains("toolCalls")) for (const auto& t : s.at("toolCalls").as_array())
            out.message.tool_calls.push_back(ToolCall{text(t,"id"), text(t,"name"), t.at("arguments")});
        return out;
    }
};
inline Json tool_script(const std::string& tool = "read", const std::string& value = "original") {
    Json out = Json::parse(R"([{"toolCalls":[{"id":"c1","name":"read","arguments":{"value":"original"}}]},{"content":"done"}])");
    out.as_array()[0]["toolCalls"].as_array()[0]["name"] = tool;
    out.as_array()[0]["toolCalls"].as_array()[0]["arguments"]["value"] = value;
    return out;
}
inline ConfigBindings bindings(const std::shared_ptr<Model>& model, std::atomic<int>& effects) {
    ConfigBindings b;
    b.model = [model](const auto&, const auto&, const ModelHints&) { return model; };
    b.tool = [&effects](const auto& name, const auto&) {
        return std::make_shared<FuncTool>(name, "fixture", [&effects](const Json& j) {
            ++effects; return j;
        });
    };
    b.policy = [](const auto&) { return ConfigPolicy([](const Action&) { return Decision{true, ""}; }); };
    b.capabilities = {"final-tool-reauthorization"};
    b.mcp_server = [](const auto& id, const auto& binding) {
        return McpResolution{McpLookupStatus::Found, {id, binding, {"tools.list","tools.call","tools.read"}, false}};
    };
    b.extension_supported = [](const auto&) { return true; };
    b.extension_plan = [](const auto& id, const Json&) {
        return std::make_shared<ExtensionPlan>(ExtensionPlan{id,"1.0.0","fixture"});
    };
    b.extension_verify = [](const auto&) { return true; };
    b.extension_install = [](const auto&) { return std::make_shared<int>(1); };
    b.extension_activate = [](const auto&, const auto&) { return true; };
    b.extension_cleanup = [](const auto&, const auto&) { return true; };
    return b;
}
void governance();
void configuration();
void lifecycle();
void delegation();
void delegation_agent();
}
