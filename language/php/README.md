# PRAXO-CORE PHP Framework Implementation

**Native PHP Framework for PRAXO-CORE.** Build governed agents in PHP with tool
calling, policy hooks, human-in-the-loop approval, checkpoints, and execution
events.

PRAXO-CORE (also written praxocore) is the native PHP framework for governed
agent execution. This package is an in-process agent loop with memory,
middleware, JSON Schema validation, plugin manifests, and provider seams,
implemented with the PHP standard library.

Use it when an existing PHP application needs a governed model/tool loop without
adding a Python or Go sidecar. It is not an HTTP user agent, crawler, hosted
agent service, or model provider.

- `SPEC_VERSION`: `0.5.0`
- Framework version: `0.28.0`
- Registry: `axisvela/praxo-core` on Packagist (published index may lag source).
- Tier: core
- License: MIT
- Dependencies: none beyond the PHP standard library
- Runtime: use a patched PHP release. On Windows use `8.2.35-1`, `8.3.36-1`,
  `8.4.27-1`, `8.5.12-1`, or newer (Brotli 1.2.1, CVE-2026-111497)

## Get started

Install the package. The current source includes the complete runtime and
isolated packaging regressions.

```bash
composer require axisvela/praxo-core
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [PHP documentation](https://axisvela.github.io/praxo-core/languages/php/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Quickstart

```php
<?php

require __DIR__ . '/vendor/autoload.php';

use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\Session;
use Praxo\Core\StaticModel;

$model = new StaticModel('hello');
$agent = new Agent(new AgentOptions($model));
$result = $agent->run(new Session('demo'), 'hello');
echo $result->output;
```

Tools use the same options object:

```php
use Praxo\Core\FuncTool;
use Praxo\Core\ToolRegistry;

$registry = new ToolRegistry();
$registry->register(new FuncTool('echo', 'Echo arguments', static fn (array $args): array => $args));

