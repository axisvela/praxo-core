#include "otel_lifecycle_internal.hpp"

#include <cctype>
#include <regex>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace praxo::detail {

bool otel_valid_context_ids(const std::string& trace_id,
                            const std::string& span_id) {
    auto is_lower_hex = [](const std::string& value, std::size_t length) {
        if (value.size() != length) return false;
        for (char c : value) {
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
                return false;
            }
        }
        return true;
    };
    auto is_zero = [](const std::string& value) {
        for (char c : value) {
            if (c != '0') return false;
        }
        return true;
    };
    return is_lower_hex(trace_id, 32) && is_lower_hex(span_id, 16) &&
           !is_zero(trace_id) && !is_zero(span_id);
}

namespace {

bool is_lower_hex(const std::string& value, std::size_t length) {
    if (value.size() != length) return false;
    for (char c : value) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
            return false;
        }
    }
    return true;
}

bool has_control(const std::string& value) {
    for (unsigned char c : value) {
        if (c < 32 || c == 127) return true;
    }
    return false;
}

}  // namespace

std::string otel_format_tracestate(const std::string& value) {
    if (value.empty()) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: tracestate must not be empty");
    }
    bool blank = true;
    for (char c : value) {
        if (!std::isspace(static_cast<unsigned char>(c))) {
            blank = false;
            break;
        }
    }
    if (blank) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: tracestate must not be empty");
    }
    if (has_control(value)) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: tracestate contains control characters");
    }
    if (value.size() > 512) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: tracestate exceeds byte limit");
    }
    static const std::regex key_pattern(
        "^(?:[a-z][a-z0-9_*/:-]{0,255}|"
        "[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$");
    std::vector<std::string> parts;
    std::size_t start = 0;
    while (true) {
        const std::size_t comma = value.find(',', start);
        parts.push_back(value.substr(
            start, comma == std::string::npos ? std::string::npos
                                              : comma - start));
        if (comma == std::string::npos) break;
        start = comma + 1;
    }
    if (parts.size() > 32) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: tracestate exceeds member limit");
    }
    std::set<std::string> seen;
    std::string normalized;
    for (const std::string& raw : parts) {
        std::size_t left = 0;
        std::size_t right = raw.size();
        while (left < right &&
               std::isspace(static_cast<unsigned char>(raw[left]))) {
            ++left;
        }
        while (right > left &&
               std::isspace(static_cast<unsigned char>(raw[right - 1]))) {
            --right;
        }
        const std::string member = raw.substr(left, right - left);
        const std::size_t equals = member.find('=');
        if (equals == std::string::npos) {
            throw PraxoError(kOtelInvalidTraceparentCode,
                             "correlation: tracestate member missing '='");
        }
        const std::string key = member.substr(0, equals);
        const std::string member_value = member.substr(equals + 1);
        if (!std::regex_match(key, key_pattern)) {
            throw PraxoError(kOtelInvalidTraceparentCode,
                             "correlation: tracestate key invalid");
        }
        if (!seen.insert(key).second) {
            throw PraxoError(kOtelInvalidTraceparentCode,
                             "correlation: duplicate tracestate key");
        }
        if (member_value.empty() || member_value.front() == ' ' ||
            member_value.back() == ' ') {
            throw PraxoError(kOtelInvalidTraceparentCode,
                             "correlation: tracestate value invalid");
        }
        for (unsigned char c : member_value) {
            const bool allowed =
                (c >= 0x20 && c <= 0x2b) || (c >= 0x2d && c <= 0x3c) ||
                (c >= 0x3e && c <= 0x7e);
            if (!allowed) {
                throw PraxoError(kOtelInvalidTraceparentCode,
                                 "correlation: tracestate value invalid");
            }
        }
        if (!normalized.empty()) normalized += ",";
        normalized += key;
        normalized.push_back('=');
        normalized += member_value;
    }
    return normalized;
}

OtelSpanContext otel_parse_traceparent(const std::string& value) {
    if (value.size() != 55 || value.compare(0, 2, "00") != 0 ||
        value[2] != '-' || value[35] != '-' || value[52] != '-') {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: traceparent must be strict lowercase "
                         "version 00");
    }
    const std::string trace_id = value.substr(3, 32);
    const std::string span_id = value.substr(36, 16);
    const std::string flags = value.substr(53, 2);
    if (!otel_valid_context_ids(trace_id, span_id) ||
        !is_lower_hex(flags, 2)) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: traceparent must be strict lowercase "
                         "version 00");
    }
    return OtelSpanContext(trace_id, span_id, flags);
}

std::string otel_format_traceparent(const OtelSpanContext& context) {
    if (!otel_valid_context_ids(context.trace_id, context.span_id)) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: invalid span context identifiers");
    }
    const std::string flags =
        context.flags.empty() ? std::string("01") : context.flags;
    if (!is_lower_hex(flags, 2)) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: trace flags must be 2 lowercase hex "
                         "characters");
    }
    return "00-" + context.trace_id + "-" + context.span_id + "-" + flags;
}

}  // namespace praxo::detail

namespace praxo {

bool OtelSpanContext::valid() const {
    if (!detail::otel_valid_context_ids(trace_id, span_id)) return false;
    if (flags.empty()) return true;
    if (flags.size() != 2) return false;
    for (char c : flags) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
            return false;
        }
    }
    return true;
}

bool OtelSpanContext::sampled() const {
    const std::string value = flags.empty() ? std::string("00") : flags;
    if (value.empty()) return false;
    const char last = value.back();
    const int digit = (last >= '0' && last <= '9')
        ? last - '0'
        : (last >= 'a' && last <= 'f' ? last - 'a' + 10 : 0);
    return (digit & 1) == 1;
}

std::map<std::string, std::string> W3cPropagator::inject(
    const OtelSpanContext& context) const {
    std::map<std::string, std::string> headers;
    headers["traceparent"] = detail::otel_format_traceparent(context);
    if (!context.trace_state.empty()) {
        headers["tracestate"] = detail::otel_format_tracestate(
            context.trace_state);
    }
    return headers;
}

std::optional<OtelSpanContext> W3cPropagator::extract(
    const std::map<std::string, std::string>& headers) const {
    std::map<std::string, std::string> lowered;
    for (const auto& [key, value] : headers) {
        bool control = false;
        for (unsigned char c : value) {
            if (c < 32 || c == 127) {
                control = true;
                break;
            }
        }
        if (control) {
            throw PraxoError(kOtelInvalidTraceparentCode,
                             "correlation: header value contains control "
                             "characters");
        }
        std::string lower = key;
        for (char& c : lower) {
            if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
        }
        lowered[lower] = value;
    }
    const auto parent = lowered.find("traceparent");
    const auto state = lowered.find("tracestate");
    std::string normalized_state;
    if (state != lowered.end() && !state->second.empty()) {
        normalized_state = detail::otel_format_tracestate(state->second);
    }
    if (parent == lowered.end()) return std::nullopt;
    OtelSpanContext context =
        detail::otel_parse_traceparent(parent->second);
    context.trace_state = normalized_state;
    return context;
}

}  // namespace praxo
