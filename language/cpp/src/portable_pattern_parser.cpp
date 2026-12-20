#include "portable_pattern_state.hpp"

#include <algorithm>
#include <optional>
#include <stdexcept>

namespace praxo::portable_pattern {

struct Translation {
    std::size_t next = 0;
    CharSet charset;
    CharMatcher matcher;
    std::optional<uint32_t> single_cp;
    bool boundary = false;
    bool negate_boundary = false;
};

struct Quantifier {
    std::size_t next = 0;
    std::size_t minimum = 0;
    bool has_max = false;
    std::size_t maximum = 0;
};

struct PendingAtom {
    std::unique_ptr<Node> node;
    AtomInfo info;
};

struct Frame {
    GroupState state;
    std::vector<std::unique_ptr<Node>> branches;
    std::vector<std::unique_ptr<Node>> current;
};

class Parser {
public:
    explicit Parser(const std::string& pattern)
        : chars_(decode_utf8(pattern)) {
        stack_.emplace_back();
    }

    std::unique_ptr<Program> parse() {
        while (index_ < chars_.size()) {
            uint32_t cp = chars_[index_];
            if (cp == '\\') {
                flush_atom();
                Translation escaped = translate_escape(index_, false);
                index_ = escaped.next;
                if (escaped.boundary) {
                    auto node = make(NodeKind::Boundary);
                    node->negate_boundary = escaped.negate_boundary;
                    AtomInfo info(escaped.charset);
                    info.nullable = true;
                    last_atom_ = PendingAtom{std::move(node), info};
                } else {
                    auto node = make(NodeKind::Char);
                    node->matcher = escaped.matcher;
                    node->matcher.normalize();
                    last_atom_ = PendingAtom{std::move(node),
                                             AtomInfo(escaped.charset)};
                }
            } else if (cp == '[') {
                flush_atom();
                Translation translated = translate_class(index_);
                index_ = translated.next;
                auto node = make(NodeKind::Char);
                node->matcher = translated.matcher;
                node->matcher.normalize();
                last_atom_ = PendingAtom{std::move(node),
                                         AtomInfo(translated.charset)};
            } else if (cp == '(') {
                flush_atom();
                if (stack_.size() >= static_cast<std::size_t>(kMaxDepth)) {
                    fail("group nesting exceeds 32");
                }
                if (starts_with(index_, "(?:")) {
                    index_ += 3;
                } else if (index_ + 1 < chars_.size() &&
                           chars_[index_ + 1] == '?') {
                    fail("unsupported regex syntax: '(?' construct");
                } else {
                    index_ += 1;
                }
                stack_.emplace_back();
            } else if (cp == ')') {
                if (stack_.size() == 1) fail("unbalanced ')'");
                flush_atom();
                Frame finished = std::move(stack_.back());
                stack_.pop_back();
                auto node = build_group(finished);
                AtomInfo info = finished.state.finish();
                index_ += 1;
                last_atom_ = PendingAtom{std::move(node), std::move(info)};
            } else if (cp == '|') {
                flush_atom();
                Frame& frame = stack_.back();
                frame.state.end_branch();
                frame.state.has_alternation = true;
                if (frame.state.nullable) frame.state.ambiguous = true;
                frame.state.branch_first = CharSet::empty();
                frame.state.nullable = true;
                frame.state.active = CharSet::empty();
                frame.state.overlap_count = 0;
                frame.branches.push_back(make_sequence(frame.current));
                ++index_;
            } else if (cp == '*' || cp == '+' || cp == '?') {
                if (!last_atom_) fail("quantifier has no target");
                uint32_t quant = cp;
                ++index_;
                consume_lazy(index_);
                PendingAtom pending = std::move(*last_atom_);
                last_atom_.reset();
                auto node = make(NodeKind::Repeat);
                if (quant == '*') {
                    node->min_repeat = 0;
                    node->unbounded = true;
                } else if (quant == '+') {
                    node->min_repeat = 1;
                    node->unbounded = true;
                } else {
                    node->min_repeat = 0;
                    node->unbounded = false;
                    node->max_repeat = 1;
                }
                node->children.push_back(std::move(pending.node));
                if (quant == '?') {
                    AtomInfo info = pending.info;
                    info.nullable = true;
                    stack_.back().state.add_unquantified(info);
                } else {
                    stack_.back().state.add_variable(pending.info);
                }
                stack_.back().current.push_back(std::move(node));
            } else if (cp == '{') {
                if (!last_atom_) fail("quantifier has no target");
                Quantifier quantifier = parse_quantifier(index_);
                index_ = quantifier.next;
                consume_lazy(index_);
                PendingAtom pending = std::move(*last_atom_);
                last_atom_.reset();
                auto node = make(NodeKind::Repeat);
                node->min_repeat = quantifier.minimum;
                node->unbounded = !quantifier.has_max;
                node->max_repeat = quantifier.has_max ? quantifier.maximum : 0;
                node->children.push_back(std::move(pending.node));
                if (quantifier.has_max && quantifier.maximum <= 1) {
                    if (quantifier.minimum == 0) {
                        AtomInfo info = pending.info;
                        info.nullable = true;
                        stack_.back().state.add_unquantified(info);
                    } else {
                        stack_.back().state.add_unquantified(pending.info);
                    }
                } else {
                    stack_.back().state.add_variable(pending.info);
                }
                stack_.back().current.push_back(std::move(node));
            } else if (cp == '^') {
                flush_atom();
                stack_.back().current.push_back(make(NodeKind::StartAnchor));
                ++index_;
            } else if (cp == '$') {
                flush_atom();
                stack_.back().current.push_back(make(NodeKind::EndAnchor));
                ++index_;
            } else if (cp == '.') {
                flush_atom();
                auto node = make(NodeKind::Char);
                node->matcher.dot = true;
                last_atom_ = PendingAtom{std::move(node),
                                         AtomInfo(CharSet::dot())};
                ++index_;
            } else if (cp == ']') {
                fail("unmatched ']'");
            } else {
                flush_atom();
                auto node = make(NodeKind::Char);
                node->matcher.add_range(cp, cp);
                last_atom_ = PendingAtom{std::move(node),
                                         AtomInfo(CharSet::single(cp))};
                ++index_;
            }
        }
        flush_atom();
        if (stack_.size() != 1) fail("unbalanced '('");
        Frame root = std::move(stack_.back());
        stack_.pop_back();
        auto program = std::make_unique<Program>();
        program->root = build_group(root);
        return program;
    }

private:
    std::unique_ptr<Node> make(NodeKind kind) {
        return std::make_unique<Node>(kind, next_id_++);
    }

