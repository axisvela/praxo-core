#include <algorithm>
#include <exception>
#include <functional>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/candidate.hpp"
#include "praxo/errors.hpp"
#include "praxo/models.hpp"

using namespace praxo;
using namespace praxo::candidate;

namespace {

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

class CountingModel : public Model {
public:
    int calls = 0;
    Response generate(const Request&) override {
        ++calls;
        Response response;
        response.message = assistant_message("done");
        return response;
    }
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

class ToolCallModel : public Model {
public:
    explicit ToolCallModel(std::string name) : name_(std::move(name)) {}
    int calls = 0;
    std::vector<Request> requests;
    Response generate(const Request& request) override {
        requests.push_back(request);
        Response response;
        if (calls++ == 0) {
            ToolCall call;
            call.id = "c1";
            call.name = name_;
            call.arguments = Json::object();
            response.message = assistant_message("");
            response.message.tool_calls.push_back(call);
        } else {
            response.message = assistant_message("done");
        }
        return response;
    }

private:
    std::string name_;
};

class StreamModel : public StreamingModel {
public:
    Response generate(const Request&) override {
        Response response;
        response.message = assistant_message("done");
        return response;
    }
    Response generate_stream(
        const Request&,
        const std::function<void(const std::string&)>& on_delta) override {
        on_delta("delta");
        return generate(Request{});
    }
};

class FailingStreamModel : public StreamingModel {
public:
    explicit FailingStreamModel(std::exception_ptr error)
        : error_(std::move(error)) {}
    Response generate(const Request&) override {
        std::rethrow_exception(error_);
    }
    Response generate_stream(
        const Request&,
        const std::function<void(const std::string&)>&) override {
        std::rethrow_exception(error_);
    }

private:
    std::exception_ptr error_;
};

class RecordingSink : public EventSink {
public:
    std::vector<Event> events;
    void emit(const Event& event) override { events.push_back(event); }
};

class ThrowingSink : public EventSink {
public:
    ThrowingSink(std::string type, std::exception_ptr error)
        : type_(std::move(type)), error_(std::move(error)) {}
    std::vector<Event> events;
    void emit(const Event& event) override {
        events.push_back(event);
        if (event.type == type_) std::rethrow_exception(error_);
    }

private:
    std::string type_;
    std::exception_ptr error_;
};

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

std::shared_ptr<Model> tool_model(const std::string& name) {
    return std::make_shared<ToolCallModel>(name);
}

}

void test_candidate_governance();

int main() {
    try {
        test_candidate_governance();
        AgentOptions shipped(std::make_shared<StaticModel>("done"));
        check(run_agent(std::move(shipped), Session{"s1", {}}, "go").output ==
                  "done",
              "shipped default remains permissive");

        {
            auto model = std::make_shared<CountingModel>();
            AgentOptions options(model);
            RecordingSink sink;
            options.events = &sink;
            int middleware_calls = 0;
            Middleware middleware;
            middleware.before_run = [&](const std::string&, const std::string&) {
                ++middleware_calls;
            };
            options.middleware.push_back(middleware);
            Runner runner(std::move(options), ExecutionControls());
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_POLICY_REQUIRED");
            check(failure.category() == "configuration" &&
                      failure.operation() == "run.validate",
                  "policy required classification");
            check(model->calls == 0 && sink.events.empty() &&
                      middleware_calls == 0,
                  "policy required rejects before side effects");
        }

        {
            auto model = std::make_shared<CountingModel>();
            AgentOptions options(model);
            Runner runner(std::move(options),
                          ExecutionControls(std::nullopt, true, false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_TOOL_SCOPE_REQUIRED");
            check(failure.category() == "configuration" &&
                      failure.operation() == "run.validate" && model->calls == 0,
                  "omitted scope rejects before model");
        }

        {
            auto model = std::make_shared<CountingModel>();
            AgentOptions options(model);
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            check(runner.run(Session{"s1", {}}, "go").output == "done",
                  "explicit empty scope allows zero tools");
        }

        {
            auto model = std::make_shared<CountingModel>();
            AgentOptions options(model);
            options.require_tool_scope = true;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            check(runner.run(Session{"s1", {}}, "go").output == "done",
                  "explicit empty scope satisfies legacy scope requirement");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            options.require_policy = true;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_POLICY_REQUIRED");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            Runner runner(std::move(options),
                          ExecutionControls(std::nullopt, false, true));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_POLICY_REQUIRED");
        }

        {
            int calls = 0;
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json&) {
                    ++calls;
                    return Json("ok");
                }));
            auto model = std::make_shared<ToolCallModel>("echo");
            AgentOptions options(model);
            options.tools = registry;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_TOOL_NOT_ALLOWED");
            check(failure.category() == "governance" &&
                      failure.operation() == "tool.authorize" && calls == 0 &&
                      model->requests[0].tools.empty(),
                  "explicit empty scope advertises and permits zero tools");
        }

