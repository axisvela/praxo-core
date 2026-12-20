#pragma once

#include <optional>

#include "portable_pattern.hpp"

namespace praxo::portable_pattern {

constexpr int kMaxRepeat = 1000;
constexpr int kMaxDepth = 32;
constexpr int kMaxOverlappingQuantifiers = 3;

[[noreturn]] void fail(const std::string& message);
bool is_ascii_digit(uint32_t cp);
bool is_escape_alnum(uint32_t cp);

struct AtomInfo {
    CharSet charset;
    CharSet first;
    bool nullable = false;
    bool has_variable = false;
    bool inner_overlap = false;
    bool ambiguous = false;
    std::optional<CharSet> active;
    int overlap_count = 0;
    bool group = false;

    explicit AtomInfo(CharSet value);
};

struct GroupState {
    CharSet first;
    CharSet branch_first;
    CharSet all_chars;
    bool nullable = true;
    bool any_nullable = false;
    bool has_alternation = false;
    bool ambiguous = false;
    bool has_variable = false;
    bool inner_overlap = false;
    CharSet active;
    int overlap_count = 0;

    void note_branch_first(const CharSet& chars);
    void end_branch();
    void add_unquantified(const AtomInfo& atom);
    void add_variable(const AtomInfo& atom);
    AtomInfo finish();
};

}  // namespace praxo::portable_pattern
