#include "portable_pattern.hpp"

#include <algorithm>
#include <map>

namespace praxo::portable_pattern {

namespace {

using Positions = std::vector<std::size_t>;

void normalize_positions(Positions& positions) {
    std::sort(positions.begin(), positions.end());
    positions.erase(std::unique(positions.begin(), positions.end()),
                    positions.end());
}

void append_positions(Positions& target, const Positions& source) {
    target.insert(target.end(), source.begin(), source.end());
}

bool is_ascii_word(uint32_t cp) {
    return (cp >= '0' && cp <= '9') || (cp >= 'A' && cp <= 'Z') ||
           (cp >= 'a' && cp <= 'z') || cp == '_';
}

class Matcher {
public:
    explicit Matcher(const std::vector<uint32_t>& codepoints)
        : codepoints_(codepoints) {}

    const Positions& match(const Node& node, std::size_t position) {
        const auto key = std::make_pair(node.id, position);
        auto found = memo_.find(key);
        if (found != memo_.end()) return found->second;
        Positions result = compute(node, position);
        auto inserted = memo_.emplace(key, std::move(result));
        return inserted.first->second;
    }

private:
    Positions compute(const Node& node, std::size_t position) {
        switch (node.kind) {
            case NodeKind::Empty:
                return {position};
            case NodeKind::Char:
                if (position < codepoints_.size() &&
                    node.matcher.matches(codepoints_[position])) {
                    return {position + 1};
                }
                return {};
            case NodeKind::StartAnchor:
                return position == 0 ? Positions{position} : Positions{};
            case NodeKind::EndAnchor:
                return position == codepoints_.size()
                    ? Positions{position}
                    : Positions{};
            case NodeKind::Boundary: {
                bool before = position > 0 &&
                    is_ascii_word(codepoints_[position - 1]);
                bool after = position < codepoints_.size() &&
                    is_ascii_word(codepoints_[position]);
                bool is_boundary = before != after;
                if (is_boundary != node.negate_boundary) {
                    return {position};
                }
                return {};
            }
            case NodeKind::Concat: {
                Positions current{position};
                for (const auto& child : node.children) {
                    Positions next;
                    for (std::size_t item : current) {
                        append_positions(next, match(*child, item));
                    }
                    normalize_positions(next);
                    current = std::move(next);
                    if (current.empty()) break;
                }
                return current;
            }
            case NodeKind::Alternation: {
                Positions result;
                for (const auto& child : node.children) {
                    append_positions(result, match(*child, position));
                }
                normalize_positions(result);
                return result;
            }
            case NodeKind::Repeat:
                return match_repeat(node, position);
        }
        return {};
    }

    Positions match_repeat(const Node& node, std::size_t position) {
        Positions results;
        Positions current{position};
        if (node.min_repeat == 0) results.push_back(position);
        const Node& child = *node.children.front();
        std::size_t count = 0;
        while (true) {
            if (!node.unbounded && count >= node.max_repeat) break;
            Positions next;
            for (std::size_t item : current) {
                append_positions(next, match(child, item));
            }
            normalize_positions(next);
            if (next.empty()) break;
            ++count;
            if (count >= node.min_repeat) {
                append_positions(results, next);
            }
            if (!node.unbounded) {
                if (count >= node.max_repeat) break;
                current = std::move(next);
                continue;
            }
            if (next == current) {
                if (count < node.min_repeat) {
                    append_positions(results, next);
                }
                break;
            }
            current = std::move(next);
        }
        normalize_positions(results);
        return results;
    }

    const std::vector<uint32_t>& codepoints_;
    std::map<std::pair<int, std::size_t>, Positions> memo_;
};

}  // namespace

bool CharMatcher::matches(uint32_t codepoint) const {
    if (dot) return codepoint != '\n';
    bool inside = false;
    for (const auto& range : ranges) {
        if (codepoint >= range.first && codepoint <= range.second) {
            inside = true;
            break;
        }
    }
    return negated ? !inside : inside;
}

std::vector<uint32_t> decode_utf8(const std::string& text) {
    std::vector<uint32_t> out;
    out.reserve(text.size());
    std::size_t index = 0;
    while (index < text.size()) {
        unsigned char lead = static_cast<unsigned char>(text[index]);
        if (lead < 0x80) {
            out.push_back(lead);
            ++index;
            continue;
        }
        auto continuation = [&](std::size_t offset) -> int {
            if (index + offset >= text.size()) return -1;
            unsigned char byte =
                static_cast<unsigned char>(text[index + offset]);
            if ((byte & 0xC0) != 0x80) return -1;
            return byte & 0x3F;
        };
        if (lead >= 0xC2 && lead <= 0xDF) {
            int b1 = continuation(1);
            if (b1 >= 0) {
                out.push_back((static_cast<uint32_t>(lead & 0x1F) << 6) |
                              static_cast<uint32_t>(b1));
                index += 2;
                continue;
            }
        } else if (lead >= 0xE0 && lead <= 0xEF) {
            int b1 = continuation(1);
            int b2 = continuation(2);
            if (b1 >= 0 && b2 >= 0) {
                if (!(lead == 0xE0 && b1 < 0x20) &&
                    !(lead == 0xED && b1 >= 0x20)) {
                    out.push_back((static_cast<uint32_t>(lead & 0x0F) << 12) |
                                  (static_cast<uint32_t>(b1) << 6) |
                                  static_cast<uint32_t>(b2));
                    index += 3;
                    continue;
                }
            }
        } else if (lead >= 0xF0 && lead <= 0xF4) {
            int b1 = continuation(1);
            int b2 = continuation(2);
            int b3 = continuation(3);
            if (b1 >= 0 && b2 >= 0 && b3 >= 0) {
                uint32_t value =
                    (static_cast<uint32_t>(lead & 0x07) << 18) |
                    (static_cast<uint32_t>(b1) << 12) |
                    (static_cast<uint32_t>(b2) << 6) |
                    static_cast<uint32_t>(b3);
                if (value <= 0x10FFFF &&
                    !(lead == 0xF0 && b1 < 0x10) &&
                    !(lead == 0xF4 && b1 > 0x0F)) {
                    out.push_back(value);
                    index += 4;
                    continue;
                }
            }
        }
        out.push_back(lead);
        ++index;
    }
    return out;
}

bool portable_pattern_search(const std::string& pattern,
                             const std::string& text) {
    auto program = compile_portable_pattern(pattern);
    std::vector<uint32_t> codepoints = decode_utf8(text);
    Matcher matcher(codepoints);
    for (std::size_t start = 0; start <= codepoints.size(); ++start) {
        const Positions& ends = matcher.match(*program->root, start);
        if (!ends.empty()) return true;
    }
    return false;
}

}  // namespace praxo::portable_pattern
