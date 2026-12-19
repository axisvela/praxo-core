#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/candidate.hpp"

using namespace praxo;
using namespace praxo::candidate;

namespace {

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

class GovernanceModel : public Model {
public:
    int calls = 0;
    std::vector<Request> requests;
    Response generate(const Request& request) override {
        requests.push_back(request);
        Response response;
        response.message = assistant_message(calls++ == 0 ? "" : "done");
        if (calls == 1) {
            ToolCall call;
            call.id = "governance";
            call.name = "echo";
            call.arguments = Json::object();
            response.message.tool_calls.push_back(call);
        }
        return response;
    }
};

void expect_failure(Runner& runner, const std::string& code) {
    try {
        runner.run(Session{"governance", {}}, "go");
    } catch (const ExecutionFailure& failure) {
        check(failure.code() == code, "unexpected governance failure: " + failure.code());
        return;
    }
    throw std::runtime_error("expected governance failure: " + code);
}

}

void test_candidate_governance() {
    for (bool all : {false, true}) {
        auto model = std::make_shared<GovernanceModel>();
        AgentOptions options(model);
        options.require_tool_scope = true;
        Runner runner(std::move(options), ExecutionControls(std::nullopt, true, all));
        expect_failure(runner, "AGENT_TOOL_SCOPE_REQUIRED");
        check(model->calls == 0, "required scope rejects before model even in all-tools mode");
    }

    int calls = 0;
    auto registry = std::make_shared<ToolRegistry>();
    auto model = std::make_shared<GovernanceModel>();
    AgentOptions options(model);
    options.tools = registry;
    Runner empty_snapshot(std::move(options), ExecutionControls(std::nullopt, true, true));
    registry->register_tool(std::make_shared<FuncTool>(
        "echo", "Echo", [&](const Json&) { ++calls; return Json("ok"); }));
    expect_failure(empty_snapshot, "AGENT_TOOL_NOT_ALLOWED");
    check(calls == 0 && model->requests[0].tools.empty(),
          "empty assembly snapshot excludes later registration");

    for (bool all : {false, true}) {
        auto requested = std::make_shared<GovernanceModel>();
        AgentOptions governed(requested);
        governed.tools = registry;
        governed.policy = [](const Action& action) {
            return Decision{action.kind != "tool.invoke", "test"};
        };
        Runner denied(std::move(governed),
            ExecutionControls(all ? std::nullopt
                                  : std::optional<std::vector<std::string>>{{"echo"}},
                              true, all));
        expect_failure(denied, "AGENT_POLICY_DENIED");
        check(calls == 0, "policy opt-out and all-tools cannot bypass supplied policy");
    }

    for (bool all : {false, true}) {
        int original_calls = 0;
        int replacement_calls = 0;
        auto bound_registry = std::make_shared<ToolRegistry>();
        bound_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "original", [&](const Json&) {
                ++original_calls;
                return Json("original");
            }));
        auto requested = std::make_shared<GovernanceModel>();
        AgentOptions governed(requested);
        governed.tools = bound_registry;
        governed.policy = [](const Action&) { return Decision{true, "ok"}; };
        Runner bound(std::move(governed),
            ExecutionControls(all ? std::nullopt
                                  : std::optional<std::vector<std::string>>{{"echo"}},
                              true, all));
        bound_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "replacement", [&](const Json&) {
                ++replacement_calls;
                return Json("replacement");
            }));
        check(bound.run(Session{"governance", {}}, "go").output == "done",
              "bound governed run completes");
        check(requested->requests[0].tools.size() == 1 &&
                  requested->requests[0].tools[0].description == "original",
              "bound tool spec stays original after same-name replacement");
        check(original_calls == 1 && replacement_calls == 0,
              "bound tool instance survives same-name replacement");
    }
}
