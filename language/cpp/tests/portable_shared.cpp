#include "portable_shared.hpp"

#include <algorithm>
#include <cassert>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include "praxo/errors.hpp"

namespace fs = std::filesystem;
using namespace praxo;
using namespace praxo::portable;

namespace {

std::string read_file(const fs::path& path) {
    std::ifstream stream(path, std::ios::binary);
    if (!stream) {
        throw std::runtime_error("cannot read " + path.string());
    }
    std::ostringstream out;
    out << stream.rdbuf();
    return out.str();
}

fs::path find_repo_root() {
    fs::path current = fs::current_path();
    while (true) {
        if (fs::exists(current / "spec" / "SPEC_VERSION")) {
            return current;
        }
        const fs::path parent = current.parent_path();
        if (parent == current || parent.empty()) {
            break;
        }
        current = parent;
    }
    fs::path source = __FILE__;
    if (source.is_relative()) {
        source = fs::absolute(source);
    }
    current = source.parent_path();
    while (!current.empty()) {
        if (fs::exists(current / "spec" / "SPEC_VERSION")) {
            return current;
        }
        const fs::path parent = current.parent_path();
        if (parent == current) {
            break;
        }
        current = parent;
    }
    throw std::runtime_error("cannot find repository root");
}

bool has_diag(const std::vector<Diagnostic>& diagnostics,
              const std::string& stage, const std::string& code) {
    for (const Diagnostic& diagnostic : diagnostics) {
        if (diagnostic.stage == stage && diagnostic.code == code) {
            return true;
        }
    }
    return false;
}

std::string replace_all(const std::string& text, const std::string& from,
                        const std::string& to) {
    std::string out = text;
    std::size_t position = 0;
    while ((position = out.find(from, position)) != std::string::npos) {
        out.replace(position, from.size(), to);
        position += to.size();
    }
    return out;
}

class ScriptedModel : public Model {
public:
    explicit ScriptedModel(std::vector<Message> messages)
        : messages_(std::move(messages)) {}

    Response generate(const Request& request) override {
        (void)request;
        ++calls;
        Response response;
        std::size_t index = static_cast<std::size_t>(calls - 1);
        if (index >= messages_.size()) {
            index = messages_.size() - 1;
        }
        response.message = messages_[index];
        return response;
    }

    int calls = 0;

private:
    std::vector<Message> messages_;
};

struct Host {
    int model_factory_calls = 0;
    int tool_factory_calls = 0;
    int policy_factory_calls = 0;
    std::shared_ptr<Model> model;
    std::shared_ptr<Tool> tool;
    bool deny_tools = false;
    std::vector<std::string> capabilities = {"final-tool-reauthorization"};
    std::string supported_extension;
    bool use_installer = false;
    std::string fail_install_id;
    std::string fail_activate_id;
    std::vector<std::string> installer_events;
    bool mcp_resolved = false;
};

SharedBindings make_bindings(Host& host) {
    SharedBindings bindings;
    bindings.model = [&host](const std::string&, const std::string&) {
        ++host.model_factory_calls;
        return host.model;
    };
    bindings.tool = [&host](const std::string&, const std::string&) {
        ++host.tool_factory_calls;
        return host.tool;
    };
    bindings.policy = [&host](const std::string&) -> Policy {
        ++host.policy_factory_calls;
        return [&host](const Action& action) {
            Decision decision;
            decision.allowed = !host.deny_tools || action.kind != "tool.invoke";
            if (!decision.allowed) {
                decision.reason = "denied";
            }
            return decision;
        };
    };
    bindings.capabilities = host.capabilities;
    bindings.mcp_server = [&host](const std::string& id, const std::string& binding)
        -> std::optional<MCPServerBinding> {
        if (!host.mcp_resolved || id != "calendar.calendar-read.v1"
            || binding != "calendar.remote.v1")
            return std::nullopt;
        return MCPServerBinding{id, binding, {"tools.list", "tools.call"}};
    };
    bindings.extension_supported = [&host](const std::string& id) {
        return !host.supported_extension.empty()
            && id == host.supported_extension;
    };
    if (host.use_installer) {
        bindings.extension_plan = [&host](const std::string& id, const Json&) {
            host.installer_events.push_back("plan:" + id);
            return ExtensionPlan{id, "1.0.0", "sha256:test", {}};
        };
        bindings.extension_install = [&host](const ExtensionPlan& plan) {
            host.installer_events.push_back("install:" + plan.id);
            return plan.id != host.fail_install_id;
        };
        bindings.extension_activate = [&host](const ExtensionPlan& plan) {
            host.installer_events.push_back("activate:" + plan.id);
            return plan.id != host.fail_activate_id;
        };
        bindings.extension_cleanup = [&host](const ExtensionPlan& plan) {
            host.installer_events.push_back("cleanup:" + plan.id);
            return true;
        };
    }
    return bindings;
}

void expect_no_factory_calls(const Host& host) {
    assert(host.model_factory_calls == 0);
    assert(host.tool_factory_calls == 0);
    assert(host.policy_factory_calls == 0);
}

void test_manifest(const fs::path& proposal) {
    for (const char* name : {"manifest.json", "mcp-manifest.json"}) {
        const Json manifest =
            Json::parse(read_file(proposal / "fixtures" / name));
        const Json::Array& cases = manifest.at("cases").as_array();
        assert(!cases.empty());
        for (const Json& entry : cases) {
            const std::string file = entry.at("file").as_string();
            const bool valid = entry.at("valid").as_bool();
            const bool allow = entry.contains("hostAllowNoPolicy")
                && entry.at("hostAllowNoPolicy").as_bool();
            const std::vector<Diagnostic> diagnostics =
                validate_text(read_file(proposal / file), allow);
            if (valid) {
                assert(diagnostics.empty());
                continue;
            }
            assert(!diagnostics.empty());
            for (const Diagnostic& diagnostic : diagnostics) {
                assert(!diagnostic.stage.empty());
                assert(!diagnostic.code.empty());
                assert(!diagnostic.path.empty());
            }
            for (const Json& expected : entry.at("expect").as_array()) {
                const bool found = has_diag(diagnostics,
                                            expected.at("stage").as_string(),
                                            expected.at("code").as_string());
                if (!found) {
                    std::fprintf(stderr, "%s missing %s/%s\n", file.c_str(),
                                 expected.at("stage").as_string().c_str(),
                                 expected.at("code").as_string().c_str());
                }
                assert(found);
            }
        }
    }
}

void test_mcp_binding(const fs::path& proposal) {
    const std::string text = read_file(proposal / "valid" / "with-mcp-servers.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    host.tool = std::make_shared<FuncTool>(
        "catalog.lookup", "lookup", [](const Json&) { return Json("ok"); });
    SharedLoadResult result = load(text, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "binding", "CONFIG_BINDING_UNRESOLVED"));
    host.mcp_resolved = true;
    result = load(text, make_bindings(host), {});
    assert(result.ok());
    assert(result.report.mcp_servers.size() == 1
        && result.report.mcp_servers.front() == "calendar.calendar-read.v1");
}

