#include "praxo/agent.hpp"
#include "praxo/errors.hpp"
#include "praxo/lifecycle.hpp"
#include "praxo/otel_lifecycle.hpp"

#include <cmath>
#include <cstdint>
#include <iostream>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace praxo;

namespace {

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

class ScriptModel : public Model {
public:
    int calls = 0;
    bool fail = false;

    Response generate(const Request&) override {
        ++calls;
        if (fail) throw std::runtime_error("SECRET_MODEL_ERROR");
        Response response;
        if (calls == 1) {
            ToolCall call;
            call.id = "call-1";
            call.name = "echo";
            call.arguments = Json::parse("{\"value\":\"SECRET_ARG\"}");
            response.message = assistant_message("", {call});
        } else {
            response.message = assistant_message("SECRET_RESULT");
        }
        return response;
    }
};

std::shared_ptr<ToolRegistry> echo_registry(bool failing = false) {
    auto registry = std::make_shared<ToolRegistry>();
    registry->register_tool(std::make_shared<FuncTool>(
        "echo", "echo", [failing](const Json&) -> Json {
            if (failing) throw std::runtime_error("SECRET_TOOL_ERROR");
            return Json("SECRET_TOOL_RESULT");
        }));
    return registry;
}

AgentOptions options_with(std::shared_ptr<Model> model,
                          std::shared_ptr<ToolRegistry> tools,
                          std::function<Decision(const Action&)> policy,
                          LifecycleObserver observer = {}) {
    AgentOptions options(std::move(model));
    options.tools = std::move(tools);
    options.policy = std::move(policy);
    options.lifecycle = std::move(observer);
    return options;
}

Decision allow(const Action&) { return Decision{true, "allowed"}; }
Decision deny(const Action&) { return Decision{false, "blocked"}; }

std::string event_key(const LifecycleEvent& event) {
    return std::string(lifecycle_kind_wire(event.kind)) + ":" +
        lifecycle_phase_wire(event.phase) + ":" +
        lifecycle_outcome_wire(event.outcome);
}

std::string event_text(const LifecycleEvent& event) {
    return event.run_id + event.root_run_id + event.parent_run_id +
        event.action_id + event.attempt_id + event.session_id;
}

void core_observer_test() {
    std::vector<LifecycleEvent> events;
    auto options = options_with(
        std::make_shared<ScriptModel>(), echo_registry(), allow,
        [&events](const LifecycleEvent& event) { events.push_back(event); });
    auto result = run_agent(std::move(options), Session{"session-1", {}},
                            "go");
    check(result.output == "SECRET_RESULT", "agent result");
    std::map<std::string, int> counts;
    for (const auto& event : events) {
        ++counts[event_key(event)];
        check(!event.run_id.empty() && !event.root_run_id.empty(),
              "missing run correlation ids");
        check(event.session_id == "session-1", "session id");
        check(event.at.time_since_epoch().count() > 0, "event timestamp");
        check(event_text(event).find("SECRET") == std::string::npos,
              "observer leaked raw data");
    }
    for (const char* required : {
             "run:start:unknown", "run:end:completed",
             "modelAction:start:unknown", "modelAction:end:completed",
             "modelAttempt:start:unknown", "modelAttempt:end:completed",
             "toolAction:start:unknown", "toolAction:end:completed",
             "toolAttempt:start:unknown", "toolAttempt:end:completed",
             "policy:start:unknown", "policy:end:completed"}) {
        check(counts[required] > 0,
              std::string("missing lifecycle event ") + required);
    }
    LifecycleEvent run_start;
    LifecycleEvent run_end;
    std::string policy_action;
    std::string model_action;
    std::string tool_action;
    for (const auto& event : events) {
        if (event.kind == LifecycleKind::Run &&
            event.phase == LifecyclePhase::Start) {
            run_start = event;
        }
        if (event.kind == LifecycleKind::Run &&
            event.phase == LifecyclePhase::End) {
            run_end = event;
        }
        if (!event.action_id.empty()) {
            if (event.kind == LifecycleKind::Policy) {
                policy_action = event.action_id;
            } else if (event.kind == LifecycleKind::ModelAction) {
                model_action = event.action_id;
            } else if (event.kind == LifecycleKind::ToolAction) {
                tool_action = event.action_id;
            }
        }
    }
    check(run_start.run_id == run_end.run_id, "run ids match");
    check(run_end.attempt_id.empty(), "run has no attempt id");
    check(!policy_action.empty() && !model_action.empty() &&
              !tool_action.empty(),
          "action ids present");
    check(policy_action == model_action || policy_action == tool_action,
          "policy action matches action");
}

void core_denial_and_failure_test() {
    std::vector<LifecycleEvent> denial_events;
    auto denied = options_with(
        std::make_shared<StaticModel>("done"), nullptr, deny,
        [&denial_events](const LifecycleEvent& event) {
            denial_events.push_back(event);
        });
    bool denied_caught = false;
    try {
        run_agent(std::move(denied), Session{"session-1", {}}, "go");
    } catch (const PraxoError& error) {
        denied_caught = error.code() == "AGENT_POLICY_DENIED";
    }
    check(denied_caught, "policy denial error");
    std::map<std::string, int> counts;
    for (const auto& event : denial_events) {
        ++counts[event_key(event)];
        if (event.phase == LifecyclePhase::End &&
            event.outcome == LifecycleOutcome::PolicyDenied) {
            check(event.error && event.error->code == "AGENT_POLICY_DENIED" &&
                      event.error->category == "governance" &&
                      event.error->operation == "policy.authorize",
                  "bounded denial error class");
        }
    }
    check(counts["run:end:policy-denied"] == 1, "run denial outcome");
    check(counts["policy:end:policy-denied"] > 0, "policy denial outcome");

    std::vector<LifecycleEvent> tool_events;
    auto failing_tool_options = options_with(
        std::make_shared<ScriptModel>(), echo_registry(true), allow,
        [&tool_events](const LifecycleEvent& event) {
            tool_events.push_back(event);
        });
    bool tool_failed = false;
    try {
        run_agent(std::move(failing_tool_options), Session{"session-1", {}},
                  "go");
    } catch (const std::exception& error) {
        tool_failed = std::string(error.what()).find("SECRET_TOOL_ERROR") !=
            std::string::npos;
    }
    check(tool_failed, "tool failure propagated");
    const LifecycleEvent* tool_attempt_end = nullptr;
    const LifecycleEvent* tool_action_end = nullptr;
    const LifecycleEvent* tool_run_end = nullptr;
    for (const auto& event : tool_events) {
        check(event_text(event).find("SECRET") == std::string::npos,
              "tool events leaked raw data");
        if (event.kind == LifecycleKind::ToolAttempt &&
            event.phase == LifecyclePhase::End) {
            tool_attempt_end = &event;
        }
        if (event.kind == LifecycleKind::ToolAction &&
            event.phase == LifecyclePhase::End) {
            tool_action_end = &event;
        }
        if (event.kind == LifecycleKind::Run &&
            event.phase == LifecyclePhase::End) {
            tool_run_end = &event;
        }
    }
    check(tool_attempt_end && tool_action_end && tool_run_end,
          "tool failure end events");
    check(tool_attempt_end->outcome == LifecycleOutcome::Failed &&
              tool_attempt_end->error &&
              tool_attempt_end->error->code == "TOOL_INVOCATION_FAILED" &&
              tool_attempt_end->error->category == "tool" &&
              tool_attempt_end->error->operation == "tool.invoke",
          "tool attempt bounded error");
    check(tool_action_end->outcome == LifecycleOutcome::Failed &&
              tool_run_end->outcome == LifecycleOutcome::Failed,
          "tool action and run failed outcomes");

    std::vector<LifecycleEvent> model_events;
    auto failing_model = std::make_shared<ScriptModel>();
    failing_model->fail = true;
    auto model_options = options_with(
        failing_model, nullptr, allow,
        [&model_events](const LifecycleEvent& event) {
            model_events.push_back(event);
        });
    try {
        run_agent(std::move(model_options), Session{"session-1", {}}, "go");
        check(false, "expected model failure");
    } catch (const std::exception&) {
    }
    bool saw_model_attempt_failed = false;
    for (const auto& event : model_events) {
        check(event_text(event).find("SECRET") == std::string::npos,
              "model events leaked raw data");
        if (event.kind == LifecycleKind::ModelAttempt &&
            event.phase == LifecyclePhase::End) {
            check(event.outcome == LifecycleOutcome::Failed && event.error &&
                      event.error->code == "AGENT_MODEL_FAILED" &&
                      event.error->category == "model" &&
                      event.error->operation == "model.generate",
                  "model attempt bounded failure");
            saw_model_attempt_failed = true;
        }
    }
    check(saw_model_attempt_failed, "model attempt failure event");
}

struct Capture {
    std::vector<OtelHttpRequest> calls;
    int status = 200;
    bool throws = false;

