using System.Text.Json.Nodes;
using Praxo.Core.Correlation;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static class Spec05CorrelationChecks
{
    private static string FindCorrelationRoot()
    {
        foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
        {
            var directory = new DirectoryInfo(start);
            while (directory != null)
            {
                if (File.Exists(Path.Combine(directory.FullName, "spec", "contract-0.5.0", "profile.json")))
                {
                    return directory.FullName;
                }
                directory = directory.Parent;
            }
        }
        throw new InvalidOperationException("repository root with spec/contract-0.5.0 not found");
    }

    private static string RunFixture(string root, string name)
    {
        var path = Path.Combine(root, "spec", "contract-0.5.0", name);
        var fixture = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Require(fixture["specVersion"]?.GetValue<string>() == "0.5.0", $"{name}: specVersion");
        var cases = fixture["cases"]!.AsArray();
        var passed = 0;
        foreach (var node in cases)
        {
            var item = node!.AsObject();
            var id = item["id"]!.GetValue<string>();
            var op = item["op"]!.GetValue<string>();
            var input = item["input"];
            var expected = item["expect"]!.AsObject();
            var expectedOk = expected["ok"]!.GetValue<bool>();
            JsonNode? actualResult = null;
            string? actualCode = null;
            try
            {
                actualResult = CorrelationProfile.Execute(op, input);
            }
            catch (CorrelationException error)
            {
                actualCode = error.Code;
            }
            if (expectedOk)
            {
                Require(actualCode == null, $"{name}/{id}: expected success, got {actualCode}");
                Require(JsonNode.DeepEquals(actualResult, expected["result"]),
                    $"{name}/{id}: result mismatch: {actualResult?.ToJsonString() ?? "null"} != {expected["result"]?.ToJsonString() ?? "null"}");
            }
            else
            {
                Require(actualCode != null, $"{name}/{id}: expected failure, got {actualResult?.ToJsonString() ?? "null"}");
                Require(actualCode == expected["code"]!.GetValue<string>(),
                    $"{name}/{id}: code {actualCode} != {expected["code"]!.GetValue<string>()}");
            }
            passed++;
        }
        return name == "correlation.json" ? $"correlation:{passed}" : name == "propagation.json" ? $"propagation:{passed}" : $"mapping:{passed}";
    }

    private static string ExpectCode(System.Action action)
    {
        try
        {
            action();
        }
        catch (CorrelationException error)
        {
            return error.Code;
        }
        return "ok";
    }

    private static void RunDirectApiChecks()
    {
        Require(CorrelationProfile.SpecVersion == "0.5.0", "correlation spec version");
        Require(CorrelationProfile.PropagationKind == "praxo/correlation", "correlation propagation kind");
        var scope = new CorrelationRef("host", "scope", "scope-1", null, true);
        var root = CorrelationProfile.StartRun(
            null,
            "run-1",
            "session-1",
            new CorrelationHostContext { ScopeRef = scope });
        Require(root.RunId == "run-1" && root.RootRunId == "run-1" && root.ScopeRef!.Verified, "typed start run");
        var action = CorrelationProfile.StartAction(root, "action-1");
        var attempt = CorrelationProfile.StartAttempt(action, "attempt-1");
        Require(attempt.AttemptId == "attempt-1" && attempt.ActionId == "action-1", "typed attempt");
        Require(ExpectCode(() => CorrelationProfile.StartAttempt(attempt, "attempt-1")) == CorrelationProfile.ErrorCodeInvalid,
            "typed fresh attempt failure code");
        var linked = CorrelationProfile.AddCausalLink(attempt, new CausalLink(
            "authorized-by",
            new CorrelationRef("aegivela", "policyDecision", "dec-1")));
        Require(linked.CausalLinks!.Count == 1, "typed causal link");
        var untrusted = CorrelationProfile.ValidateRef(
            new CorrelationRef("host", "scope", "scope-1", null, true),
            null,
            untrusted: true);
        Require(!untrusted.Verified, "typed untrusted ref");
        var conflict = ExpectCode(() => CorrelationProfile.ResolveContext(
            new CorrelationSnapshot { RunId = "run-1", RootRunId = "run-1" },
            new CorrelationSnapshot { RunId = "run-2", RootRunId = "run-2" }));
        Require(conflict == CorrelationProfile.ErrorCodeConflict, "typed conflict failure code");
        Require(ExpectCode(() => CorrelationProfile.ValidateSnapshotJson(
            new JsonObject { ["runId"] = "run-1", ["tenantId"] = "forged" })) == CorrelationProfile.ErrorCodeInvalid,
            "typed unknown field failure code");
        var retry = CorrelationProfile.AuthorizeRetry(new CorrelationRetryInput
        {
            EffectCertainty = "unknown",
            Idempotent = true,
            HasIdempotencyKey = true,
        });
        Require(retry.AllowRetry && retry.Reason == "idempotency-key", "typed retry decision");
        var envelope = CorrelationProfile.EncodeEnvelope(root);
        var decoded = CorrelationProfile.DecodeEnvelope(envelope.ToJson());
        Require(decoded.RunId == root.RunId && decoded.ScopeRef == null, "typed envelope roundtrip");
        var worker = CorrelationProfile.EncodeWorker(root);
        var adopted = CorrelationProfile.AdoptWorkerContext(worker, "run-local");
        Require(adopted.RunId == "run-local" && adopted.CausalLinks!.Count == 1, "typed worker adopt");
        var trace = CorrelationProfile.ValidateTraceParent("00-0123456789abcdef0123456789abcdef-0123456789abcdef-01");
        Require(trace.Sampled && trace.TraceId.Length == 32, "typed traceparent");
        Require(ExpectCode(() => CorrelationProfile.ValidateTraceParent(
            "00-00000000000000000000000000000000-0123456789abcdef-01")) == CorrelationProfile.ErrorCodeInvalid,
            "typed traceparent failure code");
        var projection = CorrelationProfile.Project(root);
        Require(projection.ScopeRef == null && projection.SpecVersion == "0.5.0", "typed projection");
    }

    public static int Run(string repoRoot)
    {
        var root = FindCorrelationRoot();
        var total = 0;
        total += int.Parse(RunFixture(root, "correlation.json").Split(':')[1]);
        total += int.Parse(RunFixture(root, "propagation.json").Split(':')[1]);
        total += int.Parse(RunFixture(root, "mapping.json").Split(':')[1]);
        Require(total == 56, $"expected 56 0.5.0 correlation vectors, got {total}");
        RunDirectApiChecks();
        Console.WriteLine("spec05 correlation vectors passed (56) and typed API checks passed");
        return total;
    }
}
