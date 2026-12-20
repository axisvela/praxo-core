#include <algorithm>
#include <chrono>
#include <exception>
#include <functional>
#include <iostream>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/candidate.hpp"
#include "praxo/errors.hpp"
#include "praxo/middleware.hpp"
#include "praxo/models.hpp"

using namespace praxo;
using namespace praxo::candidate;

namespace {

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

ExecutionFailure expect_failure(const std::function<void()>& action,
                                const std::string& code) {
    try {
        action();
    } catch (const ExecutionFailure& failure) {
        check(failure.code() == code,
              "expected " + code + ", got " + failure.code());
        return failure;
    }
    throw std::runtime_error("expected failure " + code);
}

std::string cause_message(const ExecutionFailure& failure) {
    if (!failure.cause()) return "";
    try {
        std::rethrow_exception(failure.cause());
    } catch (const std::exception& error) {
        return error.what();
    } catch (...) {
        return "<unknown>";
    }
}

Json object() { return Json::object(); }

class RecordingTool : public Tool {
public:
    using Function = std::function<Json(const Json&)>;
    RecordingTool(std::string name, Function function)
        : name_(std::move(name)), function_(std::move(function)) {}

    std::string name() const override { return name_; }
    std::string description() const override { return name_; }
    Json invoke(const Json& arguments) override {
        ++calls;
        last = arguments;
        return function_(arguments);
    }

    int calls = 0;
    Json last = Json(nullptr);

private:
    std::string name_;
    Function function_;
};

class ProposalModel : public Model {
public:
    explicit ProposalModel(Message proposal) : proposal_(std::move(proposal)) {}

    Response generate(const Request& request) override {
        requests.push_back(request);
        Response response;
        if (requests.size() == 1) {
            response.message = proposal_;
        } else {
            response.message = assistant_message("final");
        }
        return response;
    }

    Message proposal_;
    std::vector<Request> requests;
};

class TwoToolModel : public Model {
public:
    Response generate(const Request&) override {
        Response response;
        if (calls++ == 0) {
            ToolCall fail;
            fail.id = "one";
            fail.name = "fail";
            fail.arguments = Json::object();
            ToolCall ok;
            ok.id = "two";
            ok.name = "ok";
            ok.arguments = Json::object();
            response.message = assistant_message("", {fail, ok});
        } else {
            response.message = assistant_message("done");
        }
        return response;
    }

    int calls = 0;
};

class StreamOrderModel : public StreamingModel {
public:
    Response generate(const Request&) override {
        path = "generate";
        Response response;
        response.message = assistant_message("done");
        return response;
    }

    Response generate_stream(
        const Request&,
        const std::function<void(const std::string&)>&) override {
        path = "generate_stream";
        Response response;
        response.message = assistant_message("done");
        return response;
    }

    std::string path;
};

class ThrowingModel : public Model {
public:
    explicit ThrowingModel(std::exception_ptr error) : error_(std::move(error)) {}
    Response generate(const Request&) override {
        std::rethrow_exception(error_);
    }

private:
    std::exception_ptr error_;
};

class RecordingSink : public EventSink {
public:
    std::vector<std::string> types;
    void emit(const Event& event) override { types.push_back(event.type); }
};

class ThrowingSink : public EventSink {
public:
    ThrowingSink(std::string type, std::exception_ptr error)
        : type_(std::move(type)), error_(std::move(error)) {}
    std::vector<std::string> types;
    void emit(const Event& event) override {
        types.push_back(event.type);
        if (event.type == type_) std::rethrow_exception(error_);
    }

private:
    std::string type_;
    std::exception_ptr error_;
};

std::string failure_message(std::exception_ptr error) {
    if (!error) return "";
    try {
        std::rethrow_exception(error);
    } catch (const std::exception& failure) {
        return failure.what();
    } catch (...) {
        return "<unknown>";
    }
}

std::string failure_code(std::exception_ptr error) {
    if (!error) return "";
    try {
        std::rethrow_exception(error);
    } catch (const PraxoError& failure) {
        return failure.code();
    } catch (...) {
        return "";
    }
}

class DeadlineModel : public Model {
public:
    explicit DeadlineModel(
        std::chrono::milliseconds delay = std::chrono::milliseconds::zero())
        : delay_(delay) {}

    Response generate(const Request&) override {
        active_seen = deadline_active();
        owned_seen = deadline_owned();
        current_seen = current_deadline().has_value();
        remaining_seen = remaining_time();
        if (delay_.count() > 0) {
            std::this_thread::sleep_for(delay_);
        }
        Response response;
        response.message = assistant_message("done");
        return response;
    }

