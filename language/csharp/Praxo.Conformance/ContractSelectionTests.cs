using System.Text.Json.Nodes;

namespace Praxo.Conformance;

internal static class ContractSelectionTests
{
    internal static void Run(string source)
    {
        var root = Path.Combine(Path.GetTempPath(), "praxo-contract-" + Guid.NewGuid().ToString("N"));
        try
        {
            Check(Program.RunAll(root).Count > 0, "missing catalog accepted");
            var spec = Path.Combine(root, "spec");
            var oldVectors = Path.Combine(spec, "vectors");
            var newVectors = Path.Combine(spec, "new-vectors");
            Directory.CreateDirectory(oldVectors);
            Directory.CreateDirectory(newVectors);
            foreach (var file in Directory.GetFiles(ContractSelection.Vectors(source, "0.2.0"), "*.json"))
            {
                File.Copy(file, Path.Combine(oldVectors, Path.GetFileName(file)));
            }
            foreach (var file in Directory.GetFiles(ContractSelection.Vectors(source), "*.json"))
            {
                File.Copy(file, Path.Combine(newVectors, Path.GetFileName(file)));
            }
            File.WriteAllText(Path.Combine(spec, "SPEC_VERSION"), "0.3.0");
            var versions = new JsonObject
            {
                ["0.3.0"] = new JsonObject { ["status"] = "active", ["vectors"] = "new-vectors" },
                ["0.2.0"] = new JsonObject { ["status"] = "supported", ["vectors"] = "vectors" },
            };
            WriteCatalog(spec, versions);
            Check(Program.RunAll(root, "0.2.0").Count == 0, "old SDK followed global version");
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
                Check(Program.RunAll(root).Count > 0, "accepted mutation: " + mutation);
            }
            File.Delete(fixture);
            Check(Program.RunAll(root).Any(failure => failure.StartsWith("missing required vector group:")),
                "missing group accepted");
            foreach (var entry in new[]
            {
                new JsonObject { ["status"] = "proposed" },
                new JsonObject { ["status"] = "supported", ["vectors"] = "" },
                new JsonObject { ["status"] = "supported", ["vectors"] = ".." },
            })
            {
                versions["0.2.0"] = entry;
                WriteCatalog(spec, versions);
                Check(Program.RunAll(root, "0.2.0")[0].StartsWith("contract:"), "invalid contract accepted");
            }
            versions.Remove("0.2.0");
            WriteCatalog(spec, versions);
            Check(Program.RunAll(root, "0.2.0")[0].StartsWith("contract:"), "unknown contract accepted");
            File.WriteAllText(Path.Combine(spec, "SPEC_VERSION"), "9.0.0");
            Check(Program.RunAll(root)[0].StartsWith("contract:"), "catalog mismatch accepted");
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
