namespace Praxo.Core;

public interface IPolicyHook
{
    Decision Authorize(Action action);
}

public sealed class PathChecker
{
    private static readonly string[] AccessLevels = { "read", "write", "readwrite" };

    private readonly List<PathGrant> _grants;

    public PathChecker(IEnumerable<PathGrant> grants)
    {
        _grants = new List<PathGrant>();
        foreach (var grant in grants)
        {
            if (string.IsNullOrEmpty(grant.Root))
            {
                throw PraxoException.Policy("policy: path grant root is required");
            }
            if (!AccessLevels.Contains(grant.Access))
            {
                throw PraxoException.Policy($"policy: invalid grant access {grant.Access}");
            }
            _grants.Add(new PathGrant
            {
                Root = Resolve(grant.Root),
                Access = grant.Access,
            });
        }
    }

    public Decision Check(string target, string need)
    {
        if (!AccessLevels.Contains(need))
        {
            throw PraxoException.Policy($"policy: invalid requested access {need}");
        }
        if (_grants.Count == 0)
        {
            return Decision.Deny("no allowed roots");
        }
        var resolved = Resolve(target);
        string? matched = null;
        foreach (var grant in _grants)
        {
            if (!Within(grant.Root, resolved))
            {
                continue;
            }
            matched = grant.Root;
            if (Allows(grant.Access, need))
            {
                return Decision.Allow($"path within {grant.Root}");
            }
        }
        return matched != null
            ? Decision.Deny($"path within {matched} but the grant is insufficient")
            : Decision.Deny("path outside allowed roots");
    }

    public bool Allowed(string target, string need)
    {
        try
        {
            return Check(target, need).Allowed;
        }
        catch (PraxoException)
        {
            return false;
        }
    }

    private static string Resolve(string value)
    {
        try
        {
            return ResolvePath(value, 0);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException
            or IOException or UnauthorizedAccessException)
        {
            throw PraxoException.Policy($"policy: resolve {value}: {ex.Message}");
        }
    }

    private static string ResolvePath(string value, int depth)
    {
        if (depth > 256)
        {
            throw PraxoException.Policy("policy: resolve: too many links");
        }
        if (OperatingSystem.IsWindows() && value.Length >= 2 && value[1] == ':'
            && (value.Length < 3 || (value[2] != '\\' && value[2] != '/')))
        {
            throw PraxoException.Policy("policy: resolve: drive-relative path");
        }
        var absolute = Path.IsPathRooted(value)
            ? value
            : Path.Combine(Directory.GetCurrentDirectory(), value);
        var root = Path.GetPathRoot(absolute) ?? string.Empty;
        if (root.Length == 0 || !(root.EndsWith(Path.DirectorySeparatorChar)
            || root.EndsWith(Path.AltDirectorySeparatorChar)))
        {
            absolute = Path.GetFullPath(absolute);
            root = Path.GetPathRoot(absolute) ?? string.Empty;
        }
        var relative = absolute.Substring(root.Length);
        var parts = relative.Split(
            new[] { Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar },
            StringSplitOptions.RemoveEmptyEntries);
        var current = root;
        for (var index = 0; index < parts.Length; index++)
        {
            var part = parts[index];
            if (part == ".")
            {
                continue;
            }
            if (part == "..")
            {
                current = Path.GetDirectoryName(current) ?? root;
                continue;
            }
            var candidate = Path.Combine(current, part);
            var target = TryLinkTarget(candidate);
            if (target != null)
            {
                var combined = Path.IsPathRooted(target)
                    ? target
                    : Path.Combine(Path.GetDirectoryName(candidate) ?? current, target);
                for (var rest = index + 1; rest < parts.Length; rest++)
                {
                    combined = Path.Combine(combined, parts[rest]);
                }
                return ResolvePath(combined, depth + 1);
            }
            current = candidate;
        }
        return current;
    }

    private static string? TryLinkTarget(string path)
    {
        try
        {
            var directory = new DirectoryInfo(path);
            var target = directory.LinkTarget;
            if (target != null)
            {
                return target;
            }
            return new FileInfo(path).LinkTarget;
        }
        catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException
            or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    private static bool Within(string root, string target)
    {
        var comparison = OperatingSystem.IsWindows()
            ? StringComparison.OrdinalIgnoreCase
            : StringComparison.Ordinal;
        var normalizedRoot = Path.TrimEndingDirectorySeparator(root);
        var normalizedTarget = Path.TrimEndingDirectorySeparator(target);
        if (string.Equals(normalizedRoot, normalizedTarget, comparison))
        {
            return true;
        }
        var prefix = normalizedRoot.EndsWith(Path.DirectorySeparatorChar)
            ? normalizedRoot : normalizedRoot + Path.DirectorySeparatorChar;
        return normalizedTarget.Length > normalizedRoot.Length
            && normalizedTarget.StartsWith(prefix, comparison);
    }

    private static bool Allows(string grant, string need)
        => need switch
        {
            "read" => grant is "read" or "readwrite",
            "write" => grant is "write" or "readwrite",
            _ => grant == "readwrite",
        };
}
