#include "contract04_support.hpp"

namespace s04 {
namespace {
bool has(const std::vector<ConfigDiagnostic>& d, const std::string& stage, const std::string& code) {
    for (const auto& x : d) if (x.stage == stage && x.code == code) return true;
    return false;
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
    check(validate(scenarios.at("document").dump()).empty(), "public text validator");
    check(validate_document(scenarios.at("document")).empty(), "public document validator");
    check(load(scenarios.at("document").dump(), b).ok(), "public load alias");
    check(count == 40 && cases == 8, "config counts");
    std::cout << "config manifest=" << count << " scenarios=" << cases
              << " manifest allow/deny runs=" << behavioral << " frozen identities=1\n";
}
}