void test_valid_run(const fs::path& proposal) {
    const std::string text = read_file(proposal / "example.catalog-read.json");
    auto model = std::make_shared<ScriptedModel>(std::vector<Message>{
        assistant_message(
            "", {ToolCall{"call-1", "catalog.lookup", Json::object()}}),
        assistant_message("done"),
    });
    int tool_invocations = 0;
    auto tool = std::make_shared<FuncTool>(
        "catalog.lookup", "lookup", [&tool_invocations](const Json&) {
            ++tool_invocations;
            return Json("ok");
        });
    Host host;
    host.model = model;
    host.tool = tool;
    const SharedLoadResult result = load(text, make_bindings(host), {});
    assert(result.ok());
    assert(result.options->max_steps == 8);
    assert(result.options->require_policy);
    assert(result.options->require_tool_scope);
    assert(result.options->allowed_tools.size() == 1);
    assert(result.options->allowed_tools.front() == "catalog.lookup");
    Session session;
    session.id = "session-1";
    const RunResult run = run_agent(*result.options, session, "go");
    assert(run.output == "done");
    assert(tool_invocations == 1);
    assert(model->calls == 2);
}

void test_policy_denial(const fs::path& proposal) {
    const std::string text = read_file(proposal / "example.catalog-read.json");
    auto model = std::make_shared<ScriptedModel>(std::vector<Message>{
        assistant_message(
            "", {ToolCall{"call-1", "catalog.lookup", Json::object()}}),
    });
    int tool_invocations = 0;
    auto tool = std::make_shared<FuncTool>(
        "catalog.lookup", "lookup", [&tool_invocations](const Json&) {
            ++tool_invocations;
            return Json("ok");
        });
    Host host;
    host.model = model;
    host.tool = tool;
    host.deny_tools = true;
    const SharedLoadResult result = load(text, make_bindings(host), {});
    assert(result.ok());
    Session session;
    session.id = "session-1";
    bool denied = false;
    try {
        run_agent(*result.options, session, "go");
    } catch (const PraxoError& error) {
        denied = error.code() == "AGENT_POLICY_DENIED";
    }
    assert(denied);
    assert(tool_invocations == 0);
}

void test_rejected_definition_does_not_bind(const fs::path& proposal) {
    const std::string text =
        read_file(proposal / "semantics" / "missing-policy.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    host.tool = std::make_shared<FuncTool>(
        "catalog.lookup", "lookup", [](const Json&) { return Json("ok"); });
    const SharedLoadResult result = load(text, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "semantics", "CONFIG_POLICY_REQUIRED"));
    expect_no_factory_calls(host);
}

