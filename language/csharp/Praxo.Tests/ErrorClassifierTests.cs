using Praxo.Core;

namespace Praxo.Tests;

internal static class ErrorClassifierTests
{
    public static int Run()
    {
        Check(ErrorClassifier.Classify(PraxoException.MaxSteps(), "run.execute").Code == "AGENT_MAX_STEPS");
        Check(ErrorClassifier.Classify(PraxoException.ApprovalDenied("x"), "run.execute").Code == "AGENT_APPROVAL_DENIED");
        Check(ErrorClassifier.Classify(PraxoException.Policy("x"), "run.execute").Code == "POLICY_ERROR");
        Check(ErrorClassifier.Classify(PraxoException.ToolNotFound("x"), "run.execute").Operation == "tool.resolve");
        Check(ErrorClassifier.Classify(PraxoException.McpTimeout("x"), "run.execute").Operation == "mcp.call");

        var accepted = ErrorClassifier.Classify(new OperationCanceledException(), "tool.invoke");
        Check(accepted.Code == "AGENT_CANCELLED" && accepted.Operation == "tool.invoke");
        var unowned = ErrorClassifier.Classify(new OperationCanceledException(), "policy.authorize");
        Check(unowned.Code == "AGENT_POLICY_FAILED");

        Check(ErrorClassifier.Classify(new InvalidOperationException("x"), "model.generate").Code == "AGENT_MODEL_FAILED");
        Check(ErrorClassifier.Classify(new InvalidOperationException("x"), "tool.validate").Code == "TOOL_ARGUMENTS_INVALID");
        Check(ErrorClassifier.Classify(new InvalidOperationException("x"), "unknown").Code == "EXECUTION_INTERNAL");

        Console.WriteLine("error classifier ok");
        return 1;
    }

    private static void Check(bool condition)
    {
        if (!condition)
        {
            throw new InvalidOperationException("error classifier assertion failed");
        }
    }
}
