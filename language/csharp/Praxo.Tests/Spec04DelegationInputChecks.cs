using System.Text;
using Praxo.Core.Delegation;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static class Spec04DelegationInputChecks
{
    public static int Run()
    {
        var passed = 0;
        var valid = "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}";
        var parsed = DelegationLimits04.ParseLimits(valid);
        Require(parsed.ChildRuns == 0 && parsed.ModelCalls == 1 && parsed.ToolCalls == 2 && parsed.MaxDepth == 3,
            "valid limits parsed wrong");
        passed++;

        foreach (var field in new[] { "childRuns", "modelCalls", "toolCalls", "maxDepth" })
        {
            foreach (var invalid in new[]
            {
                "true", "false", "-1", "1.5", "1.0", "2.0", "1e0", "2147483648",
                "999999999999999999999999", "null", "\"1\"", "[]", "{}",
            })
            {
                var fields = new Dictionary<string, string>(StringComparer.Ordinal)
                {
                    ["childRuns"] = "0",
                    ["modelCalls"] = "1",
                    ["toolCalls"] = "2",
                    ["maxDepth"] = "3",
                };
                fields[field] = invalid;
                var raw = "{\"childRuns\":" + fields["childRuns"]
                    + ",\"modelCalls\":" + fields["modelCalls"]
                    + ",\"toolCalls\":" + fields["toolCalls"]
                    + ",\"maxDepth\":" + fields["maxDepth"] + "}";
                ThrowsReason("input-denied", () => DelegationLimits04.ParseLimits(raw), field + "=" + invalid);
                passed++;
            }
        }

        foreach (var raw in new[]
        {
            "{}", "null", "[]", "true", valid + " {}", "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2}",
            "{\"childRuns\":0,\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}",
            "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"depth\":3}",
            "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3,\"extra\":0}",
            new string(' ', 1 << 20) + valid,
        })
        {
            ThrowsReason("input-denied", () => DelegationLimits04.ParseLimits(raw), "envelope " + raw.Substring(0, Math.Min(40, raw.Length)));
            passed++;
        }
        ThrowsReason("input-denied", () => DelegationLimits04.ParseLimits(new byte[] { 0xff }), "invalid utf8 limits");
        passed++;

        var ceiling = DelegationLimits04.ParseLimits(
            "{\"childRuns\":2147483647,\"modelCalls\":2147483647,\"toolCalls\":2147483647,\"maxDepth\":2147483647}");
        Require(ceiling.MaxDepth == 2147483647 && ceiling.ToolCalls == 2147483647, "portable ceiling rejected");
        passed++;

        foreach (var nested in new[]
        {
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":3},\"maxDepth\":4}",
        })
        {
            var rootLimits = DelegationLimits04.ParseRootLimits(nested);
            Require(rootLimits.ChildRuns == 1 && rootLimits.ModelCalls == 2 && rootLimits.ToolCalls == 3 && rootLimits.MaxDepth == 4,
                "nested root limits parse failed");
            passed++;
        }
        foreach (var badRoot in new[]
        {
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2},\"maxDepth\":4}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":3,\"maxDepth\":4},\"maxDepth\":4}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":2.0},\"maxDepth\":4}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":true},\"maxDepth\":4}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":\"1\"},\"maxDepth\":4}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":3},\"maxDepth\":2.0}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":3}}",
            "{\"limits\":{\"childRuns\":1,\"modelCalls\":2,\"toolCalls\":-1},\"maxDepth\":4}",
        })
        {
            ThrowsReason("input-denied", () => DelegationLimits04.ParseRootLimits(badRoot), "root limits " + badRoot);
            passed++;
        }

        foreach (var key in new[] { "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry" })
        {
            var raw = "{\"prompt\":\"read\",\"tools\":[],\"" + key + "\":{}}";
            ThrowsReason("reset-denied", () => GovernedDelegation04.ParseLaunch(raw), key + " reset");
            passed++;
        }
        foreach (var raw in new[]
        {
            "{\"prompt\":\"read\",\"tools\":[],\"other\":true}",
            "{\"prompt\":\"read\",\"tools\":[],\"tools\":[\"read\"]}",
            "{\"prompt\":\"read\"}", "{\"tools\":[]}",
            "{\"prompt\":null,\"tools\":[]}", "{\"prompt\":\"read\",\"tools\":null}",
            "{\"prompt\":\"read\",\"tools\":{}}", "{\"prompt\":2,\"tools\":[]}",
        })
        {
            ThrowsReason("input-denied", () => GovernedDelegation04.ParseLaunch(raw), "launch " + raw);
            passed++;
        }
        var (prompt, scope) = GovernedDelegation04.ParseLaunch("{\"prompt\":\"read\",\"tools\":[]}");
        Require(prompt == "read" && scope != null && scope.Length == 0, "empty scope launch parse failed");
        passed++;

        return passed;
    }
}