    OtelTransport transport() {
        return [this](const OtelHttpRequest& request) {
            calls.push_back(request);
            if (throws) throw std::runtime_error("transport boom");
            return OtelHttpResponse{status, status >= 300 ? "down" : ""};
        };
    }
};

std::map<std::string, std::string> span_attributes(const Json& span) {
    std::map<std::string, std::string> out;
    for (const auto& item : span.at("attributes").as_array()) {
        out[item.at("key").as_string()] =
            item.at("value").at("stringValue").as_string();
    }
    return out;
}

struct ParsedExport {
    std::map<std::string, std::vector<Json>> spans;
    std::map<std::string, Json> metrics;
    std::vector<Json> all_spans;
    std::vector<std::string> raw_bodies;
};

ParsedExport parse_export(const Capture& capture) {
    ParsedExport out;
    for (const auto& call : capture.calls) {
        out.raw_bodies.push_back(call.body);
        const Json payload = Json::parse(call.body);
        if (call.url.find("/traces") != std::string::npos) {
            const Json& spans = payload.at("resourceSpans")
                                    .as_array()[0]
                                    .at("scopeSpans")
                                    .as_array()[0]
                                    .at("spans");
            for (const auto& span : spans.as_array()) {
                out.spans[span.at("name").as_string()].push_back(span);
                out.all_spans.push_back(span);
            }
        } else if (call.url.find("/metrics") != std::string::npos) {
            const Json& metrics = payload.at("resourceMetrics")
                                      .as_array()[0]
                                      .at("scopeMetrics")
                                      .as_array()[0]
                                      .at("metrics");
            for (const auto& metric : metrics.as_array()) {
                out.metrics[metric.at("name").as_string()] = metric;
            }
        }
    }
    return out;
}

bool valid_hex_id(const std::string& value, std::size_t length) {
    if (value.size() != length) return false;
    bool nonzero = false;
    for (char c : value) {
        if (c != '0') nonzero = true;
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
            return false;
        }
    }
    return nonzero;
}

