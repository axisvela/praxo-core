#include "contract04_delegation_internal.hpp"
#include "praxo/contract04_governance.hpp"
#include "praxo/errors.hpp"

namespace praxo::contract04::detail {
namespace {
void debit(const std::shared_ptr<DelegationState>& s,
           const std::shared_ptr<DelegationNodeState>& n,
           const std::string& unit, const std::string& tool, const Json& args) {
    std::lock_guard lock(s->mutex);
    auto [c, reason] = reserve_locked(s, n, unit, tool, args, "");
    if (c) reason = dispatch_call(c);
    if (reason != "dispatched") {
        auto code = reason == "budget-denied"
            ? unit == "modelCalls" ? "AGENT_MODEL_CALL_LIMIT" : "AGENT_TOOL_CALL_LIMIT"
            : delegation_wire_code(reason);
        throw PraxoError(code, reason);
    }
}
class BudgetModel : public Model {
public:
    BudgetModel(std::shared_ptr<DelegationState> s, std::shared_ptr<DelegationNodeState> n)
        : s_(std::move(s)), n_(std::move(n)) {}
    Response generate(const Request& r) override {
        debit(s_, n_, "modelCalls", "", Json::object());
        return s_->config.model->generate(r);
    }
private:
    std::shared_ptr<DelegationState> s_;
    std::shared_ptr<DelegationNodeState> n_;
};
}
RunResult run_node(const std::shared_ptr<DelegationState>& s,
                   const std::shared_ptr<DelegationNodeState>& n, const std::string& prompt) {
    if (!s->config.model) throw PraxoError("AGENT_INVALID_OPTIONS", "delegation model required");
    AgentOptions options(std::make_shared<BudgetModel>(s, n));
    options.max_steps = s->config.max_steps;
    options.middleware = s->config.middleware;
    options.interrupt_on = s->config.interrupt_on;
    options.on_interrupt_decision = s->config.on_interrupt_decision;
    options.tools = std::make_shared<ToolRegistry>();
    for (const auto& name : n->tools) {
        auto it = s->tools.find(name);
        if (it == s->tools.end()) throw PraxoError("AGENT_INVALID_OPTIONS", "unbound child tool");
        auto tool = it->second;
        options.tools->register_tool(std::make_shared<FuncTool>(
            name, tool->description(), [s, n, tool, name](const Json& args) {
                debit(s, n, "toolCalls", name, args);
                return tool->invoke(args);
            }));
    }
    options.policy = [s, n](const Action& a) {
        std::lock_guard lock(s->mutex);
        auto reason = authorize_locked(*s, n, a.kind == "tool.invoke" ? "toolCalls" : "modelCalls",
                                       a.tool_name.value_or(""), a.arguments);
        if (reason == "policy-error") throw PraxoError("AGENT_POLICY_FAILED", reason);
        return Decision{reason == "authorized", reason};
    };
    options.cancellation = [s, n] { std::lock_guard lock(s->mutex); return n->cancelled; };
    options = governed_options(options, {n->tools.begin(), n->tools.end()});
    return Agent(options).run(Session{n->id, {}}, prompt);
}
void worker(const std::shared_ptr<DelegationState>& s) {
    for (;;) {
        std::shared_ptr<DelegationNodeState> n;
        {
            std::unique_lock lock(s->mutex);
            s->changed.wait(lock, [&] { return s->closing || !s->queue.empty(); });
            if (s->closing) break;
        }
        if (s->before_claim) {
            try { s->before_claim(); } catch (...) {}
        }
        {
            std::lock_guard lock(s->mutex);
            if (s->closing) break;
            if (s->queue.empty()) continue;
            n = s->queue.front();
            s->queue.pop_front();
            if (n->cancelled) continue;
            n->status = "running";
        }
        try {
            auto r = run_node(s, n, n->prompt);
            std::lock_guard lock(s->mutex);
            if (n->cancelled || s->closing) {
                n->status = "cancelled";
                n->output.clear();
                n->error.clear();
            } else {
                n->status = "completed";
                n->output = r.output;
                n->error.clear();
            }
        } catch (const PraxoError& e) {
            std::lock_guard lock(s->mutex);
            if (n->cancelled || s->closing) {
                n->status = "cancelled";
                n->output.clear();
                n->error.clear();
            } else {
                n->status = "failed";
                n->error = e.code() + ": " + e.what();
            }
        } catch (const std::exception& e) {
            std::lock_guard lock(s->mutex);
            if (n->cancelled || s->closing) {
                n->status = "cancelled";
                n->output.clear();
                n->error.clear();
            } else {
                n->status = "failed";
                n->error = e.what();
            }
        } catch (...) {
            std::lock_guard lock(s->mutex);
            if (n->cancelled || s->closing) {
                n->status = "cancelled";
                n->output.clear();
                n->error.clear();
            } else {
                n->status = "failed";
                n->error = "unknown error";
            }
        }
        s->changed.notify_all();
    }
    {
        std::lock_guard lock(s->mutex);
        --s->active_workers;
    }
    s->changed.notify_all();
}
}
