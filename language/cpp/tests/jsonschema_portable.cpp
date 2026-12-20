#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

#include "praxo/jsonschema.hpp"

using namespace praxo;

namespace {

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

Json pattern_schema(const std::string& pattern) {
    Json schema = Json::object();
    schema["type"] = "string";
    schema["pattern"] = pattern;
    return schema;
}

std::vector<ValidationError> pattern_errors(const std::string& pattern,
                                            const std::string& value) {
    return validate(pattern_schema(pattern), Json(value));
}

bool matches(const std::string& pattern, const std::string& value) {
    return pattern_errors(pattern, value).empty();
}

void expect_valid_pattern(const std::string& pattern,
                          const std::string& value) {
    check(matches(pattern, value),
          "expected match: pattern=" + pattern + " value=" + value);
}

void expect_rejected_match(const std::string& pattern,
                           const std::string& value) {
    auto errors = pattern_errors(pattern, value);
    check(errors.size() == 1,
          "expected pattern mismatch: pattern=" + pattern + " value=" + value);
    check(errors[0].message.find("not matched") != std::string::npos,
          "expected not matched error: " + errors[0].message);
}

void expect_invalid_pattern(const std::string& pattern) {
    auto errors = pattern_errors(pattern, "aaaa");
    check(errors.size() == 1 && errors[0].path == "$" &&
              errors[0].message.rfind("invalid pattern", 0) == 0,
          "expected invalid pattern: " + pattern);
}

void test_schema_edges() {
    Json max_zero = Json::parse(R"({"type":"number","maximum":0})");
    check(validate(max_zero, Json(5)).empty(), "maximum zero unset");
    Json bare_enum = Json::parse(R"({"enum":["a"]})");
    check(validate(bare_enum, Json("a")).empty(), "bare enum match");
    auto bare_errors = validate(bare_enum, Json("b"));
    check(bare_errors.size() == 1 && bare_errors[0].path == "$",
          "bare enum reject");
    Json numeric_enum = Json::parse(R"({"enum":[1]})");
    check(validate(numeric_enum, Json(1.0)).empty(),
          "numeric enum equality");
    check(validate(numeric_enum, Json(true)).size() == 1,
          "numeric enum boolean distinct");
    Json unicode_length = Json::parse(
        R"({"type":"string","minLength":2,"maxLength":2})");
    check(validate(unicode_length, Json("你好")).empty(),
          "unicode length two");
    check(validate(unicode_length, Json("\xF0\x9F\x98\x80")).size() == 1,
          "unicode length emoji one code point");
    for (const char* raw : {
             "[]",
             R"({"type":42})",
             R"({"required":true})",
             R"({"properties":[]})",
             R"({"items":false})",
             R"({"minimum":"x"})",
             R"({"maxLength":"x"})",
             R"({"minLength":1.5})",
             R"({"enum":{}})",
             R"({"pattern":42})",
             R"({"properties":{"absent":{"type":42}}})",
         }) {
        bool rejected = false;
        try {
            (void)validate(Json::parse(raw), Json());
        } catch (const std::invalid_argument&) {
            rejected = true;
        }
        check(rejected, std::string("malformed schema accepted: ") + raw);
    }
}

void test_pattern_semantics() {
    expect_valid_pattern("^a+$", "aaa");
    expect_rejected_match("^a+$", "b");
    expect_rejected_match("^a+$", "aaa\n");
    expect_valid_pattern("^a$", "a");
    expect_rejected_match("^a$", "a\n");
    expect_valid_pattern("a$", "ba");
    expect_rejected_match("a$", "a\n");
    expect_valid_pattern("^a", "ab");
    expect_rejected_match("^a", "ba");

    expect_valid_pattern("^.$", "\xF0\x9F\x98\x80");
    expect_rejected_match("^.$", "\n");
    expect_valid_pattern("^..$", "\xC3\xA9\xE4\xBD\xA0");

    expect_valid_pattern("^\\d+$", "123");
    expect_rejected_match("^\\d+$", "\xD9\xA3");
    expect_valid_pattern("^\\w+$", "abc_1");
    expect_rejected_match("^\\w+$", "caf\xC3\xA9");
    expect_valid_pattern("^\\W+$", "\xC3\xA9\xE4\xBD\xA0");
    expect_rejected_match("^\\W+$", "a");
    expect_valid_pattern("^\\s+$", " \t\n\f\r");
    expect_rejected_match("^\\s+$", "\xC2\xA0");
    expect_valid_pattern("^\\bfoo\\b$", "foo");
    expect_rejected_match("^\\bfoo\\b$", "\xC3\xA9" "foo");

    expect_valid_pattern("^\xC3\xA9$", "\xC3\xA9");
    expect_rejected_match("^\xC3\xA9$", "e");
    expect_valid_pattern("^[\xC3\xA9]$", "\xC3\xA9");
    expect_valid_pattern("^[\xCE\xB1-\xCF\x89]$", "\xCE\xB2");
    expect_valid_pattern("^[^a]$", "\xC3\xA9");
    expect_rejected_match("^[^a]$", "a");
    expect_valid_pattern("^\\x41$", "A");
    expect_valid_pattern("^a\\.b$", "a.b");
    expect_rejected_match("^a\\.b$", "axb");

    expect_valid_pattern("^a+?$", "aaa");
    expect_valid_pattern("^a{2,3}?$", "aa");
    expect_rejected_match("^a{2,3}?$", "aaaa");
    expect_valid_pattern("^a{2,}$", "aaaa");
    expect_valid_pattern("^a{1,1000}$", std::string(1000, 'a'));
    expect_valid_pattern("^a+a+a+b$", "aaab");

    const std::vector<std::pair<std::string, std::string>> real_world = {
        {"^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$",
         "com.example.echo.v1"},
        {"^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3"},
        {"^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"},
        {"^https?://", "https://example.com"},
        {"^(foo|bar)+$", "foobar"},
        {"^(ab+c)+$", "abbcabc"},
        {"^[a-z]+([0-9]+)?$", "abc123"},
        {"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$",
         "a.b+tag@example.com"},
        {"^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18"},
    };
    for (const auto& [pattern, value] : real_world) {
        expect_valid_pattern(pattern, value);
    }
}

void test_pattern_rejections() {
    const std::vector<std::string> pathological = {
        "(a+)+$",
        "(a*)*",
        "(a|a)+$",
        "(a|aa)+$",
        "(a?)+",
        "(\\w+|\\d+)+$",
        "a+a+a+a+b",
        "(a{2,3})+",
        std::string(40, '(') + "a" + std::string(40, ')'),
    };
    for (const auto& pattern : pathological) {
        expect_invalid_pattern(pattern);
    }
    const std::vector<std::string> unsupported = {
        "a(?=b)",
        "(?!a)",
        "(?<=a)b",
        "(?<!a)b",
        "(a)\\1",
        "(?i)a",
        "(?P<name>a)",
        "[[:alpha:]]",
        "a++",
        "a*+",
        "\\q",
        "\\p{L}",
        "\\P{L}",
        "\\A",
        "a\\z",
        "\\v",
        "\\a",
        "\\x{41}",
        "a{1001}",
        "a**",
        "(?:a",
        "a)",
        "[abc",
        "[]",
        "[^]",
        "(a|",
        "\\",
        "[\\D]",
        "[\\b]",
        "a{3,2}",
        "a{,2}",
    };
    for (const auto& pattern : unsupported) {
        expect_invalid_pattern(pattern);
    }
}

}  // namespace

int main() {
    try {
        test_schema_edges();
        test_pattern_semantics();
        test_pattern_rejections();
    } catch (const std::exception& error) {
        std::cerr << "json schema portable test failed: " << error.what()
                  << "\n";
        return 1;
    }
    return 0;
}
