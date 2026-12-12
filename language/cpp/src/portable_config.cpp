#include "portable_config.hpp"

#include <cctype>
#include <cstdint>
#include <initializer_list>
#include <set>
#include <stdexcept>

namespace praxo::detail {
namespace {

using praxo::Json;

struct Scanner {
    const std::string& text;
    std::size_t pos = 0;
    std::vector<std::set<std::string>> objects;

    void ws() {
        while (pos < text.size() &&
               std::isspace(static_cast<unsigned char>(text[pos]))) {
            ++pos;
        }
    }

    bool string(std::string& out) {
        if (pos >= text.size() || text[pos] != '"') {
            return false;
        }
        out.clear();
        ++pos;
        while (pos < text.size()) {
            char ch = text[pos++];
            if (ch == '"') {
                return true;
            }
            if (ch != '\\') {
                out.push_back(ch);
                continue;
            }
            if (pos >= text.size()) {
                return false;
            }
            char escape = text[pos++];
            if (escape == 'u') {
                if (pos + 4 > text.size()) {
                    return false;
                }
                for (int index = 0; index < 4; ++index) {
                    if (!std::isxdigit(
                            static_cast<unsigned char>(text[pos + index]))) {
                        return false;
                    }
                }
                out.append(text, pos, 4);
                pos += 4;
            } else if (escape == '"' || escape == '\\' || escape == '/'
                       || escape == 'b' || escape == 'f' || escape == 'n'
                       || escape == 'r' || escape == 't') {
                out.push_back(escape);
            } else {
                return false;
            }
        }
        return false;
    }

    bool object() {
        ++pos;
        objects.emplace_back();
        ws();
        if (pos < text.size() && text[pos] == '}') {
            ++pos;
            objects.pop_back();
            return true;
        }
        for (;;) {
            ws();
            std::string key;
            if (!string(key)) {
                return false;
            }
            if (!objects.back().insert(key).second) {
                return false;
            }
            ws();
            if (pos >= text.size() || text[pos] != ':') {
                return false;
            }
            ++pos;
            if (!value()) {
                return false;
            }
            ws();
            if (pos >= text.size()) {
                return false;
            }
            if (text[pos] == ',') {
                ++pos;
                continue;
            }
            if (text[pos] == '}') {
                ++pos;
                objects.pop_back();
                return true;
            }
            return false;
        }
    }

    bool array() {
        ++pos;
        ws();
        if (pos < text.size() && text[pos] == ']') {
            ++pos;
            return true;
        }
        for (;;) {
            if (!value()) {
                return false;
            }
            ws();
            if (pos >= text.size()) {
                return false;
            }
            if (text[pos] == ',') {
                ++pos;
                continue;
            }
            if (text[pos] == ']') {
                ++pos;
                return true;
            }
            return false;
        }
    }

    bool value() {
        ws();
        if (pos >= text.size()) {
            return false;
        }
        char ch = text[pos];
        if (ch == '"') {
            std::string ignored;
            return string(ignored);
        }
        if (ch == '{') {
            return object();
        }
        if (ch == '[') {
            return array();
        }
        if (ch == 't') {
            if (text.compare(pos, 4, "true") != 0) {
                return false;
            }
            pos += 4;
            return true;
        }
        if (ch == 'f') {
            if (text.compare(pos, 5, "false") != 0) {
                return false;
            }
            pos += 5;
            return true;
        }
        if (ch == 'n') {
            if (text.compare(pos, 4, "null") != 0) {
                return false;
            }
            pos += 4;
            return true;
        }
        std::size_t start = pos;
        if (ch == '-') {
            ++pos;
        }
        while (pos < text.size()
               && std::isdigit(static_cast<unsigned char>(text[pos]))) {
            ++pos;
        }
        if (pos < text.size() && text[pos] == '.') {
            ++pos;
            while (pos < text.size()
                   && std::isdigit(static_cast<unsigned char>(text[pos]))) {
                ++pos;
            }
        }
        if (pos < text.size() && (text[pos] == 'e' || text[pos] == 'E')) {
            ++pos;
            if (pos < text.size()
                && (text[pos] == '+' || text[pos] == '-')) {
                ++pos;
            }
            while (pos < text.size()
                   && std::isdigit(static_cast<unsigned char>(text[pos]))) {
                ++pos;
            }
        }
        return pos > start;
    }

