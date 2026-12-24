namespace Praxo.Tests;

public static class Spec04LifecycleChecks
{
    public static int Run(string repoRoot)
        => Spec04ConfigLifecycleChecks.Run(repoRoot) + Spec04DelegationAgentChecks.Run();
}