    std::optional<std::chrono::milliseconds> remaining_seen;
    bool active_seen = false;
    bool owned_seen = false;
    bool current_seen = false;

private:
    std::chrono::milliseconds delay_;
};

class FailingLedger : public OutcomeLedger {
public:
    void record_outcome(const OutcomeRecord&) override {
        throw PraxoError("LEDGER_FAILED", "ledger failed");
    }
};

class ThrowingPrimaryModel : public Model {
public:
    Response generate(const Request&) override {
        throw PraxoError("PRIMARY_FAILED", "primary model failure");
    }
};

class CancelOnGenerateModel : public Model {
public:
    explicit CancelOnGenerateModel(bool& flag) : flag_(flag) {}
    Response generate(const Request&) override {
        flag_ = true;
        Response response;
        response.message = assistant_message("done");
        return response;
    }

private:
    bool& flag_;
};

Json edited_arguments() {
    Json edited = Json::object();
    Json value = Json::object();
    value["text"] = "edited";
    edited["value"] = value;
    return edited;
}

Json untouched_arguments() {
    Json arguments = Json::object();
    arguments["value"] = "untouched";
    return arguments;
}

Message two_call_proposal() {
    ToolCall original;
    original.id = "original-id";
    original.name = "echo";
    Json original_args = Json::object();
    Json original_value = Json::object();
    original_value["text"] = "original";
    original_args["value"] = original_value;
    original.arguments = original_args;
    ToolCall untouched;
    untouched.id = "untouched-id";
    untouched.name = "untouched";
    untouched.arguments = untouched_arguments();
    return assistant_message("tool proposal", {original, untouched});
}

std::shared_ptr<ToolRegistry> dual_registry(int* echo_calls, int* replacement_calls,
                                            int* untouched_calls,
                                            Json* untouched_seen) {
    auto registry = std::make_shared<ToolRegistry>();
    registry->register_tool(std::make_shared<RecordingTool>(
        "echo", [echo_calls](const Json& arguments) {
            ++*echo_calls;
            return arguments;
        }));
    registry->register_tool(std::make_shared<RecordingTool>(
        "replacement", [replacement_calls](const Json& arguments) {
            ++*replacement_calls;
            return arguments;
        }));
    registry->register_tool(std::make_shared<RecordingTool>(
        "untouched", [untouched_calls, untouched_seen](const Json& arguments) {
            ++*untouched_calls;
            *untouched_seen = arguments;
            return arguments;
        }));
    return registry;
}

void exec_01() {
    Json edited = edited_arguments();
    Json untouched_args = untouched_arguments();

    {
        int echo_calls = 0;
        int replacement_calls = 0;
        int untouched_calls = 0;
        Json untouched_seen = Json(nullptr);
        auto registry = dual_registry(&echo_calls, &replacement_calls,
                                      &untouched_calls, &untouched_seen);
        auto model = std::make_shared<ProposalModel>(two_call_proposal());
        AgentOptions options(model);
        options.tools = registry;
        Middleware middleware;
        middleware.before_tool = [edited](ToolCall call) {
            if (call.id == "original-id") {
                ToolCall replacement;
                replacement.id = "replacement-id";
                replacement.name = "replacement";
                replacement.arguments = edited;
                return replacement;
            }
            return call;
        };
        options.middleware.push_back(middleware);
        Runner runner(std::move(options),
                      ExecutionControls(
                          std::vector<std::string>{"echo", "replacement",
                                                   "untouched"},
                          true, false));
        auto result = runner.run(Session{"s1", {}}, "go");
        check(result.output == "final", "middleware replacement output");
        check(model->requests.size() == 2, "middleware replacement requests");
        const auto& messages = model->requests[1].messages;
        check(messages.size() == 4, "history size");
        check(messages[0].role == USER && messages[0].content.value_or("") == "go",
              "history user message");
        check(messages[1].role == ASSISTANT, "history assistant message");
        check(messages[1].tool_calls.size() == 2, "history call count");
        check(messages[1].tool_calls[0].id == "replacement-id" &&
                  messages[1].tool_calls[0].name == "replacement" &&
                  messages[1].tool_calls[0].arguments == edited,
              "history effective replacement call");
        check(messages[1].tool_calls[1].id == "untouched-id" &&
                  messages[1].tool_calls[1].name == "untouched" &&
                  messages[1].tool_calls[1].arguments == untouched_args,
              "history untouched call");
        check(messages[2].role == TOOL &&
                  messages[2].tool_id.value_or("") == "replacement-id" &&
                  messages[2].content.value_or("") == edited.dump(),
              "replacement result id and content");
        check(messages[3].role == TOOL &&
                  messages[3].tool_id.value_or("") == "untouched-id",
              "untouched result id");
        check(echo_calls == 0 && replacement_calls == 1 && untouched_calls == 1,
              "middleware replacement execution");
        check(untouched_seen == untouched_args, "untouched arguments");
        check(model->proposal_.tool_calls.size() == 2 &&
                  model->proposal_.tool_calls[0].id == "original-id" &&
                  model->proposal_.tool_calls[0].arguments["value"]["text"] ==
                      Json("original"),
              "proposal not mutated");
    }

    {
        int echo_calls = 0;
        int replacement_calls = 0;
        int untouched_calls = 0;
        Json untouched_seen = Json(nullptr);
        auto registry = dual_registry(&echo_calls, &replacement_calls,
                                      &untouched_calls, &untouched_seen);
        auto model = std::make_shared<ProposalModel>(two_call_proposal());
        AgentOptions options(model);
        options.tools = registry;
        options.interrupt_on = {"echo"};
        options.on_interrupt_decision = [edited](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Edit;
            decision.arguments = edited;
            return decision;
        };
        Runner runner(std::move(options),
                      ExecutionControls(
                          std::vector<std::string>{"echo", "untouched"}, true,
                          false));
        auto result = runner.run(Session{"s1", {}}, "go");
        check(result.output == "final", "hitl edit output");
        const auto& messages = model->requests[1].messages;
        check(messages[1].tool_calls[0].id == "original-id" &&
                  messages[1].tool_calls[0].name == "echo" &&
                  messages[1].tool_calls[0].arguments == edited,
              "hitl edited history call");
        check(messages[2].tool_id.value_or("") == "original-id" &&
                  messages[2].content.value_or("") == edited.dump(),
              "hitl edited result id");
        check(echo_calls == 1, "hitl edit executed once");
    }

    {
        int echo_calls = 0;
        int replacement_calls = 0;
        int untouched_calls = 0;
        Json untouched_seen = Json(nullptr);
        auto registry = dual_registry(&echo_calls, &replacement_calls,
                                      &untouched_calls, &untouched_seen);
        auto proposal = two_call_proposal();
        auto model = std::make_shared<ProposalModel>(proposal);
        AgentOptions options(model);
        options.tools = registry;
        options.interrupt_on = {"echo"};
        options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Respond;
            decision.response = "synthetic";
            return decision;
        };
        Runner runner(std::move(options),
                      ExecutionControls(
                          std::vector<std::string>{"echo", "untouched"}, true,
                          false));
        auto result = runner.run(Session{"s1", {}}, "go");
        check(result.output == "final", "hitl respond output");
        const auto& messages = model->requests[1].messages;
        check(messages[1].tool_calls[0].id == "original-id" &&
                  messages[1].tool_calls[0].name == "echo" &&
                  messages[1].tool_calls[0].arguments ==
                      proposal.tool_calls[0].arguments,
              "hitl respond history call");
        check(messages[2].tool_id.value_or("") == "original-id" &&
                  messages[2].content.value_or("") == Json("synthetic").dump(),
              "hitl respond result id and content");
        check(echo_calls == 0 && untouched_calls == 1,
              "hitl respond skips tool execution");
    }
}

