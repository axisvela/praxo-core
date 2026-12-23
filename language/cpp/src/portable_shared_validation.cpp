#include "portable_shared.hpp"

#include <cctype>
#include <cmath>
#include <initializer_list>
#include <limits>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace praxo::portable {
namespace {

using praxo::Json;

Diagnostic make_diag(const char* stage, const char* code, const char* path) {
    return Diagnostic{stage, code, path};
}

bool only_keys(const Json& object, std::initializer_list<const char*> keys) {
    if (!object.is_object()) return false;
    for (const auto& [key, value] : object.as_object()) {
        (void)value;
        bool found = false;
        for (const char* candidate : keys)
            if (key == candidate) { found = true; break; }
        if (!found) return false;
    }
    return true;
}

bool text_field(const Json& object, const char* key) {
    return object.contains(key) && object.at(key).is_string();
}

bool nonempty_field(const Json& object, const char* key) {
    return text_field(object, key) && !object.at(key).as_string().empty();
}

bool semver(const std::string& text) {
    std::size_t start = 0;
    int parts = 0;
    for (;;) {
        const std::size_t dot = text.find('.', start);
        const std::size_t end = dot == std::string::npos ? text.size() : dot;
        if (end == start) return false;
        for (std::size_t i = start; i < end; ++i)
            if (!std::isdigit(static_cast<unsigned char>(text[i]))) return false;
        ++parts;
        if (dot == std::string::npos) break;
        start = dot + 1;
    }
    return parts == 3;
}

bool env_name(const std::string& text) {
    if (text.empty()) return false;
    const unsigned char first = static_cast<unsigned char>(text.front());
    if (!std::isalpha(first) && first != '_') return false;
    for (std::size_t i = 1; i < text.size(); ++i) {
        const unsigned char ch = static_cast<unsigned char>(text[i]);
        if (!std::isalnum(ch) && ch != '_') return false;
    }
    return true;
}

bool requirement_id(const std::string& text) {
    if (text.empty()) return false;
    const unsigned char first = static_cast<unsigned char>(text.front());
    if (!std::islower(first) && !std::isdigit(first)) return false;
    for (unsigned char ch : text)
        if (!std::islower(ch) && !std::isdigit(ch) && ch != '.' && ch != '-')
            return false;
    return true;
}

bool extension_id(const std::string& text) {
    const std::size_t last = text.rfind('.');
    if (last == std::string::npos) return false;
    const std::string version = text.substr(last + 1);
    if (version.size() < 2 || version.front() != 'v') return false;
    for (std::size_t i = 1; i < version.size(); ++i)
        if (!std::isdigit(static_cast<unsigned char>(version[i]))) return false;
    const std::string prefix = text.substr(0, last);
    if (prefix.empty()) return false;
    std::size_t start = 0;
    bool first = true;
    for (;;) {
        const std::size_t dot = prefix.find('.', start);
        const std::size_t end = dot == std::string::npos ? prefix.size() : dot;
        if (end == start) return false;
        if (first) {
            if (prefix[start] < 'a' || prefix[start] > 'z') return false;
            first = false;
        } else if ((prefix[start] < 'a' || prefix[start] > 'z')
                   && (prefix[start] < '0' || prefix[start] > '9')) {
            return false;
        }
        for (std::size_t i = start; i < end; ++i) {
            const char ch = prefix[i];
            if ((ch < 'a' || ch > 'z') && (ch < '0' || ch > '9') && ch != '-')
                return false;
        }
        if (dot == std::string::npos) break;
        start = dot + 1;
    }
    return true;
}

bool utf8_valid(const std::string& text) {
    std::size_t index = 0;
    while (index < text.size()) {
        const unsigned char first = static_cast<unsigned char>(text[index]);
        if (first < 0x80) { ++index; continue; }
        int extra;
        unsigned int code;
        if ((first & 0xE0) == 0xC0) { extra = 1; code = first & 0x1F; }
        else if ((first & 0xF0) == 0xE0) { extra = 2; code = first & 0x0F; }
        else if ((first & 0xF8) == 0xF0) { extra = 3; code = first & 0x07; }
        else return false;
        ++index;
        for (int step = 0; step < extra; ++step) {
            if (index >= text.size()
                || (static_cast<unsigned char>(text[index]) & 0xC0) != 0x80)
                return false;
            code = (code << 6) | (static_cast<unsigned char>(text[index]) & 0x3F);
            ++index;
        }
        if (extra == 1 && code < 0x80) return false;
        if (extra == 2 && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF)))
            return false;
        if (extra == 3 && (code < 0x10000 || code > 0x10FFFF)) return false;
    }
    return true;
}

