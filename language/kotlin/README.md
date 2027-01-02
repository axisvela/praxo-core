# Kotlin Sample

Kotlin consumes the Java Core classes. This is a sample, not an independent
contract implementation. Sample source version `0.11.0` is bound to
`SPEC_VERSION` `0.5.0` and `java/v0.29.0`; no separate package is published.

- Host Core: [Java repository](https://github.com/axisvela/praxo-core-java) · [Java documentation](https://axisvela.github.io/praxo-core/languages/java/) · package `com.axisvela:praxo-core`
- Sample mirror: [axisvela/praxo-core-kotlin](https://github.com/axisvela/praxo-core-kotlin) (tutorials, examples, and reference applications)
- [`examples/`](examples/): runnable sample and README.

## Gradle

Kotlin builds depend on the Java Core, not a separate Kotlin package. Maven
Central `0.29.0`:

```kotlin
dependencies {
    implementation("com.axisvela:praxo-core:0.29.0")
}
```

Groovy DSL: `implementation 'com.axisvela:praxo-core:0.29.0'`.

`java/v0.29.0` is published on Maven Central. Download `praxo-core-0.29.0.jar`
from the [java/v0.29.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.29.0),
verify it against `SHA256.json`, and use
`implementation(files("libs/praxo-core-0.29.0.jar"))`. Maven Central `0.29.0` is
already published, so the local JAR is optional and does not resolve Maven
transitive dependencies. If using `flatDir`, also exclude `com.axisvela` from
`mavenCentral()` so the cached Maven module does not shadow `libs`.
The Java mirror release `v0.29.0` may carry the same assets when available.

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