        {
            int echo_calls = 0;
            int late_calls = 0;
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json&) {
                    ++echo_calls;
                    return Json("echo");
                }));
            auto model = std::make_shared<ToolCallModel>("late");
            AgentOptions options(model);
            options.tools = registry;
            Runner runner(std::move(options),
                          ExecutionControls(std::nullopt, true, true));
            registry->register_tool(std::make_shared<FuncTool>(
                "late", "Late", [&](const Json&) {
                    ++late_calls;
                    return Json("late");
                }));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_TOOL_NOT_ALLOWED");
            check(late_calls == 0 && echo_calls == 0 &&
                      model->requests[0].tools.size() == 1 &&
                      model->requests[0].tools[0].name == "echo",
                  "assembly snapshot excludes later names");

            auto fresh = std::make_shared<ToolCallModel>("late");
            AgentOptions fresh_options(fresh);
            fresh_options.tools = registry;
            Runner fresh_runner(std::move(fresh_options),
                                ExecutionControls(std::nullopt, true, true));
            check(fresh_runner.run(Session{"s1", {}}, "go").output == "done" &&
                      late_calls == 1,
                  "new assembly sees registration");
        }

        {
            int original_calls = 0;
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json&) {
                    ++original_calls;
                    return Json("original");
                }));
            auto original_model = std::make_shared<ToolCallModel>("echo");
            AgentOptions options(original_model);
            options.tools = registry;
            options.policy = [](const Action&) {
                return Decision{true, "ok"};
            };
            options.system_prompt = "original system";
            options.context = ContextBudget{10000, 4};
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{"echo"}));
            Middleware mutate;
            mutate.before_run = [&](const std::string&, const std::string&) {
                AgentOptions& source = runner.options();
                source.model = std::make_shared<StaticModel>("replacement");
                source.policy = nullptr;
                source.allowed_tools = {"excluded"};
                source.system_prompt = "replacement system";
                source.max_steps = 1;
                source.context = ContextBudget{1, 0};
            };
            runner.options().middleware.push_back(mutate);
            check(runner.run(Session{"s1", {}}, "go").output == "done",
                  "effective configuration frozen before middleware");
            check(original_model->calls == 2 && original_calls == 1,
                  "frozen model and tool survive source mutation");
            check(original_model->requests[0].messages[0].content.value_or("") ==
                      "original system",
                  "frozen prompt survives source mutation");
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_POLICY_REQUIRED");
        }

        {
            int calls = 0;
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json&) {
                    ++calls;
                    return Json("ok");
                }));
            auto model = std::make_shared<ToolCallModel>("echo");
            AgentOptions options(model);
            options.tools = registry;
            options.allowed_tools = {"excluded"};
            Runner runner(std::move(options),
                          ExecutionControls(std::nullopt, true, true));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_TOOL_NOT_ALLOWED");
            check(calls == 0, "legacy allowlist still restricts candidate scope");
        }

        {
            auto secret = std::make_exception_ptr(
                std::runtime_error("credential=do-not-export"));
            AgentOptions options(std::make_shared<ThrowingModel>(secret));
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_MODEL_FAILED");
            check(failure.category() == "model" &&
                      failure.operation() == "model.generate",
                  "model failure classification");
            check(cause_message(failure) == "credential=do-not-export",
                  "native model cause retained locally");
            Json projection = failure.projection();
            check(projection.size() == 3 &&
                      projection.at("code") == Json("AGENT_MODEL_FAILED") &&
                      projection.at("category") == Json("model") &&
                      projection.at("operation") == Json("model.generate"),
                  "projection is allowlisted");
            check(projection.dump().find("credential") == std::string::npos,
                  "projection excludes native cause");
        }

        {
            AgentOptions options(std::make_shared<ThrowingModel>(
                std::make_exception_ptr(std::runtime_error("first text"))));
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto first = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_MODEL_FAILED");

            AgentOptions other(std::make_shared<ThrowingModel>(
                std::make_exception_ptr(std::runtime_error("second text"))));
            Runner other_runner(std::move(other),
                                ExecutionControls(std::vector<std::string>{},
                                                  true, false));
            auto second = expect_failure(
                [&] { other_runner.run(Session{"s1", {}}, "go"); },
                "AGENT_MODEL_FAILED");
            check(first.code() == second.code() &&
                      first.operation() == second.operation(),
                  "message text does not classify failures");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            options.policy = [](const Action&) -> Decision {
                throw std::runtime_error("policy secret");
            };
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, false,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_POLICY_FAILED");
            check(failure.category() == "governance" &&
                      failure.operation() == "policy.authorize" &&
                      cause_message(failure) == "policy secret",
                  "policy failure classification");
        }

        {
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [](const Json&) -> Json {
                    throw std::runtime_error("tool secret");
                }));
            AgentOptions options(tool_model("echo"));
            options.tools = registry;
            options.policy = [](const Action&) {
                return Decision{true, "ok"};
            };
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{"echo"}));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "TOOL_INVOCATION_FAILED");
            check(failure.category() == "tool" &&
                      failure.operation() == "tool.invoke" &&
                      cause_message(failure) == "tool secret",
                  "tool failure classification");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            options.policy = [](const Action&) -> Decision {
                throw PraxoError("AGENT_POLICY_DENIED", "denied");
            };
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, false,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_POLICY_DENIED");
            check(failure.category() == "governance" &&
                      failure.operation() == "policy.authorize" &&
                      cause_message(failure) == "denied",
                  "trusted framework identity preserved");
        }

        {
            AgentOptions options(tool_model("echo"));
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [](const Json&) { return Json("ok"); }));
            options.tools = registry;
            options.interrupt_on = {"echo"};
            options.policy = [](const Action&) {
                return Decision{true, "ok"};
            };
            options.on_interrupt_decision = [](const Interrupt&) {
                InterruptDecision decision;
                decision.action = InterruptAction::Reject;
                decision.reason = "no";
                return decision;
            };
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{"echo"}));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_APPROVAL_DENIED");
            check(failure.category() == "governance" &&
                      failure.operation() == "approval.decide",
                  "approval denial distinct from policy denial");
        }

        {
            AgentOptions options(tool_model("echo"));
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [](const Json&) { return Json("ok"); }));
            options.tools = registry;
            options.interrupt_on = {"echo"};
            options.policy = [](const Action&) {
                return Decision{true, "ok"};
            };
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{"echo"}));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_INTERRUPT_UNHANDLED");
            check(failure.category() == "configuration" &&
                      failure.operation() == "approval.decide",
                  "missing approval handler classification");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            options.cancellation = [] { return true; };
            Runner runner(std::move(options),
                          ExecutionControls(std::nullopt, true, true));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_CANCELLED");
            check(failure.category() == "lifecycle" &&
                      failure.operation() == "run.execute",
                  "independent opt-outs preserve cancellation");
        }

        {
            AgentOptions options(std::make_shared<StaticModel>("done"));
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] {
                    runner.run_stream(Session{"s1", {}}, "go",
                                      [](const std::string&) {});
                },
                "MODEL_OPERATION_UNSUPPORTED");
            check(failure.category() == "model" &&
                      failure.operation() == "model.stream",
                  "unsupported streaming distinct from delivery failure");
        }

        {
            AgentOptions options(std::make_shared<StreamModel>());
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] {
                    runner.run_stream(
                        Session{"s1", {}}, "go",
                        [](const std::string&) {
                            throw std::runtime_error("delivery secret");
                        });
                },
                "STREAM_DELIVERY_FAILED");
            check(failure.category() == "transport" &&
                      failure.operation() == "stream.deliver" &&
                      cause_message(failure) == "delivery secret",
                  "stream delivery failure classification");
        }

        {
            AgentOptions options(std::make_shared<FailingStreamModel>(
                std::make_exception_ptr(std::runtime_error("provider secret"))));
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] {
                    runner.run_stream(Session{"s1", {}}, "go",
                                      [](const std::string&) {});
                },
                "AGENT_MODEL_FAILED");
            check(failure.operation() == "model.stream" &&
                      cause_message(failure) == "provider secret",
                  "provider stream failure keeps owning operation");
        }

        {
            AgentOptions options(std::make_shared<ThrowingModel>(
                std::make_exception_ptr(std::runtime_error("credential"))));
            RecordingSink sink;
            options.events = &sink;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_MODEL_FAILED");
            check(sink.events.size() == 2 &&
                      sink.events[0].type == "run.started" &&
                      sink.events[1].type == "run.failed",
                  "failed run emits terminal event");
            const Json& data = sink.events[1].data;
            check(data.size() == 3 &&
                      data.at("code") == Json("AGENT_MODEL_FAILED") &&
                      data.at("category") == Json("model") &&
                      data.at("operation") == Json("model.generate"),
                  "run.failed projection is allowlisted");
            check(data.dump().find("credential") == std::string::npos,
                  "run.failed projection excludes native cause");
        }

        {
            auto secret = std::make_exception_ptr(
                std::runtime_error("secondary secret"));
            ThrowingSink sink("run.failed", secret);
            AgentOptions options(std::make_shared<ThrowingModel>(
                std::make_exception_ptr(std::runtime_error("primary secret"))));
            options.events = &sink;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "AGENT_MODEL_FAILED");
            check(cause_message(failure) == "primary secret",
                  "reporting failure cannot replace primary");
        }

        {
            ThrowingSink sink("run.completed",
                              std::make_exception_ptr(
                                  std::runtime_error("completion secret")));
            AgentOptions options(std::make_shared<StaticModel>("done"));
            options.events = &sink;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            auto failure = expect_failure(
                [&] { runner.run(Session{"s1", {}}, "go"); },
                "SINK_DELIVERY_FAILED");
            check(failure.category() == "transport" &&
                      failure.operation() == "sink.emit",
                  "completion delivery failure classification");
            std::vector<std::string> types;
            for (const auto& event : sink.events) types.push_back(event.type);
            check(types == std::vector<std::string>{"run.started",
                                                    "run.completed"},
                  "completion delivery does not emit opposite terminal event");
        }

        {
            expect_failure(
                [] {
                    ExecutionControls controls(std::vector<std::string>{""});
                    (void)controls;
                },
                "AGENT_INVALID_OPTIONS");
            expect_failure(
                [] {
                    ExecutionControls controls(std::vector<std::string>{"echo"},
                                               false, true);
                    (void)controls;
                },
                "AGENT_INVALID_OPTIONS");
        }

        {
            AgentOptions options{std::shared_ptr<Model>()};
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{}, true,
                                            false));
            expect_failure([&] { runner.run(Session{"s1", {}}, "go"); },
                           "AGENT_MODEL_REQUIRED");
        }

        {
            int calls = 0;
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json&) {
                    ++calls;
                    return Json("ok");
                }));
            AgentOptions options(tool_model("echo"));
            options.tools = registry;
            Runner runner(std::move(options),
                          ExecutionControls(std::vector<std::string>{"echo"},
                                            true, false));
            check(runner.run(Session{"s1", {}}, "go").output == "done" &&
                      calls == 1,
                  "policy opt-out does not remove explicit scope");
        }

        std::cout << "cpp candidate tests passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << "\n";
        return 1;
    }
}
