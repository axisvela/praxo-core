# Kotlin Sample

Kotlin consumes the Java Core classes. This is a sample, not an independent
contract implementation. Sample source version `0.11.0` is bound to
`SPEC_VERSION` `0.4.0` and `java/v0.27.0`; no separate package is published.

- Host Core: [Java repository](https://github.com/axisvela/praxo-core-java) · [Java documentation](https://axisvela.github.io/praxo-core/languages/java/) · package `com.axisvela:praxo-core`
- Sample mirror: [axisvela/praxo-core-kotlin](https://github.com/axisvela/praxo-core-kotlin) (tutorials, examples, and reference applications)
- [`examples/`](examples/): runnable sample and README.

## Governance

Kotlin has no independent governance assembly. `AgentOptions`, `Agent`, tool
scope, and policy enforcement are the Java Core types, so GOV-01 through GOV-05
are inherited unchanged. The field-service application only sets
`allowedTools`, `policy`, `requirePolicy`, and `requireToolScope` directly; it
does not remap or relax them.

## Reference Applications

| Application | Status |
| --- | --- |
| [Android field service review](application/field-service-review) | Kotlin/JVM domain + Android host sketch; deterministic tests; no Android SDK/emulator acceptance |