void exec_02() {
    auto model = std::make_shared<StreamOrderModel>();
    std::vector<std::string> order;
    AgentOptions options(model);
    options.model_middleware.push_back(
        [&order](ModelHandler next) {
            return [&order, next](const Request& request) {
                order.push_back("outer");
                return next(request);
            };
        });
    options.model_middleware.push_back(
        [&order](ModelHandler next) {
            return [&order, next](const Request& request) {
                order.push_back("inner");
                return next(request);
            };
        });
    Runner runner(std::move(options),
                  ExecutionControls(std::vector<std::string>{}, true, false));
    runner.run(Session{"s1", {}}, "go");
    check(order == std::vector<std::string>({"outer", "inner"}),
          "non-stream middleware ordering");
    check(model->path == "generate", "non-stream base path");
    order.clear();
    runner.run_stream(Session{"s1", {}}, "go", [](const std::string&) {});
    check(order == std::vector<std::string>({"outer", "inner"}),
          "stream middleware ordering");
    check(model->path == "generate_stream", "stream base path");
}

void exec_03() {
    auto registry = std::make_shared<ToolRegistry>();
    int fail_calls = 0;
    int ok_calls = 0;
    registry->register_tool(std::make_shared<RecordingTool>(
        "fail", [&fail_calls](const Json&) -> Json {
            ++fail_calls;
            throw std::runtime_error("tool failed");
        }));
    registry->register_tool(std::make_shared<RecordingTool>(
        "ok", [&ok_calls](const Json&) {
            ++ok_calls;
            return Json("ok-result");
        }));
    auto model = std::make_shared<TwoToolModel>();
    std::vector<std::string> observed;
    std::vector<std::string> streamed;
    Json ok_value = Json(nullptr);
    bool fail_error = false;
    AgentOptions options(model);
    options.tools = registry;
    options.max_parallel_tools = 2;
    options.on_tool_result = [&](const ToolCall& call, const Json& value,
                                 std::exception_ptr error) {
        observed.push_back(call.name);
        if (call.name == "ok") ok_value = value;
        if (call.name == "fail" && error) fail_error = true;
    };
    options.on_stream = [&](const StreamPart& part) {
        if (part.kind == "tasks" && part.data.contains("status") &&
            part.data.at("status") == Json("end")) {
            streamed.push_back(part.data.at("name").as_string());
        }
    };
    Runner runner(std::move(options),
                  ExecutionControls(std::vector<std::string>{"fail", "ok"},
                                    true, false));
    auto failure = expect_failure(
        [&] { runner.run(Session{"s1", {}}, "go"); },
        "TOOL_INVOCATION_FAILED");
    check(failure.operation() == "tool.invoke", "batch first failure operation");
    check(fail_calls == 1 && ok_calls == 1, "batch both tools executed");
    check(observed.size() == 2 &&
              std::count(observed.begin(), observed.end(), "fail") == 1 &&
              std::count(observed.begin(), observed.end(), "ok") == 1,
          "batch both outcomes observed");
    check(ok_value == Json("ok-result") && fail_error,
          "batch outcome values observed");
    check(streamed.size() == 2 &&
              std::count(streamed.begin(), streamed.end(), "fail") == 1 &&
              std::count(streamed.begin(), streamed.end(), "ok") == 1,
          "batch both stream outcomes delivered");
}

