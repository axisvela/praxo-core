# OCaml Core Release Notes

## Unreleased

- Add the unreleased, opt-in `Praxo_candidate` module toward execution contract
  0.3.0: candidate options with omitted-versus-empty scope and independent
  Policy/tool-scope opt-outs, assembly-time all-registered name snapshots,
  per-entry validation and effective-configuration copying, and a finite
  error-boundary classifier with allowlisted `code`/`category`/`operation`
  `run.failed` projection and local native causes. The shipped permissive
  `Praxo_core` default, released API snapshots, and `SPEC_VERSION` remain
  unchanged. See `CANDIDATE.md`.

## 0.13.0 - 2026-12-04

Source tag `ocaml/v0.13.0`.

- Add the optional `Praxo_kelivela` transport-seam adapter for KELIVELA sandbox
  sessions, exposing `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and
  `fs.execute` tools with open, attach, and close lifecycle handling. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `ocaml/v0.12.0`.

- Use an OS CSPRNG for plugin tokens and bound plugin process reads.

## 0.11.1 - 2026-11-26

Source tag `ocaml/v0.11.1`.

- Replaced the Python process-plugin test fixture with a native OCaml fixture,
  removing the `conf-python-3` test dependency and Cygwin `python` lookup.
- Expanded the standalone package README and moved Current Limits to the end.
- Registry-package metadata no longer repeats `name` and `version`.

## 0.11.0 - 2026-11-26

Source tag `ocaml/v0.11.0`.

- Fixed multi-tool authorization to preflight every call before any effect.
- Fixed Gemini function-response names, provider text content blocks, plugin
  stderr draining and startup cleanup, MCP initialization/closed guards,
  subagent failure capture, root path grants, and duplicate-key JSON equality.
- Split the Core into responsibility modules under 500 lines each while
  preserving the public `Praxo_core` module.

## 0.10.0 - 2026-11-26

Source tag `ocaml/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `ocaml/v0.9.0`.

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.8.0 - 2026-11-15

Source tag `ocaml/v0.8.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.7.0 - 2026-11-15

Source tag `ocaml/v0.7.0`.

### Added

- Human-in-the-loop interrupts with `agent_interrupt_on`,
  `agent_on_interrupt_decision`, and `agent_on_interrupt`. Decisions support
  approve, edit, reject, and respond; edited arguments are authorized again.
- `agent_action_policy` receives the action kind, session, tool name, and
  arguments for argument-aware authorization.
- `agent_require_policy` rejects `run_agent` when no policy hook is configured.
- `agent_require_tool_scope` rejects `run_agent` when `agent_allowed_tools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.6.0 - 2026-11-13

Source tag `ocaml/v0.6.0`; the split repository prepares opam package
`praxo-core` 0.3.0.

### Added

- OpenTelemetry transport-seam sink with caller-supplied delivery.
- Retriever seam with `Document`, `Retriever`, and synchronous delegation helpers.

### Changed

- Kept all eleven shared vector groups, native tests, and source API/parity
  checks green for the release.