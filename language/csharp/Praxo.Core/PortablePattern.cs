using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Praxo.Core;

internal static class PortablePattern
{
    private const int MaxRepeat = 1000;
    private const int MaxDepth = 32;
    private const string ClassPunctuation = "[]\\^-";
    private const string OutsidePunctuation = ".[]{}()*+?^$|\\";
    private const string WordChars =
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
    private const string SpaceChars = " \t\n\f\r";
    private const string WordBoundary =
        "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))";
    private const string NonWordBoundary =
        "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))";

    private sealed record Translation(string Text, int Next, PatternCharSet Charset);

    private sealed record Quantifier(string Text, int Next, long Minimum, long? Maximum);

    internal static Regex Compile(string source) =>
        new(TranslatePortablePattern(source), RegexOptions.None);

    private static string TranslatePortablePattern(string pattern)
    {
        try
        {
            return new Translator(pattern).Run();
        }
        catch (ArgumentException)
        {
            throw;
        }
        catch (Exception error)
        {
            throw new ArgumentException(error.Message);
        }
    }

    private sealed class Translator
    {
        private readonly string _pattern;
        private readonly StringBuilder _out = new();
        private readonly Stack<PatternGroupState> _stack = new();
        private PatternAtomInfo? _lastAtom;
        private int _index;

        internal Translator(string pattern)
        {
            _pattern = pattern;
            _stack.Push(new PatternGroupState());
        }

        private void FlushAtom()
        {
            if (_lastAtom != null)
            {
                _stack.Peek().AddUnquantified(_lastAtom);
                _lastAtom = null;
            }
        }

        internal string Run()
        {
            while (_index < _pattern.Length)
            {
                var ch = _pattern[_index];
                if (ch == '\\')
                {
                    FlushAtom();
                    var escaped = TranslateEscape(_pattern, _index, false);
                    _out.Append(escaped.Text);
                    _index = escaped.Next;
                    _lastAtom = new PatternAtomInfo(
                        escaped.Charset,
                        escaped.Charset,
                        escaped.Text == "\\b" || escaped.Text == "\\B",
                        false,
                        false,
                        false,
                        null,
                        0,
                        false);
                }
                else if (ch == '[')
                {
                    FlushAtom();
                    var translated = TranslateClass(_pattern, _index);
                    _out.Append(translated.Text);
                    _index = translated.Next;
                    _lastAtom = new PatternAtomInfo(translated.Charset);
                }
                else if (ch == '(')
                {
                    FlushAtom();
                    if (_stack.Count >= MaxDepth)
                    {
                        throw new ArgumentException($"group nesting exceeds {MaxDepth}");
                    }
                    if (_pattern.AsSpan(_index).StartsWith("(?:", StringComparison.Ordinal))
                    {
                        _out.Append("(?:");
                        _index += 3;
                    }
                    else if (_index + 1 < _pattern.Length && _pattern[_index + 1] == '?')
                    {
                        throw new ArgumentException("unsupported regex syntax: '(?' construct");
                    }
                    else
                    {
                        _out.Append('(');
                        _index += 1;
                    }
                    _stack.Push(new PatternGroupState());
                }
                else if (ch == ')')
                {
                    if (_stack.Count == 1)
                    {
                        throw new ArgumentException("unbalanced ')'");
                    }
                    FlushAtom();
                    var finished = _stack.Pop().Finish();
                    _out.Append(')');
                    _index += 1;
                    _lastAtom = finished;
                }
                else if (ch == '|')
                {
                    FlushAtom();
                    var group = _stack.Peek();
                    group.EndBranch();
                    group.HasAlternation = true;
                    if (group.Nullable)
                    {
                        group.Ambiguous = true;
                    }
                    group.BranchFirst = PatternCharSet.Empty();
                    group.Nullable = true;
                    group.Active = PatternCharSet.Empty();
                    group.OverlapCount = 0;
                    _index += 1;
                }
                else if (ch is '*' or '+' or '?')
                {
                    if (_lastAtom == null)
                    {
                        throw new ArgumentException("quantifier has no target");
                    }
                    _out.Append(ch);
                    _index += 1;
                    if (_index < _pattern.Length && _pattern[_index] == '?')
                    {
                        _out.Append('?');
                        _index += 1;
                    }
                    else if (_index < _pattern.Length && _pattern[_index] == '+')
                    {
                        throw new ArgumentException("possessive quantifiers are unsupported");
                    }
                    if (ch == '?')
                    {
                        _lastAtom = new PatternAtomInfo(
                            _lastAtom.Charset,
                            _lastAtom.First,
                            true,
                            _lastAtom.HasVariable,
                            _lastAtom.InnerOverlap,
                            _lastAtom.Ambiguous,
                            _lastAtom.Active,
                            _lastAtom.OverlapCount,
                            _lastAtom.Group);
                        _stack.Peek().AddUnquantified(_lastAtom);
                    }
                    else
                    {
                        _stack.Peek().AddVariable(_lastAtom);
                    }
                    _lastAtom = null;
                }
                else if (ch == '{')
                {
                    if (_lastAtom == null)
                    {
                        throw new ArgumentException("quantifier has no target");
                    }
                    var quantifier = TranslateQuantifier(_pattern, _index);
                    _out.Append(quantifier.Text);
                    _index = quantifier.Next;
                    if (_index < _pattern.Length && _pattern[_index] == '?')
                    {
                        _out.Append('?');
                        _index += 1;
                    }
                    else if (_index < _pattern.Length && _pattern[_index] == '+')
                    {
                        throw new ArgumentException("possessive quantifiers are unsupported");
                    }
                    if (quantifier.Maximum != null && quantifier.Maximum <= 1)
                    {
                        if (quantifier.Minimum == 0)
                        {
                            _lastAtom = new PatternAtomInfo(
                                _lastAtom.Charset,
                                _lastAtom.First,
                                true,
                                _lastAtom.HasVariable,
                                _lastAtom.InnerOverlap,
                                _lastAtom.Ambiguous,
                                _lastAtom.Active,
                                _lastAtom.OverlapCount,
                                _lastAtom.Group);
                        }
                        _stack.Peek().AddUnquantified(_lastAtom);
                    }
                    else
                    {
                        _stack.Peek().AddVariable(_lastAtom);
                    }
                    _lastAtom = null;
                }
                else if (ch == '^')
                {
                    FlushAtom();
                    _out.Append('^');
                    _index += 1;
                }
                else if (ch == '$')
                {
                    FlushAtom();
                    _out.Append("\\z");
                    _index += 1;
                }
                else if (ch == '.')
                {
                    FlushAtom();
                    _out.Append("(?:[^\\n\\uD800-\\uDFFF]|[\\uD800-\\uDBFF][\\uDC00-\\uDFFF])");
                    _index += 1;
                    _lastAtom = new PatternAtomInfo(PatternCharSet.Dot());
                }
                else if (ch == ']')
                {
                    throw new ArgumentException("unmatched ']'");
                }
                else
                {
                    FlushAtom();
                    _out.Append(ch);
                    _index += 1;
                    _lastAtom = new PatternAtomInfo(PatternCharSet.Single(ch));
                }
            }
            FlushAtom();
            if (_stack.Count != 1)
            {
                throw new ArgumentException("unbalanced '('");
            }
            return _out.ToString();
        }
    }