void exec_04() {
    bool cancelled = false;
    int after = 0;
    AgentOptions options(std::make_shared<StaticModel>("done"));
    Middleware middleware;
    middleware.after_run = [&](const RunResult*, const std::string*) {
        ++after;
        cancelled = true;
    };
    options.middleware.push_back(middleware);
    options.cancellation = [&] { return cancelled; };
    RecordingSink sink;
    options.events = &sink;
    std::vector<Json> streamed_values;
    options.on_stream = [&](const StreamPart& part) {
        if (part.kind == "values" && part.data.is_object() &&
            part.data.contains("status")) {
            streamed_values.push_back(part.data);
        }
    };
    Runner runner(std::move(options),
                  ExecutionControls(std::vector<std::string>{}, true, false));
    auto failure = expect_failure(
        [&] { runner.run(Session{"s1", {}}, "go"); }, "AGENT_CANCELLED");
    check(failure.category() == "lifecycle" &&
              failure.operation() == "run.execute",
          "terminal cancellation classification");
    check(after == 1, "after-run invoked before cancellation commit");
    check(sink.types == std::vector<std::string>({"run.started", "run.failed"}),
          "terminal cancellation single failure event");
    check(streamed_values.size() == 1 &&
              streamed_values[0].at("status") == Json("cancelled") &&
              streamed_values[0].at("reason") == Json("AGENT_CANCELLED"),
          "terminal cancellation stream projection");

    bool throwing_cancel = true;
    AgentOptions throwing_options(std::make_shared<StaticModel>("done"));
    throwing_options.cancellation = [&] { return throwing_cancel; };
    throwing_options.on_stream = [](const StreamPart& part) {
        if (part.kind == "values" && part.data.is_object() &&
            part.data.contains("status")) {
            throw std::runtime_error("stream failed");
        }
    };
    Runner throwing_runner(
        std::move(throwing_options),
        ExecutionControls(std::vector<std::string>{}, true, false));
    auto throwing_failure = expect_failure(
        [&] { throwing_runner.run(Session{"s2", {}}, "go"); },
        "AGENT_CANCELLED");
    check(throwing_failure.code() == "AGENT_CANCELLED",
          "stream failure preserves cancellation");
}

