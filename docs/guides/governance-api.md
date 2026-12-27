# Governance API

PRAXO-CORE (praxo-core, praxocore) uses a shared governance semantic shape:
**policy + explicit assembly tool scope + independent policy opt-out**.
This guide maps that shape to real source APIs, not a new cross-language facade.
It includes unreleased source changes; installed packages can lag these forms.
Consult the [migration guide](../project/release/migration-governance.md),
[registry status](../languages/registry-status.md), and the selected release's
contract binding before upgrading.

For the proposed same-definition/different-implementation approach, see
[Portable Configuration Design](../reference/portable-configuration.md).
Its config format and commands are not implemented by the source APIs below.

## Shared Behavior

| Choice | Meaning |
| --- | --- |
| Policy supplied | The policy still authorizes model/tool actions; scope is not authorization by itself. |
| Policy missing | Governed execution rejects unless its independent no-policy opt-out is explicit. |
| Scope missing | Invalid on a governed path; missing is not explicit empty and never means all tools. |
| None | Explicitly expose no tools; model-only execution still needs policy or its opt-out. |
| Named | Restrict exposure and invocation to the chosen names, subject to policy and other limits. |
| All registered | Capture registered names at assembly, including an empty set. Later registration cannot widen this set. |

Go source additionally treats provider Skills as untrusted user data unless the
host supplies matching `agent.SkillTrust.Approvals`
(`Name`/`Principal`/`Source`/`agent.SkillDigest`); see the
[governance migration](../project/release/migration-governance.md#skill-trust-go-source-released-in-2230-scope).
Approving a Skill changes instruction context only; it never grants tools or
bypasses Policy or approval. Other released Core Framework Implementations
currently expose no ordinary provider Skill injection API; `<skill.install>`
tool-call parsing in several implementations is generic tool-call syntax only,
not automatic Skill installation or system promotion. Any implementation that
adds provider Skills must use an equivalent default-untrusted boundary.

Opting out of policy does not supply a scope. Choosing all registered does not
disable policy. Neither choice disables approval, cancellation, call limits, or
other runtime checks. A selector or legacy allowlist can narrow a scope, not widen
it. Construct a new assembly to deliberately include newly registered names.

Snapshotting configuration is not deep-cloning the service graph. Models, tool
implementations, policy hooks, event sinks, callback targets, and service state
remain referenced according to the SDK's ownership model. Configuration/list and
metadata copies protect the effective execution configuration; they do not make
referenced services immutable or thread-safe. Some candidate APIs read mutable
options again at run preparation. Do not infer that every option is permanently
frozen at runner construction.

## Idiomatic Source Forms

In the following tables, `read` is an example tool name that the caller registers.
Set the indicated policy field as well as the scope. Entries are API fragments,
not standalone runnable programs. None/named/all are semantic choices, not a
requirement for identical class names or wire representations.

### Governed Primary Constructors

| SDK and entry | None / named / all registered | Policy and independent opt-out |
| --- | --- | --- |
| Go: `agent.New(opts)` or `agent.NewGoverned(opts)` | `opts.Scope = &agent.ToolScope{Mode: agent.ToolScopeNone}`; named: `Mode: agent.ToolScopeNamed, Names: []string{"read"}`; all: `Mode: agent.ToolScopeAllRegistered` | `opts.Policy`; `opts.AllowNoPolicy = true` |
| Python: `Agent(AgentOptions(...))` | `scope=ToolScope(ToolScopeMode.NONE)`; named: `ToolScope(ToolScopeMode.NAMED, ["read"])`; all: `ToolScope(ToolScopeMode.ALL_REGISTERED)` | `policy`; `allow_no_policy=True` |
| TypeScript: `new Agent(options)` | `scope: {mode: "none"}`; named: `{mode: "named", names: ["read"]}`; all: `{mode: "all-registered"}` | `policy`; `allowNoPolicy: true` |
| Java: `new Agent(options)` with `AgentOptions` | `options.scope = ToolScope.none()`; named: `ToolScope.named("read")`; all: `ToolScope.allRegistered()` | `options.policy`; `options.allowNoPolicy = true` |
| Rust: `Agent::new(options)` with `AgentOptions::new(model)` | `options.scope = Some(ToolScope { mode: ToolScopeMode::None, names: vec![] })`; named: `ToolScopeMode::Named` with `vec!["read".into()]`; all: `ToolScopeMode::AllRegistered` with `vec![]` | `options.policy`; `options.allow_no_policy = true` |
| C#: `new Agent(options)` with `AgentOptions` | `options.Scope = ToolScope.None()`; named: `ToolScope.Named("read")`; all: `ToolScope.AllRegistered()` | `options.Policy`; `options.AllowNoPolicy = true` |

These paths resolve governance at agent construction. The explicit mode is
significant: an unspecified mode or an empty named-mode list is not the none
mode. The legacy nonempty `AllowedTools` / `allowed_tools` / `allowedTools` input
can supply a named scope on these implementations; an empty legacy list does not
satisfy the explicit-scope requirement. Prefer the canonical scope control and do
not combine it with a nonempty legacy allowlist.

### Existing Candidate And Controls APIs

These SDKs retain their existing governed entry points. Their ordinary legacy
agent paths are not silently renamed or made equivalent by this guide.

| SDK and governed entry | None / named / all registered | Policy and independent opt-out |
| --- | --- | --- |
| Ruby: `Praxo::Candidate::Runner.new(options)` with `Praxo::Candidate::Options` | `options.allowed_tools = []`; named: `["read"]`; all: `options.all_registered_tools!`, or `allow_all_tools = true` with `allowed_tools = nil` | `options.policy`; `options.allow_no_policy = true` |
| PHP: `new Agent($options, $controls)` | `new ExecutionControls(toolScope: [])`; named: `toolScope: ['read']`; all: `new ExecutionControls(allowAllRegisteredTools: true)` | `$options->policy`; `allowWithoutPolicy: true` on controls |
| C: `px_candidate_agent_run` with `PxCandidateControls` and `PxAgentOptions` | None: `tool_scope_provided = true`, count zero; named: `tool_scope` and `tool_scope_count`; all: `allow_all_registered_tools = true` plus caller-supplied `registered_tools` and `registered_tools_count` | `options.authorize`; `controls.allow_without_policy = true` |
| C++: `praxo::candidate::Runner(options, controls)` | `ExecutionControls(std::vector<std::string>{})`; named: `ExecutionControls(std::vector<std::string>{"read"})`; all: `ExecutionControls(std::nullopt, false, true)` | `options.policy`; second controls constructor argument `allow_without_policy` |
| Swift: `CandidateRunner(options)` with `CandidateOptions` | `options.allowedTools = []`; named: `["read"]`; all: `options.allRegisteredTools()`, or `allowAllTools = true` with `allowedTools = nil` | `options.policy` or `options.policyHandler`; `options.allowNoPolicy = true` |
| Dart: `CandidateRunner(options)` with `CandidateOptions` | `scope: []`; named: `scope: ['read']`; all: `options.allRegisteredTools()`, or `allowAllRegisteredTools: true` with omitted `scope` | `policy`; `allowWithoutPolicy: true` |
| Julia: `Candidate.Runner(options)` with `Candidate.Options(base; ...)` | `scope=String[]`; named: `scope=["read"]`; all: `Candidate.all_registered_tools!(options)`, or `allow_all_tools=true` with `scope=nothing` | `base.policy`; `allow_no_policy=true` on candidate options |

The Ruby, Swift, Dart, and Julia helper methods capture names when called;
finish registration before calling them. Their all-tools boolean alternatives,
PHP controls, and C++ controls capture names at runner/agent assembly. Keep the
explicit scope absent when selecting the boolean all-registered form; combining
the two is a conflicting configuration, not a way to override scope.

**C is one-shot:** there is no persistent candidate runner constructor. Assembly,
validation, and copying the supplied name set happen at the direct
`px_candidate_agent_run` call, before execution callbacks. Its caller-supplied
registered-name list is not a framework registry or a wildcard dispatcher grant.

## Validation And Legacy Controls

Go, Python, TypeScript, Java, Rust, and C# reject invalid governed options at
construction. Ruby, Swift, Dart, and Julia perform governance validation during
run preparation. PHP and C++ can reject malformed/conflicting controls in their
controls constructors and check missing policy/scope at run preparation. C checks
at direct run entry. Handle errors at the applicable boundary; identical error
timing, exception classes, or byte-identical APIs are not promised.

Legacy `RequirePolicy` / `require_policy` / `requirePolicy` and corresponding
`RequireToolScope` / `require_tool_scope` / `requireToolScope` flags remain real
source controls. Governed paths do not need them to enable their default checks.
Do not combine a require-policy flag with a no-policy opt-out, or use a
require-scope flag to contradict an all-registered alternative. SDKs can reject
these combinations at different boundaries. Use one clear governance form.

Intentional legacy entries include Go `NewLegacy`, Python `legacy=True` or
`governed=False`, TypeScript `legacy: true` or `governed: false`, Java
`AgentOptions.legacy(model)`, Rust `AgentOptions::legacy(model)`, C#
`new AgentOptions.Legacy(model)`, Ruby `Praxo::Agent::Runner`, PHP's one-argument
`new Agent($options)`, C `px_agent_run`, C++ `praxo::Agent`, Swift
`Agent(AgentOptions)`, Dart `runAgent`, and Julia `Agent(AgentOptions)`.
Their permissive behavior is deliberate migration behavior, not the governed
default and not a recommended substitute for choosing policy and scope.

## Migration And Evidence

1. Identify the actual entry point and installed release, not just the language.
2. Register tools, supply a policy, and select none, named, or all registered.
3. Use the independent no-policy opt-out only when intentionally accepting that
   responsibility. Remove conflicting legacy controls rather than relying on
   precedence.
4. Reassemble to include new names. Test missing versus explicit empty, policy
   denial, late registration, and mutation during callbacks in the consumer.
5. Verify the packaged release separately. These source changes are unreleased;
   this page does not claim production-wide uniform APIs or published artifacts.

Reported runtime evidence is narrower than source review: the final Java
governance regression (including response-schema isolation), conformance/parity,
and API snapshot checks passed on JDK 25 using the existing local launcher
workaround after initial launcher timeouts. Swift evidence covers module
compilation only, not XCTest execution or runtime conformance. Historical
`internal/spec` counts may include cached results and are not a fresh guarantee
for the current working tree. A docs build validates documentation, not SDK
runtime behavior. See the [review corrections](../project/evaluation/sdk-deep-dive-2026-12.md#review-corrections)
and [test evidence taxonomy](../project/evaluation/test-and-evidence-taxonomy.md).

## Review Verification

These checks cover the current working-tree changes, not published packages.
Existing unsupported post-approval-hook vectors remain explicitly skipped where
the SDK lacks that seam; they are not counted as verified behavior.

| SDK | Focused regression entry | Result |
| --- | --- | --- |
| Go | `go test -count=1 ./pkg/agent/... ./internal/spec/...`, focused `-race` | Passed; run-entry policy validation, configuration snapshots and focused race checks |
| Python | `tests/test_governance.py`, adjacent runtime tests | Passed; source-options and public-options mutation isolation |
| TypeScript | `tests/governance.test.js`, adjacent runtime tests | Passed; private execution options and late-registration denial |
| Java | `AgentGovernanceSelfTest`, `conformance.Run`, `ApiSnapshot --check` | Passed on JDK 25, including nested response-schema isolation |
| Rust | `agent_governance_tests`, `tests/governance.rs`, `tests/governance_candidate.rs` | Passed; actual post-assembly registration cannot execute |
| C# | `Praxo.Tests`, `Praxo.Conformance`, API check | Passed; conflicts, absent registry, legacy-list normalization, configuration isolation |
| Ruby | `tests/candidate_test.rb`, `tests/candidate_metadata_test.rb` | Passed; assembly scope and classified capture failure |
| PHP | `tests/candidate.php`, native/conformance/API checks | Passed; required scope and explicit empty remain independent |
| C | candidate/core/execution/conformance CTest targets, API check | Passed on Windows; positive-count/null arrays reject and controls are copied |
| C++ | candidate/core/execution/conformance CTest targets, API check | Passed on Windows; existing assembly snapshot verified |
| Swift | module compilation, API check | Passed; XCTest/runtime conformance not run on this host |
| Dart | `test/run.dart`, candidate regressions, conformance/API check | Passed; assembly scope and classified capture failure |
| Julia | `test/runtests.jl`, conformance/API checks | Passed; assembly scope and classified capture failure |
