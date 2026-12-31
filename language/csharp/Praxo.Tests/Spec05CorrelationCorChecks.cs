using System.Text.Json.Nodes;
using Praxo.Core.Correlation;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static partial class Spec05CorrelationCorChecks
{
    private static string Code(System.Action action)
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

    private static JsonArray Strings(IEnumerable<string> values)
    {
        var array = new JsonArray();
        foreach (var value in values)
        {
            array.Add(value);
        }
        return array;
    }

    private static JsonObject RetryDecision(CorrelationRetryInput input)
        => CorrelationProfile.AuthorizeRetry(input).ToJson();

    public static int Run(string repoRoot)
    {
        var root = repoRoot;
        foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
        {
            var directory = new DirectoryInfo(start);
            while (directory != null)
            {
                if (File.Exists(Path.Combine(directory.FullName, "spec", "contract-0.5.0", "cor.json")))
                {
                    root = directory.FullName;
                    break;
                }
                directory = directory.Parent;
            }
        }
        var path = Path.Combine(root, "spec", "contract-0.5.0", "cor.json");
        var fixture = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Require(fixture["specVersion"]?.GetValue<string>() == "0.5.0", "cor specVersion");
        var cases = fixture["cases"]!.AsArray();
        var passed = 0;
        foreach (var node in cases)
        {
            var item = node!.AsObject();
            var id = item["id"]!.GetValue<string>();
            var scenario = item["scenario"]!.GetValue<string>();
            var input = item["input"] as JsonObject ?? new JsonObject();
            var expected = item["expect"]!.AsObject();
            var actual = Scenario(scenario, input);
            Require(JsonNode.DeepEquals(actual, expected),
                $"cor/{id}: result mismatch: {actual.ToJsonString()} != {expected.ToJsonString()}");
            passed++;
        }
        Require(passed == 24, $"expected 24 cor scenarios, got {passed}");
        Console.WriteLine("spec05 cor scenarios passed (24)");
        return passed;
    }
}
