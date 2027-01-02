# Groovy Sample

Groovy consumes the Java Core classes. This is a sample, not an independent
contract implementation. Groovy adds no independent governance assembly and no
policy, tool-scope, or authorization path of its own; the Java Core `Agent`
resolves and enforces `requirePolicy`, `requireToolScope`, `ToolScope`, and
policy decisions.
The KELIVELA tool factory only implements the Java `Tool` interface and does not
broaden the governed tool set. The runnable sample uses explicit governed
`AgentOptions` with a policy and named tool scope, and checks allow and deny
paths with zero effects on denial. Sample source version `0.11.0` is bound to
`SPEC_VERSION` `0.5.0` and `java/v0.29.0`; no separate package.

- Host Core: [Java repository](https://github.com/axisvela/praxo-core-java) · [Java documentation](https://axisvela.github.io/praxo-core/languages/java/) · package `com.axisvela:praxo-core`
- Sample mirror: [axisvela/praxo-core-groovy](https://github.com/axisvela/praxo-core-groovy) (tutorials, examples, and reference applications)
- [`examples/`](examples/): runnable sample and examples README.

## Gradle

Groovy builds depend on the Java Core, not a separate Groovy package. Maven
Central `0.29.0`:

```groovy
dependencies {
    implementation 'com.axisvela:praxo-core:0.29.0'
}
```

Kotlin DSL: `implementation("com.axisvela:praxo-core:0.29.0")`.

`java/v0.29.0` is published on Maven Central. Download `praxo-core-0.29.0.jar`
from the [java/v0.29.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.29.0),
verify it against `SHA256.json`, and use
`implementation files('libs/praxo-core-0.29.0.jar')`. Maven Central `0.29.0` is
already published, so the local JAR is optional and does not resolve Maven
transitive dependencies. If using `flatDir`, also exclude `com.axisvela` from
`mavenCentral()` so the cached Maven module does not shadow `libs`.
The Java mirror release `v0.29.0` may carry the same assets when available.
