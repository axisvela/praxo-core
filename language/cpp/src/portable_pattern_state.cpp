#include "portable_pattern_state.hpp"

#include <algorithm>
#include <stdexcept>

namespace praxo::portable_pattern {

void fail(const std::string& message) {
    throw std::invalid_argument(message);
}

bool is_ascii_digit(uint32_t cp) { return cp >= '0' && cp <= '9'; }

bool is_escape_alnum(uint32_t cp) {
    if (cp < 128) {
        return is_ascii_digit(cp) || (cp >= 'A' && cp <= 'Z') ||
               (cp >= 'a' && cp <= 'z');
    }
    return (cp >= 0x00C0 && cp <= 0x02FF) ||
           (cp >= 0x0370 && cp <= 0x1FFF) ||
           (cp >= 0x2C00 && cp <= 0x2FFF) ||
           (cp >= 0x3040 && cp <= 0x30FF) ||
           (cp >= 0x3400 && cp <= 0x9FFF) ||
           (cp >= 0xAC00 && cp <= 0xD7AF) ||
           (cp >= 0xF900 && cp <= 0xFAFF) ||
           (cp >= 0x20000 && cp <= 0x2FA1F);
}

CharSet CharSet::empty() { return CharSet{}; }

CharSet CharSet::single(uint32_t value) {
    CharSet set;
    if (value < 256) {
        set.bits[value] = true;
    } else {
        set.non_ascii = true;
    }
    return set;
}

CharSet CharSet::predicate(const char* chars, bool negated) {
    CharSet set;
    for (const char* cursor = chars; *cursor != '\0'; ++cursor) {
        set.bits[static_cast<unsigned char>(*cursor)] = true;
    }
    if (negated) {
        for (bool& bit : set.bits) bit = !bit;
    }
    set.non_ascii = negated;
    return set;
}

CharSet CharSet::dot() {
    CharSet set;
    for (int index = 0; index < 256; ++index) {
        set.bits[index] = index != '\n';
    }
    set.non_ascii = true;
    return set;
}

void CharSet::union_with(const CharSet& other) {
    for (int index = 0; index < 256; ++index) {
        if (other.bits[index]) bits[index] = true;
    }
    non_ascii = non_ascii || other.non_ascii;
}

bool CharSet::overlaps(const CharSet& other) const {
    if (non_ascii && other.non_ascii) return true;
    for (int index = 0; index < 256; ++index) {
        if (bits[index] && other.bits[index]) return true;
    }
    return false;
}

void CharSet::add_range(uint32_t low, uint32_t high) {
    if (high < low) fail("invalid character class range");
    for (uint32_t code = low; code <= high && code < 256; ++code) {
        bits[code] = true;
    }
    if (high >= 256) non_ascii = true;
}

void CharSet::negate() {
    for (bool& bit : bits) bit = !bit;
    non_ascii = true;
}

void CharMatcher::add_range(uint32_t low, uint32_t high) {
    if (high < low) fail("invalid character class range");
    ranges.emplace_back(low, high);
}

void CharMatcher::union_with(const CharMatcher& other) {
    if (other.dot) dot = true;
    negated = negated || other.negated;
    ranges.insert(ranges.end(), other.ranges.begin(), other.ranges.end());
}

void CharMatcher::normalize() {
    std::sort(ranges.begin(), ranges.end());
    std::vector<std::pair<uint32_t, uint32_t>> merged;
    for (const auto& range : ranges) {
        if (!merged.empty() && range.first <= merged.back().second + 1) {
            merged.back().second = std::max(merged.back().second, range.second);
        } else {
            merged.push_back(range);
        }
    }
    ranges = std::move(merged);
}

AtomInfo::AtomInfo(CharSet value)
    : charset(std::move(value)), first(charset) {}

void GroupState::note_branch_first(const CharSet& chars) {
    if (!nullable) return;
    if (has_alternation && first.overlaps(chars)) ambiguous = true;
    branch_first.union_with(chars);
}

void GroupState::end_branch() {
    if (nullable) any_nullable = true;
    first.union_with(branch_first);
}

void GroupState::add_unquantified(const AtomInfo& atom) {
    note_branch_first(atom.first);
    all_chars.union_with(atom.charset);
    has_variable = has_variable || atom.has_variable;
    if (atom.active) {
        const CharSet& atom_active = *atom.active;
        if (!atom.nullable && !active.overlaps(atom.first)) {
            active = atom_active;
            overlap_count = atom.overlap_count;
        } else if (active.overlaps(atom_active)) {
            active.union_with(atom_active);
            overlap_count = std::max(overlap_count, atom.overlap_count);
        } else {
            active = atom_active;
            overlap_count = atom.overlap_count;
        }
        if (overlap_count > kMaxOverlappingQuantifiers) {
            fail("excessive overlapping variable quantifiers");
        }
    }
    nullable = atom.nullable;
}

void GroupState::add_variable(const AtomInfo& atom) {
    if (atom.group) {
        if (atom.nullable) fail("quantified group can match empty");
        if (atom.has_variable && atom.inner_overlap) {
            fail("nested overlapping variable quantifiers are unsupported");
        }
        if (atom.ambiguous) {
            fail("ambiguous quantified alternation is unsupported");
        }
    }
    CharSet chars = atom.group && atom.has_variable ? atom.first : atom.charset;
    note_branch_first(chars);
    all_chars.union_with(atom.charset);
    has_variable = true;
    inner_overlap = inner_overlap || branch_first.overlaps(chars);
    if (atom.group && atom.has_variable && !active.overlaps(chars)) {
        active = CharSet::empty();
        overlap_count = 0;
    }
    if (active.overlaps(chars)) {
        active.union_with(chars);
        ++overlap_count;
    } else {
        active = chars;
        overlap_count = 1;
    }
    if (overlap_count > kMaxOverlappingQuantifiers) {
        fail("excessive overlapping variable quantifiers");
    }
    nullable = false;
}

AtomInfo GroupState::finish() {
    end_branch();
    AtomInfo info(all_chars);
    info.first = first;
    info.nullable = any_nullable;
    info.has_variable = has_variable;
    info.inner_overlap = inner_overlap;
    info.ambiguous = ambiguous;
    info.active = active;
    info.overlap_count = overlap_count;
    info.group = true;
    return info;
}

}  // namespace praxo::portable_pattern
