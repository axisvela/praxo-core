# Independent Java Consumer

Use the published `com.axisvela:praxo-core:0.29.0` artifact from Maven Central in
your own application. Java 21 or newer is required, with Maven 3.9 or newer for
the starter commands or Gradle with a Java 21 toolchain. No PRAXO-CORE source
checkout, API key, model service, or AxisVela product is needed. Installation
needs Maven Central access or a populated local repository.

## Choose the Boundary

This fits an embedded model/tool loop with explicit tool scope and policy. Your
application still owns model access, authentic identity, persistent approvals,
external effects, and isolation. It is not a hosted agent platform, durable
graph engine, or sandbox service. See [when not to use Core](when-not-to-use.md).

## Create the Application

Declare the exact dependency in `pom.xml`:

```xml
<dependency>
  <groupId>com.axisvela</groupId>
  <artifactId>praxo-core</artifactId>
  <version>0.29.0</version>
</dependency>
```

Gradle uses the same Maven Central coordinates. Kotlin DSL:

```kotlin
implementation("com.axisvela:praxo-core:0.29.0")
```

Groovy DSL:

```groovy
implementation 'com.axisvela:praxo-core:0.29.0'
```

For this Maven Central `0.29.0` acceptance path, do not use a `system` scope, a
local JAR path, or a substitute build of the repository source. The tests verify
the Framework version and that `Version` loaded from the published
`praxo-core-0.29.0.jar`.

## Maven Central Release and JAR

Source `0.29.0` is published to Maven Central and tagged with JAR Release assets; its
[GitHub Release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.29.0)
publishes the sealed
[`praxo-core-0.29.0.jar`](https://github.com/axisvela/praxo-core/releases/download/java/v0.29.0/praxo-core-0.29.0.jar),
sources and Javadoc JARs, `pom.xml`, and
[`SHA256.json`](https://github.com/axisvela/praxo-core/releases/download/java/v0.29.0/SHA256.json).
`0.29.0` is on Maven Central; prefer the coordinates above. Use the Release JAR only when you intentionally need a local file path. Verify its SHA-256 against `SHA256.json`, then add it directly to Gradle:

```kotlin
dependencies {
    implementation(files("libs/praxo-core-0.29.0.jar"))
}
```

`files(...)` does not resolve Maven transitive dependencies. If using `flatDir`, exclude `com.axisvela` from Maven Central so a cached Maven module cannot silently shadow the local JAR:

```kotlin
repositories {
    flatDir { dirs("libs") }
    mavenCentral { content { excludeGroup("com.axisvela") } }
}

dependencies {
    implementation("com.axisvela:praxo-core:0.29.0")
}
```

The JVM samples for Kotlin, Clojure, Groovy, and Scala use the Java Core Maven Central coordinates by default and do not publish separate packages.

## Application Source

Use the following as `src/main/java/starter/App.java`, rendered directly from the
[tested source](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/main/java/starter/App.java).

<!-- java-consumer-source: App.java -->

## Acceptance Tests

Use the following as `src/test/java/starter/AppTest.java`, rendered from the
[tested source](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/test/java/starter/AppTest.java).

<!-- java-consumer-source: AppTest.java -->

## Verify

```sh
mvn -B test
mvn -q -B exec:java
```

Expected program output:

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
```

The model is a deterministic fixture, not an LLM. `allowedTools` limits the tool
name; Policy also checks the target argument. A denied call raises
`PraxoException` with code `AGENT_POLICY_DENIED` and must not increment the
in-memory counter. The starter uses a named `allowedTools` compatibility form.
Use explicit `ToolScope.none()` for a valid model-only run with zero tools;
omitted scope is not an empty scope. Keep these tests when replacing the fixture
with a real model adapter.

## Governed Acceptance

`GovernedAcceptanceTest` adds five negative checks:

```sh
mvn -B -Dtest=GovernedAcceptanceTest test
```

| Check | Required outcome |
| --- | --- |
| Missing mandatory policy | application guard rejects before a run; zero tool effects |
| Empty tool scope | application guard rejects; zero tool effects |
| Middleware changes final arguments | final operation is reauthorized; denial prevents the effect |
| Approval edit changes arguments | edited operation is reauthorized; denial prevents the effect |
| Policy service error | run fails closed; zero tool effects |

Use the
[tested source](https://github.com/axisvela/praxo-core/blob/main/language/java/examples/consumer/src/test/java/starter/GovernedAcceptanceTest.java).
The fixture guard is application-level and deliberately rejects an empty list.
It is not Core's explicit None scope: published `0.29.0` requires Policy and
scope unless the documented legacy or independent policy opt-out is selected.
These checks do not prove authentic identity, durable approvals, effect
reconciliation, or a general security profile.

These checks establish only the stated artifact and fixture behavior, not live
model quality, authentic identity, isolation, durable effects, or production
safety. Continue with the [Java implementation guide](../languages/java/index.md)
and the [security model](../security/index.md).
