# C# Reference Applications

PRAXO-CORE embeds into a host application without replacing application-owned
identity, storage, review or business effects.

| Directory | Host | Purpose | Status |
| --- | --- | --- | --- |
| [`industrial-maintenance/`](industrial-maintenance/README.md) | ASP.NET Core + Blazor Server/SignalR | Tenant-scoped equipment telemetry, review-only maintenance drafts and approval; maintenance commands stay denied | Source implementation; local self-tests and build pass; CI job added |

The application uses the repository `Praxo.Core` source project because `0.15.1`
is not published on NuGet; the published `0.15.1` package carries the `0.3.0`
contract. The simulated gateway is not a fieldbus, OPC UA, MQTT or device
integration.

## Verify

```bash
dotnet build language/csharp/application/industrial-maintenance/IndustrialMaintenance.csproj -c Release
dotnet run --project language/csharp/application/industrial-maintenance/IndustrialMaintenance.csproj -c Release -- --test
```

See
[`../../../../docs/project/planning/ai-native-reference-applications.md`](../../../../docs/project/planning/ai-native-reference-applications.md)
for the AI-native acceptance criteria and candidate scenario map.
