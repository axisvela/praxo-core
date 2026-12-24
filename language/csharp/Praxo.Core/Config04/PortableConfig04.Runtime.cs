using System.Text.Json.Nodes;

namespace Praxo.Core.Config04;

public static partial class PortableConfig04
{
    private static async Task OpenTransportsAsync(
        List<(string[] Path, McpServerPlan04 Plan)> plans,
        ConfigLifetime04 lifetime,
        TimeSpan openBound,
        TimeSpan cleanupBound,
        CancellationToken cancellationToken)
    {
        foreach (var (path, plan) in plans)
        {
            if (plan.Open == null)
            {
                continue;
            }
            if (cancellationToken.IsCancellationRequested)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path, "candidate preparation was canceled");
            }
            var openDelegate = plan.Open;
            var openCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            openCts.CancelAfter(openBound);
            var lease = new Lease04(
                () =>
                {
                    try
                    {
                        return Task.FromResult(new LeaseOutcome04(openDelegate(openCts.Token), null));
                    }
                    catch (Exception error)
                    {
                        return Task.FromResult(new LeaseOutcome04(
                            error is PartialResourceException pre ? pre.Resource : null, error));
                    }
                },
                (resource, token) =>
                {
                    if (resource is IMcpTransport04 transport)
                    {
                        transport.Close(token);
                    }
                    return Task.CompletedTask;
                },
                cleanupBound);
            _ = lease.OpenedTask.ContinueWith(
                _ => openCts.Dispose(),
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);
            lifetime.Own(path, () => lease.ReleaseAsync());
            try
            {
                await lease.OpenedTask.WaitAsync(openBound, CancellationToken.None).ConfigureAwait(false);
            }
            catch (TimeoutException)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                    "candidate MCP transport preparation timed out");
            }
            if (lease.Outcome.Error != null || lease.Outcome.Resource == null)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", path,
                    "candidate MCP transport preparation failed");
            }
        }
    }

    private static async Task InstallExtensionsAsync(
        IConfigExtensionInstaller04? installer,
        List<ExtensionPlan04> plans,
        ConfigLifetime04 lifetime,
        ConfigAssemblyReport04 report,
        TimeSpan openBound,
        TimeSpan cleanupBound,
        CancellationToken cancellationToken)
    {
        if (installer == null)
        {
            return;
        }
        foreach (var plan in plans)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "extensions" },
                    "candidate preparation was canceled");
            }
            var lease = new Lease04(
                () =>
                {
                    object? installed = null;
                    try
                    {
                        installed = installer.Install(plan);
                        if (installed == null)
                        {
                            return Task.FromResult(new LeaseOutcome04(
                                null, new InvalidOperationException("extension install returned no resource")));
                        }
                        installer.Activate(installed);
                        return Task.FromResult(new LeaseOutcome04(installed, null));
                    }
                    catch (Exception error)
                    {
                        var resource = error is PartialResourceException pre && pre.Resource != null
                            ? pre.Resource
                            : installed;
                        return Task.FromResult(new LeaseOutcome04(resource, error));
                    }
                },
                (resource, token) =>
                {
                    installer.Cleanup(resource, token);
                    return Task.CompletedTask;
                },
                cleanupBound);
            lifetime.Own(new[] { "extensions" }, () => lease.ReleaseAsync());
            try
            {
                await lease.OpenedTask.WaitAsync(openBound, CancellationToken.None).ConfigureAwait(false);
            }
            catch (TimeoutException)
            {
                throw Refusal("CONFIG_EXTENSION_UNRESOLVED", "binding", new[] { "extensions" },
                    "extension installation or activation timed out");
            }
            if (cancellationToken.IsCancellationRequested)
            {
                throw Refusal("CONFIG_BINDING_UNRESOLVED", "binding", new[] { "extensions" },
                    "candidate preparation was canceled");
            }
            if (lease.Outcome.Error != null || lease.Outcome.Resource == null)
            {
                throw Refusal("CONFIG_EXTENSION_UNRESOLVED", "binding", new[] { "extensions" },
                    "extension installation or activation failed");
            }
            report.MutableExtensions.Add(plan.Id);
        }
    }

    private static async Task<ConfigAssembly04Result> FailPreparationAsync(
        ConfigLifetime04 lifetime,
        ConfigAssemblyReport04 report,
        ConfigDiagnostic04 primary)
    {
        var cleanup = await lifetime.ReleaseAsync(null, CancellationToken.None).ConfigureAwait(false);
        var diagnostics = new List<ConfigDiagnostic04> { primary };
        diagnostics.AddRange(cleanup);
        return new ConfigAssembly04Result(null, report, diagnostics);
    }

    private static ConfigAssembly04Result Failure(ConfigAssemblyReport04 report, ConfigDiagnostic04 diagnostic)
        => new(null, report, new[] { diagnostic });

    private static ConfigAssembly04Result Failure(ConfigAssemblyReport04 report, IReadOnlyList<ConfigDiagnostic04> diagnostics)
        => new(null, report, diagnostics);

    private static ConfigDiagnostic04 Diag(string code, string stage, IEnumerable<string> path, string message)
        => new(stage, code, path, message);

    private static ConfigRefusalException Refusal(string code, string stage, IEnumerable<string> path, string message)
        => new(Diag(code, stage, path, message));

    private sealed class ConfigRefusalException : Exception
    {
        public ConfigRefusalException(ConfigDiagnostic04 diagnostic)
        {
            Diagnostic = diagnostic;
        }

        public ConfigDiagnostic04 Diagnostic { get; }
    }
}
