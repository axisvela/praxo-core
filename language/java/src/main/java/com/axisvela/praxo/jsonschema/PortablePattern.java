package com.axisvela.praxo.jsonschema;

import com.axisvela.praxo.jsonschema.PatternComplexity.AtomInfo;
import com.axisvela.praxo.jsonschema.PatternComplexity.CharSet;
import com.axisvela.praxo.jsonschema.PatternComplexity.GroupState;

import java.util.ArrayDeque;
import java.util.Deque;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

final class PortablePattern {
    private PortablePattern() {
    }

    private static final int MAX_REPEAT = 1000;
    private static final int MAX_DEPTH = 32;
    private static final String CLASS_PUNCTUATION = "[]\\^-";
    private static final String OUTSIDE_PUNCTUATION = ".[]{}()*+?^$|\\";
    private static final String WORD_CHARS =
            "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
    private static final String SPACE_CHARS = " \t\n\f\r";
    private static final String WORD_BOUNDARY =
            "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))";
    private static final String NON_WORD_BOUNDARY =
            "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))";

    private record Translation(String text, int next, CharSet charset) {
    }

    private record Quantifier(String text, int next, long minimum, Long maximum) {
    }

    static Pattern compile(String source) {
        return Pattern.compile(translatePortablePattern(source));
    }

    private static PatternSyntaxException patternError(
            String message, String pattern, int index) {
        return new PatternSyntaxException(message, pattern, index);
    }

    private static final class Translator {
        private final String pattern;
        private final StringBuilder out = new StringBuilder();
        private final Deque<GroupState> stack = new ArrayDeque<>();
        private AtomInfo lastAtom;
        private int index;

        Translator(String pattern) {
            this.pattern = pattern;
            stack.push(new GroupState());
        }

        private void flushAtom() {
            if (lastAtom != null) {
                stack.peek().addUnquantified(lastAtom);
                lastAtom = null;
            }
        }

        String run() {
            while (index < pattern.length()) {
                char ch = pattern.charAt(index);
                if (ch == '\\') {
                    flushAtom();
                    Translation escaped = translateEscape(pattern, index, false);
                    out.append(escaped.text());
                    index = escaped.next();
                    String text = escaped.text();
                    lastAtom = new AtomInfo(escaped.charset(), escaped.charset(),
                            text.equals("\\b") || text.equals("\\B"),
                            false, false, false, null, 0, false);
                } else if (ch == '[') {
                    flushAtom();
                    Translation translated = translateClass(pattern, index);
                    out.append(translated.text());
                    index = translated.next();
                    lastAtom = new AtomInfo(translated.charset());
                } else if (ch == '(') {
                    flushAtom();
                    if (stack.size() >= MAX_DEPTH) {
                        throw patternError("group nesting exceeds " + MAX_DEPTH,
                                pattern, index);
                    }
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
                    stack.push(new GroupState());
                } else if (ch == ')') {
                    if (stack.size() == 1) {
                        throw patternError("unbalanced ')'", pattern, index);
                    }
                    flushAtom();
                    AtomInfo finished = stack.pop().finish();
                    out.append(')');
                    index += 1;
                    lastAtom = finished;
                } else if (ch == '|') {
                    flushAtom();
                    GroupState group = stack.peek();
                    group.endBranch();
                    group.hasAlternation = true;
                    if (group.nullable) {
                        group.ambiguous = true;
                    }
                    group.branchFirst = CharSet.empty();
                    group.nullable = true;
                    group.active = CharSet.empty();
                    group.overlapCount = 0;
                    index += 1;
                } else if (ch == '*' || ch == '+' || ch == '?') {
                    if (lastAtom == null) {
                        throw patternError("quantifier has no target", pattern, index);
                    }
                    out.append(ch);
                    index += 1;
                    if (index < pattern.length() && pattern.charAt(index) == '?') {
                        out.append('?');
                        index += 1;
                    } else if (index < pattern.length() && pattern.charAt(index) == '+') {
                        throw patternError(
                                "possessive quantifiers are unsupported", pattern, index);
                    }
                    if (ch == '?') {
                        lastAtom = new AtomInfo(lastAtom.charset, lastAtom.first,
                                true, lastAtom.hasVariable, lastAtom.innerOverlap,
                                lastAtom.ambiguous, lastAtom.active,
                                lastAtom.overlapCount, lastAtom.group);
                        stack.peek().addUnquantified(lastAtom);
                    } else {
                        stack.peek().addVariable(lastAtom);
                    }
                    lastAtom = null;
                } else if (ch == '{') {
                    if (lastAtom == null) {
                        throw patternError("quantifier has no target", pattern, index);
                    }
                    Quantifier quantifier = translateQuantifier(pattern, index);
                    out.append(quantifier.text());
                    index = quantifier.next();
                    if (index < pattern.length() && pattern.charAt(index) == '?') {
                        out.append('?');
                        index += 1;
                    } else if (index < pattern.length() && pattern.charAt(index) == '+') {
                        throw patternError(
                                "possessive quantifiers are unsupported", pattern, index);
                    }
                    if (quantifier.maximum() != null && quantifier.maximum() <= 1) {
                        if (quantifier.minimum() == 0) {
                            lastAtom = new AtomInfo(lastAtom.charset, lastAtom.first,
                                    true, lastAtom.hasVariable, lastAtom.innerOverlap,
                                    lastAtom.ambiguous, lastAtom.active,
                                    lastAtom.overlapCount, lastAtom.group);
                        }
                        stack.peek().addUnquantified(lastAtom);
                    } else {
                        stack.peek().addVariable(lastAtom);
                    }
                    lastAtom = null;
                } else if (ch == '^') {
                    flushAtom();
                    out.append('^');
                    index += 1;
                } else if (ch == '$') {
                    flushAtom();
                    out.append("\\z");
                    index += 1;
                } else if (ch == '.') {
                    flushAtom();
                    out.append("[^\\n]");
                    index += 1;
                    lastAtom = new AtomInfo(CharSet.dot());
                } else if (ch == ']') {
                    throw patternError("unmatched ']'", pattern, index);
                } else {
                    flushAtom();
                    out.append(ch);
                    index += 1;
                    lastAtom = new AtomInfo(CharSet.single(ch));
                }
            }
            flushAtom();
            if (stack.size() != 1) {
                throw patternError("unbalanced '('", pattern, pattern.length());
            }
            return out.toString();
        }
    }

