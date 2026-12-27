#include "contract04_internal.hpp"
#include <algorithm>
#include <cmath>
#include <regex>
#include <set>

namespace praxo::contract04::detail {

bool utf8_valid(const std::string& text) {
    std::size_t i = 0;
    while (i < text.size()) {
        unsigned char c = text[i++];
        if (c < 128) continue;
        int n = c >= 0xC2 && c <= 0xDF ? 1
              : c >= 0xE0 && c <= 0xEF ? 2
              : c >= 0xF0 && c <= 0xF4 ? 3 : -1;
        if (n < 0) return false;
        unsigned cp = c & ((1 << (6 - n)) - 1);
        for (int j = 0; j < n; ++j) {
            if (i == text.size() || (static_cast<unsigned char>(text[i]) & 192) != 128)
                return false;
            cp = (cp << 6) | (static_cast<unsigned char>(text[i++]) & 63);
        }
        if ((n == 1 && cp < 128) || (n == 2 && cp < 2048)
            || (n == 3 && cp < 65536) || cp > 0x10FFFF
            || (cp >= 0xD800 && cp <= 0xDFFF)) return false;
    }
    return true;
}

bool only_keys(const Json& o, std::initializer_list<const char*> keys) {
    if (!o.is_object()) return false;
    for (const auto& entry : o.as_object()) {
        bool allowed = false;
        for (const char* candidate : keys) {
            if (entry.first == candidate) {
                allowed = true;
                break;
            }
        }
        if (!allowed) return false;
    }
    return true;
}
std::string text_at(const Json& o, const std::string& k) {
    return o.at(k).is_string() ? o.at(k).as_string() : "";
}
bool text_field(const Json& o, const char* k) { return o.at(k).is_string(); }
bool nonempty_field(const Json& o, const char* k) { return !text_at(o, k).empty(); }
bool int_range(const Json& v, long long lo, long long hi, long long& out) {
    if (!v.is_number()) return false;
    double n = v.as_number();
    if (!std::isfinite(n) || std::trunc(n) != n || n < lo || n > hi) return false;
    out = static_cast<long long>(n);
    return true;
}
std::optional<long long> int_at(const Json& o, const std::string& k) {
    long long n;
    if (!int_range(o.at(k), 0, 2147483647, n)) return std::nullopt;
    return n;
}
bool match(const std::string& s, const char* re) { return std::regex_match(s, std::regex(re)); }
bool semver_text(const std::string& s) { return match(s, "[0-9]+\\.[0-9]+\\.[0-9]+"); }
bool env_name(const std::string& s) { return match(s, "[A-Za-z_][A-Za-z0-9_]*"); }
bool requirement_id(const std::string& s) { return match(s, "[a-z0-9][a-z0-9.-]*"); }
bool config_id_pattern(const std::string& s, bool extension) {
    return match(s, extension
        ? "[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.v[0-9]+"
        : "[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+");
}
bool uri_ok(const std::string& s) {
    return match(s, "https?://[^ /\\t\\r\\n]+[^ \\t\\r\\n]*");
}
bool binding_safe(const std::string& s) {
    return !s.empty() && s.find("://") == std::string::npos
        && s[0] != '/' && s[0] != '\\' && s[0] != '.'
        && s.find('\\') == std::string::npos;
}
bool contains_string(const std::vector<std::string>& v, const std::string& s) {
    return std::find(v.begin(), v.end(), s) != v.end();
}
std::vector<std::string> string_list(const Json& v) {
    std::vector<std::string> out;
    if (v.is_array()) for (const auto& x : v.as_array())
        if (x.is_string()) out.push_back(x.as_string());
    return out;
}

void semantics_check(const Json& root, bool opt, std::vector<ConfigDiagnostic>& out) {
    auto add = [&](const char* code, const char* path) {
        out.push_back({"semantics", code, path});
    };
    const auto& a = root.at("agent");
    const auto& g = a.at("governance");
    if (!g.contains("policy")) add("CONFIG_POLICY_REQUIRED", "agent.governance.policy");
    else if (text_at(g.at("policy"), "mode") == "none" && !opt)
        add("CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy");
    std::set<std::string> names;
    if (a.contains("tools")) for (const auto& t : a.at("tools").as_array()) {
        if (!names.insert(text_at(t, "name")).second) add("CONFIG_DUPLICATE_TOOL", "agent.tools");
        if (!binding_safe(text_at(t, "binding"))) add("CONFIG_BINDING_INVALID", "agent.tools");
    }
    const auto& s = g.at("toolScope");
    if (text_at(s, "mode") == "named")
        for (const auto& n : s.at("names").as_array())
            if (!names.count(n.as_string())) add("CONFIG_SCOPE_UNKNOWN_TOOL", "agent.governance.toolScope");
    if (g.at("policy").contains("binding")
        && !binding_safe(text_at(g.at("policy"), "binding")))
        add("CONFIG_BINDING_INVALID", "agent.governance.policy");
    for (const char* key : {"extensions", "mcpServers"}) if (root.contains(key)) {
        std::set<std::string> ids;
        for (const auto& x : root.at(key).as_array()) {
            if (!ids.insert(text_at(x, "id")).second)
                add(std::string(key) == "extensions" ? "CONFIG_DUPLICATE_EXTENSION"
                    : "CONFIG_DUPLICATE_MCP_SERVER", key);
            if (x.contains("binding") && !binding_safe(text_at(x, "binding")))
                add("CONFIG_BINDING_INVALID", key);
        }
    }
}
void sort_validation(std::vector<ConfigDiagnostic>& out) {
    std::stable_sort(out.begin(), out.end(), [](const auto& a, const auto& b) {
        return std::tie(a.stage, a.code, a.path) < std::tie(b.stage, b.code, b.path);
    });
}

}
