# Reference Applications

Use these applications to see how PRAXO-CORE (praxo-core, praxocore) fits a real
application structure: tools, model calls, policy, host services, and a user-facing
task. Pick the host closest to your project, then follow its README for setup,
tests, and optional live-model commands.

These are reusable starting points, not finished hosted products. The tables
distinguish runnable/tested source paths from compile-only components and mobile
host sketches. Detailed run records and acceptance history live in
[application evidence](../project/evaluation/verification-applications.md) and
[delivery history](../project/status/delivery-history.md#reference-application-portfolio).

## Choose a Starting Point

- Web or business service: Spring Boot, Django, Rails, Laravel, Next.js, or ASP.NET Core below.
- Operations or edge integration: Go, Elixir/Erlang, Rust, C/C++, or PowerShell.
- Scientific or batch review: Julia, R, Fortran, MATLAB/Octave, or COBOL.
- A smaller teaching task: use the [tutorial catalog](tutorial-catalog.md) instead of a full application.

## Web and Business Applications {#web-and-business-applications}

| Language / host | Application source | What to explore | Current scope |
| --- | --- | --- | --- |
| Java / Spring Boot | [Service desk](https://github.com/axisvela/praxo-core/tree/main/language/java/application/service-desk), [commerce assistant](https://github.com/axisvela/praxo-core/tree/main/language/java/application/commerce-assistant) | Ticket drafts/review with JDBC, or catalog/cart/checkout review | Source and tests; service desk is the active validation path; hosted live-provider acceptance pending |
| Python / Django | [Service desk](https://github.com/axisvela/praxo-core/tree/main/language/python/application/django-service-desk) | Application-owned tickets, identity, drafts, and review | Source and local tests; end-to-end acceptance pending |
| Ruby / Rails | [Service desk](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/service-desk), [commerce assistant](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/commerce-assistant) | Active Record-backed review and commerce tools | Source implementations; evidence differs between the two paths |
| PHP / Laravel and Drupal | [Laravel editorial studio](https://github.com/axisvela/praxo-core/tree/main/language/php/application/ai-editorial-studio), [Drupal content copilot](https://github.com/axisvela/praxo-core/tree/main/language/php/application/drupal-content-copilot) | Model-written drafts and publication review | Source and local tests; Laravel has recorded CI/live runs; Drupal runtime unverified |
| TypeScript / Next.js | [Storefront](https://github.com/axisvela/praxo-core/tree/main/language/typescript/application/storefront) | App Router/BFF, draft orders, denied checkout | Source, local tests and build; end-to-end acceptance pending |
| C# / ASP.NET Core | [Industrial maintenance](https://github.com/axisvela/praxo-core/tree/main/language/csharp/application/industrial-maintenance) | Blazor/SignalR review with a simulated gateway | Source and local tests; end-to-end acceptance pending |
| JavaScript / TypeScript runtime | [Support chatbot](https://github.com/axisvela/praxo-core/tree/main/language/javascript/application/support-chatbot) | Review-only support flow using the TypeScript Framework Implementation | Source and local tests; shared-runtime application sample |
| Clojure / Java runtime | [Market risk review](https://github.com/axisvela/praxo-core/tree/main/language/clojure/application/market-risk-review) | Review-only market-risk workflow | Source and local tests; shared-runtime application sample |

PHP also retains a [content-review precursor](https://github.com/axisvela/praxo-core/tree/main/language/php/application/content-review).
The agent-driven editorial studio is the AI-native path; the precursor is useful
for studying host wiring.

## Operations and Edge Applications {#operations-and-edge-applications}

| Language / host | Application source | What to explore | Current scope |
| --- | --- | --- | --- |
| Go | [Cloud and DevOps agent](https://github.com/axisvela/praxo-core/tree/main/language/go/application) | HTTP/CLI, signal lookup, and remediation drafts | Source, tests, and recorded live-model run; historical dependency uses local module replace |
| Elixir / OTP | [Operations copilot](https://github.com/axisvela/praxo-core/tree/main/language/elixir/application) | Supervision, telemetry, and remediation review | Source tests and recorded live-model run; package acceptance tracked separately |
| Erlang / OTP | [Operations copilot](https://github.com/axisvela/praxo-core/tree/main/language/erlang/application) | Native OTP supervision and bounded tools | Source tests and recorded live-model run; source-runtime evidence |
| Rust | [Edge gateway](https://github.com/axisvela/praxo-core/tree/main/language/rust/application) | Application-owned gateway adapter and draft actions | Source, tests, and recorded live-model run; historical dependency uses a local path |
| C++ | [Industrial edge](https://github.com/axisvela/praxo-core/tree/main/language/cpp/application) | Device adapter and lifecycle boundaries | Source/static-library build; runtime acceptance pending |
| PowerShell / C# runtime | [FinOps review](https://github.com/axisvela/praxo-core/tree/main/language/powershell/application/finops-review) | Review-only operations tools | Source and local tests; uses the C# Framework Implementation |

## Native, Scientific, and Existing Hosts {#native-scientific-and-existing-hosts}

| Language / host | Application source | Current scope |
| --- | --- | --- |
| C | [Device diagnostics review](https://github.com/axisvela/praxo-core/tree/main/language/c/application/device-diagnostics-review) | Source/object compile; review-only component, no executable |
| COBOL | [Batch exception analysis](https://github.com/axisvela/praxo-core/tree/main/language/cobol/application) | Source and deterministic batch tests; no bundled live HTTP/TLS transport |
| D | [Portfolio risk review](https://github.com/axisvela/praxo-core/tree/main/language/d/application/portfolio-risk-review) | Source/object compile; review-only |
| Dart | [Field service review](https://github.com/axisvela/praxo-core/tree/main/language/dart/application/field-service-review) | Dart domain with Flutter boundary sketch; mobile runtime acceptance pending |
| Delphi / Free Pascal | [Tax review](https://github.com/axisvela/praxo-core/tree/main/language/delphi/application/tax-review) | Source/object compile; review-only |
| Fortran | [Weather simulation review](https://github.com/axisvela/praxo-core/tree/main/language/fortran/application/weather-simulation-review) | Source and local numerical tests; review-only |
| Haskell | [Policy simulation review](https://github.com/axisvela/praxo-core/tree/main/language/haskell/application/policy-simulation-review) | Source and local tests; review-only |
| Julia | [Scientific computing](https://github.com/axisvela/praxo-core/tree/main/language/julia/application) | Source tests and recorded live-model run; registry acceptance tracked separately |
| Kotlin / Java runtime | [Android field service review](https://github.com/axisvela/praxo-core/tree/main/language/kotlin/application/field-service-review) | Kotlin/JVM domain and Android host sketch; Android runtime acceptance pending |
| Lua | [Irrigation plan review](https://github.com/axisvela/praxo-core/tree/main/language/lua/application/irrigation-plan-review) | Source and local tests; review-only |
| MATLAB | [Signal trends review](https://github.com/axisvela/praxo-core/tree/main/language/matlab/application/signal-trends-review) | Shared source tested with Octave; native MATLAB runtime unverified |
| Nim | [Maintenance triage review](https://github.com/axisvela/praxo-core/tree/main/language/nim/application/maintenance-triage-review) | Source check; review-only |
| Objective-C | [Privacy review](https://github.com/axisvela/praxo-core/tree/main/language/objc/application/privacy-review) | Source/object compile; review-only |
| OCaml | [Architecture graph review](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/application/architecture-graph-review) | Source and local tests; review-only |
| Octave | [Signal trends review](https://github.com/axisvela/praxo-core/tree/main/language/octave/application/signal-trends-review) | Source and local tests; review-only |
| Perl | [Compliance tracking review](https://github.com/axisvela/praxo-core/tree/main/language/perl/application/compliance-tracking-review) | Source and local tests; review-only |
| R | [Retail demand and pricing](https://github.com/axisvela/praxo-core/tree/main/language/r/application) | Source and local tests; end-to-end acceptance pending |
| Scala / Java runtime | [Batch analytics review](https://github.com/axisvela/praxo-core/tree/main/language/scala/application/batch-analytics-review) | Source and local tests; no Spark integration |
| Swift | [iOS field service review](https://github.com/axisvela/praxo-core/tree/main/language/swift/application/field-service-review) | Domain source and SwiftUI host sketch; iOS runtime acceptance pending |
| V | [Release preflight](https://github.com/axisvela/praxo-core/tree/main/language/v/application/release-preflight) | Source check; review-only |
| Zig | [Gateway health review](https://github.com/axisvela/praxo-core/tree/main/language/zig/application/gateway-health-review) | Source/object compile; review-only component, no executable |

## Run and Adapt

1. Open the application's README and use its own dependency/install commands.
2. Run its deterministic tests before adding credentials or a live model.
3. Replace fixture tools with your application's services, preserving the policy and review boundaries.
4. Add deployment controls appropriate to the task using the [integration checklist](../guides/application-integration-checklist.md).

Framework Implementations and applications have different release scopes.
An application's pinned dependency can be older than the current framework
package. Use [registry status](../languages/registry-status.md) and the application's
tests when upgrading. For smaller examples, see [examples](examples.md) and the
[tutorial catalog](tutorial-catalog.md).
