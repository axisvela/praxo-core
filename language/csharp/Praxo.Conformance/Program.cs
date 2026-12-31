using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Praxo.Core;

namespace Praxo.Conformance;

internal static class Program
{
    private static readonly HashSet<string> RequiredGroups = new(StringComparer.Ordinal)
    {
        "agent-loop", "checkpoint", "context", "event", "jsonschema", "memory",
        "middleware", "plugin", "policy", "stream", "toolcall",
    };

    public static int Main(string[] args)
    {
        if (args.Contains("--api-snapshot"))
        {
            Console.Write(ApiSnapshot.Dump());
            return 0;
        }
        if (args.Contains("--check-api"))
        {
            return CheckApi();
        }
        var root = FindRoot();
        if (root == null)
        {
            Console.Error.WriteLine("cannot find repository root (spec/SPEC_VERSION)");
            return 2;
        }
        ContractSelectionTests.Run(root);
        var failures = RunAll(root);
        if (failures.Count == 0)
        {
            Console.WriteLine("all spec vectors passed");
            return 0;
        }
        foreach (var failure in failures)
        {
            Console.Error.WriteLine(failure);
        }
        return 1;
    }

    private static int CheckApi()
    {
        var root = FindRoot();
        if (root == null)
        {
            Console.Error.WriteLine("cannot find repository root");
            return 2;
        }
        var project = Path.Combine(root, "language", "csharp", "Praxo.Core", "Praxo.Core.csproj");
        var versionMatch = Regex.Match(File.ReadAllText(project), @"<Version>([^<]+)</Version>");
        if (!versionMatch.Success)
        {
            Console.Error.WriteLine($"cannot read package version: {project}");
            return 2;
        }
        var version = versionMatch.Groups[1].Value;
        var path = Path.Combine(root, "language", "csharp", "api", $"{version}.txt");
        if (!File.Exists(path))
        {
            Console.Error.WriteLine($"missing API snapshot: {path}");
            return 2;
        }
        var expected = File.ReadAllText(path).Replace("\r\n", "\n");
        var actual = ApiSnapshot.Dump().Replace("\r\n", "\n");
        if (expected == actual)
        {
            Console.WriteLine("api snapshot ok");
            return 0;
        }
        Console.Error.WriteLine($"api snapshot mismatch; run: dotnet run --project language/csharp/Praxo.Conformance -- --api-snapshot > language/csharp/api/{version}.txt");
        return 1;
    }

    internal static List<string> RunAll(string root) => RunAll(root, ContractSelection.Version);

    internal static List<string> RunAll(string root, string version)
    {
        string vectorsDirectory;
        try
        {
            vectorsDirectory = ContractSelection.Vectors(root, version);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException
            or InvalidOperationException or ArgumentException or System.Text.Json.JsonException)
        {
            return new List<string> { "contract: " + error.Message };
        }
        var failures = new List<string>();
        var seen = new Dictionary<string, string>(StringComparer.Ordinal);
        var found = new HashSet<string>(StringComparer.Ordinal);
        foreach (var path in Directory.GetFiles(vectorsDirectory, "*.json")
                     .OrderBy(path => path, StringComparer.Ordinal))
        {
            var name = Path.GetFileNameWithoutExtension(path);
            JsonObject file;
            try
            {
                file = Json.Parse(File.ReadAllText(path)) as JsonObject
                    ?? throw new ConformanceException("vector file must be an object");
            }
            catch (Exception ex) when (ex is ConformanceException or System.Text.Json.JsonException)
            {
                failures.Add($"{name}: {ex.Message}");
                continue;
            }
            var group = Json.GetString(file, "group") ?? "";
            if (!RequiredGroups.Contains(group))
            {
                failures.Add($"{name}: unknown vector group");
                continue;
            }
            found.Add(group);
            if (Json.GetString(file, "specVersion") != version)
            {
                failures.Add($"{name}: specVersion mismatch");
            }
            if (name != group)
            {
                failures.Add($"{name}: group mismatch");
            }
            if (Json.Get(file, "vectors") is not JsonArray vectors || vectors.Count == 0)
            {
                failures.Add($"{group}: empty vector group");
                continue;
            }
            foreach (var vector in vectors)
            {
                if (vector == null)
                {
                    failures.Add($"{group}: null vector");
                    continue;
                }
                var id = Json.GetString(vector, "id") ?? "";
                if (seen.TryGetValue(id, out var previous))
                {
                    failures.Add($"{group}/{id}: duplicate id with {previous}");
                }
                seen[id] = group;
                try
                {
                    VectorRunners.Run(group, vector);
                }
                catch (Exception ex) when (ex is ConformanceException or PraxoException)
                {
                    failures.Add($"{group}/{id}: {ex.Message}");
                }
            }
        }
        foreach (var group in RequiredGroups)
        {
            if (!found.Contains(group)) failures.Add($"missing required vector group: {group}");
        }
        return failures;
    }

    internal static string? FindRoot()
    {
        var starts = new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory };
        foreach (var start in starts)
        {
            var current = new DirectoryInfo(start);
            while (current != null)
            {
                if (File.Exists(Path.Combine(current.FullName, "spec", "SPEC_VERSION")))
                {
                    return current.FullName;
                }
                current = current.Parent;
            }
        }
        return null;
    }
}
