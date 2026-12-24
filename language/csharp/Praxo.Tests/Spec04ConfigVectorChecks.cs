using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Praxo.Core;
using Praxo.Core.Config04;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static class Spec04ConfigVectorChecks
{
    public static int Run(string repoRoot)
    {
        var manifestCount = RunManifest(repoRoot, planner: false);
        Require(manifestCount == 40, $"expected 40 manifest cases, got {manifestCount}");
        Require(RunManifest(repoRoot, planner: true) == 40, "planner manifest pass failed");

        var scenarioCount = RunConfigurationScenarios(repoRoot, planner: false);
        Require(scenarioCount == 8, $"expected 8 configuration scenarios, got {scenarioCount}");
        Require(RunConfigurationScenarios(repoRoot, planner: true) == 8, "planner configuration scenarios failed");

        RunParserAndSchemaExtras(repoRoot);
        Console.WriteLine("spec04 config manifest (40x2), configuration scenarios (8x2) and strict parser checks passed");
        return manifestCount + scenarioCount;
    }

    public static int RunManifest(string repoRoot, bool planner)
    {
        var dir = Path.Combine(repoRoot, "spec", "proposals", "portable-config");
        var manifestPath = Path.Combine(repoRoot, "spec", "proposals", "0.4.0", "config-manifest.json");
        var manifest = JsonNode.Parse(File.ReadAllText(manifestPath))!.AsObject();
        Require(manifest["targetSpecVersion"]?.GetValue<string>() == "0.4.0", "config manifest targetSpecVersion");
        var cases = manifest["cases"]!.AsArray();
        Require(cases.Count == 40, "config manifest must have 40 cases");
        var sourceCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var passed = 0;
        foreach (var node in cases)
        {
            var item = node!.AsObject();
            var source = item["source"]!.GetValue<string>();
            sourceCounts[source] = sourceCounts.GetValueOrDefault(source) + 1;
            var relative = item["file"]!.GetValue<string>();
            var raw = ToSpec04Bytes(File.ReadAllBytes(Path.Combine(dir, relative)));
            var valid = item["valid"]!.GetValue<bool>();
            var allowNoPolicy = item["hostAllowNoPolicy"]?.GetValue<bool>() ?? false;
            var expect = item["expect"] as JsonArray ?? new JsonArray();

            Spec04Bindings bindings = planner ? new PlannerSpec04Bindings() : new Spec04Bindings();
            PopulatePermissive(bindings, raw);
            var result = PortableConfig04.Assemble(raw, bindings, allowNoPolicy);

            if (valid)
            {
                Require(result.Report.Revision.Length == 64, $"{relative}: revision digest missing");
                Require(result.Succeeded && result.Agent != null && result.Diagnostics.Count == 0,
                    $"{relative} ({item["source"]}): valid 0.4.0 document rejected: {Format(result.Diagnostics)}");
                var run = result.Agent!.Run(new Session("cfg-" + passed), "go");
                Require(run.Output == "done", $"{relative}: assembled agent run output {run.Output}");
                Require(result.Report.Release().Count == 0, $"{relative}: clean release diagnostics");
            }
            else
            {
                Require(result.Agent == null && result.Diagnostics.Count > 0,
                    $"{relative}: invalid document accepted");
                foreach (var expectedNode in expect)
                {
                    var expected = expectedNode!.AsObject();
                    var stage = expected["stage"]!.GetValue<string>();
                    var code = expected["code"]!.GetValue<string>();
                    Require(result.Diagnostics.Any(d => d.Stage == stage && d.Code == code),
                        $"{relative}: missing {stage}/{code} in {Format(result.Diagnostics)}");
                }
            }
            Require(result.Report.Release().Count == 0, $"{relative}: repeated release is clean");
            passed++;
        }
        Require(sourceCounts.GetValueOrDefault("fixtures/manifest.json") == 32
            && sourceCounts.GetValueOrDefault("fixtures/mcp-manifest.json") == 6
            && sourceCounts.GetValueOrDefault("strict-numeric/manifest.json") == 2,
            "config manifest source coverage counts mismatch");
        return passed;
    }

    public static int RunConfigurationScenarios(string repoRoot, bool planner)
    {
        var path = Path.Combine(repoRoot, "spec", "proposals", "0.4.0", "configuration.json");
        var fixture = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Require(fixture["targetSpecVersion"]?.GetValue<string>() == "0.4.0", "configuration targetSpecVersion");
        var cases = fixture["cases"]!.AsArray();
        Require(cases.Count == 8, "configuration must have 8 cases");
        var passed = 0;
        foreach (var node in cases)
        {
            var item = node!.AsObject();
            var id = item["id"]!.GetValue<string>();
            var document = (JsonObject)fixture["document"]!.DeepClone();
            var server = document["mcpServers"]![0]!.AsObject();
            if (item.ContainsKey("required"))
            {
                server["required"] = item["required"]!.GetValue<bool>();
            }
            if (item.ContainsKey("inlineCommand"))
            {
                server["command"] = item["inlineCommand"]!.GetValue<string>();
            }

            var bindingNode = (JsonObject)fixture["binding"]!.DeepClone();
            var mode = item["bindings"]!.GetValue<string>();
            var absent = false;
            switch (mode)
            {
                case "matching":
                    break;
                case "absent":
                    absent = true;
                    break;
                case "mismatched":
                    bindingNode["binding"] = "mcp.other.v1";
                    break;
                case "missing-capability":
                    bindingNode["capabilities"] = new JsonArray("tools.list");
                    break;
                default:
                    throw new InvalidOperationException("unknown specification binding scenario " + mode);
            }

            var hostCaps = item["hostCapabilities"] as JsonArray;
            var installedContract = item["installedContract"]?.GetValue<string>() ?? "0.4.0";
            var opens = 0;
            var closes = 0;
            var modelCalls = 0;

            Spec04Bindings bindings = planner ? new PlannerSpec04Bindings() : new Spec04Bindings();
            bindings.PermissiveCapabilities = false;
            bindings.Capabilities.Clear();
            if (hostCaps != null)
            {
                foreach (var cap in hostCaps)
                {
                    bindings.Capabilities.Add(cap!.GetValue<string>());
                }
            }
            else
            {
                bindings.Capabilities.Add("final-tool-reauthorization");
            }
            bindings.DefaultModel = new CountingModel(() => modelCalls++, "configured");
            bindings.PolicyHook = new AllowPolicy04();
            if (!absent)
            {
                bindings.McpServers["mcp.catalog.v1"] = new McpServerBinding04
                {
                    Id = bindingNode["id"]!.GetValue<string>(),
                    Binding = bindingNode["binding"]!.GetValue<string>(),
                    Capabilities = bindingNode["capabilities"]!.AsArray().Select(c => c!.GetValue<string>()).ToArray(),
                };
                bindings.McpOpeners["mcp.catalog.v1"] = () =>
                {
                    opens++;
                    return new Spec04Transport(() => closes++);
                };
            }

            var raw = Encoding.UTF8.GetBytes(document.ToJsonString());
            var result = PortableConfig04.Assemble(
                raw,
                bindings,
                hostAllowNoPolicy: false,
                maxStepsCeiling: null,
                installedContract: installedContract);

            var decision = result.Succeeded ? "accepted" : MapConfigDecision(result.Diagnostics[0]);
            var expect = item["expect"]!.AsObject();
            var expectedDecision = expect["decision"]!.GetValue<string>();
            var expectedSkipped = (expect["skipped"] as JsonArray ?? new JsonArray())
                .Select(s => s!.GetValue<string>()).ToArray();
            Require(decision == expectedDecision,
                $"{id} ({(planner ? "planner" : "binder")}): decision {decision} != {expectedDecision} ({Format(result.Diagnostics)})");
            Require(result.Report.SkippedMcpServers.SequenceEqual(expectedSkipped, StringComparer.Ordinal),
                $"{id}: skipped [{string.Join(",", result.Report.SkippedMcpServers)}] != [{string.Join(",", expectedSkipped)}]");
            Require(modelCalls == 0, $"{id}: rejected/preparation config performed model calls before run");

            if (decision == "accepted")
            {
                Require(result.Agent != null, $"{id}: accepted without an Agent");
                var run = result.Agent!.Run(new Session(id), "run");
                Require(run.Output == "configured" && modelCalls == 1, $"{id}: native run failed");
                Require(result.Report.Release().Count == 0, $"{id}: release diagnostics");
                Require(opens == closes, $"{id}: owned transports not closed: opens={opens} closes={closes}");
            }
            else
            {
                Require(result.Agent == null, $"{id}: rejected candidate produced an Agent");
                Require(bindings.ModelFactoryCalls == 0, $"{id}: rejected candidate resolved a model");
                Require(opens == 0 && closes == 0, $"{id}: rejected preflight opened transports");
            }
            passed++;
        }
        return passed;
    }

    private static void PopulatePermissive(Spec04Bindings bindings, byte[] raw)
    {
        bindings.PermissiveTools = true;
        bindings.PermissiveCapabilities = true;
        bindings.PermissiveExtensions = true;
        bindings.DefaultModel = new StaticModel("done");
        bindings.PolicyHook = new AllowPolicy04();
        try
        {
            if (JsonNode.Parse(raw) is not JsonObject doc)
            {
                return;
            }
            if (doc["mcpServers"] is JsonArray servers)
            {
                foreach (var node in servers)
                {
                    if (node is not JsonObject server
                        || server["id"] is not JsonValue idNode
                        || server["binding"] is not JsonValue bindingNode
                        || !idNode.TryGetValue<string>(out var id)
                        || !bindingNode.TryGetValue<string>(out var binding))
                    {
                        continue;
                    }
                    var caps = server["capabilities"] is JsonArray capArray
                        ? capArray.Select(c => c!.GetValue<string>()).ToArray()
                        : new[] { "tools.list", "tools.call", "tools.read" };
                    bindings.McpServers[binding] = new McpServerBinding04
                    {
                        Id = id,
                        Binding = binding,
                        Capabilities = caps,
                    };
                    bindings.McpOpeners[binding] = () => new Spec04Transport();
                }
            }
        }
        catch (Exception)
        {
        }
    }

    private static void RunParserAndSchemaExtras(string repoRoot)
    {
        var basePath = Path.Combine(repoRoot, "spec", "proposals", "portable-config", "valid", "with-mcp-servers.json");
        var mcpDoc = JsonNode.Parse(ToSpec04Bytes(File.ReadAllBytes(basePath)))!.AsObject();
        mcpDoc["mcpServers"]![0]!["id"] = "catalog.v1";
        var mcpJson = mcpDoc.ToJsonString();
        Require(PortableConfig04.Validate(mcpJson).Count == 0, "schema-valid MCP id catalog.v1 rejected");

        mcpDoc["extensions"] = new JsonArray(new JsonObject { ["id"] = "catalog.v1" });
        var extensionInvalid = PortableConfig04.Validate(mcpDoc.ToJsonString());
        Require(extensionInvalid.Any(d => d.Stage == "schema" && d.Code == "CONFIG_SCHEMA_INVALID"),
            "extension id grammar was widened to accept catalog.v1");

        Require(PortableConfig04.Validate("{\"a\":{\"x\":1,\"x\":2}}").Any(d => d.Code == "CONFIG_JSON_DUPLICATE_KEY"),
            "nested duplicate key accepted");
        Require(PortableConfig04.Validate("{\"a\":1,\"\\u0061\":2}").Any(d => d.Code == "CONFIG_JSON_DUPLICATE_KEY"),
            "escaped duplicate key accepted");
        Require(PortableConfig04.Validate("{} {\"x\":").Any(d => d.Code == "CONFIG_JSON_TRAILING"),
            "trailing malformed object must report CONFIG_JSON_TRAILING");
        Require(PortableConfig04.Validate("{\"a\":1e999}").Any(d => d.Code == "CONFIG_JSON_INVALID"),
            "overflow float must report CONFIG_JSON_INVALID");
        Require(PortableConfig04.Validate(new byte[] { 0xff, 0xfe }).Any(d => d.Code == "CONFIG_JSON_INVALID_UTF8"),
            "invalid UTF-8 must report CONFIG_JSON_INVALID_UTF8");
        Require(PortableConfig04.Validate(new byte[(1 << 20) + 1]).Any(d => d.Code == "CONFIG_JSON_TOO_LARGE"),
            "oversize input must report CONFIG_JSON_TOO_LARGE");

        var strictDir = Path.Combine(repoRoot, "spec", "proposals", "portable-config");
        var strictManifest = JsonNode.Parse(File.ReadAllText(Path.Combine(strictDir, "strict-numeric", "manifest.json")))!.AsObject();
        foreach (var node in strictManifest["cases"]!.AsArray())
        {
            var item = node!.AsObject();
            var raw = ToSpec04Bytes(File.ReadAllBytes(Path.Combine(strictDir, item["file"]!.GetValue<string>())));
            var bindings = new Spec04Bindings();
            var result = PortableConfig04.Assemble(raw, bindings, item["allowNoPolicy"]!.GetValue<bool>());
            Require(!result.Succeeded && result.Diagnostics.Any(d => d.Stage == "parse" && d.Code == "CONFIG_JSON_INVALID"),
                "strict numeric case accepted: " + item["file"]!.GetValue<string>());
            Require(bindings.ModelFactoryCalls == 0, "strict numeric failure reached model factory");
        }

        var policyNoneWithBinding = """
            {"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{"model":{"adapter":"a","model":"m"},"governance":{"policy":{"mode":"none","binding":""},"toolScope":{"mode":"none"}}}}
            """;
        Require(PortableConfig04.Validate(policyNoneWithBinding, true).Any(d => d.Stage == "schema"),
            "policy none with empty binding must fail schema");

        var scopeEmptyNames = """
            {"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{"model":{"adapter":"a","model":"m"},"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none","names":[]}}}}
            """;
        Require(PortableConfig04.Validate(scopeEmptyNames, true).Any(d => d.Stage == "schema"),
            "scope none with empty names must fail schema");

        foreach (var catalog in new[]
        {
            Path.Combine(repoRoot, "spec", "execution", "errors.json"),
            Path.Combine(repoRoot, "spec", "wire", "errors.json"),
        })
        {
            var text = File.ReadAllText(catalog);
            Require(!text.Contains("CONFIG_CLEANUP_FAILED", StringComparison.Ordinal)
                && !text.Contains("CONFIG_CLEANUP_INCOMPLETE", StringComparison.Ordinal),
                "cleanup diagnostics must not appear as wire codes in " + catalog);
        }
    }

    private static string MapConfigDecision(ConfigDiagnostic04 diagnostic)
    {
        if (diagnostic.Code == "CONFIG_CONTRACT_UNSUPPORTED") return "contract-denied";
        if (diagnostic.Code == "CONFIG_CAPABILITY_UNSUPPORTED") return "capability-denied";
        if (diagnostic.Code == "CONFIG_BINDING_UNRESOLVED") return "binding-denied";
        if (diagnostic.Code == "CONFIG_SCHEMA_INVALID") return "schema-denied";
        throw new InvalidOperationException($"unhandled diagnostic {diagnostic.Stage}/{diagnostic.Code}");
    }

    private static string Format(IEnumerable<ConfigDiagnostic04> diagnostics)
        => string.Join(", ", diagnostics.Select(d => d.Stage + "/" + d.Code));

    private sealed class CountingModel : IModel
    {
        private readonly System.Action _onCall;
        private readonly string _content;

        public CountingModel(System.Action onCall, string content)
        {
            _onCall = onCall;
            _content = content;
        }

        public Response Generate(Request request)
        {
            _onCall();
            return new Response { Message = Message.Assistant(_content) };
        }
    }
}
