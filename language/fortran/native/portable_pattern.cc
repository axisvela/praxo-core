#include "portable_pattern.h"

#include <utility>
#include <vector>

#include "portable_pattern_state.h"

namespace {

using praxo_portable::AtomInfo;
using praxo_portable::CharSet;
using praxo_portable::GroupState;
using praxo_portable::kMaxDepth;
using praxo_portable::kMaxRepeat;

struct Translation {
  size_t next = 0;
  CharSet charset;
  bool has_single = false;
  uint32_t single = 0;
  bool boundary = false;
};

bool is_ascii_digit(uint32_t code) { return code >= '0' && code <= '9'; }

bool is_escape_alnum(uint32_t code) {
  if (code < 128) {
    return is_ascii_digit(code) || (code >= 'A' && code <= 'Z') ||
           (code >= 'a' && code <= 'z');
  }
  return (code >= 0x00C0 && code <= 0x02FF) ||
         (code >= 0x0370 && code <= 0x1FFF) ||
         (code >= 0x2C00 && code <= 0x2FFF) ||
         (code >= 0x3040 && code <= 0x30FF) ||
         (code >= 0x3400 && code <= 0x9FFF) ||
         (code >= 0xAC00 && code <= 0xD7AF) ||
         (code >= 0xF900 && code <= 0xFAFF) ||
         (code >= 0x20000 && code <= 0x2FA1F);
}

int hex_value(uint32_t code) {
  if (code >= '0' && code <= '9') return static_cast<int>(code - '0');
  if (code >= 'a' && code <= 'f') return static_cast<int>(code - 'a' + 10);
  if (code >= 'A' && code <= 'F') return static_cast<int>(code - 'A' + 10);
  return -1;
}

bool decode_utf8(const char *pattern, size_t size,
                 std::vector<uint32_t> &out) {
  size_t index = 0;
  while (index < size) {
    unsigned char lead = static_cast<unsigned char>(pattern[index]);
    uint32_t cp = 0;
    size_t extra = 0;
    if (lead < 0x80) {
      cp = lead;
    } else if (lead >= 0xC2 && lead <= 0xDF) {
      cp = lead & 0x1F;
      extra = 1;
    } else if (lead >= 0xE0 && lead <= 0xEF) {
      cp = lead & 0x0F;
      extra = 2;
    } else if (lead >= 0xF0 && lead <= 0xF4) {
      cp = lead & 0x07;
      extra = 3;
    } else {
      return false;
    }
    if (index + extra >= size && extra > 0) return false;
    for (size_t step = 1; step <= extra; step++) {
      unsigned char byte = static_cast<unsigned char>(pattern[index + step]);
      if ((byte & 0xC0) != 0x80) return false;
      cp = (cp << 6) | (byte & 0x3F);
    }
    if ((extra == 2 && cp < 0x800) || (extra == 3 && cp < 0x10000) ||
        cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    out.push_back(cp);
    index += extra + 1;
  }
  return true;
}

class Parser {
 public:
  explicit Parser(std::vector<uint32_t> chars) : chars_(std::move(chars)) {
    stack_.emplace_back();
  }

  bool valid() {
    while (index_ < chars_.size() && ok_) {
      uint32_t cp = chars_[index_];
      if (cp == '\\') {
        flush_atom();
        if (!ok_) break;
        Translation escaped = translate_escape(index_, false);
        if (!ok_) break;
        index_ = escaped.next;
        last_ = AtomInfo(escaped.charset);
        last_.nullable = escaped.boundary;
        has_last_ = true;
      } else if (cp == '[') {
        flush_atom();
        if (!ok_) break;
        Translation translated = translate_class(index_);
        if (!ok_) break;
        index_ = translated.next;
        last_ = AtomInfo(translated.charset);
        has_last_ = true;
      } else if (cp == '(') {
        flush_atom();
        if (!ok_) break;
        if (stack_.size() >= kMaxDepth) {
          ok_ = false;
          break;
        }
        if (index_ + 2 < chars_.size() && chars_[index_ + 1] == '?' &&
            chars_[index_ + 2] == ':') {
          index_ += 3;
        } else if (index_ + 1 < chars_.size() && chars_[index_ + 1] == '?') {
          ok_ = false;
          break;
        } else {
          index_ += 1;
        }
        stack_.emplace_back();
      } else if (cp == ')') {
        if (stack_.size() == 1) {
          ok_ = false;
          break;
        }
        flush_atom();
        if (!ok_) break;
        AtomInfo finished = stack_.back().finish();
        stack_.pop_back();
        index_ += 1;
        last_ = finished;
        has_last_ = true;
      } else if (cp == '|') {
        flush_atom();
        if (!ok_) break;
        GroupState &group = stack_.back();
        group.end_branch();
        group.has_alternation = true;
        if (group.nullable) group.ambiguous = true;
        group.branch_first = CharSet();
        group.nullable = true;
        group.active = CharSet();
        group.overlap_count = 0;
        index_ += 1;
      } else if (cp == '*' || cp == '+' || cp == '?') {
        if (!has_last_) {
          ok_ = false;
          break;
        }
        index_ += 1;
        if (!consume_lazy()) {
          ok_ = false;
          break;
        }
        AtomInfo atom = last_;
        has_last_ = false;
        bool accepted = true;
        if (cp == '?') {
          atom.nullable = true;
          accepted = stack_.back().add_unquantified(atom);
        } else {
          accepted = stack_.back().add_variable(atom);
        }
        if (!accepted) {
          ok_ = false;
          break;
        }
      } else if (cp == '{') {
        if (!has_last_) {
          ok_ = false;
          break;
        }
        size_t next = 0;
        size_t minimum = 0;
        size_t maximum = 0;
        bool has_maximum = false;
        if (!parse_quantifier(index_, next, minimum, has_maximum, maximum)) {
          ok_ = false;
          break;
        }
        index_ = next;
        if (!consume_lazy()) {
          ok_ = false;
          break;
        }
        AtomInfo atom = last_;
        has_last_ = false;
        bool accepted = true;
        if (has_maximum && maximum <= 1) {
          if (minimum == 0) atom.nullable = true;
          accepted = stack_.back().add_unquantified(atom);
        } else {
          accepted = stack_.back().add_variable(atom);
        }
        if (!accepted) {
          ok_ = false;
          break;
        }
      } else if (cp == '^' || cp == '$') {
        flush_atom();
        if (!ok_) break;
        index_ += 1;
      } else if (cp == '.') {
        flush_atom();
        if (!ok_) break;
        last_ = AtomInfo(CharSet::dot());
        has_last_ = true;
        index_ += 1;
      } else if (cp == ']') {
        ok_ = false;
        break;
      } else {
        flush_atom();
        if (!ok_) break;
        last_ = AtomInfo(CharSet::single(cp));
        has_last_ = true;
        index_ += 1;
      }
    }
    flush_atom();
    return ok_ && stack_.size() == 1;
  }

 private:
  void flush_atom() {
    if (!has_last_) return;
    if (!stack_.back().add_unquantified(last_)) ok_ = false;
    has_last_ = false;
  }

  bool consume_lazy() {
    if (index_ < chars_.size() && chars_[index_] == '?') {
      index_ += 1;
      return true;
    }
    if (index_ < chars_.size() && chars_[index_] == '+') return false;
    return true;
  }

  size_t parse_repeat(size_t start, size_t finish) const {
    size_t value = 0;
    for (size_t cursor = start; cursor < finish; cursor++) {
      value = value * 10 + (chars_[cursor] - '0');
      if (value > kMaxRepeat) value = kMaxRepeat + 1;
    }
    return value;
  }

  bool parse_quantifier(size_t start, size_t &next, size_t &minimum,
                        bool &has_maximum, size_t &maximum) const {
    size_t cursor = start + 1;
    size_t start_min = cursor;
    while (cursor < chars_.size() &&
           is_ascii_digit(chars_[cursor])) {
      cursor++;
    }
    if (cursor == start_min) return false;
    minimum = parse_repeat(start_min, cursor);
    has_maximum = true;
    maximum = minimum;
    if (cursor < chars_.size() && chars_[cursor] == ',') {
      cursor++;
      size_t start_max = cursor;
      while (cursor < chars_.size() &&
             is_ascii_digit(chars_[cursor])) {
        cursor++;
      }
      if (cursor > start_max) {
        maximum = parse_repeat(start_max, cursor);
      } else {
        has_maximum = false;
        maximum = 0;
      }
    }
    if (cursor >= chars_.size() || chars_[cursor] != '}') return false;
    if (minimum > kMaxRepeat || (has_maximum && maximum > kMaxRepeat)) {
      return false;
    }
    if (has_maximum && maximum < minimum) return false;
    next = cursor + 1;
    return true;
  }

  Translation translate_escape(size_t start, bool in_class) {
    Translation out;
    if (start + 1 >= chars_.size()) {
      ok_ = false;
      return out;
    }
    uint32_t next = chars_[start + 1];
    out.next = start + 2;
    if (next == 'd' || next == 'D') {
      if (next == 'D' && in_class) {
        ok_ = false;
        return out;
      }
      out.charset = CharSet::predicate("0123456789", next == 'D');
      return out;
    }
    if (next == 'w' || next == 'W') {
      if (next == 'W' && in_class) {
        ok_ = false;
        return out;
      }
      out.charset = CharSet::predicate(
          "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_",
          next == 'W');
      return out;
    }
    if (next == 's' || next == 'S') {
      if (next == 'S' && in_class) {
        ok_ = false;
        return out;
      }
      out.charset = CharSet::predicate(" \t\n\f\r", next == 'S');
      return out;
    }
    if (next == 'b' || next == 'B') {
      if (in_class) {
        ok_ = false;
        return out;
      }
      out.boundary = true;
      return out;
    }
    if (next == 'n' || next == 'r' || next == 't' || next == 'f') {
      uint32_t value = next == 'n' ? '\n'
                       : next == 'r' ? '\r'
                       : next == 't' ? '\t'
                                     : '\f';
      out.charset = CharSet::single(value);
      out.has_single = true;
      out.single = value;
      return out;
    }
    if (next == 'x') {
      if (start + 4 > chars_.size()) {
        ok_ = false;
        return out;
      }
      int high = hex_value(chars_[start + 2]);
      int low = hex_value(chars_[start + 3]);
      if (high < 0 || low < 0) {
        ok_ = false;
        return out;
      }
      uint32_t value = static_cast<uint32_t>((high << 4) | low);
      out.next = start + 4;
      out.charset = CharSet::single(value);
      out.has_single = true;
      out.single = value;
      return out;
    }
    if (is_escape_alnum(next) || next == '_') {
      ok_ = false;
      return out;
    }
    out.charset = CharSet::single(next);
    out.has_single = true;
    out.single = next;
    return out;
  }

  Translation translate_class(size_t start) {
    Translation out;
    size_t cursor = start + 1;
    bool negated = cursor < chars_.size() && chars_[cursor] == '^';
    if (negated) cursor++;
    bool content = false;
    CharSet accumulated;
    bool has_previous = false;
    Translation previous;
    while (cursor < chars_.size() && ok_) {
      uint32_t ch = chars_[cursor];
      if (ch == ']') {
        if (!content) {
          ok_ = false;
          return out;
        }
        if (negated) accumulated.negate();
        out.next = cursor + 1;
        out.charset = accumulated;
        return out;
      }
      if (ch == '-' && has_previous && cursor + 1 < chars_.size() &&
          chars_[cursor + 1] != ']') {
        uint32_t high = 0;
        if (chars_[cursor + 1] == '\\') {
          Translation escaped = translate_escape(cursor + 1, true);
          if (!ok_) return out;
          if (!escaped.has_single) {
            ok_ = false;
            return out;
          }
          high = escaped.single;
          cursor = escaped.next;
        } else {
          high = chars_[cursor + 1];
          cursor += 2;
        }
        if (!previous.has_single) {
          ok_ = false;
          return out;
        }
        uint32_t low = previous.single;
        if (high < low) {
          ok_ = false;
          return out;
        }
        if (!accumulated.add_range(low, high)) {
          ok_ = false;
          return out;
        }
        has_previous = false;
        content = true;
        continue;
      }
      Translation atom;
      if (ch == '\\') {
        atom = translate_escape(cursor, true);
        if (!ok_) return out;
        cursor = atom.next;
      } else if (ch == '[') {
        atom.charset = CharSet::single('[');
        atom.has_single = true;
        atom.single = '[';
        cursor++;
      } else {
        atom.charset = CharSet::single(ch);
        atom.has_single = true;
        atom.single = ch;
        cursor++;
      }
      accumulated.union_with(atom.charset);
      previous = atom;
      has_previous = true;
      content = true;
    }
    ok_ = false;
    return out;
  }

  std::vector<uint32_t> chars_;
  size_t index_ = 0;
  bool ok_ = true;
  std::vector<GroupState> stack_;
  bool has_last_ = false;
  AtomInfo last_{CharSet()};
};

}

bool praxo_portable_pattern_valid(const char *pattern, size_t pattern_size) {
  if (pattern_size > 4096) return false;
  if (!pattern && pattern_size) return false;
  std::vector<uint32_t> chars;
  if (!decode_utf8(pattern ? pattern : "", pattern_size, chars)) return false;
  try {
    Parser parser(std::move(chars));
    return parser.valid();
  } catch (...) {
    return false;
  }
}
