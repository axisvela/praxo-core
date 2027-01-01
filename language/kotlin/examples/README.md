# PRAXO-CORE Kotlin Sample

Kotlin consumes the Java Core; it is a sample, not a second contract
implementation. The sample runs on the JVM.

## Build and run

```bash
# Compile the Java Core first.
find language/java/src/main/java -name '*.java' > java-sources.txt
javac -d language/java/build/classes @java-sources.txt

# Then compile and run the Kotlin sample.
kotlinc -cp language/java/build/classes -include-runtime -d language/kotlin/examples/sample.jar language/kotlin/examples/sample.kt
java -cp language/kotlin/examples/sample.jar:language/java/build/classes SampleKt
```

CI installs Kotlin and runs the same sample.

## Gradle

Add the host Java Core from Maven Central:

```kotlin
dependencies {
    implementation("com.axisvela:praxo-core:0.20.0")
}
```

For `java/v0.29.0` before Maven Central publication, download
`praxo-core-0.29.0.jar` from the
[java/v0.29.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.29.0),
verify `SHA256.json`, and use
`implementation(files("libs/praxo-core-0.29.0.jar"))`. No separate Kotlin package
is published.

## Usage

```kotlin
val model = object : Model {
    override fun generate(request: Request): Response =
        Response.of(Message.of("assistant", "hello"))
}

val options = AgentOptions(model)
options.tools = registry
options.policy = policy
options.scope = ToolScope.named("echo")
val result = Agent(options).run(Session("demo"), "hello")
println(result.output)
```

Tools, middleware, memory, checkpoints, policy, and streaming are the Java Core
APIs; do not create a separate Kotlin core.

## Representative Chain and Governance

Kotlin uses the Java Core directly. Run the host language examples instead of
creating a separate Kotlin chain:

- [Java representative chain](../../java/examples/representative-chain/)
- [Java advanced delegation](../../java/examples/advanced-delegation/README.md)

## Release

Sample source version `0.11.0`, bound to `SPEC_VERSION` `0.5.0` and
`java/v0.29.0`. No separate package; Kotlin ships with the Java Core.