void test_contract_and_ceiling(const fs::path& proposal) {
    const std::string text = read_file(proposal / "example.catalog-read.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    const std::string unsupported = replace_all(text, "0.3.0", "9.9.9");
    SharedLoadResult result = load(unsupported, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "assembly",
                    "CONFIG_CONTRACT_UNSUPPORTED"));
    expect_no_factory_calls(host);

    result = load(replace_all(text, "\"contractVersion\": \"0.3.0\"",
                             "\"contractVersion\": \"0.4.0\""), make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "assembly", "CONFIG_CONTRACT_UNSUPPORTED"));
    expect_no_factory_calls(host);

    SharedLoadOptions options;
    options.max_steps_ceiling = 4;
    result = load(text, make_bindings(host), options);
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "assembly",
                    "CONFIG_MAX_STEPS_CEILING"));
    expect_no_factory_calls(host);
}

void test_input_bounds() {
    const std::string oversized(kMaxInputBytes + 1, ' ');
    const std::vector<Diagnostic> large = validate_text(oversized);
    assert(large.size() == 1);
    assert(large.front().code == "CONFIG_INPUT_TOO_LARGE");

    std::string deep;
    for (int index = 0; index <= kMaxDepth; ++index) {
        deep.push_back('[');
    }
    for (int index = 0; index <= kMaxDepth; ++index) {
        deep.push_back(']');
    }
    const std::vector<Diagnostic> nested = validate_text(deep);
    assert(nested.size() == 1);
    assert(nested.front().code == "CONFIG_INPUT_TOO_DEEP");
}

void test_no_policy_opt_in(const fs::path& proposal) {
    const std::string text = read_file(proposal / "semantics" / "no-policy.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    SharedLoadResult result = load(text, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "semantics",
                    "CONFIG_POLICY_NOT_PERMITTED"));

    SharedLoadOptions options;
    options.host_allow_no_policy = true;
    result = load(text, make_bindings(host), options);
    assert(result.ok());
    assert(result.options->max_steps == 8);
    assert(!result.options->require_policy);
    assert(result.options->require_tool_scope);
    assert(result.options->allowed_tools.size() == 1);
    assert(result.options->allowed_tools.front() == kEmptyScopeSentinel);
    assert(result.options->tools != nullptr);
}

void test_capabilities(const fs::path& proposal) {
    const std::string text = read_file(proposal / "example.catalog-read.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    host.capabilities.clear();
    const SharedLoadResult result = load(text, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "assembly",
                    "CONFIG_CAPABILITY_UNSUPPORTED"));
    expect_no_factory_calls(host);
}

void test_extensions(const fs::path& proposal) {
    const std::string text =
        read_file(proposal / "valid" / "with-extensions.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    SharedLoadResult result = load(text, make_bindings(host), {});
    assert(!result.ok());
    assert(has_diag(result.diagnostics, "semantics",
                    "CONFIG_EXTENSION_UNSUPPORTED"));
    expect_no_factory_calls(host);

    host.supported_extension = "middleware.pii-redaction.v1";
    result = load(text, make_bindings(host), {});
    assert(result.ok());
    assert(result.report.extensions.size() == 1);
    assert(result.report.extensions.front() == "middleware.pii-redaction.v1");
    assert(result.report.skipped_extensions.size() == 1);
    assert(result.report.skipped_extensions.front() == "memory.vector.v1");
}

}  // namespace

void test_extension_installer(const fs::path& proposal);

int main() {
    const fs::path root = find_repo_root();
    const fs::path proposal = root / "spec" / "portable-config";
    test_manifest(proposal);
    test_mcp_binding(proposal);
    test_valid_run(proposal);
    test_policy_denial(proposal);
    test_rejected_definition_does_not_bind(proposal);
    test_contract_and_ceiling(proposal);
    test_input_bounds();
    test_no_policy_opt_in(proposal);
    test_capabilities(proposal);
    test_extensions(proposal);
    test_extension_installer(proposal);
    std::printf("test_portable_shared passed\n");
    return 0;
}

void test_extension_installer(const fs::path& proposal) {
    const std::string text =
        read_file(proposal / "valid" / "with-extensions.json");
    Host host;
    host.model = std::make_shared<StaticModel>("unused");
    host.use_installer = true;
    const SharedLoadResult result = load(text, make_bindings(host), {});
    assert(result.ok());
    assert(result.report.extensions.size() == 2);
    const std::vector<std::string> expected = {
        "plan:middleware.pii-redaction.v1",
        "plan:memory.vector.v1",
        "install:middleware.pii-redaction.v1",
        "activate:middleware.pii-redaction.v1",
        "install:memory.vector.v1",
        "activate:memory.vector.v1",
    };
    assert(host.installer_events == expected);

    Host failing;
    failing.model = std::make_shared<StaticModel>("unused");
    failing.use_installer = true;
    failing.fail_install_id = "memory.vector.v1";
    const SharedLoadResult failed = load(text, make_bindings(failing), {});
    assert(!failed.ok());
    assert(std::find(failing.installer_events.begin(), failing.installer_events.end(),
                     "cleanup:middleware.pii-redaction.v1")
           != failing.installer_events.end());
}