bool space(char ch) { return std::isspace(static_cast<unsigned char>(ch)) != 0; }

bool string_end(const std::string& text, std::size_t start, std::size_t& end) {
    std::size_t index = start + 1;
    while (index < text.size()) {
        const char ch = text[index];
        if (ch == '\\') {
            if (index + 1 >= text.size()) return false;
            index += 2;
        } else if (ch == '"') {
            end = index + 1;
            return true;
        } else {
            ++index;
        }
    }
    return false;
}

bool value_end(const std::string& text, std::size_t start, std::size_t& end) {
    std::size_t index = start;
    while (index < text.size() && space(text[index])) ++index;
    if (index >= text.size()) return false;
    if (text[index] == '"') return string_end(text, index, end);
    if (text[index] == '{' || text[index] == '[') {
        std::size_t depth = 0;
        while (index < text.size()) {
            const char ch = text[index];
            if (ch == '"') {
                if (!string_end(text, index, index)) return false;
                continue;
            }
            if (ch == '{' || ch == '[') ++depth;
            else if (ch == '}' || ch == ']') {
                if (depth > 0) --depth;
                if (depth == 0) { end = index + 1; return true; }
            }
            ++index;
        }
        return false;
    }
    const std::size_t begin = index;
    while (index < text.size() && !space(text[index]) && text[index] != ','
           && text[index] != ']' && text[index] != '}') ++index;
    end = index;
    return index > begin;
}

enum class Scan { ok, too_large, invalid_utf8, trailing, too_deep, duplicate_key, invalid };

Scan pre_scan(const std::string& text) {
    if (text.size() > kMaxInputBytes) return Scan::too_large;
    if (!utf8_valid(text)) return Scan::invalid_utf8;
    std::size_t end = 0;
    if (value_end(text, 0, end)) {
        std::size_t rest = end;
        while (rest < text.size() && space(text[rest])) ++rest;
        if (rest < text.size()) return Scan::trailing;
    }
    struct Frame { char kind; std::set<std::string> keys; };
    std::vector<Frame> frames;
    std::size_t index = 0;
    while (index < text.size()) {
        const char ch = text[index];
        if (ch == '"') {
            std::size_t next = index;
            if (!string_end(text, index, next)) return Scan::invalid;
            if (!frames.empty() && frames.back().kind == '{') {
                std::size_t after = next;
                while (after < text.size() && space(text[after])) ++after;
                if (after < text.size() && text[after] == ':') {
                    const std::string key = text.substr(index + 1, next - index - 2);
                    if (!frames.back().keys.insert(key).second)
                        return Scan::duplicate_key;
                }
            }
            index = next;
            continue;
        }
        if (ch == '{' || ch == '[') {
            frames.push_back(Frame{ch, {}});
            if (frames.size() > static_cast<std::size_t>(kMaxDepth))
                return Scan::too_deep;
        } else if ((ch == '}' || ch == ']') && !frames.empty()) {
            frames.pop_back();
        }
        ++index;
    }
    return Scan::ok;
}

const char* scan_code(Scan scan) {
    switch (scan) {
        case Scan::too_large: return "CONFIG_INPUT_TOO_LARGE";
        case Scan::invalid_utf8: return "CONFIG_JSON_INVALID_UTF8";
        case Scan::trailing: return "CONFIG_JSON_TRAILING";
        case Scan::too_deep: return "CONFIG_INPUT_TOO_DEEP";
        case Scan::duplicate_key: return "CONFIG_JSON_DUPLICATE_KEY";
        case Scan::invalid:
        case Scan::ok: break;
    }
    return "CONFIG_JSON_INVALID";
}

bool schema_fail(std::vector<Diagnostic>& out, const char* path) {
    out.push_back(make_diag("schema", "CONFIG_SCHEMA_INVALID", path));
    return false;
}