    private static String translatePortablePattern(String pattern) {
        try {
            return new Translator(pattern).run();
        } catch (PatternSyntaxException error) {
            throw error;
        } catch (IllegalArgumentException error) {
            throw patternError(error.getMessage(), pattern, 0);
        }
    }

    private static Quantifier translateQuantifier(String pattern, int index) {
        int cursor = index + 1;
        int startMin = cursor;
        while (cursor < pattern.length() && isAsciiDigit(pattern.charAt(cursor))) {
            cursor += 1;
        }
        if (cursor == startMin) {
            throw patternError("invalid '{' quantifier", pattern, index);
        }
        long minimum = parseRepeat(pattern.substring(startMin, cursor), pattern, index);
        Long maximum = minimum;
        if (cursor < pattern.length() && pattern.charAt(cursor) == ',') {
            cursor += 1;
            int startMax = cursor;
            while (cursor < pattern.length() && isAsciiDigit(pattern.charAt(cursor))) {
                cursor += 1;
            }
            maximum = cursor > startMax
                    ? parseRepeat(pattern.substring(startMax, cursor), pattern, index)
                    : null;
        }
        if (cursor >= pattern.length() || pattern.charAt(cursor) != '}') {
            throw patternError("unterminated '{' quantifier", pattern, index);
        }
        if (minimum > MAX_REPEAT || (maximum != null && maximum > MAX_REPEAT)) {
            throw patternError("repeat count exceeds " + MAX_REPEAT, pattern, index);
        }
        if (maximum != null && maximum < minimum) {
            throw patternError("invalid repeat range", pattern, index);
        }
        return new Quantifier(pattern.substring(index, cursor + 1),
                cursor + 1, minimum, maximum);
    }

    private static long parseRepeat(String digits, String pattern, int index) {
        try {
            return Long.parseLong(digits);
        } catch (NumberFormatException error) {
            throw patternError("invalid repeat count", pattern, index);
        }
    }