    bool run() { return value(); }
};

bool utf8_valid(const std::string& text) {
    std::size_t index = 0;
    while (index < text.size()) {
        unsigned char first = static_cast<unsigned char>(text[index]);
        if (first < 0x80) {
            ++index;
            continue;
        }
        int extra;
        unsigned int code;
        if ((first & 0xE0) == 0xC0) {
            extra = 1;
            code = first & 0x1F;
        } else if ((first & 0xF0) == 0xE0) {
            extra = 2;
            code = first & 0x0F;
        } else if ((first & 0xF8) == 0xF0) {
            extra = 3;
            code = first & 0x07;
        } else {
            return false;
        }
        ++index;
        for (int step = 0; step < extra; ++step) {
            if (index >= text.size()
                || (static_cast<unsigned char>(text[index]) & 0xC0) != 0x80) {
                return false;
            }
            code = (code << 6)
                 | (static_cast<unsigned char>(text[index]) & 0x3F);
            ++index;
        }
        if (extra == 1 && code < 0x80) {
            return false;
        }
        if (extra == 2
            && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF))) {
            return false;
        }
        if (extra == 3 && (code < 0x10000 || code > 0x10FFFF)) {
            return false;
        }
    }
    return true;
}

bool only_keys(const Json& object,
               std::initializer_list<const char*> keys) {
    if (!object.is_object()) {
        return false;
    }
    for (const auto& [key, value] : object.as_object()) {
        (void)value;
        bool found = false;
        for (const char* candidate : keys) {
            if (key == candidate) {
                found = true;
                break;
            }
        }
        if (!found) {
            return false;
        }
    }
    return true;
}

std::string text_at(const Json& object, const std::string& key) {
    const Json& value = object.at(key);
    return value.is_string() ? value.as_string() : std::string();
}

bool token_text(const std::string& text) {
    if (text.empty()) {
        return false;
    }
    return !std::isspace(static_cast<unsigned char>(text.front()))
        && !std::isspace(static_cast<unsigned char>(text.back()));
}

bool ident_segment(const std::string& text, std::size_t start,
                   std::size_t length) {
    if (length == 0) {
        return false;
    }
    for (std::size_t index = 0; index < length; ++index) {
        unsigned char ch = static_cast<unsigned char>(text[start + index]);
        if (!std::isalnum(ch) && ch != '_') {
            return false;
        }
    }
    return true;
}

bool id_text(const std::string& text) {
    std::size_t version = std::string::npos;
    for (std::size_t index = 0; index + 2 < text.size(); ++index) {
        if (text[index] == '.' && text[index + 1] == 'v'
            && std::isdigit(static_cast<unsigned char>(text[index + 2]))) {
            version = index;
        }
    }
    if (version == std::string::npos || version == 0) {
        return false;
    }
    if (text.find('.', 0) == std::string::npos
        || text.find('.') >= version) {
        return false;
    }
    for (std::size_t index = version + 2; index < text.size(); ++index) {
        if (!std::isdigit(static_cast<unsigned char>(text[index]))) {
            return false;
        }
    }
    std::size_t start = 0;
    for (std::size_t index = 0; index <= version; ++index) {
        if (index == version || text[index] == '.') {
            if (!ident_segment(text, start, index - start)) {
                return false;
            }
            start = index + 1;
        }
    }
    return true;
}

bool model_text(const std::string& text) {
    if (text.empty()
        || !std::isalnum(static_cast<unsigned char>(text.front()))) {
        return false;
    }
    for (std::size_t index = 1; index < text.size(); ++index) {
        unsigned char ch = static_cast<unsigned char>(text[index]);
        if (!std::isalnum(ch) && ch != '.' && ch != '_' && ch != ':'
            && ch != '/' && ch != '-') {
            return false;
        }
    }
    return true;
}