    bool starts_with(std::size_t index, const char* prefix) const {
        for (std::size_t offset = 0; prefix[offset] != '\0'; ++offset) {
            if (index + offset >= chars_.size() ||
                chars_[index + offset] !=
                    static_cast<unsigned char>(prefix[offset])) {
                return false;
            }
        }
        return true;
    }

    std::unique_ptr<Node> make_sequence(
        std::vector<std::unique_ptr<Node>>& items) {
        if (items.empty()) return make(NodeKind::Empty);
        if (items.size() == 1) {
            auto node = std::move(items.front());
            items.clear();
            return node;
        }
        auto node = make(NodeKind::Concat);
        node->children = std::move(items);
        items.clear();
        return node;
    }

    std::unique_ptr<Node> build_group(Frame& frame) {
        frame.branches.push_back(make_sequence(frame.current));
        if (frame.branches.size() == 1) {
            return std::move(frame.branches.front());
        }
        auto node = make(NodeKind::Alternation);
        node->children = std::move(frame.branches);
        return node;
    }

    void flush_atom() {
        if (!last_atom_) return;
        PendingAtom pending = std::move(*last_atom_);
        last_atom_.reset();
        stack_.back().state.add_unquantified(pending.info);
        stack_.back().current.push_back(std::move(pending.node));
    }

    void consume_lazy(std::size_t& index) {
        if (index < chars_.size() && chars_[index] == '?') {
            ++index;
        } else if (index < chars_.size() && chars_[index] == '+') {
            fail("possessive quantifiers are unsupported");
        }
    }