bool check_model(const Json& model, std::vector<Diagnostic>& out) {
    if (!model.is_object()
        || !only_keys(model, {"adapter", "model", "baseUrl", "credentials",
                              "timeoutMs"}))
        return schema_fail(out, "agent.model");
    if (!nonempty_field(model, "adapter") || !nonempty_field(model, "model"))
        return schema_fail(out, "agent.model");
    if (model.contains("baseUrl")) {
        if (!text_field(model, "baseUrl")) return schema_fail(out, "agent.model.baseUrl");
        const std::string& url = model.at("baseUrl").as_string();
        if (url.rfind("http://", 0) && url.rfind("https://", 0))
            return schema_fail(out, "agent.model.baseUrl");
    }
    if (model.contains("credentials")) {
        const Json& credentials = model.at("credentials");
        if (!credentials.is_object() || !only_keys(credentials, {"apiKeyEnv"}))
            return schema_fail(out, "agent.model.credentials");
        if (!nonempty_field(credentials, "apiKeyEnv")
            || !env_name(credentials.at("apiKeyEnv").as_string()))
            return schema_fail(out, "agent.model.credentials.apiKeyEnv");
    }
    if (model.contains("timeoutMs")) {
        const std::optional<long long> timeout = int_at(model, "timeoutMs");
        if (!timeout || *timeout < 1 || *timeout > 2147483647LL)
            return schema_fail(out, "agent.model.timeoutMs");
    }
    return true;
}

bool check_policy(const Json& policy, std::vector<Diagnostic>& out) {
    if (!policy.is_object() || !only_keys(policy, {"mode", "binding"}))
        return schema_fail(out, "agent.governance.policy");
    if (!text_field(policy, "mode"))
        return schema_fail(out, "agent.governance.policy.mode");
    const std::string& mode = policy.at("mode").as_string();
    if (mode == "required") {
        if (!nonempty_field(policy, "binding")) return schema_fail(out, "agent.governance.policy.binding");
    } else if (mode == "none") {
        if (policy.contains("binding")) return schema_fail(out, "agent.governance.policy.binding");
    } else return schema_fail(out, "agent.governance.policy.mode");
    return true;
}

bool check_tool_scope(const Json& scope, std::vector<Diagnostic>& out) {
    if (!scope.is_object() || !only_keys(scope, {"mode", "names"}))
        return schema_fail(out, "agent.governance.toolScope");
    if (!text_field(scope, "mode"))
        return schema_fail(out, "agent.governance.toolScope.mode");
    const std::string& mode = scope.at("mode").as_string();
    if (mode == "named") {
        if (!scope.contains("names") || !scope.at("names").is_array())
            return schema_fail(out, "agent.governance.toolScope.names");
        const Json::Array& names = scope.at("names").as_array();
        if (names.empty()) return schema_fail(out, "agent.governance.toolScope.names");
        std::set<std::string> seen;
        for (const Json& name : names) {
            if (!name.is_string() || name.as_string().empty()
                || !seen.insert(name.as_string()).second)
                return schema_fail(out, "agent.governance.toolScope.names");
        }
    } else if (mode == "none" || mode == "all-registered") {
        if (scope.contains("names")) return schema_fail(out, "agent.governance.toolScope.names");
    } else return schema_fail(out, "agent.governance.toolScope.mode");
    return true;
}

bool check_tools(const Json& tools, std::vector<Diagnostic>& out) {
    if (!tools.is_array()) return schema_fail(out, "agent.tools");
    for (const Json& tool : tools.as_array()) {
        if (!tool.is_object() || !only_keys(tool, {"name", "binding"})
            || !nonempty_field(tool, "name") || !nonempty_field(tool, "binding"))
            return schema_fail(out, "agent.tools");
    }
    return true;
}

bool check_limits(const Json& limits, std::vector<Diagnostic>& out) {
    if (!limits.is_object() || !only_keys(limits, {"maxSteps"}))
        return schema_fail(out, "agent.limits");
    if (limits.contains("maxSteps")) {
        const std::optional<long long> steps = int_at(limits, "maxSteps");
        if (!steps || *steps < 1 || *steps > 2147483647LL)
            return schema_fail(out, "agent.limits.maxSteps");
    }
    return true;
}

bool check_requirements(const Json& requirements, std::vector<Diagnostic>& out) {
    if (!requirements.is_array()) return schema_fail(out, "agent.requirements");
    std::set<std::string> seen;
    for (const Json& item : requirements.as_array()) {
        if (!item.is_string() || !requirement_id(item.as_string())
            || !seen.insert(item.as_string()).second)
            return schema_fail(out, "agent.requirements");
    }
    return true;
}

