#include "contract04_internal.hpp"

#include <cmath>
#include <cstdlib>
#include <set>

namespace praxo::contract04::detail {
namespace {

struct ParseFailure {
    std::string code;
};

class StrictParser {
public:
    explicit StrictParser(const std::string& text) : text_(text) {}

    Json run() {
        skip_ws();
        if (pos_ >= text_.size()) fail("CONFIG_JSON_INVALID");
        Json value = parse_value(0);
        skip_ws();
        if (pos_ != text_.size()) fail("CONFIG_JSON_TRAILING");
        return value;
    }

private:
    [[noreturn]] void fail(const char* code) {
        throw ParseFailure{code};
    }

    void skip_ws() {
        while (pos_ < text_.size()) {
            char ch = text_[pos_];
            if (ch != ' ' && ch != '\t' && ch != '\n' && ch != '\r') break;
            ++pos_;
        }
    }

    char peek() {
        if (pos_ >= text_.size()) fail("CONFIG_JSON_INVALID");
        return text_[pos_];
    }

    void expect(char ch) {
        if (peek() != ch) fail("CONFIG_JSON_INVALID");
        ++pos_;
    }

    Json parse_value(int depth) {
        if (depth >= kMaxConfigDepth) fail("CONFIG_JSON_INVALID");
        skip_ws();
        char ch = peek();
        if (ch == '{') return parse_object(depth + 1);
        if (ch == '[') return parse_array(depth + 1);
        if (ch == '"') return Json(parse_string());
        if (ch == 't') return parse_literal("true", Json(true));
        if (ch == 'f') return parse_literal("false", Json(false));
        if (ch == 'n') return parse_literal("null", Json(nullptr));
        return parse_number();
    }

    Json parse_literal(const char* literal, Json value) {
        std::string lit(literal);
        if (text_.compare(pos_, lit.size(), lit) != 0) {
            fail("CONFIG_JSON_INVALID");
        }
        pos_ += lit.size();
        return value;
    }

    Json parse_array(int depth) {
        expect('[');
        Json out = Json::array();
        skip_ws();
        if (peek() == ']') {
            ++pos_;
            return out;
        }
        for (;;) {
            out.push_back(parse_value(depth));
            skip_ws();
            char ch = peek();
            ++pos_;
            if (ch == ']') break;
            if (ch != ',') fail("CONFIG_JSON_INVALID");
        }
        return out;
    }

    Json parse_object(int depth) {
        expect('{');
        Json out = Json::object();
        std::set<std::string> keys;
        skip_ws();
        if (peek() == '}') {
            ++pos_;
            return out;
        }
        std::size_t count = 0;
        for (;;) {
            skip_ws();
            if (peek() != '"') fail("CONFIG_JSON_INVALID");
            std::string key = parse_string();
            if (!keys.insert(key).second) {
                fail("CONFIG_JSON_DUPLICATE_KEY");
            }
            skip_ws();
            expect(':');
            Json value = parse_value(depth);
            if (++count > kMaxObjectMembers) fail("CONFIG_JSON_INVALID");
            out[key] = std::move(value);
            skip_ws();
            char ch = peek();
            ++pos_;
            if (ch == '}') break;
            if (ch != ',') fail("CONFIG_JSON_INVALID");
        }
        return out;
    }

    static int hex_digit(char ch) {
        if (ch >= '0' && ch <= '9') return ch - '0';
        if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
        if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
        return -1;
    }

    uint32_t parse_hex4() {
        if (pos_ + 4 > text_.size()) fail("CONFIG_JSON_INVALID");
        uint32_t value = 0;
        for (int i = 0; i < 4; ++i) {
            int digit = hex_digit(text_[pos_++]);
            if (digit < 0) fail("CONFIG_JSON_INVALID");
            value = (value << 4) | static_cast<uint32_t>(digit);
        }
        return value;
    }

    static void append_utf8(std::string& out, uint32_t cp) {
        if (cp <= 0x7F) {
            out.push_back(static_cast<char>(cp));
        } else if (cp <= 0x7FF) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp <= 0xFFFF) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }

    std::string parse_string() {
        expect('"');
        std::string out;
        while (true) {
            if (pos_ >= text_.size()) fail("CONFIG_JSON_INVALID");
            unsigned char ch = static_cast<unsigned char>(text_[pos_++]);
            if (ch == '"') break;
            if (ch < 0x20) fail("CONFIG_JSON_INVALID");
            if (ch != '\\') {
                out.push_back(static_cast<char>(ch));
                continue;
            }
            if (pos_ >= text_.size()) fail("CONFIG_JSON_INVALID");
            char esc = text_[pos_++];
            switch (esc) {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'b': out.push_back('\b'); break;
                case 'f': out.push_back('\f'); break;
                case 'n': out.push_back('\n'); break;
                case 'r': out.push_back('\r'); break;
                case 't': out.push_back('\t'); break;
                case 'u': {
                    uint32_t cp = parse_hex4();
                    if (cp >= 0xD800 && cp <= 0xDBFF) {
                        if (pos_ + 6 > text_.size() || text_[pos_] != '\\'
                            || text_[pos_ + 1] != 'u') {
                            fail("CONFIG_JSON_INVALID");
                        }
                        pos_ += 2;
                        uint32_t low = parse_hex4();
                        if (low < 0xDC00 || low > 0xDFFF) {
                            fail("CONFIG_JSON_INVALID");
                        }
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                    } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
                        fail("CONFIG_JSON_INVALID");
                    }
                    if (cp == 0 || cp > 0x10FFFF) fail("CONFIG_JSON_INVALID");
                    append_utf8(out, cp);
                    break;
                }
                default: fail("CONFIG_JSON_INVALID");
            }
        }
        return out;
    }

    Json parse_number() {
        std::size_t start = pos_;
        if (pos_ < text_.size() && text_[pos_] == '-') ++pos_;
        if (pos_ >= text_.size()) fail("CONFIG_JSON_INVALID");
        if (text_[pos_] == '0') {
            ++pos_;
        } else if (text_[pos_] >= '1' && text_[pos_] <= '9') {
            while (pos_ < text_.size() && text_[pos_] >= '0'
                   && text_[pos_] <= '9') ++pos_;
        } else {
            fail("CONFIG_JSON_INVALID");
        }
        if (pos_ < text_.size() && text_[pos_] == '.') {
            ++pos_;
            if (pos_ >= text_.size() || text_[pos_] < '0' || text_[pos_] > '9') {
                fail("CONFIG_JSON_INVALID");
            }
            while (pos_ < text_.size() && text_[pos_] >= '0'
                   && text_[pos_] <= '9') ++pos_;
        }
        if (pos_ < text_.size() && (text_[pos_] == 'e' || text_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < text_.size()
                && (text_[pos_] == '+' || text_[pos_] == '-')) ++pos_;
            if (pos_ >= text_.size() || text_[pos_] < '0' || text_[pos_] > '9') {
                fail("CONFIG_JSON_INVALID");
            }
            while (pos_ < text_.size() && text_[pos_] >= '0'
                   && text_[pos_] <= '9') ++pos_;
        }
        std::string token = text_.substr(start, pos_ - start);
        char* end = nullptr;
        double number = std::strtod(token.c_str(), &end);
        if (end != token.c_str() + token.size() || !std::isfinite(number)) {
            fail("CONFIG_JSON_INVALID");
        }
        return Json(number);
    }

    const std::string& text_;
    std::size_t pos_ = 0;
};

}

StrictParseResult parse_strict_json(const std::string& text) {
    StrictParseResult out;
    if (text.size() > kMaxConfigInputBytes) {
        out.code = "CONFIG_JSON_TOO_LARGE";
        return out;
    }
    if (text.find('\0') != std::string::npos) {
        out.code = "CONFIG_JSON_INVALID";
        return out;
    }
    if (!utf8_valid(text)) {
        out.code = "CONFIG_JSON_INVALID_UTF8";
        return out;
    }
    try {
        Json root = StrictParser(text).run();
        if (!root.is_object()) {
            out.code = "CONFIG_JSON_NOT_OBJECT";
            return out;
        }
        out.root = std::move(root);
        out.ok = true;
        return out;
    } catch (const ParseFailure& failure) {
        out.code = failure.code;
        return out;
    } catch (...) {
        out.code = "CONFIG_JSON_INVALID";
        return out;
    }
}

}