void otel_topology_privacy_metrics_test() {
    Capture capture;
    const std::string remote_trace = "0123456789abcdef0123456789abcdef";
    const std::string remote_span = "0123456789abcdef";
    OtelLifecycleOptions options;
    options.transport = capture.transport();
    options.parent = OtelSpanContext(remote_trace, remote_span, "01",
                                     "vendor=value");
    options.links = [](const LifecycleEvent& event) {
        if (event.kind != LifecycleKind::Run) return std::vector<OtelSpanLink>{};
        return std::vector<OtelSpanLink>{
            OtelSpanLink("11111111111111111111111111111111",
                         "1111111111111111", "link=one")};
    };
    OtelLifecycle observer(options);
    auto agent_options = options_with(
        std::make_shared<ScriptModel>(), echo_registry(), allow,
        [&observer](const LifecycleEvent& event) { observer.observe(event); });
    auto result = run_agent(std::move(agent_options),
                            Session{"session-1", {}}, "SECRET_PROMPT_BODY");
    check(result.output == "SECRET_RESULT", "otel run result");
    check(observer.active_count() == 0, "all spans ended");
    ParsedExport exported = parse_export(capture);
    for (const char* name : {"agent.run", "policy.evaluate",
                             "model.generate", "model.attempt",
                             "tool.invoke", "tool.attempt"}) {
        check(!exported.spans[name].empty(),
              std::string("missing span ") + name);
    }
    std::set<std::string> span_ids;
    for (const auto& span : exported.all_spans) {
        const std::string trace_id = span.at("traceId").as_string();
        const std::string span_id = span.at("spanId").as_string();
        check(valid_hex_id(trace_id, 32), "trace id shape");
        check(valid_hex_id(span_id, 16), "span id shape");
        check(span_ids.insert(span_id).second, "span ids unique");
        const std::uint64_t start =
            std::stoull(span.at("startTimeUnixNano").as_string());
        const std::uint64_t end =
            std::stoull(span.at("endTimeUnixNano").as_string());
        check(start > 0 && end >= start, "non-negative duration");
        const auto attrs = span_attributes(span);
        check(attrs.at("praxo.lifecycle.mode") == "lifecycle-v1",
              "lifecycle mode attribute");
        check(attrs.count("praxo.outcome") == 1, "outcome attribute");
        for (const char* key :
             {"praxo.session.id", "praxo.run.id", "praxo.root_run.id",
              "praxo.parent_run.id", "praxo.action.id",
              "praxo.attempt.id"}) {
            check(attrs.count(key) == 0,
                  std::string("default privacy leaked ") + key);
        }
        const std::string& name = span.at("name").as_string();
        check(name.rfind("praxo.", 0) != 0, "legacy event span emitted");
    }
    for (const auto& body : exported.raw_bodies) {
        check(body.find("SECRET") == std::string::npos,
              "raw data leaked into telemetry body");
    }
    const Json& run = exported.spans["agent.run"][0];
    const Json& model_action = exported.spans["model.generate"][0];
    const Json& model_attempt = exported.spans["model.attempt"][0];
    const Json& tool_action = exported.spans["tool.invoke"][0];
    const Json& tool_attempt = exported.spans["tool.attempt"][0];
    check(run.at("traceId").as_string() == remote_trace, "run trace id");
    check(run.at("parentSpanId").as_string() == remote_span, "run parent");
    check(run.at("traceState").as_string() == "vendor=value",
          "run trace state");
    check(run.at("status").at("code").as_number() == 1, "run ok status");
    check(span_attributes(run).at("praxo.outcome") == "completed",
          "run completed attr");
    const Json& links = run.at("links");
    check(links.as_array().size() == 1 &&
              links.as_array()[0].at("traceId").as_string() ==
                  "11111111111111111111111111111111" &&
              links.as_array()[0].at("spanId").as_string() ==
                  "1111111111111111",
          "run span link");
    check(model_action.at("parentSpanId").as_string() ==
              run.at("spanId").as_string(),
          "model action child of run");
    check(model_attempt.at("parentSpanId").as_string() ==
              model_action.at("spanId").as_string(),
          "model attempt child of model action");
    check(tool_action.at("parentSpanId").as_string() ==
              run.at("spanId").as_string(),
          "tool action child of run");
    check(tool_attempt.at("parentSpanId").as_string() ==
              tool_action.at("spanId").as_string(),
          "tool attempt child of tool action");
    std::set<std::string> policy_parents;
    policy_parents.insert(run.at("spanId").as_string());
    for (const auto& span : exported.spans["model.generate"]) {
        policy_parents.insert(span.at("spanId").as_string());
    }
    for (const auto& span : exported.spans["tool.invoke"]) {
        policy_parents.insert(span.at("spanId").as_string());
    }
    for (const auto& policy : exported.spans["policy.evaluate"]) {
        const std::string parent = policy.at("parentSpanId").as_string();
        check(policy_parents.count(parent) == 1, "policy parent topology");
    }
    check(exported.metrics.count("praxo.execution.runs") == 1,
          "runs metric");
    check(exported.metrics.count("praxo.execution.run.duration") == 1,
          "duration metric");
    check(exported.metrics.count("praxo.execution.attempts") == 1,
          "attempts metric");
    check(exported.metrics.count("praxo.execution.failures") == 0,
          "legacy failure metric");
    const Json& duration =
        exported.metrics["praxo.execution.run.duration"];
    check(duration.at("unit").as_string() == "s", "duration unit");
    const Json& duration_point =
        duration.at("histogram").at("dataPoints").as_array()[0];
    check(duration_point.at("sum").as_number() >= 0.0,
          "duration non-negative");
    check(duration_point.at("count").as_string() == "1",
          "duration count");
    std::set<std::string> allowed_labels = {
        "outcome", "code", "category", "operation", "kind"};
    const Json& points = exported.metrics["praxo.execution.attempts"].at("sum")
                             .at("dataPoints").as_array()[0].at("attributes");
    bool saw_attempt_kind = false;
    for (const auto& attr : points.as_array()) {
        check(allowed_labels.count(attr.at("key").as_string()) == 1,
              "unbounded attempt label");
        if (attr.at("key").as_string() == "kind") saw_attempt_kind = true;
    }
    check(saw_attempt_kind, "attempt kind label");
}