bool tool_text(const std::string& text) {
    if (text.empty()) {
        return false;
    }
    for (unsigned char ch : text) {
        if (!std::isalnum(ch) && ch != '_' && ch != '.' && ch != ':'
            && ch != '-') {
            return false;
        }
    }
    return true;
}

bool enum_text(const std::string& text,
               std::initializer_list<const char*> values) {
    for (const char* value : values) {
        if (text == value) {
            return true;
        }
    }
    return false;
}

bool schema_fail(PortableReport& report, const std::string& path) {
    report.code = "INVALID_SCHEMA";
    report.path = path;
    return false;
}

bool schema_app(const Json& root, PortableReport& report) {
    const Json& app = root.at("app");
    if (!app.is_object() || !only_keys(app, {"name", "description"})) {
        return schema_fail(report, "app");
    }
    if (!token_text(text_at(app, "name"))) {
        return schema_fail(report, "app.name");
    }
    if (app.contains("description") && !app.at("description").is_string()) {
        return schema_fail(report, "app.description");
    }
    return true;
}

bool schema_model(const Json& root, PortableReport& report) {
    const Json& model = root.at("model");
    if (!model.is_object() || !only_keys(model, {"id", "params"})) {
        return schema_fail(report, "model");
    }
    if (!model_text(text_at(model, "id"))) {
        return schema_fail(report, "model.id");
    }
    if (model.contains("params")) {
        const Json& params = model.at("params");
        if (!params.is_object()) {
            return schema_fail(report, "model.params");
        }
        for (const auto& [key, value] : params.as_object()) {
            (void)key;
            if (!value.is_number() && !value.is_bool() && !value.is_string()) {
                return schema_fail(report, "model.params");
            }
        }
    }
    return true;
}

bool schema_tools(const Json& root, PortableReport& report) {
    if (!root.contains("tools")) {
        return true;
    }
    const Json& tools = root.at("tools");
    if (!tools.is_array()) {
        return schema_fail(report, "tools");
    }
    for (const Json& tool : tools.as_array()) {
        if (!tool.is_object()
            || !only_keys(tool, {"name", "description", "inputSchema",
                                 "approval"})) {
            return schema_fail(report, "tools");
        }
        if (!tool_text(text_at(tool, "name"))) {
            return schema_fail(report, "tools[].name");
        }
        if (tool.contains("description")
            && !tool.at("description").is_string()) {
            return schema_fail(report, "tools[].description");
        }
        if (tool.contains("inputSchema")) {
            const Json& schema = tool.at("inputSchema");
            if (!schema.is_object() && !schema.is_array()
                && !schema.is_bool()) {
                return schema_fail(report, "tools[].inputSchema");
            }
        }
        if (tool.contains("approval") && !tool.at("approval").is_object()) {
            return schema_fail(report, "tools[].approval");
        }
    }
    return true;
}

bool schema_mcp(const Json& root, PortableReport& report) {
    if (!root.contains("mcp_servers")) {
        return true;
    }
    const Json& servers = root.at("mcp_servers");
    if (!servers.is_object()) {
        return schema_fail(report, "mcp_servers");
    }
    for (const auto& [key, entry] : servers.as_object()) {
        (void)key;
        if (!entry.is_object() || !only_keys(entry, {"ref", "transport"})) {
            return schema_fail(report, "mcp_servers");
        }
        if (!token_text(text_at(entry, "ref"))) {
            return schema_fail(report, "mcp_servers[].ref");
        }
        const std::string transport = text_at(entry, "transport");
        if (!transport.empty()
            && !enum_text(transport, {"stdio", "http", "sse"})) {
            return schema_fail(report, "mcp_servers[].transport");
        }
    }
    return true;
}