void exec_05() {
    {
        AgentOptions options(std::make_shared<ThrowingModel>(
            std::make_exception_ptr(std::runtime_error("primary"))));
        Middleware middleware;
        middleware.after_run = [](const RunResult*, const std::string*) {
            throw std::runtime_error("secondary");
        };
        options.middleware.push_back(middleware);
        ThrowingSink sink(
            "run.failed",
            std::make_exception_ptr(std::runtime_error("reporting")));
        options.events = &sink;
        Runner runner(std::move(options),
                      ExecutionControls(std::vector<std::string>{}, true,
                                        false));
        auto failure = expect_failure(
            [&] { runner.run(Session{"s1", {}}, "go"); }, "AGENT_MODEL_FAILED");
        check(cause_message(failure) == "primary",
              "model primary survives cleanup and reporting");
        auto secondary = failure.secondary_errors();
        check(secondary.size() == 2 &&
                  failure_code(secondary[0]) == "MIDDLEWARE_FAILED" &&
                  failure_code(secondary[1]) == "SINK_DELIVERY_FAILED",
              "model primary retains cleanup and reporting secondaries");
        check(failure.projection().size() == 3 &&
                  !failure.projection().contains("secondary") &&
                  !failure.projection().contains("cause"),
              "secondary errors stay local to projection");
    }

    {
        auto registry = std::make_shared<ToolRegistry>();
        registry->register_tool(std::make_shared<RecordingTool>(
            "fail", [](const Json&) -> Json {
                throw std::runtime_error("primary tool");
            }));
        registry->register_tool(std::make_shared<RecordingTool>(
            "ok", [](const Json&) { return Json("ok-result"); }));
        auto model = std::make_shared<TwoToolModel>();
        AgentOptions options(model);
        options.tools = registry;
        Middleware middleware;
        middleware.after_run = [](const RunResult*, const std::string*) {
            throw std::runtime_error("secondary");
        };
        options.middleware.push_back(middleware);
        Runner runner(std::move(options),
                      ExecutionControls(std::vector<std::string>{"fail", "ok"},
                                        true, false));
        auto failure = expect_failure(
            [&] { runner.run(Session{"s1", {}}, "go"); },
            "TOOL_INVOCATION_FAILED");
        check(cause_message(failure) == "primary tool",
              "tool primary survives cleanup");
    }
}

void exec_06() {
    ThrowingSink sink(
        "run.completed",
        std::make_exception_ptr(std::runtime_error("completion secret")));
    AgentOptions options(std::make_shared<StaticModel>("done"));
    options.events = &sink;
    Runner runner(std::move(options),
                  ExecutionControls(std::vector<std::string>{}, true, false));
    auto failure = expect_failure(
        [&] { runner.run(Session{"s1", {}}, "go"); }, "SINK_DELIVERY_FAILED");
    check(failure.category() == "transport" &&
              failure.operation() == "sink.emit",
          "completion delivery classification");
    check(sink.types == std::vector<std::string>({"run.started", "run.completed"}),
          "completion delivery has no opposite terminal event");
}

void err_03() {
    ExecutionFailure cancelled("AGENT_CANCELLED", "lifecycle", "run.execute");
    ExecutionFailure deadline("AGENT_DEADLINE_EXCEEDED", "lifecycle",
                              "run.execute");
    ExecutionFailure timeout("MODEL_HTTP", "transport", "model.generate");

    ExecutionOutcome cancellation = outcome_of(cancelled);
    check(cancellation.state == ExecutionState::Cancelled &&
              cancellation.code == "AGENT_CANCELLED" &&
              cancellation.category == "lifecycle" &&
              cancellation.operation == "run.execute",
          "cancellation outcome fields");
    check(cancellation.effects == EffectCertainty::Unknown &&
              !cancellation.retry_authorized(),
          "cancellation leaves effects unknown");

    ExecutionOutcome expired = outcome_of(deadline);
    check(expired.state == ExecutionState::Failed &&
              expired.code == "AGENT_DEADLINE_EXCEEDED" &&
              expired.effects == EffectCertainty::Unknown &&
              !expired.retry_authorized(),
          "deadline leaves effects unknown");

    ExecutionOutcome generic = outcome_of(timeout);
    check(generic.effects == EffectCertainty::Unknown &&
              !generic.retry_authorized(),
          "generic timeout leaves effects unknown");

    check(!outcome_with_effects(timeout, EffectCertainty::NoEffect, false)
               .retry_authorized(),
          "no-effect without verified evidence cannot retry");
    check(outcome_with_effects(timeout, EffectCertainty::NoEffect, true)
              .retry_authorized(),
          "verified no-effect evidence authorizes retry");
    check(!outcome_with_effects(timeout, EffectCertainty::Committed, true)
               .retry_authorized(),
          "committed effects cannot retry");
    check(!outcome_with_effects(cancelled, EffectCertainty::Unknown, true)
               .retry_authorized(),
          "unknown effects cannot retry even with evidence flag");
}