void otel_correlation_and_denial_test() {
    Capture capture;
    OtelLifecycleOptions options;
    options.transport = capture.transport();
    options.include_correlation_ids = true;
    OtelLifecycle observer(options);
    auto agent_options = options_with(
        std::make_shared<StaticModel>("done"), nullptr, deny,
        [&observer](const LifecycleEvent& event) { observer.observe(event); });
    bool caught = false;
    try {
        run_agent(std::move(agent_options), Session{"session-1", {}}, "go");
    } catch (const PraxoError& error) {
        caught = error.code() == "AGENT_POLICY_DENIED";
    }
    check(caught, "correlation denial error");
    ParsedExport exported = parse_export(capture);
    const auto run_attrs = span_attributes(exported.spans["agent.run"][0]);
    check(run_attrs.at("praxo.outcome") == "policy-denied",
          "run policy-denied attr");
    check(run_attrs.at("praxo.session.id") == "session-1",
          "run session opt-in");
    check(!run_attrs.at("praxo.run.id").empty(), "run id opt-in");
    check(!run_attrs.at("praxo.root_run.id").empty(), "root run id opt-in");
    check(exported.spans["agent.run"][0].at("status").at("code").as_number() ==
              0,
          "policy-denied unset status");
    const Json& policy = exported.spans["policy.evaluate"][0];
    const auto policy_attrs = span_attributes(policy);
    check(policy_attrs.at("praxo.outcome") == "policy-denied" &&
              policy_attrs.at("praxo.error.code") == "AGENT_POLICY_DENIED" &&
              policy_attrs.at("praxo.error.category") == "governance" &&
              !policy_attrs.at("praxo.action.id").empty(),
          "policy span attributes");
    check(policy.at("status").at("code").as_number() == 0,
          "policy-denied status unset");
    check(exported.metrics.count("praxo.execution.failures") == 0,
          "denial no legacy failure metric");
}