    std::size_t parse_repeat(std::size_t start, std::size_t end) const {
        std::size_t value = 0;
        for (std::size_t cursor = start; cursor < end; ++cursor) {
            uint32_t digit = chars_[cursor] - '0';
            if (value > kMaxRepeat) return static_cast<std::size_t>(kMaxRepeat + 1);
            value = value * 10 + digit;
            if (value > static_cast<std::size_t>(kMaxRepeat + 1)) {
                return static_cast<std::size_t>(kMaxRepeat + 1);
            }
        }
        return value;
    }

    Quantifier parse_quantifier(std::size_t index) const {
        std::size_t cursor = index + 1;
        std::size_t start_min = cursor;
        while (cursor < chars_.size() && is_ascii_digit(chars_[cursor])) {
            ++cursor;
        }
        if (cursor == start_min) fail("invalid '{' quantifier");
        std::size_t minimum = parse_repeat(start_min, cursor);
        bool has_max = true;
        std::size_t maximum = minimum;
        if (cursor < chars_.size() && chars_[cursor] == ',') {
            ++cursor;
            std::size_t start_max = cursor;
            while (cursor < chars_.size() && is_ascii_digit(chars_[cursor])) {
                ++cursor;
            }
            if (cursor > start_max) {
                maximum = parse_repeat(start_max, cursor);
            } else {
                has_max = false;
                maximum = 0;
            }
        }
        if (cursor >= chars_.size() || chars_[cursor] != '}') {
            fail("unterminated '{' quantifier");
        }
        if (minimum > kMaxRepeat ||
            (has_max && maximum > kMaxRepeat)) {
            fail("repeat count exceeds 1000");
        }
        if (has_max && maximum < minimum) fail("invalid repeat range");
        return Quantifier{cursor + 1, minimum, has_max, maximum};
    }

    Translation translate_escape(std::size_t index, bool in_class) const {
        if (index + 1 >= chars_.size()) fail("trailing backslash");
        uint32_t next = chars_[index + 1];
        auto single = [&](uint32_t value) {
            Translation out;
            out.next = index + 2;
            out.charset = CharSet::single(value);
            out.matcher.add_range(value, value);
            out.single_cp = value;
            return out;
        };
        switch (next) {
            case 'd': {
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate("0123456789", false);
                out.matcher.add_range('0', '9');
                return out;
            }
            case 'D': {
                if (in_class) fail("unsupported negated shorthand inside class");
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate("0123456789", true);
                out.matcher.add_range('0', '9');
                out.matcher.negated = true;
                return out;
            }
            case 'w': {
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate(
                    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_",
                    false);
                out.matcher.add_range('0', '9');
                out.matcher.add_range('A', 'Z');
                out.matcher.add_range('_', '_');
                out.matcher.add_range('a', 'z');
                return out;
            }
            case 'W': {
                if (in_class) fail("unsupported negated shorthand inside class");
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate(
                    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_",
                    true);
                out.matcher.add_range('0', '9');
                out.matcher.add_range('A', 'Z');
                out.matcher.add_range('_', '_');
                out.matcher.add_range('a', 'z');
                out.matcher.negated = true;
                return out;
            }
            case 's': {
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate(" \t\n\f\r", false);
                out.matcher.add_range(' ', ' ');
                out.matcher.add_range('\t', '\t');
                out.matcher.add_range('\n', '\n');
                out.matcher.add_range('\f', '\f');
                out.matcher.add_range('\r', '\r');
                return out;
            }
            case 'S': {
                if (in_class) fail("unsupported negated shorthand inside class");
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::predicate(" \t\n\f\r", true);
                out.matcher.add_range(' ', ' ');
                out.matcher.add_range('\t', '\t');
                out.matcher.add_range('\n', '\n');
                out.matcher.add_range('\f', '\f');
                out.matcher.add_range('\r', '\r');
                out.matcher.negated = true;
                return out;
            }
            case 'b':
            case 'B': {
                if (in_class) fail("word boundary inside class unsupported");
                Translation out;
                out.next = index + 2;
                out.charset = CharSet::empty();
                out.boundary = true;
                out.negate_boundary = next == 'B';
                return out;
            }
            case 'n': return single('\n');
            case 'r': return single('\r');
            case 't': return single('\t');
            case 'f': return single('\f');
            case 'x': {
                if (index + 4 > chars_.size()) fail("invalid hex escape");
                auto hex_value = [](uint32_t cp) -> int {
                    if (cp >= '0' && cp <= '9') return static_cast<int>(cp - '0');
                    if (cp >= 'a' && cp <= 'f') return static_cast<int>(cp - 'a' + 10);
                    if (cp >= 'A' && cp <= 'F') return static_cast<int>(cp - 'A' + 10);
                    return -1;
                };
                int high = hex_value(chars_[index + 2]);
                int low = hex_value(chars_[index + 3]);
                if (high < 0 || low < 0) fail("invalid hex escape");
                uint32_t value = static_cast<uint32_t>((high << 4) | low);
                Translation out;
                out.next = index + 4;
                out.charset = CharSet::single(value);
                out.matcher.add_range(value, value);
                out.single_cp = value;
                return out;
            }
            default:
                if (is_escape_alnum(next) || next == '_') {
                    fail("unsupported regex escape");
                }
                return single(next);
        }
    }

