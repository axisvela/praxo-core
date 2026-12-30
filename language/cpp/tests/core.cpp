#include <algorithm>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <future>
#include <iostream>
#include <limits>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <thread>

#include "praxo/agent.hpp"
#include "praxo/errors.hpp"
#include "praxo/jsonschema.hpp"
#include "praxo/middleware.hpp"
#include "praxo/models.hpp"
#include "praxo/openai_compat.hpp"
#include "praxo/plugin.hpp"
#include "praxo/runtime.hpp"
#include "praxo/sse.hpp"
#include "praxo/toolcall.hpp"

using namespace praxo;

namespace {

class TestModel : public Model {
public:
    explicit TestModel(Json steps) : steps_(std::move(steps)) {}
    Response generate(const Request& request) override {
        (void)request;
        const Json& step = steps_.as_array()[next_++];
        Response response;
        response.message = assistant_message(step.at("content").as_string());
        if (step.contains("toolCalls")) {
            for (const auto& item : step.at("toolCalls").as_array()) {
                ToolCall call;
                call.id = item.at("id").as_string();
                call.name = item.at("name").as_string();
                call.arguments = item.at("arguments");
                response.message.tool_calls.push_back(call);
            }
        }
        return response;
    }

private:
    Json steps_;
    std::size_t next_ = 0;
};

class RespondModel : public Model {
public:
    Response generate(const Request& request) override {
        if (step_++ == 0) {
            ToolCall call;
            call.id = "c1";
            call.name = "echo";
            call.arguments = Json::parse(R"({"value":"original"})");
            Response response;
            response.message = assistant_message("");
            response.message.tool_calls.push_back(call);
            return response;
        }
        std::string content = "final";
        for (auto it = request.messages.rbegin(); it != request.messages.rend(); ++it) {
            if (it->role == TOOL && it->content) {
                content = *it->content;
                break;
            }
        }
        Response response;
        response.message = assistant_message(content);
        return response;
    }

private:
    int step_ = 0;
};

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}


class FailingModel : public Model {
public:
    Response generate(const Request& request) override {
        (void)request;
        throw PraxoError("RUN_FAILED", "run failed");
    }
};

class RecordingSink : public EventSink {
public:
    std::vector<std::string> types;
    std::vector<Event> events;
    void emit(const Event& event) override {
        types.push_back(event.type);
        events.push_back(event);
    }
};

class FailingSink : public EventSink {
public:
    std::vector<std::string> types;
    void emit(const Event& event) override {
        types.push_back(event.type);
        if (event.type == "run.started") {
            throw PraxoError("SINK_FAILED", "sink unavailable");
        }
    }
};

class CancelModel : public Model {
public:
    explicit CancelModel(bool& flag) : flag_(flag) {}
    Response generate(const Request& request) override {
        (void)request;
        flag_ = true;
        Response response;
        response.message = assistant_message("done");
        return response;
    }

private:
    bool& flag_;
};

class ParallelModel : public Model {
public:
    std::vector<std::string> order;

    Response generate(const Request& request) override {
        Response response;
        if (!called_) {
            called_ = true;
            response.message = assistant_message("");
            ToolCall a;
            a.id = "c1";
            a.name = "a";
            ToolCall b;
            b.id = "c2";
            b.name = "b";
            response.message.tool_calls = {a, b};
            return response;
        }
        for (const auto& message : request.messages) {
            if (message.role == TOOL && message.tool_id) {
                order.push_back(*message.tool_id);
            }
        }
        response.message = assistant_message("done");
        return response;
    }

private:
    bool called_ = false;
};

struct CorrelationRecorder {
    std::vector<ExecutionCorrelation> seen;
    std::vector<ExecutionCorrelation> after_child;
    std::vector<ExecutionCorrelation> policy_seen;
    std::vector<ExecutionCorrelation> middleware_seen;
    std::vector<ExecutionCorrelation> tool_seen;
    Agent* child = nullptr;
    std::string child_session;
    bool nested_error = false;
    bool tool_call = false;
    bool fail = false;

    void record(std::vector<ExecutionCorrelation>& target) const {
        auto value = current_correlation();
        check(value.has_value(), "cpp correlation visible");
        target.push_back(*value);
    }
};

class CorrelationModel : public Model {
public:
    explicit CorrelationModel(CorrelationRecorder& recorder)
        : recorder_(recorder) {}

    Response generate(const Request& request) override {
        (void)request;
        recorder_.record(recorder_.seen);
        if (recorder_.fail) {
            throw PraxoError("MODEL_ERROR", "correlation failure");
        }
        if (recorder_.child) {
            try {
                recorder_.child->run(
                    Session{recorder_.child_session, {}}, "child");
            } catch (const PraxoError&) {
                if (!recorder_.nested_error) throw;
            }
            auto after = current_correlation();
            check(after.has_value(), "cpp parent correlation restored");
            recorder_.after_child.push_back(*after);
        }
        Response response;
        if (recorder_.tool_call && !called_) {
            called_ = true;
            ToolCall call;
            call.id = "c1";
            call.name = "echo";
            call.arguments = Json::parse(R"({"text":"hi"})");
            response.message = assistant_message("");
            response.message.tool_calls = {call};
            return response;
        }
        response.message = assistant_message("done");
        return response;
    }

private:
    CorrelationRecorder& recorder_;
    bool called_ = false;
};

class BlockingCorrelationModel : public Model {
public:
    BlockingCorrelationModel(CorrelationRecorder& recorder,
                             std::atomic<int>& ready)
        : recorder_(recorder), ready_(ready) {}

    Response generate(const Request& request) override {
        (void)request;
        auto value = current_correlation();
        check(value.has_value(), "cpp concurrent correlation present");
        recorder_.seen.push_back(*value);
        ready_.fetch_add(1);
        while (ready_.load() < 2) std::this_thread::yield();
        Response response;
        response.message = assistant_message("done");
        return response;
    }

private:
    CorrelationRecorder& recorder_;
    std::atomic<int>& ready_;
};

}  // namespace