    private static Translation translateClass(String pattern, int start) {
        StringBuilder out = new StringBuilder("[");
        int index = start + 1;
        boolean negated = index < pattern.length() && pattern.charAt(index) == '^';
        if (negated) {
            out.append('^');
            index += 1;
        }
        boolean content = false;
        CharSet accumulated = CharSet.empty();
        Translation previous = null;
        while (index < pattern.length()) {
            char ch = pattern.charAt(index);
            if (ch == ']') {
                if (!content) {
                    throw patternError(
                            "empty character class or unescaped ']'",
                            pattern, index);
                }
                out.append(']');
                if (negated) {
                    for (int code = 0; code < 256; code++) {
                        accumulated.bits[code] = !accumulated.bits[code];
                    }
                    accumulated.nonAscii = true;
                }
                return new Translation(out.toString(), index + 1, accumulated);
            }
            if (ch == '-' && previous != null && index + 1 < pattern.length()
                    && pattern.charAt(index + 1) != ']') {
                char nextCh = pattern.charAt(index + 1);
                int high;
                String highText;
                if (nextCh == '\\') {
                    Translation escaped = translateEscape(pattern, index + 1, true);
                    high = escaped.charset().singleAsciiCode();
                    highText = escaped.text();
                    index = escaped.next();
                } else {
                    high = nextCh;
                    highText = String.valueOf(nextCh);
                    index += 2;
                }
                int low = previous.charset().singleAsciiCode();
                if (high < low) {
                    throw patternError("invalid character class range", pattern, index);
                }
                out.append('-').append(highText);
                accumulated.addRange(low, high);
                previous = null;
                content = true;
                continue;
            }
            Translation atom;
            if (ch == '\\') {
                atom = translateEscape(pattern, index, true);
                index = atom.next();
            } else if (ch == '[') {
                out.append("\\[");
                atom = new Translation("[", index + 1, CharSet.single('['));
                index += 1;
            } else {
                out.append(ch);
                atom = new Translation(String.valueOf(ch), index + 1, CharSet.single(ch));
                index += 1;
            }
            accumulated.union(atom.charset());
            previous = atom;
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
                return new Translation(inClass ? "0-9" : "[0-9]", index + 2,
                        CharSet.predicate("0123456789", false));
            case 'D':
                if (inClass) {
                    throw patternError("unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^0-9]", index + 2,
                        CharSet.predicate("0123456789", true));
            case 'w':
                return new Translation(inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]",
                        index + 2, CharSet.predicate(WORD_CHARS, false));
            case 'W':
                if (inClass) {
                    throw patternError("unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^A-Za-z0-9_]", index + 2,
                        CharSet.predicate(WORD_CHARS, true));
            case 's':
                return new Translation(inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
                        index + 2, CharSet.predicate(SPACE_CHARS, false));
            case 'S':
                if (inClass) {
                    throw patternError("unsupported negated shorthand inside class",
                            pattern, index);
                }
                return new Translation("[^ \\t\\n\\f\\r]", index + 2,
                        CharSet.predicate(SPACE_CHARS, true));
            case 'b':
            case 'B':
                if (inClass) {
                    throw patternError("word boundary inside class unsupported",
                            pattern, index);
                }
                return new Translation(next == 'b' ? WORD_BOUNDARY : NON_WORD_BOUNDARY,
                        index + 2, CharSet.empty());
            case 'n':
                return new Translation("\\n", index + 2, CharSet.single('\n'));
            case 'r':
                return new Translation("\\r", index + 2, CharSet.single('\r'));
            case 't':
                return new Translation("\\t", index + 2, CharSet.single('\t'));
            case 'f':
                return new Translation("\\f", index + 2, CharSet.single('\f'));
            case 'x': {
                if (index + 4 > pattern.length()) {
                    throw patternError("invalid hex escape", pattern, index);
                }
                String hex = pattern.substring(index + 2, index + 4);
                if (!hex.matches("[0-9A-Fa-f]{2}")) {
                    throw patternError("invalid hex escape", pattern, index);
                }
                char value = (char) Integer.parseInt(hex, 16);
                return new Translation("\\x" + hex, index + 4, CharSet.single(value));
            }
            default:
                if (Character.isLetterOrDigit(next) || next == '_') {
                    throw patternError("unsupported regex escape \\" + next,
                            pattern, index);
                }
                if (inClass) {
                    if (CLASS_PUNCTUATION.indexOf(next) >= 0) {
                        return new Translation("\\" + next, index + 2,
                                CharSet.single(next));
                    }
                    return new Translation(String.valueOf(next), index + 2,
                            CharSet.single(next));
                }
                if (OUTSIDE_PUNCTUATION.indexOf(next) >= 0) {
                    return new Translation("\\" + next, index + 2,
                            CharSet.single(next));
                }
                return new Translation(String.valueOf(next), index + 2,
                        CharSet.single(next));
        }
    }

    private static boolean isAsciiDigit(char value) {
        return value >= '0' && value <= '9';
    }
}
