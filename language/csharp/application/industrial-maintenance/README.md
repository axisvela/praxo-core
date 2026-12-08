# Industrial Maintenance Review (ASP.NET Core + Blazor Server)

An AI-native industrial maintenance reference application. An authenticated
analyst reviews a tenant-scoped equipment snapshot; the agent reads telemetry,
drafts a maintenance recommendation and creates a review-only work order. A
separate reviewer approves or rejects the draft. The agent never executes a
maintenance command.

## Why this scenario?

- **Selection basis:** industrial and enterprise .NET hosts already own
  equipment data, identity, approvals and maintenance records.
- **Demonstrated fit:** ASP.NET Core endpoints, Blazor Server UI, a SignalR
  telemetry hub, a simulated equipment gateway, tenant-scoped policy and
  review-only persistence.
- **Choose when:** adding a governed maintenance-review step to an existing
  industrial or asset-management application.
- **Do not choose when:** a fixed rules engine already closes the work order, or
  the host cannot keep device commands behind its own approval.

## Governance boundaries

- The model proposes; it cannot approve or execute maintenance.
- `execute_maintenance` is registered but always policy-denied.
- The agent can read a tenant-scoped snapshot and create a review-only draft.
- Review requires a reviewer identity in the same tenant, a pending draft and a
  valid decision. The creator cannot review their own draft.
- Repeating the same review decision with the same idempotency key returns the
  existing result; a different decision returns `409`.
- Draft and audit writes share one file-store write.
- The SignalR hub broadcasts only a simulator tick, never tenant equipment data.

Bearer tokens are demo credentials read from the environment. They are not
production authentication, key management or an SSO integration.

## Run

```bash
export INDUSTRIAL_ANALYST_TOKEN="$(openssl rand -hex 16)"
export INDUSTRIAL_REVIEWER_TOKEN="$(openssl rand -hex 16)"
export INDUSTRIAL_OTHER_TOKEN="$(openssl rand -hex 16)"
dotnet run --project language/csharp/application/industrial-maintenance/IndustrialMaintenance.csproj \
  -c Release --urls http://127.0.0.1:5080
```

The default data file is `./data/store.json`; override it with
`INDUSTRIAL_DATA_DIR`. The Blazor dashboard is at `/`. The API uses
`Authorization: Bearer <token>` and an optional `Idempotency-Key`.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/api/health` | Health probe |
| `GET` | `/api/equipment` | Tenant equipment snapshots; optional `?id=` |
| `POST` | `/api/maintenance` | Create a review-only maintenance draft |
| `GET` | `/api/drafts` | Tenant drafts |
| `POST` | `/api/review` | Approve or reject a pending draft |
| `POST` | `/hubs/telemetry/negotiate` | SignalR telemetry hub negotiation |

`POST /api/maintenance` accepts `{ equipmentId, prompt }`.
`POST /api/review` accepts `{ draftId, decision, note? }`.

## Build and test

```bash
dotnet build language/csharp/application/industrial-maintenance/IndustrialMaintenance.csproj -c Release
dotnet run --project language/csharp/application/industrial-maintenance/IndustrialMaintenance.csproj -c Release -- --test
```

The self-test starts the real ASP.NET Core app on loopback and 28 checks cover
health, Blazor dashboard rendering, bearer authentication, draft creation,
policy-denied maintenance commands with zero effects, tenant isolation,
idempotent creation, self-review denial, SignalR negotiation, persistence after
restart, and a loopback OpenAI-compatible provider path through the real adapter.

## SDK version

This source application references the repository `Praxo.Core` project at
`0.15.1` / contract `0.3.0`. Published NuGet `Praxo.Core@0.14.0` retains the
`0.2.0` contract and does not provide the governed defaults used here.

## Evidence limits

Deterministic fixture model and equipment snapshots, a simulated gateway, a
loopback OpenAI-compatible provider self-test and a local file-backed store.
SignalR publishes only a simulator tick. There is no hosted provider, real OPC
UA, MQTT, Modbus, socket, device SDK, hardware effect, production database, SSO,
independent consumer or portfolio acceptance. The application is
not a safety-certified industrial control system.
