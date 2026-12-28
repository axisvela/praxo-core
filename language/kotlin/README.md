# Kotlin Sample

Kotlin consumes the Java Core classes. This is a sample, not an independent
contract implementation. Sample source version `0.11.0` is bound to
`SPEC_VERSION` `0.4.0` and `java/v0.28.0`; no separate package is published.

- Host Core: [Java repository](https://github.com/axisvela/praxo-core-java) · [Java documentation](https://axisvela.github.io/praxo-core/languages/java/) · package `com.axisvela:praxo-core`
- Sample mirror: [axisvela/praxo-core-kotlin](https://github.com/axisvela/praxo-core-kotlin) (tutorials, examples, and reference applications)
- [`examples/`](examples/): runnable sample and README.

## Gradle

Kotlin builds depend on the Java Core, not a separate Kotlin package. Maven
Central `0.20.0`:

```kotlin
dependencies {
    implementation("com.axisvela:praxo-core:0.20.0")
}
```

Groovy DSL: `implementation 'com.axisvela:praxo-core:0.20.0'`.

`java/v0.27.0` is not on Maven Central yet. Download `praxo-core-0.27.0.jar`
from the [java/v0.27.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.27.0),
verify it against `SHA256.json`, and use
`implementation(files("libs/praxo-core-0.27.0.jar"))` or a
`flatDir { dirs("libs") }` repository with `com.axisvela:praxo-core:0.27.0`.
The Java mirror release `v0.27.0` carries the same assets when available.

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
