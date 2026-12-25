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
        check(m.wait(child,5000,info) == "failed" && effects == 0, "parent policy cannot be replaced");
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
        DelegationManager m(c,1,64,[ready] { ready.wait(); });
        auto child = m.launch_or_throw(m.root(),"go",{"read"});
        m.cancel(child);
        gate->set_value();
        DelegationTaskInfo info;
        check(m.wait(child,5000,info) == "cancelled", "queued cancelled terminal");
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
        resume->set_value();
        DelegationTaskInfo p, d;
        check(result == "cancelled" && m.wait(parent,5000,p) == "cancelled"
              && m.wait(descendant,5000,d) == "cancelled", "running cancellation propagates");
        check(model->calls == 1 && effects == 0 && m.usage().model_calls == 1
              && m.usage().child_runs == 2, "running cancel preserves started debit, queued descendant never enters");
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
    std::cout << "delegation real Agent tests=" << tests << " concurrent rounds=" << concurrency
              << " each accepted=7 denied=25 completed=7\n";
}
}