    Translation translate_class(std::size_t start) const {
        std::size_t index = start + 1;
        bool negated = index < chars_.size() && chars_[index] == '^';
        if (negated) ++index;
        bool content = false;
        bool has_previous = false;
        std::optional<uint32_t> previous_single;
        CharSet accumulated;
        CharMatcher matcher;
        while (index < chars_.size()) {
            uint32_t cp = chars_[index];
            if (cp == ']') {
                if (!content) fail("empty character class or unescaped ']'");
                if (negated) {
                    accumulated.negate();
                    matcher.negated = true;
                }
                Translation out;
                out.next = index + 1;
                out.charset = accumulated;
                out.matcher = std::move(matcher);
                return out;
            }
            if (cp == '-' && has_previous && index + 1 < chars_.size() &&
                chars_[index + 1] != ']') {
                uint32_t high = 0;
                if (chars_[index + 1] == '\\') {
                    Translation escaped = translate_escape(index + 1, true);
                    if (!escaped.single_cp) {
                        fail("unsupported character class range");
                    }
                    high = *escaped.single_cp;
                    index = escaped.next;
                } else {
                    high = chars_[index + 1];
                    index += 2;
                }
                if (!previous_single) {
                    fail("unsupported character class range");
                }
                uint32_t low = *previous_single;
                if (high < low) fail("invalid character class range");
                accumulated.add_range(low, high);
                matcher.add_range(low, high);
                has_previous = false;
                previous_single.reset();
                content = true;
                continue;
            }
            CharSet atom_set;
            CharMatcher atom_matcher;
            std::optional<uint32_t> atom_single;
            if (cp == '\\') {
                Translation escaped = translate_escape(index, true);
                atom_set = escaped.charset;
                atom_matcher = escaped.matcher;
                atom_single = escaped.single_cp;
                index = escaped.next;
            } else if (cp == '[') {
                atom_set = CharSet::single('[');
                atom_matcher.add_range('[', '[');
                atom_single = '[';
                ++index;
            } else {
                atom_set = CharSet::single(cp);
                atom_matcher.add_range(cp, cp);
                atom_single = cp;
                ++index;
            }
            accumulated.union_with(atom_set);
            matcher.union_with(atom_matcher);
            has_previous = true;
            previous_single = atom_single;
            content = true;
        }
        fail("unterminated character class");
    }

    std::vector<uint32_t> chars_;
    std::size_t index_ = 0;
    int next_id_ = 0;
    std::vector<Frame> stack_;
    std::optional<PendingAtom> last_atom_;
};

std::unique_ptr<Program> compile_portable_pattern(const std::string& pattern) {
    return Parser(pattern).parse();
}

}  // namespace praxo::portable_pattern
