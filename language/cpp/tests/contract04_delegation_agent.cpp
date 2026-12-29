#include "contract04_support.hpp"
#include <future>
#include <thread>
#include <mutex>

namespace s04 {
namespace {
class StatelessModel : public Model {
public:
    std::atomic<int> calls{0};
    bool fail = false;
    Response generate(const Request& req) override {
        ++calls;
        if (fail) throw std::runtime_error("started request failed");
        Response r;
        bool has_tool = !req.messages.empty() && req.messages.back().role == TOOL;
        r.message = assistant_message(has_tool ? "done" : "");
        if (!has_tool) r.message.tool_calls.push_back({"c1","read",Json::object()});
        return r;
    }
};
DelegationRootConfig config(std::atomic<int>& effects, const std::shared_ptr<Model>& model) {
    DelegationRootConfig c;
    c.limits = {2,4,2,2};
    c.tools = {"read","write"};
    c.delegable = c.tools;
    c.ceiling = c.tools;
    c.model = model;
    c.tool_registry = std::make_shared<ToolRegistry>();
    for (const auto& name : c.tools)
        c.tool_registry->register_tool(std::make_shared<FuncTool>(name,"original",[&](const Json& j) {
            ++effects; return j;
        }));
    c.policy = [](const Action&) { return Decision{true,""}; };
    return c;
}
}
void delegation_agent() {
    int tests = 0;
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects, model);
        c.limits.model_calls = 3;
        DelegationManager m(c, 1);
        auto a = m.launch_or_throw(m.root(),"go",{"read"});
        DelegationTaskInfo info;
        check(m.wait(a,5000,info) == "completed" && info.output == "done", "real child succeeds");
        auto b = m.launch_or_throw(m.root(),"go",{"read"});
        check(m.wait(b,5000,info) == "failed", "sibling model budget exhausted");
        auto usage = m.usage();
        check(usage.child_runs == 2 && usage.model_calls == 3 && usage.tool_calls == 2,
              "real Agent shared model and tool debits");
        check(model->calls == 3 && effects == 2, "model/tool actual effects");
        auto extra = m.launch(m.root(),"go",{"read"});
        check(extra.outcome == "budget-denied" && model->calls == 3 && effects == 2,
              "exhausted launch has zero extra effects");
        ++tests;
    }
    for (bool error : {false,true}) {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        c.policy = [error](const Action& a) {
            if (error && a.kind == "tool.invoke") throw std::runtime_error("parent");
            return Decision{a.kind != "tool.invoke",""};
        };
        DelegationManager m(c,1);
        auto child = m.launch_or_throw(m.root(),"go",{"read"},{},
                                      [](const Action&) { return Decision{true,"child allow"}; });
        DelegationTaskInfo info;
        const char* expected_error = error ? "AGENT_POLICY_FAILED" : "AGENT_POLICY_DENIED";
        check(m.wait(child,5000,info) == "failed" && effects == 0
              && m.usage().tool_calls == 0 && info.error.rfind(expected_error, 0) == 0,
              "parent policy cannot be replaced");
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        DelegationManager m(c,1);
        auto child = m.launch_or_throw(m.root(),"go",{});
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "failed" && effects == 0 && model->calls == 1,
              "real Agent empty tool scope");
        ++tests;
    }
    {
        std::atomic<int> effects{0}, replacements{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        auto gate = std::make_shared<std::promise<void>>();
        auto ready = gate->get_future().share();
        DelegationManager m(c,1,64,[ready] { ready.wait(); });
        auto child = m.launch_or_throw(m.root(),"go",{"read"});
        c.tool_registry->register_tool(std::make_shared<FuncTool>("read","replaced",[&](const Json& j) {
            ++replacements; return j;
        }));
        gate->set_value();
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "completed" && effects == 1 && replacements == 0, "delegated identities frozen");
        ++tests;
    }
    {
        std::atomic<int> effects{0}, runner_entries{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        auto gate = std::make_shared<std::promise<void>>();
        auto ready = gate->get_future().share();
        Middleware mw; mw.before_run = [&](const auto&,const auto&) { ++runner_entries; };
        c.middleware.push_back(mw);
        DelegationManager m(c,1,1,[ready] { ready.wait(); });
        auto child = m.launch_or_throw(m.root(),"go",{"read"});
        check(m.cancel(child) == "cancelled", "queued cancel requested");
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "cancelled" && info.output.empty() && info.error.empty(),
              "queued cancelled terminal");
        check(m.usage().child_runs == 1, "queued cancel keeps admission debit");
        auto replacement = m.launch(m.root(),"again",{"read"});
        check(replacement.ok(), "queued cancel releases queue capacity");
        check(m.usage().child_runs == 2, "queue reuse does not refund admission");
        check(m.cancel(replacement.handle) == "cancelled", "replacement queued cancel requested");
        check(m.wait(replacement.handle,5000,info) == "cancelled", "replacement cancelled terminal");
        gate->set_value();
        m.close();
        check(runner_entries == 0 && model->calls == 0 && effects == 0, "queued cancel zero runner entries");
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>(); model->fail = true;
        auto c = config(effects,model); c.limits.model_calls = 1;
        DelegationManager m(c,1);
        DelegationTaskInfo info;
        auto a = m.launch_or_throw(m.root(),"go",{"read"});
        check(m.wait(a,5000,info) == "failed", "started model fails");
        auto b = m.launch_or_throw(m.root(),"go",{"read"});
        check(m.wait(b,5000,info) == "failed" && model->calls == 1 && effects == 0,
              "failure never refunds sibling budget");
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        c.interrupt_on = {"read"};
        c.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision d; d.action = InterruptAction::Edit;
            d.arguments = Json::parse(R"({"blocked":true})"); return d;
        };
        c.policy = [](const Action& a) { return Decision{!a.arguments.contains("blocked"),""}; };
        DelegationManager m(c,1);
        auto child = m.launch_or_throw(m.root(),"go",{"read"});
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "failed" && effects == 0 && m.usage().tool_calls == 0,
              "edited child reauthorized against parent");
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto entered = std::make_shared<std::promise<void>>();
        auto resume = std::make_shared<std::promise<void>>();
        class PendingModel : public Model {
        public:
            std::shared_ptr<std::promise<void>> entered;
            std::shared_future<void> resume;
            std::atomic<int> calls{0};
            Response generate(const Request&) override {
                ++calls;
                entered->set_value();
                resume.wait();
                Response r; r.message = assistant_message("done"); return r;
            }
        };
        auto model = std::make_shared<PendingModel>();
        model->entered = entered;
        model->resume = resume->get_future().share();
        auto c = config(effects,model);
        DelegationManager m(c,1);
        auto parent = m.launch_or_throw(m.root(),"go",{"read"});
        entered->get_future().wait();
        auto descendant = m.launch_or_throw(parent,"go",{"read"});
        auto result = m.cancel(parent);
        DelegationTaskInfo p, d;
        check(result == "cancelled" && m.wait(parent,20,p) == "timeout",
              "running cancel not terminal before runner exits");
        check(m.wait(descendant,5000,d) == "cancelled"
              && d.output.empty() && d.error.empty(),
              "queued descendant cancelled immediately");
        check(m.close(10) == false, "close timeout truthful for uncooperative runner");
        resume->set_value();
        check(m.wait(parent,5000,p) == "cancelled"
              && p.output.empty() && p.error.empty(),
              "running cancellation suppresses late output/error");
        check(model->calls == 1 && effects == 0 && m.usage().model_calls == 1
              && m.usage().child_runs == 2, "running cancel preserves started debit, queued descendant never enters");
        check(m.close() == true, "close completes after runner exits");
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model);
        DelegationManager m(c,1);
        auto child = m.launch_or_throw(m.root(),"go",{"read"});
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "completed" && info.output == "done",
              "completed baseline");
        check(m.cancel(child) == "cancelled", "cancel after completion accepted");
        DelegationTaskInfo after;
        check(m.wait(child,5000,after) == "completed" && after.output == "done"
              && after.error.empty(), "completed terminal snapshot preserved");
        model->fail = true;
        c.limits.model_calls = 2;
        DelegationManager failed_m(c,1);
        auto bad = failed_m.launch_or_throw(failed_m.root(),"go",{"read"});
        DelegationTaskInfo failed;
        check(failed_m.wait(bad,5000,failed) == "failed", "failed baseline");
        DelegationTaskInfo expected = failed;
        check(failed_m.cancel(bad) == "cancelled", "cancel after failure accepted");
        DelegationTaskInfo failed_after;
        check(failed_m.wait(bad,5000,failed_after) == "failed"
              && failed_after.error == expected.error, "failed terminal snapshot preserved");
        m.close();
        failed_m.close();
        ++tests;
    }
    int concurrency = 0;
    for (int round = 0; round < 3; ++round) {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects,model); c.limits = {7,14,7,1};
        DelegationManager m(c,4,64);
        std::vector<std::future<DelegationLaunchResult>> requests;
        std::promise<void> gate; auto start = gate.get_future().share();
        for (int i = 0; i < 32; ++i) requests.push_back(std::async(std::launch::async,[&m,start] {
            start.wait(); return m.launch(m.root(),"go",{"read"});
        }));
        gate.set_value();
        int accepted = 0, denied = 0, completed = 0;
        for (auto& request : requests) {
            auto r = request.get();
            if (r.ok()) {
                ++accepted; DelegationTaskInfo info;
                if (m.wait(r.handle,5000,info) == "completed") ++completed;
            } else { check(r.outcome == "budget-denied", "concurrent rejection reason"); ++denied; }
        }
        check(accepted == 7 && denied == 25 && completed == 7, "exact concurrent admission/completion");
        check(m.usage().child_runs == 7 && model->calls == 14 && effects == 7,
              "concurrent ledger never oversubscribes");
        ++concurrency;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects, model);
        c.delegable = {"read"};
        c.limits = {1, 4, 4, 1};
        DelegationManager m(c, 0), foreign(c, 0);
        check(m.root()->depth() == 0, "root depth is zero");
        check(m.launch(m.root(), "go", {"write"}).outcome == "scope-denied", "delegable narrowing rejects widening");
        bool invalidOptions = false;
        try { (void)m.launch_or_throw(m.root(), "go", {"write"}); }
        catch (const PraxoError& e) { invalidOptions = e.code() == "AGENT_INVALID_OPTIONS"; }
        check(invalidOptions, "launch_or_throw scope widening maps to AGENT_INVALID_OPTIONS");
        auto child = m.launch_or_throw(m.root(), "go", {"read"});
        check(child->depth() == 1 && m.root()->depth() == 0, "child depth derived immutably");
        check(m.launch(child, "go", {"read"}).outcome == "depth-denied", "depth overflow denied");
        invalidOptions = false;
        try { (void)m.launch_or_throw(child, "go", {"read"}); }
        catch (const PraxoError& e) { invalidOptions = e.code() == "AGENT_INVALID_OPTIONS"; }
        check(invalidOptions, "launch_or_throw depth overflow maps to AGENT_INVALID_OPTIONS");
        check(m.launch(m.root(), "go", {"read"}).outcome == "budget-denied", "cumulative childRuns not refunded");
        check(m.launch(foreign.root(), "go", {"read"}).outcome == "parent-denied", "foreign parent handle denied");
        check(m.usage().child_runs == 1 && m.usage().model_calls == 0 && model->calls == 0 && effects == 0,
              "pre-admission rejections have zero child/model/tool effects");
        m.close();
        foreign.close();
        ++tests;
    }
    {
        std::atomic<int> effects{0};
        auto model = std::make_shared<StatelessModel>();
        auto c = config(effects, model);
        c.limits = {4, 4, 2, 1};
        DelegationManager m(c, 0);
        auto r1 = m.reserve(m.root(), "toolCalls", "read", Json::object(), "res-keep");
        auto r2 = m.reserve(m.root(), "toolCalls", "read", Json::object(), "res-release");
        check(r1.ok() && r2.ok() && r1.call->pending(), "reservations acquired without immediate debit");
        check(m.usage().tool_calls == 0, "reservation holds budget without consuming usage");
        check(m.reserve(m.root(), "toolCalls", "read", Json::object(), "res-third").outcome == "budget-denied",
              "pending reservations count against budget ceiling");
        check(m.release(r2.call) == "released" && m.release(r2.call) == "reservation-denied",
              "pre-dispatch release is idempotent denial after first release");
        auto child = m.launch_or_throw(m.root(), "go", {"read"});
        auto rc = m.reserve(child, "toolCalls", "read", Json::object(), "res-child");
        check(rc.ok(), "child reservation held");
        check(m.cancel(child) == "cancelled" && !rc.call->pending() && m.dispatch(rc.call) == "reservation-denied",
              "cancellation releases undispatched reservation");
        check(m.dispatch(r1.call) == "dispatched" && m.dispatch(r1.call) == "reservation-denied",
              "reservation dispatches at most once");
        check(m.usage().tool_calls == 1 && m.usage().effects == 1, "released reservations never debited");
        m.close();
        ++tests;
    }
    {
        class LoopToolModel : public Model {
        public:
            std::atomic<int> calls{0};
            Response generate(const Request&) override {
                Response r;
                r.message = assistant_message("");
                r.message.tool_calls.push_back({"loop-" + std::to_string(++calls), "read", Json::object()});
                return r;
            }
        };
        std::atomic<int> effects{0};
        auto model = std::make_shared<LoopToolModel>();
        auto c = config(effects, model);
        c.limits = {2, 20, 2, 1};
        DelegationManager m(c, 1);
        auto child = m.launch_or_throw(m.root(), "go", {"read"});
        DelegationTaskInfo info;
        check(m.wait(child, 5000, info) == "failed", "real Agent tool budget exhaustion fails run");
        check(info.error.find("AGENT_TOOL_CALL_LIMIT") != std::string::npos, "tool budget denial code reported");
        check(m.usage().tool_calls == 2 && m.usage().model_calls == 3 && effects == 2,
              "runtime tool budget enforced atomically without overshoot or refund");
        m.close();
        ++tests;
    }
    {
        class SlowTextModel : public Model {
        public:
            std::atomic<int> calls{0};
            Response generate(const Request&) override {
                ++calls;
                std::this_thread::sleep_for(std::chrono::milliseconds(20));
                Response r; r.message = assistant_message("done"); return r;
            }
        };
        std::atomic<int> effects{0};
        auto model = std::make_shared<SlowTextModel>();
        auto c = config(effects, model);
        c.limits = {8, 1, 1, 1};
        auto gate = std::make_shared<std::promise<void>>();
        auto ready = gate->get_future().share();
        DelegationManager m(c, 8, 64, [ready] { ready.wait(); });
        std::vector<std::shared_ptr<DelegationHandle>> handles;
        for (int i = 0; i < 8; ++i) handles.push_back(m.launch_or_throw(m.root(), "go", {}));
        gate->set_value();
        int completed = 0, failed = 0;
        for (const auto& h : handles) {
            DelegationTaskInfo info;
            auto status = m.wait(h, 10000, info);
            if (status == "completed") { ++completed; check(info.output == "done", "winner output"); }
            else if (status == "failed") ++failed;
        }
        check(completed == 1 && failed == 7, "one model budget winner across eight concurrent real Agents");
        check(model->calls == 1 && m.usage().model_calls == 1 && m.usage().child_runs == 8 && effects == 0,
              "atomic model reservation admits exactly one inner model call under thread contention");
        m.close();
        ++tests;
    }
    check(tests == 14 && concurrency == 3, "delegation real Agent suite counts");
    std::cout << "delegation real Agent tests=" << tests << " concurrent rounds=" << concurrency
              << " each accepted=7 denied=25 completed=7 model-contention-threads=8\n";
}
}
