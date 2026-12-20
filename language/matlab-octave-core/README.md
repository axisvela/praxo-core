# PRAXO-CORE MATLAB/Octave shared core

Shared implementation used by the MATLAB and Octave packages. It is not a
standalone package; use the MATLAB or Octave registry entry.

PRAXO-CORE (also written praxocore) is an embeddable, MIT-licensed agent framework. This is shared MATLAB/Octave implementation source, not a standalone package.

## Service authentication

The shared service authentication sample provides a principal struct, an
injectable introspection authenticator, and a revocation client for RFC 7662
and RFC 7009.

- Module path: `language/matlab-octave-core/+praxo_service/`
- Tests: `language/matlab-octave-core/tests/test_service_auth.m`
- Transport seam: function handle `(url, form, authorization)` returning
  `struct('status', ..., 'body', ...)`; pass `''` for no authorization header.

Run from the repository root:

```bash
octave-cli --eval "addpath('language/matlab-octave-core'); addpath('language/matlab-octave-core/tests'); test_service_auth"
```

Verified under GNU Octave 11.3.0 with the existing `D:\dev` toolchain; the
shared test prints `test_service_auth passed`. Native MATLAB runtime remains
unavailable and unverified.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for MATLAB/Octave shared core.

### Scenario Tutorials

No language-specific tutorial slices are recorded yet. See the [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/).

### Reference Applications

No accepted end-to-end reference application is recorded for this language yet. Candidate goals are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Default HTTP Transport

Provider adapters and event sinks use a shared default transport. Under Octave
with a Java runtime (`usejava('jvm')`), it sends raw JSON request bodies with
`HttpURLConnection`, rejects redirects, enforces the request timeout, and reads
responses incrementally with a 16 MiB normal / 64 MiB SSE limit and 64 KiB error
diagnostics; if no JVM is available the default fails clearly and requires an
injected transport. Under MATLAB it uses `webwrite` with raw JSON request bodies
and raw text responses parsed once through the framework JSON codec; MATLAB
`webwrite` does not provide mid-download abort or framework-controlled redirect
rejection, so callers needing those controls must inject a bounded transport.
Under Octave, SSE lines are delivered incrementally to delta callbacks within
the 64 MiB stream limit and a 1 MiB pending-line cap. Under MATLAB, `webwrite`
still buffers the complete response before parsing and delta callbacks. Native
MATLAB runtime verification remains pending.

## Optional Java Process Host

`praxo.PluginProcess` uses Java `ProcessBuilder`, not Octave `popen2`. A working
JVM (`usejava('jvm')`) is required. Windows Octave 11.3 is locally verified;
MATLAB runtime verification remains pending.

```matlab
config = struct('plugin_id', 'com.example.echo', 'path', 'python', ...
    'args', {{'path/to/plugin.py'}});
host = praxo.PluginProcess(config);
cleanup = onCleanup(@() host.stop());
response = host.invoke('tool.provider', 'echo', '{"text":"hi"}', 5);
```

The token is generated with Java UUID and supplied through the child environment
and each request, never through command arguments. Stderr is discarded separately
from protocol output. Calls validate response ID/version and limit response size.
A response timeout terminates the child and marks the host inactive. This initial
text-payload adapter does not implement the protocol's cancel-before-kill flow,
binary payloads, or concurrent calls; do not treat it as full host parity.

`config.start_timeout` optionally sets the health-check timeout in seconds
(default 10). Invocation timeouts default to 30 seconds and must be positive,
finite scalars. Remote call errors use `praxo:pluginCall` and leave the host
active. Malformed responses, output closure, child exit, and response timeouts
terminate the child and make subsequent calls fail until a new host is created.
`stop` is idempotent, requests shutdown, waits briefly, and forcibly terminates
an unresponsive process. Constructor failures also clean up the child and pipes.


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/)
- Examples: no language-specific examples recorded yet.
- Scenario tutorials: no language-specific slices recorded; see the [tutorial catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/).
- Reference applications: no language-specific accepted end-to-end application recorded; see the [tutorial catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/).
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/matlab-octave-core/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/matlab-octave-core/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/matlab-octave-core/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: shared source
- Community: [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

