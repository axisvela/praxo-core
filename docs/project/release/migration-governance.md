# Governed Defaults Migration

**Status:** active source contract, 2026-12-25. The governed defaults introduced
in `0.3.0` continue in the active `SPEC_VERSION` `0.5.0` (retaining `0.3.0`/`0.4.0` governance semantics); published packages may
still implement an older contract. Pin a version before upgrading. See
[Execution Contract 0.4.0](../../reference/contract-0-4.md),
[Execution Contract Evolution](../../reference/contract-evolution.md) and
[Execution Errors](../../reference/execution-errors.md).

The migration has two shapes: a governed default plus an explicit escape that
keeps the previous permissive behavior. The escape is temporary, not a target
design.

## 0.4.0 Additions

- **GOV4:** public Agent paths verify final tool target/arguments, immutable
  approval snapshots, explicit HITL edit reauthorization and matching history;
  policy backend errors fail closed with zero effects. All 31 Core
  implementations are bound to contract `0.4.0`; MATLAB shares core code
  exercised under GNU Octave 11.3.0 and native MATLAB remains unverified.
- **CONFIG4 / MCP4:** declarative portable configuration is active in its
  declared scope with 31 public release claims across all Core implementations;
  Go, Python, TypeScript and Java expose public native entry points, while the
  12 Bridge/Sample snapshots are `notClaimedBy`. Legacy `0.3.0` loaders remain
  `0.3.0`-only and reject `0.4.0` documents. Present optional MCP binding
  mismatches reject even when optional, nested non-finite numbers reject, and
  extension activation waits for preflight.
- **DELEG4:** explicit governed delegation managers enforce inherited policy,
  narrowed frozen scopes, shared `childRuns`/`modelCalls`/`toolCalls` budgets,
  immutable depth and cancellation without refunding started work. This is
  the legacy ungoverned named `SubagentManager` managers were removed on
  2026-12-30 from Go and 14 language implementations; shared DTOs and the 16
  synchronous-helper-only implementations remain documented and are not
  automatically governed.
- **Distribution:** all 31 current Core source tags and the 12 Bridge/Sample
  snapshot tags exist on origin. Go module `v2.26.0`, PyPI `0.29.0` and npm
  `0.29.0` are published; Java source tags through `java/v0.29.0` were built
  and Maven Central now publishes `0.29.0` (verified 2027-01-01). Historical tags and release notes retain their
  recorded versions. Planned implementations remain without release bindings.
- **0.5.0 source tags created 2027-01-01:** the 14 implementations that removed
  legacy `SubagentManager` after their last published tags received source tags
  for the next 0.x minor source version without rewriting any published API
  snapshot: Python/TypeScript/Java `0.29.0`, Rust `0.28.0`, C# `0.26.0`,
  PowerShell `0.22.0`, PHP `0.28.0`, Swift `0.25.0`, D `0.23.0`, Dart `0.23.0`,
  Delphi `0.24.0`, Elixir `0.27.0`, Ruby `0.27.0`, and V `0.23.0`. Patch tags
  `csharp/v0.26.1`, `dart/v0.23.1`, `elixir/v0.27.1`, `lua/v0.24.1`,
  `perl/v0.23.1` and `r/v0.28.1` supersede release-gate failures without moving
  any immutable tag. Published versioned snapshots remain immutable.

## Go

- `agent.New` is governed: a Policy is required unless `AllowNoPolicy` is set,
  and an explicit `Scope *agent.ToolScope` is required.
- `agent.NewLegacy` keeps the previous permissive behavior.
- `ToolScopeAllRegistered` snapshots names at assembly; `ToolScopeNone` exposes
  zero tools; `ToolScopeNamed` must reference registered tools.
- Directly constructed `agent.Agent` values are rejected at run entry.
- `internal/governance.ClassifyError` is an internal reference classifier, not a
  public API.
- `agent.ErrPolicyDenied` identifies Policy deny decisions and classifies as
  `AGENT_POLICY_DENIED` through `agent.ClassifyError`.

### Skill trust (Go source, released in `2.23.0` scope)

- Provider `Skills` are untrusted by default. Unapproved skills are emitted as
  user data with `praxo.skill-data/v1` provenance (`trust: untrusted`, source
  `skills-provider`, id/name) and never enter system instructions.
- `agent.SkillTrust.Approvals` binds exact `agent.Skill` content by
  `Name` + `Principal` + `Source` + `agent.SkillDigest(skill)` (SHA-256 over
  length-prefixed UTF-8 Name/Description/Content). Only matching non-empty
  bindings enter a system block.
- `LegacyPromoteUnapproved: true` is the explicit migration switch for the old
  system-prompt promotion behavior; it does not change tool scope or Policy.
- Approval entries are snapshotted per run; removing `Agent.SkillTrust`
  approvals affects the next run. A 2026-12-27 source inventory found no
  ordinary provider Skill injection API or equivalent system-promotion path
  in the other 30 released Core implementations. Tool-call parsing of
  `<skill.install>` in Go, Python, TypeScript, Java, Rust and C is generic
  tool-call syntax only; it does not register tools or promote Skill text.
  Any implementation that adds provider Skills must adopt an equivalent
  default-untrusted boundary; no cross-language Skill trust claim is made.

## Python

- `AgentOptions` is governed unless `legacy=True`.
- `scope=ToolScope(ToolScopeMode.NONE | NAMED | ALL_REGISTERED)` and
  `allow_no_policy=True` select the scope and the independent policy opt-out.
- `praxo.classify_error` / `ErrorClass` classify typed exceptions.

## TypeScript

- `AgentOptions` is governed unless `legacy: true`.
- `scope: { mode: "none" | "named" | "all-registered", names }` and
  `allowNoPolicy` select the scope and policy opt-out.
- `classifyError` / `ErrorClass` classify known codes and boundary fallbacks.

## Rust

- `AgentOptions::new` is governed; `AgentOptions::legacy(model)` keeps the old
  behavior.
- `ToolScope { mode, names }` and `allow_no_policy` select the scope and policy
  opt-out.
- `classify_error` / `ErrorClass` classify inventoried codes and boundaries.

## Java

- `AgentOptions` is governed; `AgentOptions.legacy(model)` keeps the old behavior.
- `ToolScope.none()`, `ToolScope.named(...)` or `ToolScope.allRegistered()` and
  `allowNoPolicy` select the scope and policy opt-out.
- `ErrorClassifier.classify` / `ErrorClass` classify known codes and boundaries.

## C#

- `AgentOptions` is governed; `AgentOptions.Legacy(model)` keeps the previous
  behavior.
- `ToolScope.None()`, `ToolScope.Named(...)` or `ToolScope.AllRegistered()` and
  `AllowNoPolicy` select the scope and policy opt-out.
- `ErrorClassifier.classify` / `ErrorClass` classify known codes and boundaries.

## Rules

- A configured Policy is still called when the policy opt-out is set; the opt-out
  only permits absence.
- `none` means zero tools; `named` requires registered tools; `all-registered`
  snapshots names at assembly.
- Do not combine legacy `AllowedTools` / `allowed_tools` with the new scope.
- Direct construction and legacy constructors are migration escapes, not targets.
- Error classification preserves identity; it does not claim uniform native
  exception behavior across SDKs.
