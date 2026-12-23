# Governed Defaults Migration

**Status:** active source contract, 2026-12-05. These defaults are active in
`SPEC_VERSION` `0.3.0`; published packages may still implement `0.2.0`. Pin a
version before upgrading. See
[Execution Contract Evolution](../../reference/contract-evolution.md) and
[Execution Errors](../../reference/execution-errors.md).

The migration has two shapes: a governed default plus an explicit escape that
keeps the previous permissive behavior. The escape is temporary, not a target
design.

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

### Skill trust (Go source, unreleased)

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
  approvals affects the next run. Other Framework Implementations remain on
  their existing Skill paths until mapped.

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