int main() {
    try {
        auto call = parse_toolcall(R"({"name":"echo","input":{"text":"hi"}})");
        check(call.has_value(), "toolcall parsed");
        check(call->name == "echo", "toolcall name");
        check(call->input == Json::parse(R"({"text":"hi"})"), "toolcall input");
        check(strip_markup(
            "hello<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>world") ==
            "helloworld", "toolcall stripped");

        Json schema = Json::parse(
            R"({"type":"object","properties":{"name":{"type":"string"}},"required":["name"]})");
        auto errors = validate(schema, Json::object());
        check(errors.size() == 1 && errors[0].path == "$.name", "schema required");
        check(validate(schema, Json::parse(R"({"name":"ok"})")).empty(), "schema valid");
        Json unicode_schema = Json::parse(
            R"({"type":"string","minLength":2,"maxLength":2})");
        check(validate(unicode_schema, Json("你好")).empty(), "schema unicode two");
        check(validate(unicode_schema, Json("你")).size() == 1, "schema unicode one");
        Json integer_schema = Json::parse(R"({"type":"integer"})");
        check(validate(integer_schema, Json(2)).empty(), "schema integer");
        check(validate(integer_schema, Json(2.5)).size() == 1, "schema integer fraction");
        Json huge_length_schema = Json::parse(R"({"type":"string","minLength":1e100})");
        check(validate(huge_length_schema, Json("abc")).size() == 1,
              "schema huge min length");
        Json untyped_enum = Json::parse(
            R"({"enum":["a",null,{"x":1},[1]]})");
        check(validate(untyped_enum, Json("a")).empty(), "schema untyped enum string");
        check(validate(untyped_enum, Json()).empty(), "schema untyped enum null");
        check(validate(untyped_enum, Json::parse(R"({"x":1.0})")).empty(),
              "schema untyped enum object");
        check(validate(untyped_enum, Json::parse("[1.0]")).empty(),
              "schema untyped enum array");
        check(validate(untyped_enum, Json("b")).size() == 1, "schema untyped enum reject");
        check(validate(Json::parse(R"({"enum":[]})"), Json("b")).empty(),
              "schema empty enum unset");
        check(validate(Json::parse(R"({"type":"object","enum":[{"x":1}]})"),
                       Json::parse(R"({"x":1.0})")).empty(), "schema object enum");
        check(validate(Json::parse(R"({"type":"array","enum":[[1]]})"),
                       Json::parse("[1.0]")).empty(), "schema array enum");
        check(validate(Json::parse(R"({"type":"number","enum":[1]})"), Json(1.0)).empty(),
              "schema numeric enum equality");
        check(validate(Json::parse(R"({"type":"number","minimum":1.5})"), Json(1)).size() == 1,
              "schema fractional minimum");
        for (const char* raw : {
                "[]", R"({"type":42})", R"({"required":true})", R"({"properties":[]})",
                R"({"items":false})", R"({"minimum":"x"})", R"({"minLength":1.5})",
                R"({"properties":{"absent":{"type":42}}})"}) {
            bool rejected = false;
            try {
                (void)validate(Json::parse(raw), Json());
            } catch (const std::invalid_argument&) {
                rejected = true;
            }
            check(rejected, std::string("malformed schema accepted: ") + raw);
        }

        bool bad_index_threw = false;
        try {
            parse_sse_response(
                "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":-1,"
                "\"function\":{\"name\":\"echo\",\"arguments\":\"{}\"}}]}}]}\n\n"
                "data: [DONE]\n\n", {});
        } catch (const PraxoError&) {
            bad_index_threw = true;
        }
        check(bad_index_threw, "sse rejects negative tool index");

        bool nonfinite_threw = false;
        try {
            Json(std::numeric_limits<double>::infinity()).dump();
        } catch (const std::invalid_argument&) {
            nonfinite_threw = true;
        }
        check(nonfinite_threw, "json dump rejects non-finite number");

        auto manifest = parse_manifest(
            R"({"schemaVersion":1,"id":"com.example.echo","version":"1.0.0",)"
            R"("kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},)"
            R"("protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},)"
            R"("health":{},"isolation":"process"})");
        check(manifest.id == "com.example.echo", "plugin manifest");
        bool bad_manifest_threw = false;
        try {
            parse_manifest(
                R"({"schemaVersion":1e100,"id":"com.example.echo",)"
                R"("version":"1.0.0","kind":"tool.provider.v1",)"
                R"("entrypoint":{"type":"process","command":"echo"},)"
                R"("protocol":"jsonrpc-2","capabilities":[],"permissions":{},)"
                R"("limits":{},"health":{},"isolation":"process"})");
        } catch (const PraxoError&) {
            bad_manifest_threw = true;
        }
        check(bad_manifest_threw, "plugin manifest rejects out-of-range integer");

        MemoryStore store;
        store.put("s1", {"m1", "event", "Alpha", "2026-01-01T00:00:00Z"});
        store.put("s1", {"m2", "event", "ALPHABET", "2026-01-02T00:00:00Z"});
        auto records = store.search("s1", "alpha", 10);
        check(records.size() == 2 && records[0].id == "m2" && records[1].id == "m1", "memory");

        CheckpointAllowlist allowlist;
        allowlist.register_type("spec.payload");
        check(allowlist.unmarshal(allowlist.marshal("spec.payload",
            Json::parse(R"({"value":"x"})"))) == Json::parse(R"({"value":"x"})"),
            "checkpoint");

        auto root = std::filesystem::temp_directory_path() /
            ("praxo-cpp-tests-" + std::to_string(
                std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::system_clock::now().time_since_epoch()).count()));
        std::filesystem::create_directories(root / "root");
        std::filesystem::create_directories(root / "root-evil");
        PathChecker checker({{(root / "root").string(), "readwrite"}});
        check(checker.check((root / "root" / "a.txt").string(), "read").allowed, "policy allow");
        check(!checker.check((root / "root-evil" / "x.txt").string(), "read").allowed,
              "policy sibling");
        std::filesystem::remove_all(root);

        auto messages = [&]() {
            std::vector<Message> out;
            out.push_back(text_message(SYSTEM, "sys"));
            for (int i = 0; i < 10; ++i) out.push_back(text_message(USER, "message " + std::to_string(i)));
            return out;
        }();
        check(estimate_tokens(messages) == 64, "context estimate");
        ContextBudget budget{30, 2};
        auto [compacted, ok] = budget.compact(messages);
        check(ok, "context compact");
        check(estimate_tokens(compacted) == 25, "context compact tokens");
        check(compacted[1].content.value_or("") ==
              "[context compacted: 8 older messages omitted]", "context marker");

        check(PiiRedactor().redact("email a@b.com") == "email [REDACTED:email]", "pii");
        Json pii_history = Json::parse(
            R"({"messages":[{"content":"email a@b.com","toolCalls":[)"
            R"({"arguments":{"email":"a@b.com","nested":{"ssn":"123-45-6789"}}}]}]})");
        Json redacted_history = PiiRedactor().redact_value(pii_history);
        check(redacted_history.dump().find("[REDACTED:email]") != std::string::npos,
              "pii tool history email");
        check(redacted_history.dump().find("[REDACTED:ssn]") != std::string::npos,
              "pii tool history nested ssn");
        check(pii_history.dump().find("a@b.com") != std::string::npos,
              "pii input unchanged");
        RecordingSink redacted_recording;
        PiiRedactor redactor;
        PiiRedactedSink redacted_sink(&redacted_recording, &redactor);
        Event pii_event;
        pii_event.type = "tool";
        pii_event.session_id = "s1";
        pii_event.run_id = "r1";
        pii_event.data = Json::parse(
            R"({"email":"a@b.com","nested":{"note":"ssn 123-45-6789"}})");
        redacted_sink.emit(pii_event);
        check(pii_event.data.dump().find("a@b.com") != std::string::npos,
              "pii sink original unchanged");
        check(!redacted_recording.events.empty(), "pii sink delivered");
        const auto& delivered = redacted_recording.events.front();
        check(delivered.data.dump().find("[REDACTED:email]") != std::string::npos,
              "pii sink email redacted");
        check(delivered.data.dump().find("[REDACTED:ssn]") != std::string::npos,
              "pii sink nested redacted");
        check(delivered.type == "tool" && delivered.session_id == "s1"
              && delivered.run_id.value_or("") == "r1",
              "pii sink metadata preserved");

        Json deep = Json::object();
        deep["email"] = "a@b.com";
        for (int i = 0; i < 34; ++i) {
            Json wrapper = Json::object();
            wrapper["nested"] = deep;
            deep = wrapper;
        }
        Json many = Json::object();
        Json items = Json::array();
        for (int i = 0; i < 4096; ++i) items.push_back(Json("x"));
        many["items"] = items;
        Json large = Json::object();
        large["value"] = std::string((1 << 20) + 1, 'x');
        for (const Json& bounded_data : {deep, many, large}) {
            RecordingSink bounded_recording;
            PiiRedactedSink bounded_sink(&bounded_recording, &redactor);
            Event bounded_event;
            bounded_event.type = "tool";
            bounded_event.session_id = "s1";
            bounded_event.data = bounded_data;
            bool bounded_rejected = false;
            try {
                bounded_sink.emit(bounded_event);
            } catch (const PraxoError& error) {
                bounded_rejected = error.code() == "POLICY_ERROR";
            }
            check(bounded_rejected, "pii sink bounded rejection");
            check(bounded_recording.events.empty(), "pii sink skipped after rejection");
        }
        Json structured_schema = Json::parse(
            R"({"type":"object","properties":{"value":{"type":"integer"}},"required":["value"]})");
        StructuredOutput structured(structured_schema, 0);
        auto [text, code] = structured.apply(R"({"value":1})");
        check(text.has_value() && *text == R"({"value":1})" && !code, "structured");

        CallLimit limit(1, 0);
        limit.before_model();
        bool caught = false;
        try { limit.before_model(); } catch (const PraxoError&) { caught = true; }
        check(caught, "call limit");

        CallLimit tool_limit(0, 1);
        tool_limit.before_tool();
        caught = false;
        try { tool_limit.before_tool(); } catch (const PraxoError&) { caught = true; }
        check(caught, "tool call limit");

        bool capacity_caught = false;
        try {
            AgentOptions tight(std::make_shared<StaticModel>("done"));
            tight.system_prompt = std::string(1000, 'x');
            tight.context = ContextBudget{10, 0};
            (void)run_agent(std::move(tight), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            capacity_caught = error.code() == "AGENT_CONTEXT_BUDGET";
        }
        check(capacity_caught, "capacity fail closed");

        ToolSelection selection({"echo"});
        std::vector<ToolSpec> tools;
        tools.push_back({"echo", "Echo", Json(nullptr), std::nullopt});
        tools.push_back({"other", "Other", Json(nullptr), std::nullopt});
        check(selection.filter(tools).size() == 1, "tool selection");
        caught = false;
        try { selection.reject("other"); } catch (const PraxoError&) { caught = true; }
        check(caught, "tool selection reject");

        auto handler = fallback_model([](const Request&) {
            Response response;
            response.message = assistant_message("fallback");
            return response;
        })([](const Request&) -> Response {
            throw PraxoError("PRIMARY_FAILED", "primary");
        });
        check(handler(Request()).message.content.value_or("") == "fallback", "fallback");

        int invocations = 0;
        auto registry = std::make_shared<ToolRegistry>();
        registry->register_tool(std::make_shared<FuncTool>("echo", "Echo",
            [&](const Json& arguments) { ++invocations; return arguments; }));
        class SpecTool : public Tool {
        public:
            std::string name() const override { return "custom"; }
            std::string description() const override { return "Custom"; }
            ToolSpec spec() const override {
                ToolSpec value;
                value.name = name();
                value.description = description();
                value.parameters = Json::parse(
                    R"({"type":"object","properties":{"value":{"type":"string"}}})");
                value.risk = "read";
                return value;
            }
            Json invoke(const Json& arguments) override { return arguments; }
        };
        auto spec_registry = std::make_shared<ToolRegistry>();
        spec_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "Echo", [](const Json& arguments) { return arguments; }));
        spec_registry->register_tool(std::make_shared<SpecTool>());
        const auto specs = spec_registry->specs();
        check(specs.size() == 2, "tool spec count");
        check(specs[0].name == "custom" && specs[0].risk == "read" &&
              specs[0].parameters.is_object(), "tool spec provider metadata");
        check(specs[1].name == "echo" && specs[1].description == "Echo" &&
              specs[1].parameters.is_null(), "tool spec default metadata");
        AgentOptions options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"text":"hi"}}]},)"
            R"({"content":"done"}])")));
        options.tools = registry;
        auto result = run_agent(options, Session{"s1", {}}, "go");
        check(result.output == "done" && result.steps == 2 && invocations == 1, "agent loop");

        AgentOptions default_guards(std::make_shared<StaticModel>("done"));
        check(!default_guards.require_policy && !default_guards.require_tool_scope,
              "safe-default guards off by default");
        check(run_agent(std::move(default_guards), Session{"s1", {}}, "go").output == "done",
              "defaults preserve behavior");

        bool policy_guard_caught = false;
        try {
            AgentOptions required_policy(std::make_shared<StaticModel>("done"));
            required_policy.require_policy = true;
            (void)run_agent(std::move(required_policy), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            policy_guard_caught = error.code() == "AGENT_INVALID_OPTIONS";
        }
        check(policy_guard_caught, "require policy rejects missing policy");

        AgentOptions satisfied_policy(std::make_shared<StaticModel>("done"));
        satisfied_policy.require_policy = true;
        satisfied_policy.policy = [](const Action&) { return Decision{true, "ok"}; };
        check(run_agent(std::move(satisfied_policy), Session{"s1", {}}, "go").output == "done",
              "require policy accepts configured policy");

        bool scope_guard_caught = false;
        try {
            AgentOptions required_scope(std::make_shared<StaticModel>("done"));
            required_scope.require_tool_scope = true;
            (void)run_agent(std::move(required_scope), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            scope_guard_caught = error.code() == "AGENT_INVALID_OPTIONS";
        }
        check(scope_guard_caught, "require tool scope rejects empty allowed tools");

        AgentOptions satisfied_scope(std::make_shared<StaticModel>("done"));
        satisfied_scope.require_tool_scope = true;
        satisfied_scope.allowed_tools = {"echo"};
        check(run_agent(std::move(satisfied_scope), Session{"s1", {}}, "go").output == "done",
              "require tool scope accepts allowed tools");


        std::vector<Json> final_arguments_invoked;
        auto final_arguments_registry = std::make_shared<ToolRegistry>();
        final_arguments_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "Echo", [&](const Json& arguments) {
                final_arguments_invoked.push_back(arguments);
                return arguments;
            }));
        std::vector<Action> final_arguments_actions;
        AgentOptions final_arguments_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"text":"hi"}}]},)"
            R"({"content":"done"}])")));
        final_arguments_options.tools = final_arguments_registry;
        final_arguments_options.policy = [&](const Action& action) {
            final_arguments_actions.push_back(action);
            return Decision{true, "ok"};
        };
        Middleware mutate_arguments;
        mutate_arguments.before_tool = [](ToolCall call) {
            call.arguments = Json::parse(R"({"text":"mutated"})");
            return call;
        };
        final_arguments_options.middleware.push_back(mutate_arguments);
        (void)run_agent(std::move(final_arguments_options), Session{"s1", {}}, "go");
        check(final_arguments_invoked.size() == 1 &&
              final_arguments_invoked[0].at("text").as_string() == "mutated",
              "cpp final arguments effect");
        check(std::count_if(final_arguments_actions.begin(), final_arguments_actions.end(),
              [](const Action& action) { return action.kind == "tool.invoke"; }) == 2,
              "cpp final arguments reauthorized");

        std::vector<Json> final_name_invoked;
        auto final_name_registry = std::make_shared<ToolRegistry>();
        final_name_registry->register_tool(std::make_shared<FuncTool>(
            "other", "Other", [&](const Json& arguments) {
                final_name_invoked.push_back(arguments);
                return arguments;
            }));
        AgentOptions final_name_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{}}]},)"
            R"({"content":"done"}])")));
        final_name_options.tools = final_name_registry;
        final_name_options.allowed_tools = {"echo", "other"};
        Middleware mutate_name;
        mutate_name.before_tool = [](ToolCall call) {
            call.name = "other";
            return call;
        };
        final_name_options.middleware.push_back(mutate_name);
        (void)run_agent(std::move(final_name_options), Session{"s1", {}}, "go");
        check(final_name_invoked.size() == 1, "cpp final name uses final tool");

        AgentOptions denied_name_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{}}]},)"
            R"({"content":"done"}])")));
        denied_name_options.tools = final_name_registry;
        denied_name_options.allowed_tools = {"echo"};
        Middleware denied_name;
        denied_name.before_tool = [](ToolCall call) {
            call.name = "other";
            return call;
        };
        denied_name_options.middleware.push_back(denied_name);
        caught = false;
        try {
            (void)run_agent(std::move(denied_name_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_TOOL_NOT_ALLOWED";
        }
        check(caught, "cpp final name allowlist");

        int policy_failure_effects = 0;
        int policy_failure_checks = 0;
        auto policy_failure_registry = std::make_shared<ToolRegistry>();
        policy_failure_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "Echo", [&](const Json& arguments) {
                ++policy_failure_effects;
                return arguments;
            }));
        AgentOptions policy_failure_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"text":"hi"}}]},)"
            R"({"content":"done"}])")));
        policy_failure_options.tools = policy_failure_registry;
        policy_failure_options.policy = [&](const Action& action) {
            if (action.kind == "tool.invoke") {
                ++policy_failure_checks;
                if (action.arguments.contains("text")
                        && action.arguments.at("text").as_string() == "mutated") {
                    throw std::runtime_error("policy backend unavailable");
                }
            }
            return Decision{true, "ok"};
        };
        policy_failure_options.middleware.push_back(mutate_arguments);
        caught = false;
        try {
            (void)run_agent(std::move(policy_failure_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_POLICY_FAILED";
        }
        check(caught && policy_failure_effects == 0 && policy_failure_checks == 2,
              "cpp final policy failure classifies with zero effects");

        std::vector<Action> unchanged_actions;
        AgentOptions unchanged_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"text":"hi"}}]},)"
            R"({"content":"done"}])")));
        unchanged_options.tools = final_arguments_registry;
        unchanged_options.policy = [&](const Action& action) {
            unchanged_actions.push_back(action);
            return Decision{true, "ok"};
        };
        unchanged_options.middleware.push_back(Middleware{});
        (void)run_agent(std::move(unchanged_options), Session{"s1", {}}, "go");
        check(std::count_if(unchanged_actions.begin(), unchanged_actions.end(),
              [](const Action& action) { return action.kind == "tool.invoke"; }) == 1,
              "cpp unchanged single authorization");

        int initial_middleware_calls = 0;
        AgentOptions initial_options(std::make_shared<TestModel>(Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{}}]},)"
            R"({"content":"done"}])")));
        initial_options.tools = final_arguments_registry;
        initial_options.policy = [](const Action& action) {
            return Decision{action.kind != "tool.invoke", "blocked"};
        };
        Middleware initial_middleware;
        initial_middleware.before_tool = [&](ToolCall call) {
            ++initial_middleware_calls;
            return call;
        };
        initial_options.middleware.push_back(initial_middleware);
        caught = false;
        try {
            (void)run_agent(std::move(initial_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_POLICY_DENIED";
        }
        check(caught && initial_middleware_calls == 0,
              "cpp initial denial prevents middleware");

        std::vector<std::string> startup_calls;
        AgentOptions startup_options(std::make_shared<StaticModel>("done"));
        Middleware startup_first;
        startup_first.before_run = [&](const std::string&, const std::string&) {
            startup_calls.push_back("first.before");
        };
        startup_first.after_run = [&](const RunResult*, const std::string*) {
            startup_calls.push_back("first.after");
        };
        Middleware startup_second;
        startup_second.before_run = [](const std::string&, const std::string&) {
            throw PraxoError("STARTUP_FAILED", "startup failed");
        };
        startup_second.after_run = [&](const RunResult*, const std::string*) {
            startup_calls.push_back("second.after");
        };
        startup_options.middleware = {startup_first, startup_second};
        caught = false;
        try {
            (void)run_agent(std::move(startup_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "STARTUP_FAILED";
        }
        check(caught && startup_calls == std::vector<std::string>{
            "first.before", "first.after", "second.after"}, "cpp startup cleanup");

        std::vector<std::string> startup_event_calls;
        AgentOptions startup_event_options(std::make_shared<StaticModel>("done"));
        FailingSink startup_event_sink;
        startup_event_options.events = &startup_event_sink;
        Middleware startup_event_middleware;
        startup_event_middleware.before_run =
            [&](const std::string&, const std::string&) {
                startup_event_calls.push_back("acquire");
            };
        startup_event_middleware.after_run =
            [&](const RunResult*, const std::string* error) {
                startup_event_calls.push_back(
                    error ? "release:" + *error : "release");
            };
        startup_event_options.middleware = {startup_event_middleware};
        caught = false;
        try {
            (void)run_agent(std::move(startup_event_options),
                            Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "SINK_FAILED";
        }
        check(caught && startup_event_calls == std::vector<std::string>{
            "acquire", "release:sink unavailable"},
            "cpp startup event cleanup");
        check(startup_event_sink.types == std::vector<std::string>{
            "run.started", "run.failed"},
            "cpp startup event failure events");

        std::vector<std::string> continue_calls;
        AgentOptions continue_options(std::make_shared<FailingModel>());
        Middleware continue_first;
        continue_first.after_run = [&](const RunResult*, const std::string*) {
            continue_calls.push_back("first.after");
            throw PraxoError("CLEANUP_FAILED", "cleanup failed");
        };
        Middleware continue_second;
        continue_second.after_run = [&](const RunResult*, const std::string*) {
            continue_calls.push_back("second.after");
        };
        continue_options.middleware = {continue_first, continue_second};
        caught = false;
        try {
            (void)run_agent(std::move(continue_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "RUN_FAILED";
        }
        check(caught && continue_calls == std::vector<std::string>{
            "first.after", "second.after"}, "cpp after-run continues");

        std::vector<std::string> cleanup_calls;
        AgentOptions cleanup_options(std::make_shared<StaticModel>("done"));
        Middleware cleanup_first;
        cleanup_first.after_run = [&](const RunResult*, const std::string*) {
            cleanup_calls.push_back("first.after");
            throw PraxoError("CLEANUP_FAILED", "cleanup failed");
        };
        Middleware cleanup_second;
        cleanup_second.after_run = [&](const RunResult*, const std::string*) {
            cleanup_calls.push_back("second.after");
        };
        cleanup_options.middleware = {cleanup_first, cleanup_second};
        caught = false;
        try {
            (void)run_agent(std::move(cleanup_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "CLEANUP_FAILED";
        }
        check(caught && cleanup_calls == std::vector<std::string>{
            "first.after", "second.after"}, "cpp cleanup fail closed");

        check(parse_sse_stream(
            "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"
            "data: [DONE]\n\n") == "hi", "cpp sse complete");
        caught = false;
        try {
            (void)parse_sse_stream(
                "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n");
        } catch (const PraxoError& error) {
            caught = error.code() == "MODEL_STREAM";
        }
        check(caught, "cpp sse truncated");
        caught = false;
        try {
            (void)parse_sse_stream("data: {\"choices\"\n\n");
        } catch (const PraxoError& error) {
            caught = error.code() == "MODEL_STREAM";
        }
        check(caught, "cpp sse half packet");

        CallLimit isolated(1, 0);
        isolated.before_model("a");
        caught = false;
        try {
            isolated.before_model("a");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_MODEL_CALL_LIMIT";
        }
        check(caught, "cpp call limit run a");
        isolated.before_model("b");
        check(true, "cpp call limit isolated run");

        bool cancel_flag = false;
        std::vector<std::string> cancel_after;
        AgentOptions cancel_options(std::make_shared<CancelModel>(cancel_flag));
        cancel_options.cancellation = [&] { return cancel_flag; };
        Middleware cancel_middleware;
        cancel_middleware.after_run = [&](const RunResult*, const std::string*) {
            cancel_after.push_back("after");
        };
        cancel_options.middleware.push_back(cancel_middleware);
        RecordingSink cancel_sink;
        cancel_options.events = &cancel_sink;
        caught = false;
        try {
            (void)run_agent(std::move(cancel_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_CANCELLED";
        }
        check(caught && cancel_after.size() == 1,
              "cpp model cancellation cleanup");
        check(cancel_sink.types == std::vector<std::string>{
            "run.started", "run.failed"}, "cpp model cancellation events");

        bool tool_cancel_flag = false;
        std::vector<std::string> tool_cancel_after;
        Json tool_cancel_steps = Json::parse(
            R"([{"content":"","toolCalls":[{"id":"c1","name":"wait","arguments":{}}]},{"content":"done"}])");
        AgentOptions tool_cancel_options(
            std::make_shared<TestModel>(tool_cancel_steps));
        auto tool_cancel_registry = std::make_shared<ToolRegistry>();
        tool_cancel_registry->register_tool(std::make_shared<FuncTool>(
            "wait", "wait", [&](const Json&) {
                tool_cancel_flag = true;
                return Json("ok");
            }));
        tool_cancel_options.tools = tool_cancel_registry;
        tool_cancel_options.cancellation = [&] { return tool_cancel_flag; };
        Middleware tool_cancel_middleware;
        tool_cancel_middleware.after_run = [&](const RunResult*,
                                               const std::string*) {
            tool_cancel_after.push_back("after");
        };
        tool_cancel_options.middleware.push_back(tool_cancel_middleware);
        RecordingSink tool_cancel_sink;
        tool_cancel_options.events = &tool_cancel_sink;
        caught = false;
        try {
            (void)run_agent(std::move(tool_cancel_options),
                            Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            caught = error.code() == "AGENT_CANCELLED";
        }
        check(caught && tool_cancel_after.size() == 1,
              "cpp tool cancellation cleanup");
        check(tool_cancel_sink.types == std::vector<std::string>{
            "run.started", "tool.call", "run.failed"},
            "cpp tool cancellation events");

        std::vector<std::string> stream_parts;
        AgentOptions stream_options(std::make_shared<StaticModel>("done"));
        stream_options.on_stream = [&](const StreamPart& part) {
            stream_parts.push_back(part.kind);
            if (part.kind == "messages") {
                throw std::runtime_error("stream failed");
            }
        };
        RecordingSink stream_sink;
        stream_options.events = &stream_sink;
        caught = false;
        try {
            (void)run_agent(std::move(stream_options), Session{"s1", {}}, "go");
        } catch (const std::exception& error) {
            caught = std::string(error.what()).find("stream failed") !=
                     std::string::npos;
        }
        check(caught && stream_parts == std::vector<std::string>{
            "values", "messages"}, "cpp stream failure aborts");
        check(stream_sink.types == std::vector<std::string>{
            "run.started", "run.failed"}, "cpp stream failure events");

        std::mutex parallel_mutex;
        std::condition_variable parallel_cv;
        int parallel_started = 0;
        bool parallel_release = false;
        auto parallel_model = std::make_shared<ParallelModel>();
        AgentOptions parallel_options(parallel_model);
        auto parallel_registry = std::make_shared<ToolRegistry>();
        auto tool_a = std::make_shared<FuncTool>("a", "a", [&](const Json&) {
            std::unique_lock<std::mutex> lock(parallel_mutex);
            ++parallel_started;
            parallel_cv.notify_all();
            parallel_cv.wait(lock, [&] { return parallel_release; });
            return Json("a");
        });
        auto tool_b = std::make_shared<FuncTool>("b", "b", [&](const Json&) {
            std::unique_lock<std::mutex> lock(parallel_mutex);
            ++parallel_started;
            parallel_cv.notify_all();
            parallel_cv.wait(lock, [&] { return parallel_release; });
            return Json("b");
        });
        parallel_registry->register_tool(tool_a);
        parallel_registry->register_tool(tool_b);
        parallel_options.tools = parallel_registry;
        parallel_options.max_parallel_tools = 2;
        auto parallel_future = std::async(std::launch::async, [&] {
            return run_agent(std::move(parallel_options), Session{"s1", {}},
                             "go");
        });
        {
            std::unique_lock<std::mutex> lock(parallel_mutex);
            if (!parallel_cv.wait_for(lock, std::chrono::seconds(3), [&] {
                    return parallel_started == 2;
                })) {
                parallel_release = true;
                parallel_cv.notify_all();
                throw std::runtime_error(
                    "cpp parallel tools did not start together");
            }
            parallel_release = true;
            parallel_cv.notify_all();
        }
        RunResult parallel_result = parallel_future.get();
        check(parallel_result.output == "done", "cpp parallel tools result");
        check(parallel_model->order == std::vector<std::string>{"c1", "c2"},
              "cpp parallel tools preserve order");

        check(!current_correlation().has_value(), "cpp correlation absent");
        {
            CorrelationRecorder recorder;
            recorder.tool_call = true;
            auto model = std::make_shared<CorrelationModel>(recorder);
            auto registry = std::make_shared<ToolRegistry>();
            registry->register_tool(std::make_shared<FuncTool>(
                "echo", "Echo", [&](const Json& arguments) {
                    recorder.record(recorder.tool_seen);
                    return arguments;
                }));
            AgentOptions options(model);
            options.tools = registry;
            options.policy = [&](const Action&) {
                recorder.record(recorder.policy_seen);
                return Decision{true, "ok"};
            };
            Middleware middleware;
            middleware.before_run = [&](const std::string&,
                                        const std::string&) {
                recorder.record(recorder.middleware_seen);
            };
            middleware.before_tool = [&](ToolCall call) {
                recorder.record(recorder.middleware_seen);
                return call;
            };
            middleware.after_run = [&](const RunResult*,
                                       const std::string*) {
                recorder.record(recorder.middleware_seen);
            };
            options.middleware.push_back(middleware);
            auto result = run_agent(options, Session{"s1", {}}, "go");
            check(!current_correlation().has_value(),
                  "cpp correlation cleared after run");
            check(!recorder.seen.empty() && !recorder.policy_seen.empty()
                      && !recorder.middleware_seen.empty()
                      && !recorder.tool_seen.empty(),
                  "cpp correlation callbacks observed");
            std::vector<ExecutionCorrelation> all = recorder.seen;
            all.insert(all.end(), recorder.policy_seen.begin(),
                       recorder.policy_seen.end());
            all.insert(all.end(), recorder.middleware_seen.begin(),
                       recorder.middleware_seen.end());
            all.insert(all.end(), recorder.tool_seen.begin(),
                       recorder.tool_seen.end());
            ExecutionCorrelation expected{
                result.run_id, result.run_id, "", "s1"};
            for (const auto& item : all) {
                check(item == expected, "cpp correlation snapshot matches run");
            }

            CorrelationRecorder child_recorder;
            auto child_model =
                std::make_shared<CorrelationModel>(child_recorder);
            AgentOptions child_options(child_model);
            Agent child(child_options);
            CorrelationRecorder parent_recorder;
            parent_recorder.child = &child;
            parent_recorder.child_session = "child-session";
            auto parent_model =
                std::make_shared<CorrelationModel>(parent_recorder);
            AgentOptions parent_options(parent_model);
            auto parent_result =
                run_agent(parent_options, Session{"parent-session", {}}, "go");
            check(!parent_recorder.seen.empty()
                      && !parent_recorder.after_child.empty()
                      && !child_recorder.seen.empty(),
                  "cpp nested correlation observations");
            ExecutionCorrelation parent_expected{
                parent_result.run_id, parent_result.run_id, "",
                "parent-session"};
            check(parent_recorder.seen[0] == parent_expected,
                  "cpp parent correlation initial");
            check(parent_recorder.after_child[0] == parent_expected,
                  "cpp parent correlation restored after nested");
            check(child_recorder.seen[0].run_id != parent_result.run_id
                      && !child_recorder.seen[0].run_id.empty(),
                  "cpp child run id distinct");
            check(child_recorder.seen[0].root_run_id == parent_result.run_id
                      && child_recorder.seen[0].parent_run_id
                          == parent_result.run_id
                      && child_recorder.seen[0].session_id == "child-session",
                  "cpp child correlation linkage");
            check(!current_correlation().has_value(),
                  "cpp nested run restored parent absence");

            CorrelationRecorder fail_recorder;
            fail_recorder.fail = true;
            auto fail_model =
                std::make_shared<CorrelationModel>(fail_recorder);
            AgentOptions fail_options(fail_model);
            bool failed = false;
            try {
                (void)run_agent(fail_options, Session{"s1", {}}, "go");
            } catch (const PraxoError& error) {
                failed = error.code() == "MODEL_ERROR";
            }
            check(failed && !current_correlation().has_value(),
                  "cpp correlation restored after model error");

            CorrelationRecorder deny_recorder;
            deny_recorder.child_session = "deny-child";
            deny_recorder.nested_error = true;
            auto deny_model =
                std::make_shared<CorrelationModel>(deny_recorder);
            AgentOptions deny_child_options(child_model);
            deny_child_options.policy = [](const Action&) {
                return Decision{false, "denied"};
            };
            Agent deny_child(deny_child_options);
            deny_recorder.child = &deny_child;
            AgentOptions deny_parent_options(deny_model);
            auto deny_result = run_agent(
                deny_parent_options, Session{"deny-parent", {}}, "go");
            check(!deny_recorder.after_child.empty()
                      && deny_recorder.after_child[0].run_id
                          == deny_result.run_id
                      && deny_recorder.after_child[0].parent_run_id.empty(),
                  "cpp nested policy error restored parent correlation");

            CorrelationRecorder first_recorder;
            CorrelationRecorder second_recorder;
            std::atomic<int> concurrent_ready{0};
            auto first_model = std::make_shared<BlockingCorrelationModel>(
                first_recorder, concurrent_ready);
            auto second_model = std::make_shared<BlockingCorrelationModel>(
                second_recorder, concurrent_ready);
            AgentOptions first_options(first_model);
            AgentOptions second_options(second_model);
            auto first_future = std::async(std::launch::async, [&] {
                return run_agent(first_options, Session{"a", {}}, "go");
            });
            auto second_future = std::async(std::launch::async, [&] {
                return run_agent(second_options, Session{"b", {}}, "go");
            });
            auto first_result = first_future.get();
            auto second_result = second_future.get();
            check(first_result.run_id != second_result.run_id,
                  "cpp concurrent run ids distinct");
            check(!first_recorder.seen.empty()
                      && !second_recorder.seen.empty(),
                  "cpp concurrent models observed");
            check(first_recorder.seen[0].run_id == first_result.run_id
                      && first_recorder.seen[0].session_id == "a"
                      && first_recorder.seen[0].root_run_id
                          == first_result.run_id,
                  "cpp concurrent first correlation isolated");
            check(second_recorder.seen[0].run_id == second_result.run_id
                      && second_recorder.seen[0].session_id == "b"
                      && second_recorder.seen[0].root_run_id
                          == second_result.run_id,
                  "cpp concurrent second correlation isolated");
        }

        int hitl_invocations = 0;
        auto hitl_registry = std::make_shared<ToolRegistry>();
        hitl_registry->register_tool(std::make_shared<FuncTool>(
            "echo", "Echo", [&](const Json& arguments) {
                ++hitl_invocations;
                return arguments;
            }));
        auto hitl_model = [] {
            return std::make_shared<TestModel>(Json::parse(
                R"([{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"value":"original"}}]},)"
                R"({"content":"done"}])"));
        };
        AgentOptions approve_options(hitl_model());
        approve_options.tools = hitl_registry;
        approve_options.interrupt_on = {"echo"};
        approve_options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Approve;
            return decision;
        };
        auto approve_result = run_agent(approve_options, Session{"s1", {}}, "go");
        check(approve_result.output == "done" && hitl_invocations == 1,
              "cpp hitl approve");

        hitl_invocations = 0;
        std::vector<Action> hitl_actions;
        AgentOptions edit_options(hitl_model());
        edit_options.tools = hitl_registry;
        edit_options.interrupt_on = {"echo"};
        edit_options.policy = [&](const Action& action) {
            hitl_actions.push_back(action);
            return Decision{true, "ok"};
        };
        edit_options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Edit;
            decision.arguments = Json::parse(R"({"value":"edited"})");
            return decision;
        };
        (void)run_agent(std::move(edit_options), Session{"s1", {}}, "go");
        check(hitl_invocations == 1 &&
              std::count_if(hitl_actions.begin(), hitl_actions.end(),
                  [](const Action& action) { return action.kind == "tool.invoke"; }) == 2,
              "cpp hitl edit reauthorizes");

        hitl_invocations = 0;
        AgentOptions reject_options(hitl_model());
        reject_options.tools = hitl_registry;
        reject_options.interrupt_on = {"echo"};
        reject_options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Reject;
            decision.reason = "no";
            return decision;
        };
        bool rejected = false;
        try {
            (void)run_agent(std::move(reject_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            rejected = error.code() == "AGENT_APPROVAL_DENIED";
        }
        check(rejected && hitl_invocations == 0, "cpp hitl reject");

        AgentOptions unhandled_options(hitl_model());
        unhandled_options.tools = hitl_registry;
        unhandled_options.interrupt_on = {"echo"};
        bool unhandled = false;
        try {
            (void)run_agent(std::move(unhandled_options), Session{"s1", {}}, "go");
        } catch (const PraxoError& error) {
            unhandled = error.code() == "AGENT_INTERRUPT_UNHANDLED";
        }
        check(unhandled && hitl_invocations == 0, "cpp hitl unhandled");

        AgentOptions respond_options(std::make_shared<RespondModel>());
        respond_options.tools = hitl_registry;
        respond_options.interrupt_on = {"echo"};
        respond_options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Respond;
            decision.response = "human answer";
            return decision;
        };
        auto respond_result = run_agent(std::move(respond_options), Session{"s1", {}}, "go");
        check(respond_result.output == "\"human answer\"", "cpp hitl respond");

        auto hitl_sink = std::make_shared<RecordingSink>();
        AgentOptions event_options(hitl_model());
        event_options.tools = hitl_registry;
        event_options.events = hitl_sink.get();
        event_options.interrupt_on = {"echo"};
        event_options.on_interrupt_decision = [](const Interrupt&) {
            InterruptDecision decision;
            decision.action = InterruptAction::Approve;
            return decision;
        };
        (void)run_agent(std::move(event_options), Session{"s1", {}}, "go");
        check(std::count(hitl_sink->types.begin(), hitl_sink->types.end(),
                         "tool.interrupt") == 1,
              "cpp hitl event");

        {
            OpenAICompatibleOptions adapter_options;
            adapter_options.base_url = "https://example.test/v1/";
            adapter_options.model = "test-model";
            adapter_options.api_key = "secret";
            std::string captured_url;
            Json captured_payload;
            std::map<std::string, std::string> captured_headers;
            OpenAICompatible adapter(
                adapter_options,
                [&](const std::string& url, const Json& payload,
                    const std::map<std::string, std::string>& headers) {
                    captured_url = url;
                    captured_payload = payload;
                    captured_headers = headers;
                    return Json::parse(
                        R"({"choices":[{"message":{"content":"hello","tool_calls":)"
                        R"([{"id":"call-1","type":"function","function":)"
                        R"({"name":"echo","arguments":"{\"text\":\"hi\"}"}}]},)"
                        R"("finish_reason":"tool_calls"}],)"
                        R"("usage":{"prompt_tokens":3,"completion_tokens":2}})");
                });
            Request adapter_request;
            adapter_request.messages.push_back(text_message(USER, "hello"));
            ToolCall prior;
            prior.id = "prior";
            prior.name = "echo";
            prior.arguments = Json::parse(R"({"a":1})");
            adapter_request.messages.push_back(assistant_message("", {prior}));
            adapter_request.messages.push_back(tool_message(R"({"ok":true})", "prior"));
            ToolSpec adapter_tool;
            adapter_tool.name = "echo";
            adapter_tool.description = "Echo arguments";
            adapter_tool.parameters = Json::parse(R"({"type":"object"})");
            adapter_request.tools.push_back(adapter_tool);
            adapter_request.tool_choice = "auto";
            Response adapter_response = adapter.generate(adapter_request);
            check(captured_url == "https://example.test/v1/chat/completions",
                  "cpp openai endpoint");
            check(captured_headers.at("authorization") == "Bearer secret",
                  "cpp openai authorization");
            check(captured_payload.at("model") == Json("test-model"),
                  "cpp openai model");
            const auto& payload_messages = captured_payload.at("messages").as_array();
            check(payload_messages.size() == 3, "cpp openai message count");
            check(payload_messages[1].at("tool_calls").as_array()[0]
                      .at("function").at("arguments").as_string() == R"({"a":1})",
                  "cpp openai tool arguments encoded");
            check(payload_messages[2].at("tool_call_id") == Json("prior"),
                  "cpp openai tool result id");
            check(captured_payload.at("tools").as_array()[0]
                      .at("function").at("name") == Json("echo"),
                  "cpp openai tool spec");
            check(captured_payload.at("tool_choice") == Json("auto"),
                  "cpp openai tool choice");
            check(adapter_response.message.content.value_or("") == "hello",
                  "cpp openai content");
            check(adapter_response.message.tool_calls.size() == 1 &&
                      adapter_response.message.tool_calls[0].id == "call-1" &&
                      adapter_response.message.tool_calls[0].name == "echo" &&
                      adapter_response.message.tool_calls[0].arguments ==
                          Json::parse(R"({"text":"hi"})"),
                  "cpp openai tool call");
            check(adapter_response.usage.input_tokens == 3 &&
                      adapter_response.usage.output_tokens == 2,
                  "cpp openai usage");
            check(adapter_response.finish_reason.value_or("") == "tool_calls",
                  "cpp openai finish reason");

            std::string stream_url;
            Json stream_payload = Json(nullptr);
            std::string streamed;
            OpenAICompatible streaming(
                adapter_options,
                [](const std::string&, const Json&,
                   const std::map<std::string, std::string>&) {
                    return Json(nullptr);
                },
                [&](const std::string& url, const Json& payload,
                    const std::map<std::string, std::string>& headers) {
                    stream_url = url;
                    stream_payload = payload;
                    check(headers.at("accept") == "text/event-stream",
                          "cpp openai stream accept");
                    check(headers.at("authorization") == "Bearer secret",
                          "cpp openai stream authorization");
                    return std::string(
                        "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n"
                        "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n"
                        "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,"
                        "\"id\":\"call-1\",\"function\":{\"name\":\"ec\","
                        "\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n"
                        "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,"
                        "\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}],"
                        "\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n"
                        "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n"
                        "data: [DONE]\n\n");
                });
            Response streamed_response = streaming.generate_stream(
                adapter_request,
                [&](const std::string& delta) { streamed += delta; });
            check(stream_url == "https://example.test/v1/chat/completions",
                  "cpp openai stream endpoint");
            check(stream_payload.at("stream") == Json(true),
                  "cpp openai stream flag");
            check(streamed == "hello", "cpp openai stream deltas");
            check(streamed_response.message.content.value_or("") == "hello",
                  "cpp openai stream content");
            check(streamed_response.message.tool_calls.size() == 1 &&
                      streamed_response.message.tool_calls[0].id == "call-1" &&
                      streamed_response.message.tool_calls[0].name == "echo" &&
                      streamed_response.message.tool_calls[0].arguments ==
                          Json::parse(R"({"text":"hi"})"),
                  "cpp openai stream tool call");
            check(streamed_response.usage.input_tokens == 4 &&
                      streamed_response.usage.output_tokens == 2,
                  "cpp openai stream usage");
            check(streamed_response.finish_reason.value_or("") == "tool_calls",
                  "cpp openai stream finish reason");

            std::string chunked_stream;
            const std::string chunked_body =
                "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n"
                "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n"
                "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n"
                "data: [DONE]\n\n";
            OpenAICompatible chunked(
                adapter_options,
                [](const std::string&, const Json&,
                   const std::map<std::string, std::string>&) {
                    return Json(nullptr);
                },
                {},
                [&](const std::string&, const Json&,
                    const std::map<std::string, std::string>&,
                    const OpenAICompatibleChunkCallback& on_chunk) {
                    const std::string first =
                        "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n";
                    on_chunk(first);
                    check(chunked_stream == "he", "cpp openai chunk incremental delta");
                    on_chunk(chunked_body.substr(first.size()));
                    return chunked_body;
                });
            Response chunked_response = chunked.generate_stream(
                adapter_request,
                [&](const std::string& delta) { chunked_stream += delta; });
            check(chunked_stream == "hello", "cpp openai chunk deltas");
            check(chunked_response.message.content.value_or("") == "hello",
                  "cpp openai chunk content");
            check(chunked_response.finish_reason.value_or("") == "stop",
                  "cpp openai chunk finish reason");

            bool missing_stream = false;
            try {
                (void)adapter.generate_stream(
                    adapter_request, [](const std::string&) {});
            } catch (const PraxoError& error) {
                missing_stream = error.code() == "PROVIDER_HTTP";
            }
            check(missing_stream, "cpp openai missing stream transport rejected");

            OpenAICompatibleOptions invalid_options;
            invalid_options.model = "test-model";
            bool missing_base = false;
            try {
                OpenAICompatible invalid(invalid_options,
                    [](const std::string&, const Json&,
                       const std::map<std::string, std::string>&) {
                        return Json(nullptr);
                    });
                (void)invalid.generate(adapter_request);
            } catch (const PraxoError& error) {
                missing_base = error.code() == "PROVIDER_HTTP";
            }
            check(missing_base, "cpp openai missing base url rejected");

            bool invalid_arguments = false;
            try {
                (void)OpenAICompatible::parse_response(Json::parse(
                    R"({"choices":[{"message":{"content":"","tool_calls":)"
                    R"([{"id":"x","function":{"name":"echo","arguments":"broken"}}]}}]})"));
            } catch (const PraxoError& error) {
                invalid_arguments = error.code() == "PROVIDER_JSON";
            }
            check(invalid_arguments, "cpp openai invalid tool arguments");
        }

        std::cout << "cpp core tests passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << "\n";
        return 1;
    }
}