bool schema_policy(const Json& root, PortableReport& report) {
    if (!root.contains("policy")) {
        return true;
    }
    const Json& policy = root.at("policy");
    if (!policy.is_object() || !only_keys(policy, {"file"})) {
        return schema_fail(report, "policy");
    }
    if (policy.contains("file") && !policy.at("file").is_string()) {
        return schema_fail(report, "policy.file");
    }
    return true;
}

bool schema_observability(const Json& root, PortableReport& report) {
    if (!root.contains("observability")) {
        return true;
    }
    const Json& observability = root.at("observability");
    if (!observability.is_object() || !only_keys(observability, {"log_level"})) {
        return schema_fail(report, "observability");
    }
    const std::string level = text_at(observability, "log_level");
    if (!level.empty() && !enum_text(level, {"debug", "info", "warn", "error"})) {
        return schema_fail(report, "observability.log_level");
    }
    return true;
}

bool schema_profile(const Json& root, PortableReport& report) {
    if (!root.contains("profile")) {
        return true;
    }
    const Json& profile = root.at("profile");
    if (!profile.is_object() || !only_keys(profile, {"mode", "effort"})) {
        return schema_fail(report, "profile");
    }
    const std::string mode = text_at(profile, "mode");
    if (!mode.empty()
        && !enum_text(mode, {"neutral", "react", "reflexion"})) {
        return schema_fail(report, "profile.mode");
    }
    const std::string effort = text_at(profile, "effort");
    if (!effort.empty() && !enum_text(effort, {"low", "medium", "high"})) {
        return schema_fail(report, "profile.effort");
    }
    return true;
}

bool schema_extensions(const Json& root, PortableReport& report) {
    if (!root.contains("extensions")) {
        return true;
    }
    const Json& extensions = root.at("extensions");
    if (!extensions.is_array()) {
        return schema_fail(report, "extensions");
    }
    for (const Json& extension : extensions.as_array()) {
        if (!extension.is_object()
            || !only_keys(extension, {"id", "required", "config"})) {
            return schema_fail(report, "extensions");
        }
        if (!id_text(text_at(extension, "id"))) {
            return schema_fail(report, "extensions[].id");
        }
        if (extension.contains("required")
            && !extension.at("required").is_bool()) {
            return schema_fail(report, "extensions[].required");
        }
    }
    return true;
}

bool schema_root(const Json& root, PortableReport& report) {
    if (!root.is_object()
        || !only_keys(root, {"localId", "core_config_version", "app", "model",
                             "tools", "policy", "mcp_servers", "observability",
                             "extensions", "profile"})) {
        return schema_fail(report, "config");
    }
    if (!token_text(text_at(root, "localId"))) {
        return schema_fail(report, "localId");
    }
    if (text_at(root, "core_config_version") != "1.0") {
        return schema_fail(report, "core_config_version");
    }
    return schema_app(root, report) && schema_model(root, report)
        && schema_tools(root, report) && schema_mcp(root, report)
        && schema_policy(root, report) && schema_observability(root, report)
        && schema_profile(root, report) && schema_extensions(root, report);
}

bool semantics_tools(const Json& root, PortableReport& report) {
    if (!root.contains("tools")) {
        return true;
    }
    const Json::Array& tools = root.at("tools").as_array();
    for (std::size_t index = 0; index < tools.size(); ++index) {
        const std::string name = text_at(tools[index], "name");
        for (std::size_t prior = 0; prior < index; ++prior) {
            if (text_at(tools[prior], "name") == name) {
                report.code = "INVALID_SCHEMA";
                report.path = "tools[].name";
                return false;
            }
        }
    }
    return true;
}

bool semantics_identity(const Json& root, PortableReport& report) {
    if (text_at(root.at("app"), "name") == text_at(root, "localId")) {
        report.code = "INVALID_SEMANTICS";
        report.path = "app.name";
        return false;
    }
    return true;
}