void obs_01() {
    ExecutionFailure first(
        "AGENT_MODEL_FAILED", "model", "model.generate",
        std::make_exception_ptr(std::runtime_error("secret message one")));
    ExecutionFailure second(
        "AGENT_MODEL_FAILED", "model", "model.generate",
        std::make_exception_ptr(std::runtime_error("secret message two")));
    Json labels_first = metric_labels(first);
    Json labels_second = metric_labels(second);
    check(labels_first == labels_second, "messages do not create metric series");
    check(labels_first.size() == 3 &&
              labels_first.at("code") == Json("AGENT_MODEL_FAILED") &&
              labels_first.at("category") == Json("model") &&
              labels_first.at("operation") == Json("model.generate"),
          "metric labels are bounded classifications");
    check(!labels_first.contains("message") && !labels_first.contains("cause") &&
              !labels_first.contains("run_id"),
          "metric labels exclude messages and causes");

    Json raw = Json::object();
    raw["code"] = "AGENT_MODEL_FAILED";
    raw["category"] = "model";
    raw["operation"] = "model.generate";
    raw["run_id"] = "run-1";
    raw["session_id"] = "session-1";
    raw["message"] = "secret message one";
    raw["tool"] = "record";
    raw["url"] = "https://example.invalid";
    raw["arguments"] = Json::object();
    raw["cause"] = "credential";
    Json bounded_first = bounded_metric_labels(raw);
    raw["run_id"] = "run-2";
    raw["message"] = "secret message two";
    Json bounded_second = bounded_metric_labels(raw);
    check(bounded_first == bounded_second,
          "unique run ids do not create metric series");
    check(bounded_first.size() == 3 &&
              !bounded_first.contains("run_id") &&
              !bounded_first.contains("message") &&
              !bounded_first.contains("tool") &&
              !bounded_first.contains("url") &&
              !bounded_first.contains("arguments") &&
              !bounded_first.contains("cause"),
          "bounded metric projection drops unbounded values");
    check(metric_label_allowed("code") && metric_label_allowed("category") &&
              metric_label_allowed("operation"),
          "bounded metric keys accepted");
    for (const std::string key :
         {"message", "cause", "run_id", "session_id", "tool", "url",
          "arguments", "providerBody"}) {
        check(!metric_label_allowed(key), "unbounded metric key rejected: " + key);
    }
}

