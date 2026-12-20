#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace praxo::portable_pattern {

struct CharSet {
    bool bits[256] = {};
    bool non_ascii = false;

    static CharSet empty();
    static CharSet single(uint32_t value);
    static CharSet predicate(const char* chars, bool negated);
    static CharSet dot();

    void union_with(const CharSet& other);
    bool overlaps(const CharSet& other) const;
    void add_range(uint32_t low, uint32_t high);
    void negate();
};

struct CharMatcher {
    bool negated = false;
    bool dot = false;
    std::vector<std::pair<uint32_t, uint32_t>> ranges;

    bool matches(uint32_t codepoint) const;
    void add_range(uint32_t low, uint32_t high);
    void union_with(const CharMatcher& other);
    void normalize();
};

enum class NodeKind {
    Empty,
    Char,
    StartAnchor,
    EndAnchor,
    Boundary,
    Concat,
    Alternation,
    Repeat,
};

struct Node {
    NodeKind kind;
    int id;
    CharMatcher matcher;
    bool negate_boundary = false;
    std::vector<std::unique_ptr<Node>> children;
    std::size_t min_repeat = 0;
    bool unbounded = false;
    std::size_t max_repeat = 0;

    Node(NodeKind node_kind, int node_id) : kind(node_kind), id(node_id) {}
};

struct Program {
    std::unique_ptr<Node> root;
};

std::vector<uint32_t> decode_utf8(const std::string& text);
std::unique_ptr<Program> compile_portable_pattern(const std::string& pattern);
bool portable_pattern_search(const std::string& pattern, const std::string& text);

}  // namespace praxo::portable_pattern
