# Octave Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Source `0.11.0` is unreleased; the planned tag `octave/v0.11.0` has not been
created. The published source release and Octave Packages remain `0.9.0`.
The shared native Core implementation passes
all eleven vector groups and the public API snapshot under GNU Octave 11.3.0;
The MATLAB runtime is outside this package. `partial` marks a surface that
covers the vector behavior and common path but not every optional Go hook or
provider adapter. The agent integrates opt-in PII redaction, structured output,
call limits, and tool selection; fallback models are supported.

| Go symbol | Octave symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.message` | parity | P1 |
| `model.Request` | `praxo.request` | parity | P1 |
| `model.Response` | `praxo.response` | parity | P1 |
| `model.Usage` | `praxo.usage` | parity | P1 |
| `tool.Tool` | `praxo.tool` | parity | P1 |
| `tool.Registry` | `praxo.agent_options` | partial | P1 |
| `event.Event` | `praxo.event` | parity | P1 |
| `event.Sink` | `praxo.event_new` | parity | P1 |
| `policy.Decision` | `praxo.decision` | parity | P1 |
| `policy.PathChecker` | `praxo.path_checker` | parity | P1 |
| `memory.Store` | `praxo.memory_store` | parity | P1 |
| `memory.Record` | `praxo.memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.checkpoint_new` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo.agent_run` | parity | P1 |
| `agent.Options` | `praxo.agent_options` | parity | P1 |
| `agent.New` | `praxo.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `praxo.validate_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.pii_redact` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.tool_selection` | parity | P1 |

| `agent/hitl.Interrupt` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.agent_run` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo.agent_options` | parity | P2 |

## Execution 0.3.0 Candidate

`language/octave/+praxo` adds an unreleased, opt-in candidate over the shipped
`0.2.0` binding. It does not change `SPEC_VERSION`, `VERSION`, the released API
snapshot, or the default permissive `praxo.agent_run` path. Candidate version
`0.12.0` and target contract `0.3.0` are reported by `praxo.candidate_version`.
The candidate is assembled by `praxo.candidate_agent` and entered through
`praxo.candidate_run`; both can throw the classified candidate failure
described by `praxo.candidate_failure`.

Candidate surface (opt-in, unreleased):

- Controls and scope: `praxo.execution_controls`, `praxo.candidate_agent`, `praxo.candidate_version`, `praxo.candidate_specs`, `praxo.candidate_tool_allowed`.
- Governed entry and loop: `praxo.candidate_run`, `praxo.candidate_execute`.
- Failure and projection: `praxo.candidate_failure`, `praxo.candidate_registry`.

GOV-01 through GOV-05 and ERR-01/ERR-02 are implemented for the candidate
boundaries covered by `language/octave/tests/test_candidate.m`. Candidate
projection exposes only `code`, `category` and `operation`; native causes are
kept in a local in-process registry. Unsupported streaming is distinct from
stream delivery failure and provider stream failure. The candidate is not an
Octave acceptance claim for contract `0.3.0`; see `language/octave/CANDIDATE.md`.

## Optional Process Host

`praxo.PluginProcess` is a Java-backed text-payload host. Windows Octave tests
cover echo, remote denial, timeout termination, and stop. Cancel-before-kill,
binary payloads, and concurrent calls are not implemented; this is partial
process-host support, not full protocol parity.