void exec_07() {
    auto ledger = std::make_shared<MemoryOutcomeLedger>();
    auto model = std::make_shared<DeadlineModel>();
    AgentOptions options(model);
    options.deadline = std::chrono::milliseconds(1000);
    options.outcome_ledger = ledger;
    auto result = run_agent(std::move(options), Session{"s1", {}}, "go");
    check(result.output == "done", "deadline success output");
    check(model->active_seen && model->owned_seen && model->current_seen,
          "deadline context propagated");
    check(model->remaining_seen && *model->remaining_seen > std::chrono::milliseconds::zero(),
          "remaining deadline propagated");
    check(!deadline_active() && !deadline_expired() && !deadline_owned(),
          "deadline context cleared after run");
    auto records = ledger->all_records();
    check(records.size() == 1, "success ledger record count");
    check(records[0].run_id == result.run_id && records[0].session_id == "s1" &&
              records[0].state == "succeeded" && records[0].reason == "OK" &&
              records[0].effect_certainty == EffectCertainty::Unknown &&
              !records[0].retry_authorized,
          "success ledger record");
    auto loaded = ledger->load_outcome(result.run_id);
    check(loaded.has_value() && *loaded == records[0], "ledger load outcome");
    check(!ledger->load_outcome("missing").has_value(), "missing ledger outcome");

    std::vector<OutcomeRecord> callback_records;
    AgentOptions callback_options(std::make_shared<StaticModel>("done"));
    callback_options.outcome_ledger =
        [&](const OutcomeRecord& record) { callback_records.push_back(record); };
    run_agent(std::move(callback_options), Session{"s2", {}}, "go");
    check(callback_records.size() == 1 && callback_records[0].state == "succeeded" &&
              callback_records[0].reason == "OK",
          "callback outcome ledger");

    auto expired_ledger = std::make_shared<MemoryOutcomeLedger>();
    auto expired_model = std::make_shared<DeadlineModel>(
        std::chrono::milliseconds(80));
    AgentOptions expired_options(expired_model);
    expired_options.deadline = std::chrono::milliseconds(15);
    expired_options.outcome_ledger = expired_ledger;
    try {
        run_agent(std::move(expired_options), Session{"s3", {}}, "go");
        throw std::runtime_error("expected deadline failure");
    } catch (const PraxoError& error) {
        check(error.code() == "AGENT_DEADLINE_EXCEEDED",
              "expired deadline maps to AGENT_DEADLINE_EXCEEDED");
    }
    check(!deadline_active() && !deadline_expired(),
          "expired deadline context cleared after run");
    auto expired_records = expired_ledger->all_records();
    check(expired_records.size() == 1 && expired_records[0].state == "failed" &&
              expired_records[0].reason == "AGENT_DEADLINE_EXCEEDED",
          "expired deadline ledger record");

    auto candidate_ledger = std::make_shared<MemoryOutcomeLedger>();
    AgentOptions candidate_options(
        std::make_shared<DeadlineModel>(std::chrono::milliseconds(80)));
    candidate_options.deadline = std::chrono::milliseconds(15);
    candidate_options.outcome_ledger = candidate_ledger;
    Runner candidate_runner(
        std::move(candidate_options),
        ExecutionControls(std::vector<std::string>{}, true, false));
    auto candidate_failure = expect_failure(
        [&] { candidate_runner.run(Session{"s4", {}}, "go"); },
        "AGENT_DEADLINE_EXCEEDED");
    check(candidate_failure.category() == "lifecycle" &&
              candidate_failure.operation() == "run.execute",
          "candidate deadline classification");
    auto candidate_records = candidate_ledger->all_records();
    check(candidate_records.size() == 1 &&
              candidate_records[0].state == "failed" &&
              candidate_records[0].reason == "AGENT_DEADLINE_EXCEEDED",
          "candidate deadline ledger record");

    auto nonpositive_model = std::make_shared<DeadlineModel>();
    AgentOptions nonpositive_options(nonpositive_model);
    nonpositive_options.deadline = std::chrono::milliseconds(0);
    try {
        run_agent(std::move(nonpositive_options), Session{"s5", {}}, "go");
        throw std::runtime_error("expected non-positive deadline failure");
    } catch (const PraxoError& error) {
        check(error.code() == "AGENT_DEADLINE_EXCEEDED",
              "non-positive deadline rejected");
    }
    check(!nonpositive_model->active_seen && !deadline_active(),
          "non-positive deadline rejected before run");

    auto cancel_ledger = std::make_shared<MemoryOutcomeLedger>();
    bool cancelled = false;
    AgentOptions cancel_options(
        std::make_shared<CancelOnGenerateModel>(cancelled));
    cancel_options.cancellation = [&] { return cancelled; };
    cancel_options.outcome_ledger = cancel_ledger;
    try {
        run_agent(std::move(cancel_options), Session{"s6", {}}, "go");
        throw std::runtime_error("expected cancellation failure");
    } catch (const PraxoError& error) {
        check(error.code() == "AGENT_CANCELLED", "cancellation preserved");
    }
    auto cancel_records = cancel_ledger->all_records();
    check(cancel_records.size() == 1 && cancel_records[0].state == "cancelled" &&
              cancel_records[0].reason == "AGENT_CANCELLED",
          "cancellation ledger record");
}

void exec_08() {
    AgentOptions primary_options(std::make_shared<ThrowingPrimaryModel>());
    primary_options.outcome_ledger = std::make_shared<FailingLedger>();
    Middleware cleanup;
    cleanup.after_run = [](const RunResult*, const std::string*) {
        throw PraxoError("CLEANUP_FAILED", "cleanup failed");
    };
    primary_options.middleware.push_back(cleanup);
    try {
        run_agent(std::move(primary_options), Session{"s1", {}}, "go");
        throw std::runtime_error("expected primary failure");
    } catch (const PraxoError& error) {
        check(error.code() == "PRIMARY_FAILED" &&
                  std::string(error.what()) == "primary model failure",
              "primary error preserved");
        auto secondary = error.secondary_errors();
        check(secondary.size() == 2 &&
                  failure_code(secondary[0]) == "CLEANUP_FAILED" &&
                  failure_code(secondary[1]) == "LEDGER_FAILED",
              "cleanup and ledger failures retained as secondary");
    }

    AgentOptions candidate_options(
        std::make_shared<ThrowingPrimaryModel>());
    candidate_options.outcome_ledger = std::make_shared<FailingLedger>();
    Runner runner(std::move(candidate_options),
                  ExecutionControls(std::vector<std::string>{}, true, false));
    auto failure = expect_failure(
        [&] { runner.run(Session{"s2", {}}, "go"); }, "AGENT_MODEL_FAILED");
    auto secondary = failure.secondary_errors();
    check(secondary.size() == 1 && failure_code(secondary[0]) == "LEDGER_FAILED",
          "candidate ledger failure retained as secondary");
    check(cause_message(failure) == "primary model failure",
          "candidate primary cause preserved");

    auto first = std::make_exception_ptr(PraxoError("FIRST", "first"));
    auto second = std::make_exception_ptr(PraxoError("SECOND", "second"));
    attach_secondary(first, second);
    attach_secondary(first, second);
    attach_secondary(first, first);
    check(secondary_errors(first).size() == 1 &&
              secondary_errors(first)[0] == second,
          "secondary errors deduplicated");

    AgentOptions success_options(std::make_shared<StaticModel>("done"));
    success_options.outcome_ledger = std::make_shared<FailingLedger>();
    auto success = run_agent(std::move(success_options), Session{"s3", {}}, "go");
    check(success.output == "done" && success.secondary_errors.size() == 1 &&
              failure_code(success.secondary_errors[0]) == "LEDGER_FAILED",
          "ledger failure preserves primary result");
}