bool check_extensions(const Json& extensions, std::vector<Diagnostic>& out) {
    if (!extensions.is_array()) return schema_fail(out, "extensions");
    for (const Json& extension : extensions.as_array()) {
        if (!extension.is_object()
            || !only_keys(extension, {"id", "required", "config"}))
            return schema_fail(out, "extensions");
        if (!extension.contains("id")
            || !extension_id(extension.at("id").is_string()
                ? extension.at("id").as_string() : std::string()))
            return schema_fail(out, "extensions[].id");
        if (extension.contains("required") && !extension.at("required").is_bool())
            return schema_fail(out, "extensions[].required");
        if (extension.contains("config") && !extension.at("config").is_object())
            return schema_fail(out, "extensions[].config");
    }
    return true;
}

bool check_mcp_servers(const Json& servers, std::vector<Diagnostic>& out) {
    if (!servers.is_array()) return schema_fail(out, "mcpServers");
    for (const Json& server : servers.as_array()) {
        if (!server.is_object()
            || !only_keys(server, {"id", "transport", "required", "capabilities", "binding"}))
            return schema_fail(out, "mcpServers");
        if (!server.contains("id") || !server.at("id").is_string()
            || !extension_id(server.at("id").as_string()))
            return schema_fail(out, "mcpServers[].id");
        if (!server.contains("transport") || !server.at("transport").is_string()
            || server.at("transport").as_string() != "host-bound")
            return schema_fail(out, "mcpServers[].transport");
        if (server.contains("required") && !server.at("required").is_bool())
            return schema_fail(out, "mcpServers[].required");
        if (!nonempty_field(server, "binding"))
            return schema_fail(out, "mcpServers[].binding");
        if (server.contains("capabilities")) {
            const Json& caps = server.at("capabilities");
            if (!caps.is_array()) return schema_fail(out, "mcpServers[].capabilities");
            std::set<std::string> seen;
            for (const Json& cap : caps.as_array()) {
                if (!cap.is_string()
                    || (cap.as_string() != "tools.list"
                        && cap.as_string() != "tools.call"
                        && cap.as_string() != "tools.read")
                    || !seen.insert(cap.as_string()).second)
                    return schema_fail(out, "mcpServers[].capabilities");
            }
        }
    }
    return true;
}

bool schema_document(const Json& root, std::vector<Diagnostic>& out) {
    if (!root.is_object()
        || !only_keys(root, {"apiVersion", "contractVersion", "agent", "extensions", "mcpServers"}))
        return schema_fail(out, "config");
    if (!text_field(root, "apiVersion") || root.at("apiVersion").as_string() != kApiVersion)
        return schema_fail(out, "apiVersion");
    if (!text_field(root, "contractVersion")
        || !semver(root.at("contractVersion").as_string()))
        return schema_fail(out, "contractVersion");
    const Json& agent = root.at("agent");
    if (!agent.is_object()
        || !only_keys(agent, {"model", "governance", "tools", "limits", "requirements"}))
        return schema_fail(out, "agent");
    if (!check_model(agent.at("model"), out)) return false;
    const Json& governance = agent.at("governance");
    if (!governance.is_object() || !only_keys(governance, {"policy", "toolScope"}))
        return schema_fail(out, "agent.governance");
    if (governance.contains("policy")
        && !check_policy(governance.at("policy"), out)) return false;
    if (!governance.contains("toolScope"))
        return schema_fail(out, "agent.governance.toolScope");
    if (!check_tool_scope(governance.at("toolScope"), out)) return false;
    if (agent.contains("tools") && !check_tools(agent.at("tools"), out)) return false;
    if (agent.contains("limits") && !check_limits(agent.at("limits"), out)) return false;
    if (agent.contains("requirements")
        && !check_requirements(agent.at("requirements"), out)) return false;
    if (root.contains("extensions")
        && !check_extensions(root.at("extensions"), out)) return false;
    if (root.contains("mcpServers")
        && !check_mcp_servers(root.at("mcpServers"), out)) return false;
    return true;
}

bool binding_text(const std::string& text) {
    if (text.empty()) return false;
    if (text.find("://") != std::string::npos) return false;
    if (text.front() == '/' || text.front() == '\\' || text.front() == '.')
        return false;
    if (text.find('\\') != std::string::npos) return false;
    if (text.size() >= 3 && std::isalpha(static_cast<unsigned char>(text[0]))
        && text[1] == ':' && (text[2] == '/' || text[2] == '\\')) return false;
    return true;
}