bool semantics_extensions(const Json& root, const ExtensionKnown& known,
                          PortableReport& report) {
    if (!root.contains("extensions")) {
        return true;
    }
    const Json::Array& extensions = root.at("extensions").as_array();
    for (std::size_t index = 0; index < extensions.size(); ++index) {
        const std::string id = text_at(extensions[index], "id");
        for (std::size_t prior = 0; prior < index; ++prior) {
            if (text_at(extensions[prior], "id") == id) {
                report.code = "INVALID_SEMANTICS";
                report.path = "extensions[].id";
                return false;
            }
        }
        bool required = !extensions[index].contains("required")
            || extensions[index].at("required").as_bool();
        if (required && (!known || !known(id))) {
            report.code = "INVALID_SEMANTICS";
            report.path = "extensions[].id";
            return false;
        }
    }
    return true;
}

PortableStatus parse_strict(const std::string& text, Json& out) {
    if (!utf8_valid(text)) {
        return PortableStatus::invalid_json;
    }
    Scanner scanner{text, 0, {}};
    if (!scanner.run()) {
        return PortableStatus::invalid_json;
    }
    try {
        out = Json::parse(text);
    } catch (const std::exception&) {
        return PortableStatus::invalid_json;
    }
    return PortableStatus::ok;
}

}  // namespace

PortableStatus validate(const std::string& text, const ExtensionKnown& known,
                        PortableReport& report) {
    report = {};
    Json root;
    PortableStatus parsed = parse_strict(text, root);
    if (parsed != PortableStatus::ok) {
        report.code = "INVALID_JSON";
        report.path = "config";
        return parsed;
    }
    if (!schema_root(root, report)) {
        return PortableStatus::invalid_schema;
    }
    if (!semantics_tools(root, report)) {
        return PortableStatus::invalid_schema;
    }
    if (!semantics_identity(root, report)
        || !semantics_extensions(root, known, report)) {
        return PortableStatus::invalid_semantics;
    }
    return PortableStatus::ok;
}

PortableStatus load(const std::string& text, const ExtensionKnown& known,
                    PortableConfig& out, PortableReport& report) {
    PortableStatus status = validate(text, known, report);
    if (status != PortableStatus::ok) {
        return status;
    }
    Json root;
    if (parse_strict(text, root) != PortableStatus::ok) {
        report.code = "INVALID_JSON";
        report.path = "config";
        return PortableStatus::invalid_json;
    }
    out = {};
    out.root = root;
    out.local_id = text_at(root, "localId");
    out.app_name = text_at(root.at("app"), "name");
    out.app_description = text_at(root.at("app"), "description");
    out.model_id = text_at(root.at("model"), "id");
    out.log_level = text_at(root.at("observability"), "log_level");
    out.profile_mode = text_at(root.at("profile"), "mode");
    out.profile_effort = text_at(root.at("profile"), "effort");
    return PortableStatus::ok;
}

bool allows_tool(const PortableConfig& config, const std::string& name) {
    if (!config.root.contains("tools")) {
        return false;
    }
    for (const Json& tool : config.root.at("tools").as_array()) {
        if (text_at(tool, "name") == name) {
            return true;
        }
    }
    return false;
}

PortableStatus bind(const PortableConfig& config,
                    const PortableBindings& bindings,
                    const std::vector<PortableBindingSpec>& specs,
                    PortableReport& report) {
    for (const PortableBindingSpec& spec : specs) {
        bool resolved = false;
        if (spec.kind == "model") {
            resolved = static_cast<bool>(bindings.model_generate)
                && spec.name == config.model_id;
        } else if (spec.kind == "tool") {
            resolved = static_cast<bool>(bindings.tool_invoke)
                && allows_tool(config, spec.name);
        } else if (spec.kind == "policy") {
            resolved = static_cast<bool>(bindings.policy);
        }
        if (!resolved) {
            report.code = "BINDING_UNRESOLVED";
            report.path = spec.name;
            return PortableStatus::binding_unresolved;
        }
    }
    return PortableStatus::ok;
}

}  // namespace praxo::detail