void err_04() {
    OutcomeRecord record;
    record.run_id = "run-1";
    record.session_id = "session-1";
    record.state = "failed";
    record.reason = "AGENT_DEADLINE_EXCEEDED";
    record.effect_certainty = EffectCertainty::Unknown;
    record.retry_authorized = false;
    validate_outcome_record(record);

    auto expect_invalid = [](OutcomeRecord candidate) {
        try {
            validate_outcome_record(candidate);
            throw std::runtime_error("expected invalid outcome record");
        } catch (const PraxoError& error) {
            check(error.code() == "AGENT_INVALID_OPTIONS",
                  "invalid outcome uses AGENT_INVALID_OPTIONS");
        }
    };

    OutcomeRecord invalid = record;
    invalid.run_id.clear();
    expect_invalid(invalid);
    invalid = record;
    invalid.reason.clear();
    expect_invalid(invalid);
    invalid = record;
    invalid.state = "completed";
    expect_invalid(invalid);
    invalid = record;
    invalid.retry_authorized = true;
    expect_invalid(invalid);

    for (const auto certainty :
         {EffectCertainty::Committed, EffectCertainty::NoEffect}) {
        OutcomeRecord retry = record;
        retry.effect_certainty = certainty;
        retry.retry_authorized = true;
        validate_outcome_record(retry);
    }
    OutcomeRecord committed = record;
    committed.state = "succeeded";
    committed.reason = "OK";
    committed.effect_certainty = EffectCertainty::Committed;
    validate_outcome_record(committed);
    check(std::string(effect_certainty_wire(EffectCertainty::Committed)) == "committed" &&
              std::string(effect_certainty_wire(EffectCertainty::NoEffect)) == "no-effect" &&
              std::string(effect_certainty_wire(EffectCertainty::Unknown)) == "unknown",
          "effect certainty wire names");

    MemoryOutcomeLedger ledger;
    ledger.record_outcome(record);
    OutcomeRecord updated = record;
    updated.reason = "AGENT_MAX_STEPS";
    ledger.record_outcome(updated);
    check(ledger.all_records().size() == 1 &&
              ledger.load_outcome("run-1")->reason == "AGENT_MAX_STEPS" &&
              ledger.records().size() == 1,
          "memory ledger updates by run id");
    try {
        ledger.record_outcome(invalid);
        throw std::runtime_error("expected invalid ledger record");
    } catch (const PraxoError& error) {
        check(error.code() == "AGENT_INVALID_OPTIONS",
              "memory ledger validates records");
    }
}

}

int main(int argc, char** argv) {
    std::string name = argc > 1 ? argv[1] : "all";
    try {
        bool found = true;
        if (name == "exec-01" || name == "all") exec_01();
        else if (name == "exec-02") exec_02();
        else if (name == "exec-03") exec_03();
        else if (name == "exec-04") exec_04();
        else if (name == "exec-05") exec_05();
        else if (name == "exec-06") exec_06();
        else if (name == "exec-07") exec_07();
        else if (name == "exec-08") exec_08();
        else if (name == "err-03") err_03();
        else if (name == "err-04") err_04();
        else if (name == "obs-01") obs_01();
        else found = false;
        if (name == "all") {
            exec_02();
            exec_03();
            exec_04();
            exec_05();
            exec_06();
            exec_07();
            exec_08();
            err_03();
            err_04();
            obs_01();
        }
        if (!found) {
            std::cerr << "unknown test " << name << "\n";
            return 1;
        }
        std::cout << "cpp execution contract test passed: " << name << "\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << name << ": " << error.what() << "\n";
        return 1;
    }
}