void otel_status_mapping_test() {
    Capture capture;
    OtelLifecycleOptions options;
    options.transport = capture.transport();
    OtelLifecycle observer(options);
    struct Case {
        LifecycleOutcome outcome;
        double code;
        std::string message;
    };
    const std::vector<Case> cases = {
        {LifecycleOutcome::Completed, 1, ""},
        {LifecycleOutcome::PolicyDenied, 0, ""},
        {LifecycleOutcome::Failed, 2, "TEST_FAILED"},
        {LifecycleOutcome::Cancelled, 2, "AGENT_CANCELLED"},
        {LifecycleOutcome::Timeout, 2, "AGENT_DEADLINE_EXCEEDED"},
        {LifecycleOutcome::Unknown, 0, ""},
    };
    int index = 0;
    for (const auto& item : cases) {
        const std::string run_id = "run-map-" + std::to_string(++index);
        LifecycleEvent start;
        start.kind = LifecycleKind::Run;
        start.phase = LifecyclePhase::Start;
        start.run_id = run_id;
        start.root_run_id = run_id;
        observer.observe(start);
        LifecycleEvent end = start;
        end.phase = LifecyclePhase::End;
        end.outcome = item.outcome;
        if (item.outcome == LifecycleOutcome::Failed) {
            end.error = LifecycleError{"TEST_FAILED", "internal",
                                       "run.execute"};
        }
        observer.observe(end);
        ParsedExport exported = parse_export(capture);
        const Json& span = exported.all_spans.back();
        check(span.at("status").at("code").as_number() == item.code,
              "status code mapping");
        if (!item.message.empty()) {
            check(span.at("status").at("message").as_string() == item.message,
                  "status message mapping");
        } else {
            check(!span.at("status").contains("message") ||
                      span.at("status").at("message").as_string().empty(),
                  "status no bounded message");
        }
    }
    check(observer.active_count() == 0, "status spans closed");
}

