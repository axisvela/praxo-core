using System.Text.Json.Nodes;

namespace Praxo.Conformance;

internal static class ContractSelection
{
    internal const string Version = Praxo.Core.PraxoSpec.SPEC_VERSION;

    internal static string Vectors(string root) => Vectors(root, Version);

    internal static string Vectors(string root, string version)
    {
        var spec = Path.GetFullPath(Path.Combine(root, "spec"));
        var catalog = JsonNode.Parse(File.ReadAllText(Path.Combine(spec, "contract-versions.json")));
        if (catalog?["schema"]?.GetValue<int>() != 1)
        {
            throw new InvalidOperationException("unsupported contract catalog schema");
        }
        var versions = catalog["versions"] as JsonObject
            ?? throw new InvalidOperationException("missing contract versions");
        var active = File.ReadAllText(Path.Combine(spec, "SPEC_VERSION")).Trim();
        var selected = versions.Where(pair => pair.Value?["status"]?.GetValue<string>() == "active")
            .Select(pair => pair.Key).ToArray();
        if (selected.Length != 1 || selected[0] != active)
        {
            throw new InvalidOperationException("contract catalog does not match SPEC_VERSION");
        }
        var entry = versions[version];
        if (entry?["status"]?.GetValue<string>() is not ("active" or "supported"))
        {
            throw new InvalidOperationException("SDK contract is not active or supported");
        }
        var directory = entry["vectors"]?.GetValue<string>();
        if (string.IsNullOrEmpty(directory))
        {
            throw new InvalidOperationException("missing contract vector directory");
        }
        var vectors = Path.GetFullPath(Path.Combine(spec, directory));
        var relative = Path.GetRelativePath(spec, vectors);
        if (relative == ".." || relative.StartsWith(".." + Path.DirectorySeparatorChar)
            || Path.IsPathRooted(relative) || !Directory.Exists(vectors))
        {
            throw new InvalidOperationException("invalid contract vector directory");
        }
        var current = new DirectoryInfo(vectors);
        while (current != null)
        {
            if ((current.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                throw new InvalidOperationException("linked contract vector directory");
            }
            if (Path.GetRelativePath(spec, current.FullName) == ".") break;
            current = current.Parent;
        }
        return vectors;
    }
}
