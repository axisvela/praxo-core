using System.Text;
using System.Text.RegularExpressions;

namespace Praxo.Core;

internal static partial class PortablePattern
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
                    _out.Append('|');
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
}
