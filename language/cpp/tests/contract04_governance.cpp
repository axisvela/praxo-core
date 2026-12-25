#include "contract04_support.hpp"

namespace s04 {
namespace {
void patch(Json& args, const Json& p) {
    for (const auto& [k, v] : p.as_object()) {
        if (v.is_object() && args.at(k).is_object()) patch(args[k], v);
        else args[k] = v;
    }
}
bool matches(const Json& e, const Json& obs) {
    for (const auto& [k, v] : e.as_object()) {
        if (k == "name") continue;
        if (k == "acceptedOutcomes") {
            bool any = false;
            for (const auto& alt : v.as_array()) if (matches(alt, obs)) any = true;
            if (!any) return false;
        } else if (k == "errorContains") {
            if (text(obs,"errorMessage").find(v.as_string()) == std::string::npos) return false;
        } else if (obs.at(k) != v) return false;
    }
    return true;
}
}
void governance() {
    int passed = 0, skipped = 0;
    auto document = fixture("governance.json");
    for (const auto& v : document.at("vectors").as_array()) {
        if (text(v,"scope") == "seam") { ++skipped; continue; }
        auto model = std::make_shared<ScriptModel>(v.at("script"));
        AgentOptions o(model);
        Json obs = Json::object(), args = Json::array(), names = Json::array(), events = Json::array();
        o.tools = std::make_shared<ToolRegistry>();
        auto tools = list(v.at("tools"));
        for (const auto& name : tools)
            o.tools->register_tool(std::make_shared<FuncTool>(name, "", [&, name](const Json& j) {
                args.push_back(j); names.push_back(name); return j;
            }));
        struct Sink : EventSink {
            Json* events;
            void emit(const Event& e) override { events->push_back(e.type); }
        } sink;
        sink.events = &events;
        o.events = &sink;
        o.policy = [&](const Action& a) {
            if (a.kind != "tool.invoke") return Decision{true, ""};
            obs["lastAuthorizedToolName"] = a.tool_name.value_or("");
            if (text(v,"policyErrorOnTool") == a.tool_name) throw std::runtime_error("backend");
            const auto& p = v.at("policy");
            if (p.contains("denyTools"))
                for (const auto& name : p.at("denyTools").as_array())
                    if (name.as_string() == a.tool_name) return Decision{false, ""};
            Json value;
            if (p.contains("allowArgument")) value = a.arguments.at(text(p,"allowArgument"));
            if (p.contains("allowNestedPath")) value = a.arguments.at("outer").at("inner");
            if (p.contains("allowValues")) {
                bool found = false;
                for (const auto& allowed : p.at("allowValues").as_array()) if (allowed == value) found = true;
                return Decision{found, ""};
            }
            return Decision{true, ""};
        };
        Middleware m;
        m.before_tool = [&](ToolCall c) {
            if (v.contains("beforeToolPatch")) patch(c.arguments, v.at("beforeToolPatch"));
            if (v.contains("beforeToolDeepPatch")) patch(c.arguments, v.at("beforeToolDeepPatch"));
            if (v.contains("beforeToolRename")) c.name = text(v,"beforeToolRename");
            return c;
        };
        o.middleware.push_back(m);
        if (v.contains("interruptTool")) {
            o.interrupt_on = {text(v,"interruptTool")};
            o.on_interrupt_decision = [&](const Interrupt& interrupt) {
                auto& exposed = const_cast<Interrupt&>(interrupt);
                if (v.contains("approvalCallbackPatch")) patch(exposed.call.arguments, v.at("approvalCallbackPatch"));
                InterruptDecision d;
                if (text(v,"interrupt") == "edit") {
                    d.action = InterruptAction::Edit;
                    d.arguments = v.at("interruptArguments");
                }
                if (text(v,"interrupt") == "reject") d.action = InterruptAction::Reject;
                return d;
            };
        }
        o = governed_options(o, tools);
        obs["error"] = false;
        try { obs["output"] = Agent(o).run(Session{"gov",{}}, "go").output; }
        catch (const PraxoError& e) { obs["error"] = true; obs["errorCode"] = e.code(); obs["errorMessage"] = e.what(); }
        obs["toolInvocations"] = static_cast<int>(args.size());
        obs["invokedArguments"] = args;
        obs["invokedToolNames"] = names;
        obs["events"] = events;
        check(matches(v.at("expect"), obs), text(v,"id") + " observed " + obs.dump());
        if (args.size()) {
            const auto& history = model->requests.back().messages;
            check(history.size() >= 3, "history contains tool result");
            const auto& assistant = history[history.size()-2];
            const auto& tool = history.back();
            check(assistant.tool_calls.size() == 1, "effective call history");
            check(assistant.tool_calls[0].arguments == args.as_array()[0], "history arguments");
            check(assistant.tool_calls[0].name == names.as_array()[0].as_string(), "history name");
            check(tool.tool_id == assistant.tool_calls[0].id, "history result id");
        }
        ++passed;
    }
    check(passed == 11 && skipped == 1, "governance vector count");
    std::cout << "governance common=" << passed << " skipped=" << skipped << " (Go-only on-tool-call)\n";
}
}