void otel_non_blocking_validation_and_mode_test() {
    OtelLifecycle::validate_metric_labels(
        {{"outcome", "completed"}, {"kind", "modelAttempt"}});
    bool rejected_extra = false;
    try {
        OtelLifecycle::validate_metric_labels(
            {{"outcome", "completed"}, {"run_id", "run-1"}});
    } catch (const PraxoError& error) {
        rejected_extra = error.code() == "AGENT_INVALID_OPTIONS";
    }
    check(rejected_extra, "extra metric label rejected");
    bool rejected_empty = false;
    try {
        OtelLifecycle::validate_metric_labels({{"code", ""}});
    } catch (const PraxoError& error) {
        rejected_empty = error.code() == "AGENT_INVALID_OPTIONS";
    }
    check(rejected_empty, "empty metric label rejected");

    Capture throwing;
    throwing.throws = true;
    OtelLifecycleOptions throw_options;
    throw_options.transport = throwing.transport();
    OtelLifecycle throw_observer(throw_options);
    auto throw_agent = options_with(
        std::make_shared<StaticModel>("done"), nullptr, nullptr,
        [&throw_observer](const LifecycleEvent& event) {
            throw_observer.observe(event);
        });
    check(run_agent(std::move(throw_agent), Session{"session-1", {}}, "go")
                  .output == "done",
          "throwing transport does not break run");
    check(!throw_observer.last_error().empty(),
          "throwing transport records error");
    check(!throw_observer.errors().empty(), "bounded errors recorded");
    check(throw_observer.active_count() == 0, "throw observer closed spans");

    Capture failing;
    failing.status = 503;
    OtelLifecycleOptions fail_options;
    fail_options.transport = failing.transport();
    OtelLifecycle fail_observer(fail_options);
    auto fail_agent = options_with(
        std::make_shared<StaticModel>("done"), nullptr, nullptr,
        [&fail_observer](const LifecycleEvent& event) {
            fail_observer.observe(event);
        });
    check(run_agent(std::move(fail_agent), Session{"session-1", {}}, "go")
                  .output == "done",
          "503 transport does not break run");
    check(fail_observer.last_error().find("503") != std::string::npos,
          "503 transport records bounded error");
    check(fail_observer.errors().size() <= 64, "errors bounded");

    bool rejected_mode = false;
    try {
        OtelLifecycleOptions invalid;
        invalid.transport = failing.transport();
        invalid.mode = "legacy";
        OtelLifecycle rejected(invalid);
    } catch (const PraxoError& error) {
        rejected_mode = error.code() == "AGENT_INVALID_OPTIONS" &&
            error.what() && std::string(error.what()).find("lifecycle-v1") !=
                std::string::npos;
    }
    check(rejected_mode, "invalid lifecycle mode rejected");
    bool rejected_transport = false;
    try {
        OtelLifecycleOptions missing;
        OtelLifecycle rejected(missing);
    } catch (const PraxoError& error) {
        rejected_transport = error.code() == "OTEL_TRANSPORT";
    }
    check(rejected_transport, "missing transport rejected");
}

