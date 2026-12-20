#include "re2_bridge.h"

#include <cstring>

static int match(const char *pattern, const char *text) {
  return praxo_re2_match(pattern, std::strlen(pattern), text, std::strlen(text));
}

int main() {
  if (praxo_re2_match(nullptr, 0, nullptr, 0) != 1) return 1;
  if (praxo_re2_match(nullptr, 1, "a", 1) != 4) return 2;
  if (praxo_re2_match("a", 1, nullptr, 1) != 4) return 3;
  if (praxo_re2_match("a", 4097, "a", 1) != 3) return 4;
  if (praxo_re2_match("a", 1, "a", 262145) != 3) return 5;
  if (match("(", "a") != 2) return 6;
  const char pattern[] = {'^', 'a', '\0', 'b', '$'};
  const char text[] = {'a', '\0', 'b'};
  if (praxo_re2_match(pattern, sizeof(pattern), text, sizeof(text)) != 1) return 7;
  if (match("^[\xE4\xBD\xA0-\xE5\xA5\xBD]{2}$", "\xE4\xBD\xA0\xE5\xA5\xBD") != 1) return 8;
  if (match("(?i)a", "A") != 2) return 9;
  if (match("(a+)+$", "aaaa") != 2) return 10;
  if (match("^a+a+a+a+b", "aaaab") != 2) return 11;
  if (match("^a{1001}$", "a") != 2) return 12;
  if (match("\\p{Han}", "a") != 2) return 13;
  if (match("^a+$", "aaa") != 1) return 14;
  if (match("^a+$", "aaa\n") != 0) return 15;
  return 0;
}