    private static Quantifier TranslateQuantifier(string pattern, int index)
    {
        var cursor = index + 1;
        var startMin = cursor;
        while (cursor < pattern.Length && IsAsciiDigit(pattern[cursor]))
        {
            cursor += 1;
        }
        if (cursor == startMin)
        {
            throw new ArgumentException("invalid '{' quantifier");
        }
        var minimum = ParseRepeat(pattern.Substring(startMin, cursor - startMin));
        long? maximum = minimum;
        if (cursor < pattern.Length && pattern[cursor] == ',')
        {
            cursor += 1;
            var startMax = cursor;
            while (cursor < pattern.Length && IsAsciiDigit(pattern[cursor]))
            {
                cursor += 1;
            }
            maximum = cursor > startMax
                ? ParseRepeat(pattern.Substring(startMax, cursor - startMax))
                : null;
        }
        if (cursor >= pattern.Length || pattern[cursor] != '}')
        {
            throw new ArgumentException("unterminated '{' quantifier");
        }
        if (minimum > MaxRepeat || (maximum != null && maximum > MaxRepeat))
        {
            throw new ArgumentException($"repeat count exceeds {MaxRepeat}");
        }
        if (maximum != null && maximum < minimum)
        {
            throw new ArgumentException("invalid repeat range");
        }
        return new Quantifier(pattern.Substring(index, cursor + 1 - index), cursor + 1, minimum, maximum);
    }

