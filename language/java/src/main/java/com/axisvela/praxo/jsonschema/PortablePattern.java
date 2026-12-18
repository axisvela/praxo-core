package com.axisvela.praxo.jsonschema;

import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

final class PortablePattern {
    private PortablePattern() {
    }

    private static final int MAX_REPEAT = 1000;
    private static final String CLASS_PUNCTUATION = "[]\\^-";
    private static final String OUTSIDE_PUNCTUATION = ".[]{}()*+?^$|\\";
    private static final String WORD_BOUNDARY =
            "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))";
    private static final String NON_WORD_BOUNDARY =
            "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))";

    private record Translation(String text, int next) {
    }

    private record Quantifier(String text, int next) {
    }

    static Pattern compile(String source) {
        return Pattern.compile(translatePortablePattern(source));
    }

    private static PatternSyntaxException patternError(
            String message, String pattern, int index) {
        return new PatternSyntaxException(message, pattern, index);
    }

    private static String translatePortablePattern(String pattern) {
        StringBuilder out = new StringBuilder();
        int index = 0;
        int depth = 0;
        boolean canQuantify = false;
        while (index < pattern.length()) {
            char ch = pattern.charAt(index);
            if (ch == '\\') {
                Translation escaped = translateEscape(pattern, index, false);
                out.append(escaped.text());
                index = escaped.next();
                canQuantify = true;
            } else if (ch == '[') {
                Translation translated = translateClass(pattern, index);
                out.append(translated.text());
                index = translated.next();
                canQuantify = true;
            } else if (ch == '(') {
                if (pattern.startsWith("(?:", index)) {
                    out.append("(?:");
                    index += 3;
                } else if (index + 1 < pattern.length()
                        && pattern.charAt(index + 1) == '?') {
                    throw patternError(
                            "unsupported regex syntax: '(?' construct",
                            pattern, index);
                } else {
                    out.append('(');
                    index += 1;
                }
                depth += 1;
                canQuantify = false;
            } else if (ch == ')') {
                if (depth == 0) {
                    throw patternError("unbalanced ')'", pattern, index);
                }
                depth -= 1;
                out.append(')');
                index += 1;
                canQuantify = true;
            } else if (ch == '|') {
                out.append('|');
                index += 1;
                canQuantify = false;
            } else if (ch == '*' || ch == '+' || ch == '?') {
                if (!canQuantify) {
                    throw patternError("quantifier has no target", pattern, index);
                }
                out.append(ch);
                index += 1;
                index = optionalLazy(pattern, index, out);
                canQuantify = false;
            } else if (ch == '{') {
                Quantifier quantifier = translateQuantifier(pattern, index);
                if (!canQuantify) {
                    throw patternError("quantifier has no target", pattern, index);
                }
                out.append(quantifier.text());
                index = optionalLazy(pattern, quantifier.next(), out);
                canQuantify = false;
            } else if (ch == '^') {
                out.append('^');
                index += 1;
                canQuantify = false;
            } else if (ch == '$') {
                out.append("\\z");
                index += 1;
                canQuantify = false;
            } else if (ch == '.') {
                out.append("[^\\n]");
                index += 1;
                canQuantify = true;
            } else if (ch == ']') {
                throw patternError("unmatched ']'", pattern, index);
            } else {
                out.append(ch);
                index += 1;
                canQuantify = true;
            }
        }
        if (depth != 0) {
            throw patternError("unbalanced '('", pattern, pattern.length());
        }
        return out.toString();
    }

    private static int optionalLazy(
            String pattern, int index, StringBuilder out) {
        if (index < pattern.length() && pattern.charAt(index) == '?') {
            out.append('?');
            return index + 1;
        }
        if (index < pattern.length() && pattern.charAt(index) == '+') {
            throw patternError(
                    "possessive quantifiers are unsupported", pattern, index);
        }
        return index;
    }