void semantics_document(const Json& root, bool host_allow_no_policy,
                        std::vector<Diagnostic>& out) {
    const Json& agent = root.at("agent");
    const Json& governance = agent.at("governance");
    const bool has_policy = governance.contains("policy");
    if (!has_policy) {
        out.push_back(make_diag("semantics", "CONFIG_POLICY_REQUIRED", "agent.governance.policy"));
    } else if (governance.at("policy").at("mode").as_string() == "none"
               && !host_allow_no_policy) {
        out.push_back(make_diag("semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy"));
    }
    std::set<std::string> names;
    if (agent.contains("tools")) {
        for (const Json& tool : agent.at("tools").as_array()) {
            if (!names.insert(tool.at("name").as_string()).second)
                out.push_back(make_diag("semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools"));
        }
    }
    const Json& scope = governance.at("toolScope");
    if (scope.at("mode").as_string() == "named") {
        for (const Json& name : scope.at("names").as_array())
            if (names.find(name.as_string()) == names.end())
                out.push_back(make_diag("semantics", "CONFIG_SCOPE_UNKNOWN_TOOL", "agent.governance.toolScope.names"));
    }
    if (has_policy && governance.at("policy").contains("binding")) {
        const std::string& binding = governance.at("policy").at("binding").as_string();
        if (!binding.empty() && !binding_text(binding))
            out.push_back(make_diag("semantics", "CONFIG_BINDING_INVALID", "binding"));
    }
    if (agent.contains("tools")) {
        for (const Json& tool : agent.at("tools").as_array())
            if (!binding_text(tool.at("binding").as_string()))
                out.push_back(make_diag("semantics", "CONFIG_BINDING_INVALID", "binding"));
    }
    if (root.contains("extensions")) {
        std::set<std::string> ids;
        for (const Json& extension : root.at("extensions").as_array())
            if (!ids.insert(extension.at("id").as_string()).second)
                out.push_back(make_diag("semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions"));
    }
    if (root.contains("mcpServers")) {
        std::set<std::string> ids;
        for (const Json& server : root.at("mcpServers").as_array()) {
            if (!ids.insert(server.at("id").as_string()).second)
                out.push_back(make_diag("semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers"));
            const std::string& binding = server.at("binding").as_string();
            if (!binding.empty() && !binding_text(binding))
                out.push_back(make_diag("semantics", "CONFIG_BINDING_INVALID", "mcpServers"));
        }
    }
}

}  // namespace

std::optional<long long> int_at(const Json& object, const std::string& key) {
    if (!object.is_object() || !object.contains(key)) return std::nullopt;
    const Json& value = object.at(key);
    if (!value.is_number()) return std::nullopt;
    const double number = value.as_number();
    if (!std::isfinite(number) || std::trunc(number) != number) return std::nullopt;
    if (number < static_cast<double>(std::numeric_limits<long long>::min())
        || number > static_cast<double>(std::numeric_limits<long long>::max()))
        return std::nullopt;
    return static_cast<long long>(number);
}

ParsedDocument parse_text(const std::string& text) {
    ParsedDocument out;
    const Scan scan = pre_scan(text);
    if (scan != Scan::ok) {
        out.diagnostics.push_back(make_diag("parse", scan_code(scan), "config"));
        return out;
    }
    try {
        Json root = Json::parse(text);
        if (!root.is_object()) {
            out.diagnostics.push_back(make_diag("parse", "CONFIG_JSON_NOT_OBJECT", "config"));
            return out;
        }
        out.root = std::move(root);
    } catch (...) {
        out.diagnostics.push_back(make_diag("parse", "CONFIG_JSON_INVALID", "config"));
    }
    return out;
}

std::vector<Diagnostic> validate_document(const Json& root,
                                          bool host_allow_no_policy) {
    std::vector<Diagnostic> out;
    if (!schema_document(root, out)) return out;
    semantics_document(root, host_allow_no_policy, out);
    return out;
}

std::vector<Diagnostic> validate_text(const std::string& text,
                                      bool host_allow_no_policy) {
    ParsedDocument parsed = parse_text(text);
    if (!parsed.diagnostics.empty()) return std::move(parsed.diagnostics);
    return validate_document(parsed.root, host_allow_no_policy);
}

}  // namespace praxo::portable
