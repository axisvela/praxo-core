#ifndef PRAXO_FORTRAN_PORTABLE_PATTERN_STATE_H
#define PRAXO_FORTRAN_PORTABLE_PATTERN_STATE_H

#include <bitset>
#include <cstddef>
#include <cstdint>

namespace praxo_portable {

constexpr size_t kMaxRepeat = 1000;
constexpr size_t kMaxDepth = 32;
constexpr int kMaxOverlappingQuantifiers = 3;

struct CharSet {
  std::bitset<256> bits;
  bool non_ascii = false;

  static CharSet single(uint32_t code) {
    CharSet set;
    if (code < 256) {
      set.bits.set(code);
    } else {
      set.non_ascii = true;
    }
    return set;
  }

  static CharSet predicate(const char *chars, bool negated) {
    CharSet set;
    for (const char *cursor = chars; *cursor != '\0'; cursor++) {
      set.bits.set(static_cast<unsigned char>(*cursor));
    }
    if (negated) {
      set.bits.flip();
    }
    set.non_ascii = negated;
    return set;
  }

  static CharSet dot() {
    CharSet set;
    set.bits.set();
    set.bits.reset('\n');
    set.non_ascii = true;
    return set;
  }

  void union_with(const CharSet &other) {
    bits |= other.bits;
    non_ascii = non_ascii || other.non_ascii;
  }

  bool overlaps(const CharSet &other) const {
    if (non_ascii && other.non_ascii) return true;
    return (bits & other.bits).any();
  }

  bool add_range(uint32_t low, uint32_t high) {
    if (high < low) return false;
    if (low < 256) {
      uint32_t finish = high < 255 ? high : 255;
      for (uint32_t code = low; code <= finish; code++) {
        bits.set(code);
      }
    }
    if (high >= 256) non_ascii = true;
    return true;
  }

  void negate() {
    bits.flip();
    non_ascii = true;
  }
};

struct AtomInfo {
  CharSet charset;
  CharSet first;
  bool nullable = false;
  bool has_variable = false;
  bool inner_overlap = false;
  bool ambiguous = false;
  bool has_active = false;
  CharSet active;
  int overlap_count = 0;
  bool group = false;

  explicit AtomInfo(CharSet set) : charset(set), first(set) {}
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

  void note_branch_first(const CharSet &chars) {
    if (!nullable) return;
    if (has_alternation && first.overlaps(chars)) ambiguous = true;
    branch_first.union_with(chars);
  }

  void end_branch() {
    if (nullable) any_nullable = true;
    first.union_with(branch_first);
  }

  bool add_unquantified(const AtomInfo &atom) {
    note_branch_first(atom.first);
    all_chars.union_with(atom.charset);
    if (atom.has_variable) has_variable = true;
    if (atom.has_active) {
      if (!atom.nullable && !active.overlaps(atom.first)) {
        active = atom.active;
        overlap_count = atom.overlap_count;
      } else if (active.overlaps(atom.active)) {
        active.union_with(atom.active);
        if (atom.overlap_count > overlap_count) overlap_count = atom.overlap_count;
      } else {
        active = atom.active;
        overlap_count = atom.overlap_count;
      }
      if (overlap_count > kMaxOverlappingQuantifiers) return false;
    }
    nullable = atom.nullable;
    return true;
  }

  bool add_variable(const AtomInfo &atom) {
    if (atom.group) {
      if (atom.nullable) return false;
      if (atom.has_variable && atom.inner_overlap) return false;
      if (atom.ambiguous) return false;
    }
    CharSet chars = atom.group && atom.has_variable ? atom.first : atom.charset;
    note_branch_first(chars);
    all_chars.union_with(atom.charset);
    has_variable = true;
    if (branch_first.overlaps(chars)) inner_overlap = true;
    if (atom.group && atom.has_variable && !active.overlaps(chars)) {
      active = CharSet();
      overlap_count = 0;
    }
    if (active.overlaps(chars)) {
      active.union_with(chars);
      overlap_count++;
    } else {
      active = chars;
      overlap_count = 1;
    }
    if (overlap_count > kMaxOverlappingQuantifiers) return false;
    nullable = false;
    return true;
  }

  AtomInfo finish() {
    end_branch();
    AtomInfo atom(all_chars);
    atom.first = first;
    atom.nullable = any_nullable;
    atom.has_variable = has_variable;
    atom.inner_overlap = inner_overlap;
    atom.ambiguous = ambiguous;
    atom.has_active = true;
    atom.active = active;
    atom.overlap_count = overlap_count;
    atom.group = true;
    return atom;
  }
};

}

#endif
