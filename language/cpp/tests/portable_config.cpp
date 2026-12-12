#include "portable_config.hpp"

#include <cassert>
#include <cstdio>
#include <string>

using praxo::Json;
using namespace praxo::detail;

namespace {

bool accepts_demo(const std::string& id) { return id == "acme.demo.v1"; }
bool accepts_none(const std::string&) { return false; }

void expect(const std::string& text, const ExtensionKnown& known,
            PortableStatus status, const std::string& code) {
    PortableReport report;
    PortableStatus got = validate(text, known, report);
    assert(got == status);
    assert(report.code == code);
}

}  // namespace

int main() {
    const std::string valid =
        R"({"localId":"agent:demo","core_config_version":"1.0",)"
        R"("app":{"name":"Demo","description":"demo"},)"
        R"("model":{"id":"openai:gpt-5"},)"
        R"("observability":{"log_level":"info"},)"
        R"("profile":{"mode":"react","effort":"medium"},)"
        R"("tools":[{"name":"catalog.lookup","description":"lookup"}]})";

    PortableReport report;
    PortableConfig config;
    PortableStatus loaded = load(valid, {}, config, report);
    if (loaded != PortableStatus::ok) {
        std::fprintf(stderr, "valid load: status=%d code=%s path=%s\n",
                     static_cast<int>(loaded), report.code.c_str(),
                     report.path.c_str());
    }
    assert(loaded == PortableStatus::ok);
    assert(config.local_id == "agent:demo");
    assert(config.model_id == "openai:gpt-5");
    assert(config.log_level == "info");
    assert(config.profile_mode == "react");
    assert(allows_tool(config, "catalog.lookup"));
    assert(!allows_tool(config, "catalog.delete"));

    PortableBindings bindings;
    bindings.model_generate = [](const Json&, const Json&) { return Json(); };
    bindings.tool_invoke = [](const std::string&, const Json&) {
        return Json();
    };
    bindings.policy = [](const std::string&) { return true; };
    assert(bind(config, bindings,
                {{"model", "openai:gpt-5"}, {"tool", "catalog.lookup"}},
                report) == PortableStatus::ok);
    assert(bind(config, bindings, {{"tool", "catalog.delete"}}, report)
           == PortableStatus::binding_unresolved);

    const std::string valid_extension =
        R"({"localId":"agent:demo","core_config_version":"1.0",)"
        R"("app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},)"
        R"("extensions":[{"id":"acme.demo.v1","config":{"x":1}}]})";
    assert(validate(valid_extension, accepts_demo, report)
           == PortableStatus::ok);

    expect(R"({"localId":"a"}x)", {}, PortableStatus::invalid_json,
           "INVALID_JSON");
    expect(R"({"localId":"a","localId":"b","core_config_version":"1.0",)"
           R"("app":{"name":"A"},"model":{"id":"m"}})",
           {}, PortableStatus::invalid_json, "INVALID_JSON");
    expect("{\"localId\":\"\xC3\x28\",\"core_config_version\":\"1.0\","
           "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"}}",
           {}, PortableStatus::invalid_json, "INVALID_JSON");
    expect(R"({"core_config_version":"1.0","app":{"name":"A"},)"
           R"("model":{"id":"m"}})",
           {}, PortableStatus::invalid_schema, "INVALID_SCHEMA");
    expect(R"({"localId":"a","core_config_version":"1.0",)"
           R"("app":{"name":"A"},"model":{"id":"m"},)"
           R"("tools":[{"name":"bad/name"}]})",
           {}, PortableStatus::invalid_schema, "INVALID_SCHEMA");
    expect(R"({"localId":"a","core_config_version":"1.0",)"
           R"("app":{"name":"A"},"model":{"id":"m"},)"
           R"("tools":[{"name":"t"},{"name":"t"}]})",
           {}, PortableStatus::invalid_schema, "INVALID_SCHEMA");
    expect(R"({"localId":"a","core_config_version":"1.0",)"
           R"("app":{"name":"a"},"model":{"id":"m"}})",
           {}, PortableStatus::invalid_semantics, "INVALID_SEMANTICS");
    expect(valid_extension, accepts_none, PortableStatus::invalid_semantics,
           "INVALID_SEMANTICS");
    expect(R"({"localId":"a","core_config_version":"1.0",)"
           R"("app":{"name":"A"},"model":{"id":"m"},)"
           R"("extensions":[{"id":"acme"}]})",
           accepts_demo, PortableStatus::invalid_schema, "INVALID_SCHEMA");

    std::printf("test_portable_config passed\n");
    return 0;
}
