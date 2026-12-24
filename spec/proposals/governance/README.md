# Governance Vectors v1 Proposal

**Status:** proposed; not an active contract group. Target contract: `0.4.0`.
Base active contract: `0.3.0`. This proposal does not activate `SPEC_VERSION`,
change release bindings, or make `spec/testdata/governance-candidate.json` a
normative group.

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
   present in source tests. The [0.4.0 candidate](../0.4.0/README.md) now
   specifies delegation scope narrowing, shared count budgets and immutable
   depth. Native and packaged acceptance remain pending; specification-model
   traces are not framework enforcement. DELEG-02 still requires a named
   consumer before expanding public delegation APIs.

## Vectors

`v1.json` contains the proposed vector fixture. `scope: common` vectors are
required for every implementation that claims governed tool execution;
`requiresSeam: on-tool-call` vectors apply only where the declared seam is
supported. `negativeCases` records the non-tool trust/lifecycle cases and
their evidence status.

## Activation Gate

Before this proposal becomes active:

1. Go, Python, TypeScript, and Java must execute the common vectors through
   their real Agent paths with the same observable results.
2. The contract catalog, runner inventories, parity rows, error-catalog
   bindings, release bindings, and bilingual docs must change in one
   coordinated contract review.
3. `SPEC_VERSION` advances to `0.4.0` only in that review; this proposal does
   not authorize candidate defaults or published-artifact claims.
