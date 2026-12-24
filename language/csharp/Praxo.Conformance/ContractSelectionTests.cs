using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Conformance;

internal static class ContractSelectionTests
{
    internal static void Run(string source)
    {
        Check(ContractSelection.Version == PraxoSpec.SPEC_VERSION, "contract selection version drift");
        var root = Path.Combine(Path.GetTempPath(), "praxo-contract-" + Guid.NewGuid().ToString("N"));
        try
        {
            Check(Program.RunAll(root).Count > 0, "missing catalog accepted");
            var spec = Path.Combine(root, "spec");
            var oldVectors = Path.Combine(spec, "vectors");
            var newVectors = Path.Combine(spec, "new-vectors");
            Directory.CreateDirectory(oldVectors);
            Directory.CreateDirectory(newVectors);
            var current = ContractSelection.Version;
            const string oldVersion = "0.2.0";
            foreach (var file in Directory.GetFiles(ContractSelection.Vectors(source, oldVersion), "*.json"))
            {
                File.Copy(file, Path.Combine(oldVectors, Path.GetFileName(file)));
            }
            foreach (var file in Directory.GetFiles(ContractSelection.Vectors(source, current), "*.json"))
            {
                File.Copy(file, Path.Combine(newVectors, Path.GetFileName(file)));
            }
            File.WriteAllText(Path.Combine(spec, "SPEC_VERSION"), current);
            var versions = new JsonObject
            {
                [current] = new JsonObject { ["status"] = "active", ["vectors"] = "new-vectors" },
                [oldVersion] = new JsonObject { ["status"] = "supported", ["vectors"] = "vectors" },
            };
            WriteCatalog(spec, versions);
            Check(Program.RunAll(root, oldVersion).Count == 0, "old SDK followed global version");
            Check(Program.RunAll(root).Count == 0, "active contract failed");
            var fixture = Path.Combine(newVectors, "toolcall.json");
            var original = JsonNode.Parse(File.ReadAllText(fixture))!.AsObject();
            foreach (var mutation in new[] { "version", "unknown", "empty", "duplicate" })
            {
                var data = original.DeepClone().AsObject();
                switch (mutation)
                {
                    case "version": data["specVersion"] = "9.0.0"; break;
                    case "unknown": data["group"] = "unknown"; break;
                    case "empty": data["vectors"] = new JsonArray(); break;
                    case "duplicate":
                        data["vectors"]!.AsArray().Add(data["vectors"]![0]!.DeepClone());
                        break;
                }
                File.WriteAllText(fixture, data.ToJsonString());
                var failures = Program.RunAll(root);
                var expectedFragment = mutation switch
                {
                    "version" => "specVersion mismatch",
                    "unknown" => "unknown vector group",
                    "empty" => "empty vector group",
                    _ => "duplicate id",
                };
                Check(failures.Any(failure => failure.Contains(expectedFragment, StringComparison.Ordinal)),
                    "accepted or misrouted mutation: " + mutation);
            }
            File.Delete(fixture);
            Check(Program.RunAll(root).Any(failure => failure.StartsWith("missing required vector group:", StringComparison.Ordinal)),
                "missing group accepted");
            foreach (var entry in new[]
            {
                new { Node = new JsonObject { ["status"] = "proposed" }, Branch = "not active or supported" },
                new { Node = new JsonObject { ["status"] = "supported", ["vectors"] = "" }, Branch = "missing contract vector directory" },
                new { Node = new JsonObject { ["status"] = "supported", ["vectors"] = ".." }, Branch = "invalid contract vector directory" },
            })
            {
                versions[oldVersion] = entry.Node;
                WriteCatalog(spec, versions);
                var failures = Program.RunAll(root, oldVersion);
                Check(failures.Count > 0
                    && failures[0].StartsWith("contract:", StringComparison.Ordinal)
                    && failures[0].Contains(entry.Branch, StringComparison.Ordinal),
                    "invalid contract accepted or wrong branch: " + entry.Branch);
            }
            versions.Remove(oldVersion);
            WriteCatalog(spec, versions);
            Check(Program.RunAll(root, oldVersion).Any(failure => failure.StartsWith("contract:", StringComparison.Ordinal)
                && failure.Contains("not active or supported", StringComparison.Ordinal)),
                "unknown contract accepted");
            File.WriteAllText(Path.Combine(spec, "SPEC_VERSION"), "9.0.0");
            Check(Program.RunAll(root).Any(failure => failure.StartsWith("contract:", StringComparison.Ordinal)
                && failure.Contains("contract catalog does not match SPEC_VERSION", StringComparison.Ordinal)),
                "catalog mismatch accepted");
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
        Console.WriteLine("contract selection self-tests passed");
    }

    private static void WriteCatalog(string spec, JsonObject versions)
    {
        var catalog = new JsonObject { ["schema"] = 1, ["versions"] = versions.DeepClone() };
        File.WriteAllText(Path.Combine(spec, "contract-versions.json"), catalog.ToJsonString());
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