void otel_legacy_dedup_and_parent_traceparent_test() {
    Capture capture;
    OtelLifecycleOptions options;
    options.transport = capture.transport();
    options.parent_traceparent =
        "00-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbbbbbbbbbbb-01";
    OtelLifecycle observer(options);
    auto agent_options = options_with(
        std::make_shared<ScriptModel>(), echo_registry(), allow,
        [&observer](const LifecycleEvent& event) { observer.observe(event); });
    agent_options.events = &observer;
    auto result = run_agent(std::move(agent_options),
                            Session{"session-1", {}}, "go");
    check(result.output == "SECRET_RESULT", "dedup run result");
    ParsedExport exported = parse_export(capture);
    check(exported.spans["agent.run"].size() == 1, "single run span");
    for (const auto& span : exported.all_spans) {
        const std::string name = span.at("name").as_string();
        check(name.rfind("praxo.", 0) != 0,
              "legacy event span emitted in lifecycle mode");
    }
    for (const auto& [name, metric] : exported.metrics) {
        (void)metric;
        check(name != "praxo.execution.failures",
              "legacy failure metric emitted");
    }
    const Json& run = exported.spans["agent.run"][0];
    check(run.at("traceId").as_string() ==
                  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" &&
              run.at("parentSpanId").as_string() ==
                  "bbbbbbbbbbbbbbbb",
          "parent traceparent inheritance");
}

void propagator_test() {
    W3cPropagator propagator;
    OtelSpanContext remote("0123456789abcdef0123456789abcdef",
                           "0123456789abcdef", "01",
                           "vendor=value,other=two");
    const auto headers = propagator.inject(remote);
    check(headers.at("traceparent") ==
              "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
          "traceparent inject");
    check(headers.at("tracestate") == "vendor=value,other=two",
          "tracestate inject");
    check(headers.count("baggage") == 0, "baggage not injected");
    const auto extracted = propagator.extract({
        {"traceparent", headers.at("traceparent")},
        {"tracestate", "vendor=value, other=two"},
        {"baggage", "tenant=secret"},
    });
    check(extracted.has_value(), "extract present");
    check(extracted->trace_id == remote.trace_id &&
              extracted->span_id == remote.span_id &&
              extracted->flags == "01" &&
              extracted->trace_state == "vendor=value,other=two",
          "extract values");
    check(!propagator.extract({{"baggage", "x=1"}}).has_value(),
          "absent traceparent");
    const std::vector<std::map<std::string, std::string>> invalid = {
        {{"traceparent",
          "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"}},
        {{"traceparent",
          "00-00000000000000000000000000000000-0123456789abcdef-01"}},
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0000000000000000-01"}},
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"},
         {"tracestate", "vendor=one,vendor=two"}},
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01\n"}},
        {{"traceparent",
          "01-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}},
        {{"tracestate", "bad key=value"}},
    };
    for (const auto& header : invalid) {
        bool rejected = false;
        try {
            propagator.extract(header);
        } catch (const PraxoError& error) {
            rejected = error.code() == kOtelInvalidTraceparentCode;
        }
        check(rejected, "invalid propagation header rejected");
    }
    bool rejected_inject = false;
    try {
        propagator.inject(OtelSpanContext(
            "0123456789ABCDEF0123456789ABCDEF", "0123456789abcdef"));
    } catch (const PraxoError& error) {
        rejected_inject = error.code() == kOtelInvalidTraceparentCode;
    }
    check(rejected_inject, "invalid context inject rejected");
}

}  // namespace

int main() {
    try {
        core_observer_test();
        core_denial_and_failure_test();
        otel_topology_privacy_metrics_test();
        otel_correlation_and_denial_test();
        otel_status_mapping_test();
        otel_non_blocking_validation_and_mode_test();
        otel_legacy_dedup_and_parent_traceparent_test();
        propagator_test();
        std::cout << "C++ lifecycle otel tests passed "
                  << "token=lifecycle-otel-all-passed" << std::endl;
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "lifecycle otel test failed: " << error.what()
                  << std::endl;
        return 1;
    } catch (...) {
        std::cerr << "lifecycle otel test failed: unknown exception"
                  << std::endl;
        return 2;
    }
}