    private static long ParseRepeat(string digits)
    {
        if (!long.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var value))
        {
            throw new ArgumentException("invalid repeat count");
        }
        return value;
    }

    private static Translation TranslateClass(string pattern, int start)
    {
        var output = new StringBuilder("[");
        var index = start + 1;
        var negated = index < pattern.Length && pattern[index] == '^';
        if (negated)
        {
            output.Append('^');
            index += 1;
        }
        var content = false;
        var accumulated = PatternCharSet.Empty();
        Translation? previous = null;
        while (index < pattern.Length)
        {
            var ch = pattern[index];
            if (ch == ']')
            {
                if (!content)
                {
                    throw new ArgumentException("empty character class or unescaped ']'");
                }
                output.Append(']');
                if (negated)
                {
                    for (var code = 0; code < 256; code++)
                    {
                        accumulated.Bits[code] = !accumulated.Bits[code];
                    }
                    accumulated.NonAscii = true;
                }
                return new Translation(output.ToString(), index + 1, accumulated);
            }
            if (ch == '-' && previous != null && index + 1 < pattern.Length
                && pattern[index + 1] != ']')
            {
                var nextCh = pattern[index + 1];
                int high;
                string highText;
                if (nextCh == '\\')
                {
                    var escaped = TranslateEscape(pattern, index + 1, true);
                    high = escaped.Charset.SingleAsciiCode();
                    highText = escaped.Text;
                    index = escaped.Next;
                }
                else
                {
                    high = nextCh;
                    highText = nextCh.ToString();
                    index += 2;
                }
                var low = previous.Charset.SingleAsciiCode();
                if (high < low)
                {
                    throw new ArgumentException("invalid character class range");
                }
                output.Append('-').Append(highText);
                accumulated.AddRange(low, high);
                previous = null;
                content = true;
                continue;
            }
            Translation atom;
            if (ch == '\\')
            {
                atom = TranslateEscape(pattern, index, true);
                index = atom.Next;
            }
            else if (ch == '[')
            {
                output.Append("\\[");
                atom = new Translation("[", index + 1, PatternCharSet.Single('['));
                index += 1;
            }
            else
            {
                output.Append(ch);
                atom = new Translation(ch.ToString(), index + 1, PatternCharSet.Single(ch));
                index += 1;
            }
            accumulated.Union(atom.Charset);
            previous = atom;
            content = true;
        }
        throw new ArgumentException("unterminated character class");
    }

    private static Translation TranslateEscape(string pattern, int index, bool inClass)
    {
        if (index + 1 >= pattern.Length)
        {
            throw new ArgumentException("trailing backslash");
        }
        var next = pattern[index + 1];
        switch (next)
        {
            case 'd':
                return new Translation(
                    inClass ? "0-9" : "[0-9]",
                    index + 2,
                    PatternCharSet.Predicate("0123456789", false));
            case 'D':
                if (inClass)
                {
                    throw new ArgumentException("unsupported negated shorthand inside class");
                }
                return new Translation(
                    "[^0-9]",
                    index + 2,
                    PatternCharSet.Predicate("0123456789", true));
            case 'w':
                return new Translation(
                    inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]",
                    index + 2,
                    PatternCharSet.Predicate(WordChars, false));
            case 'W':
                if (inClass)
                {
                    throw new ArgumentException("unsupported negated shorthand inside class");
                }
                return new Translation(
                    "[^A-Za-z0-9_]",
                    index + 2,
                    PatternCharSet.Predicate(WordChars, true));
            case 's':
                return new Translation(
                    inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
                    index + 2,
                    PatternCharSet.Predicate(SpaceChars, false));
            case 'S':
                if (inClass)
                {
                    throw new ArgumentException("unsupported negated shorthand inside class");
                }
                return new Translation(
                    "[^ \\t\\n\\f\\r]",
                    index + 2,
                    PatternCharSet.Predicate(SpaceChars, true));
            case 'b':
            case 'B':
                if (inClass)
                {
                    throw new ArgumentException("word boundary inside class unsupported");
                }
                return new Translation(
                    next == 'b' ? WordBoundary : NonWordBoundary,
                    index + 2,
                    PatternCharSet.Empty());
            case 'n':
                return new Translation("\\n", index + 2, PatternCharSet.Single('\n'));
            case 'r':
                return new Translation("\\r", index + 2, PatternCharSet.Single('\r'));
            case 't':
                return new Translation("\\t", index + 2, PatternCharSet.Single('\t'));
            case 'f':
                return new Translation("\\f", index + 2, PatternCharSet.Single('\f'));
            case 'x':
            {
                if (index + 4 > pattern.Length)
                {
                    throw new ArgumentException("invalid hex escape");
                }
                var hex = pattern.Substring(index + 2, 2);
                if (!IsHexPair(hex))
                {
                    throw new ArgumentException("invalid hex escape");
                }
                var value = (char)int.Parse(hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture);
                return new Translation("\\x" + hex, index + 4, PatternCharSet.Single(value));
            }
            default:
                if (char.IsLetterOrDigit(next) || next == '_')
                {
                    throw new ArgumentException($"unsupported regex escape \\{next}");
                }
                if (inClass)
                {
                    if (ClassPunctuation.IndexOf(next) >= 0)
                    {
                        return new Translation("\\" + next, index + 2, PatternCharSet.Single(next));
                    }
                    return new Translation(next.ToString(), index + 2, PatternCharSet.Single(next));
                }
                if (OutsidePunctuation.IndexOf(next) >= 0)
                {
                    return new Translation("\\" + next, index + 2, PatternCharSet.Single(next));
                }
                return new Translation(next.ToString(), index + 2, PatternCharSet.Single(next));
        }
    }

    private static bool IsHexPair(string value)
    {
        foreach (var ch in value)
        {
            if (!Uri.IsHexDigit(ch))
            {
                return false;
            }
        }
        return true;
    }

    private static bool IsAsciiDigit(char value) => value is >= '0' and <= '9';
}