$options = new AgentOptions($model);
$options->tools = $registry;
$options->maxSteps = 8;
$agent = new Agent($options);
```

## Examples

Runnable examples live under [`language/php/examples`](https://github.com/axisvela/praxo-core/tree/main/language/php/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/php/examples/event-sink) |

## Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices; reference applications are
portfolio integrations whose end-to-end acceptance remains in the roadmap.

### Scenario Tutorials

| Scenario | Tutorial |
| --- | --- |
| SE-08 API orchestration | [api-orchestration](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/api-orchestration) |
| OP-01 Internal service desk | [internal-service-desk](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/internal-service-desk) |
| OP-05 Recruiting match | [recruiting-match](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/recruiting-match) |
| Customer support | [customer-support](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/customer-support) |
| Customs reroute | [customs-reroute](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/customs-reroute) |
| Lead nurture | [lead-nurture](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/lead-nurture) |
| Localization draft | [localization-draft](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/localization-draft) |
| Public approval | [public-approval](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/public-approval) |
| Retail replenishment | [retail-replenishment](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/retail-replenishment) |
| Tender review | [tender-review](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/tender-review) |
| Copyright evidence | [copyright-evidence](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial/copyright-evidence) |

Index: [language/php/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [Laravel content review portal](https://github.com/axisvela/praxo-core/tree/main/language/php/application/content-review) | Source implementation; acceptance pending |
| [AI editorial studio](https://github.com/axisvela/praxo-core/tree/main/language/php/application/ai-editorial-studio) | Source implementation; acceptance pending |
| [Drupal content copilot](https://github.com/axisvela/praxo-core/tree/main/language/php/application/drupal-content-copilot) | Drupal module host; review-only node Q&A and revision drafts; publish denied; standalone tests pass; Drupal runtime unverified |

Index: [language/php/application](https://github.com/axisvela/praxo-core/tree/main/language/php/application).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Scope

The Core implements all eleven vector groups: toolcall, jsonschema, plugin,
checkpoint, event, memory, policy, stream, context, middleware, agent loop, and
human-in-the-loop interrupt decisions. Governed 0.4.0 delegation is implemented
by `Praxo\Core\Contract04\DelegationManager` and `DelegationNode`; the shared
`SubagentRequest`, `SubagentResult`, `SubagentTask`, and `SubagentRunner`
contracts remain the runner seam, and the legacy ungoverned `SubagentManager`
was removed. It includes a public API snapshot and
dependency-free tests. The package includes Composer autoload metadata and the optional
`Praxo\Core\Adapters\OpenAICompatible`, `Anthropic`, and `Gemini` adapters.

`maxParallelTools` and `batchToolInvoker` add caller-provided cooperative
parallel tool dispatch. The Core prepares and authorizes each call, then the
batch invoker owns execution and returns results in call order. The native test
uses PHP Fibers; the Core itself does not create threads.

PII middleware redacts model content strings, content-block text, historical
tool-call arguments, and tool results. By default, content-block
`imageUrl`/`data` fields and event-sink payloads remain unchanged;
`PiiBlockPolicy` applies explicit keep/drop/reject decisions to structured
fields, and `PiiRedactedSink` redacts copies of emitted event data without
mutating the original event or execution arguments. Regex rules are not a
complete DLP system. Provider and HTTP MCP header values reject line breaks and
invalid header names. Provider and event-sink HTTP responses are limited to
16 MiB; provider streams and HTTP MCP responses are limited to 64 MiB, including
error bodies.

## Adapters and integrations

<details>
<summary>Adapter and integration details</summary>

### Model Adapters

- `Praxo\Core\Adapters\OpenAICompatible` for OpenAI, DeepSeek, Kimi/Moonshot,
  and other OpenAI-compatible endpoints.
- `Praxo\Core\Adapters\Anthropic` for the Anthropic Messages API, including `generateStream` SSE reassembly.
- `Praxo\Core\Adapters\Gemini` for the Gemini generateContent API.

Each adapter accepts an injectable transport callable. `OpenAICompatible`
implements `StreamingModel`; `generateStream` sets `stream: true`, parses SSE,
reassembles content, fragmented tool calls, usage, and `finish_reason`, and
calls the delta callback. Pass a `streamTransport` returning raw SSE text, or
use `Agent::runStream`.

### MCP Client

`Praxo\Core\Adapters\MCPClient` implements a stdio JSON-RPC MCP session with
initialize, paginated tool listing, tool calls, timeouts, and cancellation
notifications. `StdioMCPTransport` starts a child process; tests can implement
`MCPTransport` directly.

### Harmovela Event Sink

`Praxo\Core\Adapters\HarmovelaSink` implements `EventSink` and posts to
`{baseUrl}/events`.

```php
use Praxo\Core\Adapters\HarmovelaSink;

$options->events = new HarmovelaSink('http://127.0.0.1:8790/aep/api');
```

The constructor also accepts `source`, `specVersion`, `transport`, `clock`, and
`timeout`. A 2xx status is success; other statuses throw `HARMOVELA_HTTP` with a
bounded body. The sink adds no authentication, retries, buffering, ordering, or
exactly-once delivery. Use HTTPS and filter sensitive event data first.

</details>

## Development

<details>
<summary>Build/test, layout, and release</summary>

### Build and test

```bash
php language/php/conformance/run.php
php language/php/conformance/run.php --check-api
php language/php/tests/run.php
composer validate --strict --no-check-publish
```

### Layout

- `src/` library (PSR-4 `Praxo\Core\`).
- `conformance/run.php` vector runner, API snapshot, and check mode.
- `tests/run.php` dependency-free core tests.
- `api/0.11.0.txt` checked-in public API snapshot.

### Release

Tag shape: `php/v0.28.0`. The tag targets `SPEC_VERSION` `0.5.0`. See
[CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

</details>

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/php/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/php/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/php/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/php/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/php/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/php/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/php/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Packagist](https://packagist.org/packages/axisvela/praxo-core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-php) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- X: <https://x.com/axisvela>
- Weibo: <https://weibo.com/u/1936025761>
- LinkedIn: <https://www.linkedin.com/company/axisvela/>
- Facebook: <https://www.facebook.com/profile.php?id=61596905732406>
- YouTube: <https://www.youtube.com/@axisvela>
- Discord: <https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions: <https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues: <https://github.com/axisvela/praxo-core/issues>
- Documentation: <https://axisvela.github.io/praxo-core/>
- Architect: <https://axisvela.architect.pub>
