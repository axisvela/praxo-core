# Governance Vectors v1 Proposal (Archived Historical Review)

**Status:** superseded by the active `0.4.0` component fixture. The fixture was
promoted to [../../contract-0.4.0/governance.json](../../contract-0.4.0/governance.json)
(`status: active`) and the normative active component specification is
[../../contract-0.4.0/README.md](../../contract-0.4.0/README.md). This review was
archived from the retired `spec/proposals/governance/README.md` path on
2026-12-27. The historical proposal narrative below is retained for provenance
only and does not describe current fixture status.

## Historical Proposal Narrative

Target contract was `0.4.0` (base `0.3.0` at proposal time). The activation review
coordinated contract catalog, runner inventories, parity rows, error-catalog
bindings, release bindings and docs before activation; the `on-tool-call` seam
remains Go-only, and declarative delegation narrowing, shared budgets and immutable
depth are now specified and accepted in the active `0.4.0` governed-delegation
component rather than pending `DELEG-02` approval.

## Adjudication

The proposal resolves the GOV-01 split recorded in the internal conformance
mapping:

1. **Common approval integrity is an observable behavior, not a hook name.**
   Approved tool calls MUST execute the host-approved target and arguments or
   fail closed with `AGENT_APPROVAL_DENIED` and zero tool effects. A host
   approval callback that mutates a mutable interrupt call after approving is
   the common probe (`approvalCallbackPatch`); its accepted outcomes are
   `fail-closed` (`AGENT_APPROVAL_DENIED`, zero tool calls) or
   `approved-original-once` (only the original approved arguments execute
   once). Implementations with immutable/value semantics use equivalent
   owned-snapshot evidence; they must not claim this vector as passed by
   skipping it.
2. **`on-tool-call` is a Go-only optional seam.** The post-approval
   `Options.Hooks.OnToolCall` vector applies only to Go in this proposal.
   Other implementations declare the seam unsupported with a reason and supply
   their common approval-integrity evidence instead.
3. **Trust and delegation negatives stay separate from tool-governance
   vectors.** Memory role and queued-cancel are Go reference evidence already
   present in source tests. The [0.4.0 record](README.md) now records delegation
   scope narrowing, shared count budgets and immutable depth as active
   `spec/contract-0.4.0/delegation.json` requirements. The counts above describe
   the historical proposal stage; current acceptance is tracked by the active
   component fixtures and release bindings.

## Vectors

`spec/contract-0.4.0/governance.json` is the promoted active fixture (this
proposal originally used `v1.json`). `scope: common` vectors are required for
every implementation that claims governed tool execution; `requiresSeam:
on-tool-call` vectors apply only where the declared seam is supported.
`negativeCases` records the non-tool trust/lifecycle cases and their evidence
status.

## Activation Gate

Before this proposal becomes active:

1. Go, Python, TypeScript, and Java must execute the common vectors through
   their real Agent paths with the same observable results.
2. The contract catalog, runner inventories, parity rows, error-catalog
   bindings, release bindings, and bilingual docs must change in one
   coordinated contract review.
3. `SPEC_VERSION` advances to `0.4.0` only in that review; this proposal does
   not authorize candidate defaults or published-artifact claims.
