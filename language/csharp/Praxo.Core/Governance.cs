namespace Praxo.Core;

public enum ToolScopeMode
{
    None,
    Named,
    AllRegistered,
}

public sealed class ToolScope
{
    private ToolScope(ToolScopeMode mode, IReadOnlyList<string> names)
    {
        Mode = mode;
        Names = names;
    }

    public ToolScopeMode Mode { get; }

    public IReadOnlyList<string> Names { get; }

    public static ToolScope None() => new(ToolScopeMode.None, Array.Empty<string>());

    public static ToolScope Named(params string[] names)
    {
        if (names == null || names.Length == 0)
        {
            throw new ArgumentException("tool scope: at least one name is required", nameof(names));
        }
        return new ToolScope(ToolScopeMode.Named, names.ToArray());
    }

    public static ToolScope AllRegistered() => new(ToolScopeMode.AllRegistered, Array.Empty<string>());
}
