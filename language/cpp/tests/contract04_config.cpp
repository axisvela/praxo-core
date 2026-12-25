#include "contract04_support.hpp"
#include "praxo/candidate.hpp"
#if __has_include("praxo/portable_shared.hpp")
#include "praxo/portable_shared.hpp"
#else
#include "portable_shared.hpp"
#endif
#include <optional>
#include <set>

namespace s04 {
namespace {
bool has(const std::vector<ConfigDiagnostic>& d, const std::string& stage, const std::string& code) {
    for (const auto& x : d) if (x.stage == stage && x.code == code) return true;
    return false;
}
bool has(const std::vector<praxo::portable::Diagnostic>& d, const std::string& stage, const std::string& code) {
    for (const auto& x : d) if (x.stage == stage && x.code == code) return true;
    return false;
}
void legacy_isolation() {
    check(std::string(praxo::portable::kContractVersion) == "0.3.0", "legacy portable contract constant");
    check(std::string(praxo::candidate::kTargetSpecVersion) == "0.3.0", "legacy candidate target constant");
    std::atomic<int> factories{0};
    praxo::portable::SharedBindings lb;
    lb.model = [&](const std::string&, const std::string&) -> std::shared_ptr<Model> {
        ++factories; return std::make_shared<StaticModel>("legacy-ok");
    };
    lb.policy = [&](const std::string&) -> praxo::portable::Policy {
        ++factories; return [](const Action&) { return Decision{true, ""}; };
    };
    lb.tool = [&](const std::string& name, const std::string&) -> std::shared_ptr<Tool> {
        ++factories; return std::make_shared<FuncTool>(name, "", [](const Json& j) { return j; });
    };
    lb.capabilities = {"final-tool-reauthorization"};
    lb.mcp_server = [](const std::string& id, const std::string& binding)
        -> std::optional<praxo::portable::MCPServerBinding> {
        return praxo::portable::MCPServerBinding{id, binding, {"tools.list", "tools.call"}};
    };
    auto doc = fixture("configuration.json").at("document");
    doc["contractVersion"] = "0.3.0";
    auto accepted = praxo::portable::load(doc.dump(), lb, {});
    check(accepted.ok() && accepted.diagnostics.empty(), "legacy 0.3.0 loader accepts 0.3.0 document");
    check(Agent(*accepted.options).run(Session{"legacy-03", {}}, "go").output == "legacy-ok",
          "legacy 0.3.0 assembly runs");
    check(factories.load() > 0, "legacy 0.3.0 resolution invoked host factories");

    doc["contractVersion"] = "0.4.0";
    factories = 0;
    auto rejected = praxo::portable::load(doc.dump(), lb, {});
    check(!rejected.ok(), "legacy 0.3.0 loader rejects 0.4.0 document");
    check(has(rejected.diagnostics, "assembly", "CONFIG_CONTRACT_UNSUPPORTED"),
          "legacy rejection reports CONFIG_CONTRACT_UNSUPPORTED");
    check(factories.load() == 0, "legacy rejection happens before host factory calls");
}
}

void configuration() {
    auto manifest = fixture("config-manifest.json");
    int count = 0, behavioral = 0;
    for (const auto& c : manifest.at("cases").as_array()) {
        auto file = text(c,"file");
        auto base = spec() / "portable-config";
        auto bytes = promote(read(base / file));
        std::atomic<int> effects{0};
        auto b = bindings(std::make_shared<StaticModel>("ok"), effects);
        ConfigLoadOptions options;
        options.host_allow_no_policy = c.at("hostAllowNoPolicy").as_bool();
        auto r = assemble(bytes, b, options);
        check(r.ok() == c.at("valid").as_bool(), file + " assembly mismatch " +
              (r.diagnostics.empty() ? "" : r.diagnostics[0].code));
        for (const auto& e : c.at("expect").as_array())
            check(has(r.diagnostics, text(e,"stage"), text(e,"code")), file + " missing " + text(e,"code"));
        if (r.ok()) {
            check(r.assembly->run("manifest", "go").output == "ok", "manifest real Agent");
            auto o = r.assembly->options();
            if (!o.tools->specs().empty()) {
                auto name = o.tools->specs()[0].name;
                for (bool deny : {false, true}) {
                    auto model = std::make_shared<ScriptModel>(tool_script(name));
                    auto host = bindings(model, effects);
                    host.policy = [deny](const auto&) {
                        return ConfigPolicy([deny](const Action& a) { return Decision{!deny || a.kind != "tool.invoke", ""}; });
                    };
                    auto rr = assemble(bytes, host, options);
                    check(rr.ok(), "behavioral assembly");
                    auto before = effects.load();
                    bool rejected = false;
                    try { rr.assembly->run("manifest-tool", "go"); }
                    catch (const PraxoError& e) { rejected = e.code() == "AGENT_POLICY_DENIED"; }
                    bool no_policy = !rr.assembly->options().policy;
                    check(effects == before + ((!deny || no_policy) ? 1 : 0), "manifest allow/deny effects");
                    check(rejected == (deny && !no_policy), "manifest allow/deny error");
                    ++behavioral;
                }
            }
        }
        ++count;
    }
    auto scenarios = fixture("configuration.json");
    int cases = 0;
    for (const auto& c : scenarios.at("cases").as_array()) {
        auto doc = scenarios.at("document");
        auto& server = doc["mcpServers"].as_array()[0];
        if (c.contains("required")) server["required"] = c.at("required");
        if (c.contains("inlineCommand")) server["command"] = c.at("inlineCommand");
        std::atomic<int> effects{0};
        auto b = bindings(std::make_shared<StaticModel>("ok"), effects);
        if (c.contains("hostCapabilities")) b.capabilities = list(c.at("hostCapabilities"));
        auto mode = text(c,"bindings");
        b.mcp_server = [mode](const auto& id, const auto& binding) {
            if (mode == "absent") return McpResolution{};
            return McpResolution{McpLookupStatus::Found,
                {id, mode == "mismatched" ? "mcp.other.v1" : binding,
                 mode == "missing-capability" ? std::vector<std::string>{"tools.list"}
                                              : std::vector<std::string>{"tools.list","tools.call"}, false}};
        };
        if (c.contains("installedContract")) doc["contractVersion"] = c.at("installedContract");
        auto r = assemble(doc.dump(), b);
        Json observation = Json::object();
        observation["decision"] = config_decision(r.diagnostics);
        observation["skipped"] = Json::array();
        if (r.ok()) for (const auto& id : r.assembly->report().skipped_mcp_servers)
            observation["skipped"].push_back(id);
        check(observation == c.at("expect"), text(c,"id") + " observed " + observation.dump());
        ++cases;
    }
    {
        auto optDoc = scenarios.at("document");
        optDoc["mcpServers"].as_array()[0]["required"] = false;
        std::atomic<int> optEffects{0};
        auto host = bindings(std::make_shared<StaticModel>("ok"), optEffects);
        host.mcp_server = [](const auto&, const auto&) { return McpResolution{McpLookupStatus::Error, {}}; };
        check(!assemble(optDoc.dump(), host).ok(), "present optional lookup error rejects");
        host.mcp_server = [](const auto& id, const auto& binding) {
            return McpResolution{McpLookupStatus::Found, {"wrong.id.v1", binding, {"tools.list", "tools.call"}, false}};
        };
        check(!assemble(optDoc.dump(), host).ok(), "present optional id mismatch rejects");
        host.mcp_server = [](const auto& id, const auto&) {
            return McpResolution{McpLookupStatus::Found, {id, "wrong.binding.v1", {"tools.list", "tools.call"}, false}};
        };
        check(!assemble(optDoc.dump(), host).ok(), "present optional binding mismatch rejects");
    }
    auto doc = scenarios.at("document");
    doc["agent"]["tools"] = Json::parse(R"([{"name":"read","binding":"tool.read"}])");
    doc["agent"]["governance"]["toolScope"]["mode"] = "all-registered";
    std::atomic<int> original{0}, replacement{0};
    auto registry = std::make_shared<ToolRegistry>();
    registry->register_tool(std::make_shared<FuncTool>("read","original",[&](const Json& j) { ++original; return j; }));
    auto model = std::make_shared<ScriptModel>(tool_script());
    auto b = bindings(model, original);
    b.tool = [registry](const auto& name, const auto&) { return registry->get(name); };
    auto assembled = assemble(doc.dump(), b);
    check(assembled.ok(), "frozen assembly");
    registry->register_tool(std::make_shared<FuncTool>("read","replacement",[&](const Json& j) { ++replacement; return j; }));
    registry->register_tool(std::make_shared<FuncTool>("write","later",[&](const Json& j) { ++replacement; return j; }));
    auto exposed = assembled.assembly->options();
    exposed.tools->register_tool(registry->get("read"));
    assembled.assembly->run("frozen","go");
    check(original == 1 && replacement == 0 && model->requests[0].tools.size() == 1,
          "tool identity and scope frozen");
    doc["contractVersion"] = "0.3.0";
    check(!assemble(doc.dump(), b).ok(), "0.4 loader rejects legacy contract");
    for (auto input : {std::string("{\"a\":1,\"\\u0061\":2}"),
                       std::string("{\"x\":{\"y\":NaN}}"), std::string("{\"x\":Infinity}")})
        check(!parse(input).empty(), "strict JSON rejected");
    check(parse("{\"agent\":{\"model\":{\"a\":1,\"a\":2}}}").at(0).code == "CONFIG_JSON_DUPLICATE_KEY",
          "nested duplicate key rejected at parse stage");
    check(parse("{\"agent\":{\"model\":{\"x\":[1,{\"y\":1e999}]}}}").at(0).code == "CONFIG_JSON_INVALID",
          "nested numeric overflow rejected at parse stage");
    check(parse(std::string(1048577, ' ') + "{}").at(0).code == "CONFIG_JSON_TOO_LARGE",
          "oversized input rejected at parse stage");
    {
        auto extText = promote(read(spec() / "portable-config" / "valid" / "with-extensions.json"));
        auto marker = std::string("\"config\": {");
        auto pos = extText.find(marker);
        check(pos != std::string::npos, "extension config marker found");
        for (const auto& bad : {std::string("\"bad\": NaN, "), std::string("\"bad\": 1e999, ")}) {
            auto mutated = extText.substr(0, pos + marker.size()) + " " + bad + extText.substr(pos + marker.size());
            std::atomic<int> effects{0};
            auto host = bindings(std::make_shared<StaticModel>("ok"), effects);
            auto r = assemble(mutated, host, {});
            check(!r.ok() && has(r.diagnostics, "parse", "CONFIG_JSON_INVALID") && effects == 0,
                  "nested non-finite extension config rejected before effects");
        }
    }
    check(validate(scenarios.at("document").dump()).empty(), "public text validator");
    check(validate_document(scenarios.at("document")).empty(), "public document validator");
    check(load(scenarios.at("document").dump(), b).ok(), "public load alias");
    legacy_isolation();
    check(count == 40 && cases == 8, "config counts");
    std::cout << "config manifest=" << count << " scenarios=" << cases
              << " manifest allow/deny runs=" << behavioral << " frozen identities=1 legacy-0.3.0-isolation=1\n";
}
}