    private static Quantifier translateQuantifier(String pattern, int index) {
        int cursor = index + 1;
        int startMin = cursor;
        while (cursor < pattern.length()
                && isAsciiDigit(pattern.charAt(cursor))) {
            cursor += 1;
        }
        if (cursor == startMin) {
            throw patternError("invalid '{' quantifier", pattern, index);
        }
        long minimum = parseRepeat(
                pattern.substring(startMin, cursor), pattern, index);
        Long maximum = minimum;
        if (cursor < pattern.length() && pattern.charAt(cursor) == ',') {
            cursor += 1;
            int startMax = cursor;
            while (cursor < pattern.length()
                    && isAsciiDigit(pattern.charAt(cursor))) {
                cursor += 1;
            }
            maximum = cursor > startMax
                    ? parseRepeat(
                            pattern.substring(startMax, cursor), pattern, index)
                    : null;
        }
        if (cursor >= pattern.length() || pattern.charAt(cursor) != '}') {
            throw patternError("unterminated '{' quantifier", pattern, index);
        }
        if (minimum > MAX_REPEAT
                || (maximum != null && maximum > MAX_REPEAT)) {
            throw patternError(
                    "repeat count exceeds " + MAX_REPEAT, pattern, index);
        }
        if (maximum != null && maximum < minimum) {
            throw patternError("invalid repeat range", pattern, index);
        }
        return new Quantifier(pattern.substring(index, cursor + 1), cursor + 1);
    }

    private static long parseRepeat(
            String digits, String pattern, int index) {
        try {
            return Long.parseLong(digits);
        } catch (NumberFormatException error) {
            throw patternError("invalid repeat count", pattern, index);
        }
    }

    private static Translation translateClass(String pattern, int start) {
        StringBuilder out = new StringBuilder("[");
        int index = start + 1;
        if (index < pattern.length() && pattern.charAt(index) == '^') {
            out.append('^');
            index += 1;
        }
        boolean content = false;
        while (index < pattern.length()) {
            char ch = pattern.charAt(index);
            if (ch == ']') {
                if (!content) {
                    throw patternError(
                            "empty character class or unescaped ']'",
                            pattern, index);
                }
                out.append(']');
                return new Translation(out.toString(), index + 1);
            }
            if (ch == '\\') {
                Translation escaped = translateEscape(pattern, index, true);
                out.append(escaped.text());
                index = escaped.next();
            } else if (ch == '[') {
                out.append("\\[");
                index += 1;
            } else {
                out.append(ch);
                index += 1;
            }
            content = true;
        }
        throw patternError("unterminated character class", pattern, start);
    }

    private static Translation translateEscape(
            String pattern, int index, boolean inClass) {
        if (index + 1 >= pattern.length()) {
            throw patternError("trailing backslash", pattern, index);
        }
        char next = pattern.charAt(index + 1);
        switch (next) {
            case 'd':
                return new Translation(inClass ? "0-9" : "[0-9]", index + 2);
            case 'D':
                if (inClass) {
                    throw patternError(
                            "unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^0-9]", index + 2);
            case 'w':
                return new Translation(
                        inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]", index + 2);
            case 'W':
                if (inClass) {
                    throw patternError(
                            "unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^A-Za-z0-9_]", index + 2);
            case 's':
                return new Translation(
                        inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
                        index + 2);
            case 'S':
                if (inClass) {
                    throw patternError(
                            "unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^ \\t\\n\\f\\r]", index + 2);
            case 'b':
            case 'B':
                if (inClass) {
                    throw patternError(
                            "word boundary inside class unsupported",
                            pattern, index);
                }
                return new Translation(
                        next == 'b' ? WORD_BOUNDARY : NON_WORD_BOUNDARY,
                        index + 2);
            case 'n':
            case 'r':
            case 't':
            case 'f':
                return new Translation("\\" + next, index + 2);
            case 'x': {
                if (index + 4 > pattern.length()) {
                    throw patternError("invalid hex escape", pattern, index);
                }
                String hex = pattern.substring(index + 2, index + 4);
                if (!hex.matches("[0-9A-Fa-f]{2}")) {
                    throw patternError("invalid hex escape", pattern, index);
                }
                return new Translation("\\x" + hex, index + 4);
            }
            default:
                if (Character.isLetterOrDigit(next) || next == '_') {
                    throw patternError(
                            "unsupported regex escape \\" + next,
                            pattern, index);
                }
                if (inClass) {
                    if (CLASS_PUNCTUATION.indexOf(next) >= 0) {
                        return new Translation("\\" + next, index + 2);
                    }
                    return new Translation(String.valueOf(next), index + 2);
                }
                if (OUTSIDE_PUNCTUATION.indexOf(next) >= 0) {
                    return new Translation("\\" + next, index + 2);
                }
                return new Translation(String.valueOf(next), index + 2);
        }
    }

    private static boolean isAsciiDigit(char value) {
        return value >= '0' && value <= '9';
    }
}
