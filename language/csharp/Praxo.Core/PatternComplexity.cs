namespace Praxo.Core;

internal static class PatternComplexity
{
    internal const int MaxOverlappingQuantifiers = 3;
}

internal sealed class PatternCharSet
{
    internal readonly bool[] Bits = new bool[256];
    internal bool NonAscii;

    internal static PatternCharSet Empty() => new();

    internal static PatternCharSet Single(char value)
    {
        var set = new PatternCharSet();
        if (value < 256)
        {
            set.Bits[value] = true;
        }
        else
        {
            set.NonAscii = true;
        }
        return set;
    }

    internal static PatternCharSet Predicate(string chars, bool negated)
    {
        var set = new PatternCharSet();
        foreach (var ch in chars)
        {
            set.Bits[ch] = true;
        }
        if (negated)
        {
            for (var index = 0; index < 256; index++)
            {
                set.Bits[index] = !set.Bits[index];
            }
        }
        set.NonAscii = negated;
        return set;
    }

    internal static PatternCharSet Dot()
    {
        var set = new PatternCharSet();
        for (var index = 0; index < 256; index++)
        {
            set.Bits[index] = index != '\n';
        }
        set.NonAscii = true;
        return set;
    }

    internal PatternCharSet Copy()
    {
        var copy = new PatternCharSet();
        Array.Copy(Bits, copy.Bits, 256);
        copy.NonAscii = NonAscii;
        return copy;
    }

    internal void Union(PatternCharSet other)
    {
        for (var index = 0; index < 256; index++)
        {
            if (other.Bits[index])
            {
                Bits[index] = true;
            }
        }
        NonAscii = NonAscii || other.NonAscii;
    }

    internal bool Overlaps(PatternCharSet other)
    {
        if (NonAscii && other.NonAscii)
        {
            return true;
        }
        for (var index = 0; index < 256; index++)
        {
            if (Bits[index] && other.Bits[index])
            {
                return true;
            }
        }
        return false;
    }

    internal int SingleAsciiCode()
    {
        if (NonAscii)
        {
            throw new ArgumentException("unsupported character class range");
        }
        var found = -1;
        for (var index = 0; index < 256; index++)
        {
            if (!Bits[index])
            {
                continue;
            }
            if (found >= 0)
            {
                throw new ArgumentException("unsupported character class range");
            }
            found = index;
        }
        if (found < 0)
        {
            throw new ArgumentException("unsupported character class range");
        }
        return found;
    }

    internal bool IsEmpty()
    {
        if (NonAscii)
        {
            return false;
        }
        for (var index = 0; index < 256; index++)
        {
            if (Bits[index])
            {
                return false;
            }
        }
        return true;
    }

    internal void AddRange(int low, int high)
    {
        if (high < low)
        {
            throw new ArgumentException("invalid character class range");
        }
        if (low < 256)
        {
            var finish = Math.Min(high, 255);
            for (var code = low; code <= finish; code++)
            {
                Bits[code] = true;
            }
        }
        if (high >= 256)
        {
            NonAscii = true;
        }
    }
}

internal sealed class PatternAtomInfo
{
    internal PatternCharSet Charset { get; }
    internal PatternCharSet First { get; }
    internal bool Nullable { get; }
    internal bool HasVariable { get; }
    internal bool InnerOverlap { get; }
    internal bool Ambiguous { get; }
    internal PatternCharSet? Active { get; }
    internal int OverlapCount { get; }
    internal bool Group { get; }

    internal PatternAtomInfo(PatternCharSet charset)
        : this(charset, charset, false, false, false, false, null, 0, false)
    {
    }

    internal PatternAtomInfo(
        PatternCharSet charset,
        PatternCharSet first,
        bool nullable,
        bool hasVariable,
        bool innerOverlap,
        bool ambiguous,
        PatternCharSet? active,
        int overlapCount,
        bool group)
    {
        Charset = charset;
        First = first;
        Nullable = nullable;
        HasVariable = hasVariable;
        InnerOverlap = innerOverlap;
        Ambiguous = ambiguous;
        Active = active;
        OverlapCount = overlapCount;
        Group = group;
    }
}

internal sealed class PatternGroupState
{
    internal PatternCharSet First = PatternCharSet.Empty();
    internal PatternCharSet BranchFirst = PatternCharSet.Empty();
    internal PatternCharSet AllChars = PatternCharSet.Empty();
    internal bool Nullable = true;
    internal bool AnyNullable;
    internal bool HasAlternation;
    internal bool Ambiguous;
    internal bool HasVariable;
    internal bool InnerOverlap;
    internal PatternCharSet Active = PatternCharSet.Empty();
    internal int OverlapCount;

    private void NoteBranchFirst(PatternCharSet chars)
    {
        if (!Nullable)
        {
            return;
        }
        if (HasAlternation && First.Overlaps(chars))
        {
            Ambiguous = true;
        }
        BranchFirst.Union(chars);
    }

    internal void EndBranch()
    {
        if (Nullable)
        {
            AnyNullable = true;
        }
        First.Union(BranchFirst);
    }

    internal void AddUnquantified(PatternAtomInfo atom)
    {
        NoteBranchFirst(atom.First);
        AllChars.Union(atom.Charset);
        HasVariable = HasVariable || atom.HasVariable;
        if (atom.Active != null)
        {
            if (!atom.Nullable && !Active.Overlaps(atom.First))
            {
                Active = atom.Active.Copy();
                OverlapCount = atom.OverlapCount;
            }
            else if (Active.Overlaps(atom.Active))
            {
                Active.Union(atom.Active);
                OverlapCount = Math.Max(OverlapCount, atom.OverlapCount);
            }
            else if (!atom.Active.IsEmpty())
            {
                Active = atom.Active.Copy();
                OverlapCount = atom.OverlapCount;
            }
            if (OverlapCount > PatternComplexity.MaxOverlappingQuantifiers)
            {
                throw new ArgumentException("excessive overlapping variable quantifiers");
            }
        }
        Nullable = atom.Nullable;
    }

    internal void AddVariable(PatternAtomInfo atom)
    {
        if (atom.Group)
        {
            if (atom.Nullable)
            {
                throw new ArgumentException("quantified group can match empty");
            }
            if (atom.HasVariable && atom.InnerOverlap)
            {
                throw new ArgumentException("nested overlapping variable quantifiers are unsupported");
            }
            if (atom.Ambiguous)
            {
                throw new ArgumentException("ambiguous quantified alternation is unsupported");
            }
        }
        var chars = atom.Group && atom.HasVariable ? atom.First : atom.Charset;
        NoteBranchFirst(chars);
        AllChars.Union(atom.Charset);
        HasVariable = true;
        InnerOverlap = InnerOverlap || BranchFirst.Overlaps(chars);
        if (atom.Group && atom.HasVariable && !Active.Overlaps(chars))
        {
            Active = PatternCharSet.Empty();
            OverlapCount = 0;
        }
        if (Active.Overlaps(chars))
        {
            Active.Union(chars);
            OverlapCount += 1;
        }
        else
        {
            Active = chars.Copy();
            OverlapCount = 1;
        }
        if (OverlapCount > PatternComplexity.MaxOverlappingQuantifiers)
        {
            throw new ArgumentException("excessive overlapping variable quantifiers");
        }
        Nullable = false;
    }

    internal PatternAtomInfo Finish()
    {
        EndBranch();
        return new PatternAtomInfo(
            AllChars,
            First,
            AnyNullable,
            HasVariable,
            InnerOverlap,
            Ambiguous,
            Active.Copy(),
            OverlapCount,
            true);
    }
}
