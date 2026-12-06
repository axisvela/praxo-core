# C Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `c/v0.10.0`. The C11 Core exercises all eleven vector groups through a
public Core API for memory, events, checkpoints, policy, context, middleware, and
the agent loop. JSON remains the wire-level primitive; `partial` marks a surface
that is narrower than the corresponding Go type or provider integration.

The vector adapters call the public Core APIs; scripted models and echo tools
provide fixture setup only. The context API represents role/content text only,
so adapters reject rich messages rather than dropping their fields. The agent
options do not expose a tool registry or advertised tool list. Policy checks
are lexical and do not establish filesystem or symlink containment. The agent
loop has no cancellation token or callback-abort path, so it is bounded only by
step, token, and callback-error limits. `PxCallLimit` is per-run mutable state
without synchronization and must not be shared by concurrent runs. Fixture
coverage does not imply parity for these unrepresented capabilities.

| Go symbol | C symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `px_message_wire` | partial | P1 |
| `model.Request` | `px_agent_run` | partial | P1 |
| `model.Response` | `px_agent_run` | partial | P1 |
| `model.Usage` | `px_agent_run` | partial | P1 |
| `tool.Tool` | `px_agent_run` | partial | P1 |
| `tool.Registry` | `px_select_tools` | partial | P1 |
| `event.Event` | `px_sink_emit` | parity | P1 |
| `event.Sink` | `px_sink_new` | parity | P1 |
| `policy.Decision` | `px_path_check` | parity | P1 |
| `policy.PathChecker` | `px_path_checker` | partial | P1 |
| `memory.Store` | `px_memory_init` | parity | P1 |
| `memory.Record` | `px_memory_put` | parity | P1 |
| `checkpoint.Allowlist` | `px_checkpoint_init` | parity | P1 |
| `agent/context.ContextBudget` | `px_compact_context` | partial | P1 |
| `agent/context.EstimateTokens` | `px_estimate_tokens` | partial | P1 |
| `agent.Agent` | `px_agent_run` | partial | P1 |
| `agent.Options` | `px_agent_run` | partial | P1 |
| `agent.New` | `px_agent_run` | partial | P1 |
| `agent/stream.StreamPart` | `px_stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `px_parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `px_strip_toolcall` | parity | P1 |
| `toolcall.ParseInputJSON` | `px_extract_json` | partial | P1 |
| `tool/jsonschema.Schema` | `px_schema_validate` | partial | P1 |
| `plugin.ParseManifest` | `px_plugin_validate` | parity | P1 |
| `pkg/plugin/host/process.Host` | `px_plugin_process_start` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `px_call_limit_model` | partial | P1 |
| `agent/middleware.FallbackModel` | `px_fallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `px_pii_redact` | parity | P1 |
| `agent/middleware.StructuredOutput` | `px_apply_structured` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `px_select_tools` | parity | P1 |
| `agent/hitl.Interrupt` | `PxInterruptDecision` | parity | P2 |
| `agent/hitl.InterruptDecision` | `PxInterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `PxInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `PxAgentOptions.on_interrupt` | parity | P2 |

## Unreleased Execution Candidate

The candidate integration described here is an opt-in surface toward execution
contract 0.3.0, not shipped spec 0.3.0 acceptance. The released contract binding
and `SPEC_VERSION` remain 0.2.0, and the legacy `px_agent_run` permissive
default is unchanged. The candidate surface lives in `src/praxo_candidate.h`
and is compiled into the static library but is intentionally excluded from the
stable `include/` API, so `api/0.17.0.txt` and `api-snapshot.py --check` remain
untouched. The candidate target is declared only as
`PRAXO_CANDIDATE_SPEC_VERSION "0.3.0"`.

`language/c/tests/test_candidate.c` (`praxo-c-candidate-tests`) and
`language/c/tests/test_candidate_classification.c`
(`praxo-c-candidate-classification-tests`) exercise GOV-01 required Policy and
the `require_policy` override; GOV-02 omitted versus explicit empty scope and
zero-tool denial; GOV-03 assembly-time registered-name snapshot against later
widening; GOV-04 run-entry revalidation and frozen effective configuration under
source mutation during a run; and GOV-05 independent opt-outs that do not disable
existing Policy denial. Candidate classification preserves trusted catalog
identities, rejects multi-operation codes without usable context, retains causes
locally, exposes only the `{code, category, operation}` projection, and keeps
unsupported streaming, provider stream failure and stream delivery failure
distinct. These are native-test evidence, not requirement acceptance or
final-artifact consumer evidence.

C has no framework tool registry or advertised tool list, and its tool
invocation, result serialization and sink callbacks have no error channel.
`registered_tools` is a caller-supplied name snapshot, and several catalog
boundaries (`TOOL_INVOCATION_FAILED`, `TOOL_RESULT`, `SINK_DELIVERY_FAILED`,
deadline, and some hook failures) are available only through
`px_candidate_classify` for callers that own those boundaries. Service objects
remain shared caller-owned dependencies. Complete 0.3.0 native protocols,
EXEC-01 through EXEC-06, ERR-03, OBS-01, full exporter privacy, execution
deadlines, secondary-error storage and final-artifact consumers remain absent.
See `language/c/CANDIDATE.md` for migration, supported boundaries and remaining
behavior/evidence gaps. No shared wire, release binding, `SPEC_VERSION` or Go
package changes.
