#include "contract04_internal.hpp"
#include <cmath>
#include <set>

namespace praxo::contract04::detail {
namespace {

bool finite_tree(const Json& v) {
    if (v.is_number()) return std::isfinite(v.as_number());
    if (v.is_array()) for (const auto& x : v.as_array()) if (!finite_tree(x)) return false;
    if (v.is_object()) for (const auto& [k, x] : v.as_object()) if (!finite_tree(x)) return false;
    return true;
}
bool strings(const Json& v, bool nonempty = false) {
    if (!v.is_array() || (nonempty && v.size() == 0)) return false;
    std::set<std::string> seen;
    for (const auto& x : v.as_array())
        if (!x.is_string() || x.as_string().empty() || !seen.insert(x.as_string()).second)
            return false;
    return true;
}
bool positive(const Json& v) { long long n; return int_range(v, 1, 2147483647, n); }
bool schema(const Json& r) {
    if (!finite_tree(r) || !only_keys(r, {"apiVersion","contractVersion","agent","extensions","mcpServers"})
        || text_at(r,"apiVersion") != kConfigApiVersion
        || !semver_text(text_at(r,"contractVersion"))) return false;
    const auto& a = r.at("agent");
    if (!only_keys(a, {"model","governance","tools","limits","requirements"})) return false;
    const auto& m = a.at("model");
    if (!only_keys(m, {"adapter","model","baseUrl","credentials","timeoutMs"})
        || !nonempty_field(m,"adapter") || !nonempty_field(m,"model")) return false;
    if (m.contains("baseUrl") && !uri_ok(text_at(m,"baseUrl"))) return false;
    if (m.contains("timeoutMs") && !positive(m.at("timeoutMs"))) return false;
    if (m.contains("credentials")) {
        const auto& c = m.at("credentials");
        if (!only_keys(c, {"apiKeyEnv"}) || !env_name(text_at(c,"apiKeyEnv"))) return false;
    }
    const auto& g = a.at("governance");
    if (!only_keys(g, {"policy","toolScope"})) return false;
    if (g.contains("policy")) {
        const auto& p = g.at("policy");
        if (!only_keys(p, {"mode","binding"})) return false;
        if (text_at(p,"mode") == "required") {
            if (!nonempty_field(p,"binding")) return false;
        } else if (text_at(p,"mode") != "none" || p.contains("binding")) return false;
    }
    const auto& s = g.at("toolScope");
    if (!only_keys(s, {"mode","names"})) return false;
    if (text_at(s,"mode") == "named") {
        if (!strings(s.at("names"), true)) return false;
    } else if ((text_at(s,"mode") != "none" && text_at(s,"mode") != "all-registered")
               || s.contains("names")) return false;
    if (a.contains("tools")) {
        if (!a.at("tools").is_array()) return false;
        for (const auto& t : a.at("tools").as_array())
            if (!only_keys(t, {"name","binding"}) || !nonempty_field(t,"name")
                || !nonempty_field(t,"binding")) return false;
    }
    if (a.contains("limits")) {
        const auto& l = a.at("limits");
        if (!only_keys(l, {"maxSteps"}) || (l.contains("maxSteps") && !positive(l.at("maxSteps"))))
            return false;
    }
    if (a.contains("requirements")) {
        if (!strings(a.at("requirements"))) return false;
        for (const auto& q : a.at("requirements").as_array())
            if (!requirement_id(q.as_string())) return false;
    }
    for (const char* key : {"extensions", "mcpServers"}) if (r.contains(key)) {
        if (!r.at(key).is_array()) return false;
        bool ext = std::string(key) == "extensions";
        for (const auto& x : r.at(key).as_array()) {
            if (ext ? !only_keys(x, {"id","required","config"})
                    : !only_keys(x, {"id","required","transport","capabilities","binding"}))
                return false;
            if (!config_id_pattern(text_at(x,"id"), ext)
                || (x.contains("required") && !x.at("required").is_bool())) return false;
            if (ext) {
                if (x.contains("config") && !x.at("config").is_object()) return false;
            } else {
                if (text_at(x,"transport") != "host-bound" || !nonempty_field(x,"binding"))
                    return false;
                if (x.contains("capabilities")) {
                    if (!strings(x.at("capabilities"))) return false;
                    for (const auto& c : x.at("capabilities").as_array())
                        if (c.as_string() != "tools.list" && c.as_string() != "tools.call"
                            && c.as_string() != "tools.read") return false;
                }
            }
        }
    }
    return true;
}

}
void schema_check(const Json& root, std::vector<ConfigDiagnostic>& out) {
    if (!schema(root)) out.push_back({"schema", "CONFIG_SCHEMA_INVALID", "config"});
}

}

namespace praxo::contract04 {
std::vector<ConfigDiagnostic> parse(const std::string& text, Json* out) {
    auto p = detail::parse_strict_json(text);
    if (!p.ok) return {{"parse", p.code, "config"}};
    if (out) *out = p.root;
    return {};
}
std::vector<ConfigDiagnostic> validate_document(const Json& root, bool opt) {
    std::vector<ConfigDiagnostic> d;
    detail::schema_check(root, d);
    if (d.empty()) detail::semantics_check(root, opt, d);
    detail::sort_validation(d);
    return d;
}
std::vector<ConfigDiagnostic> validate(const std::string& text, bool opt) {
    Json r;
    auto d = parse(text, &r);
    return d.empty() ? validate_document(r, opt) : d;
}
std::string config_decision_for_code(const std::string& c) {
    if (c == "CONFIG_CONTRACT_UNSUPPORTED") return "contract-denied";
    if (c == "CONFIG_CAPABILITY_UNSUPPORTED") return "capability-denied";
    if (c == "CONFIG_BINDING_UNRESOLVED") return "binding-denied";
    return "schema-denied";
}
std::string config_decision(const std::vector<ConfigDiagnostic>& d) {
    return d.empty() ? "accepted" : config_decision_for_code(d.front().code);
}
}
