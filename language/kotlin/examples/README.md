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

## Usage

```kotlin
val model = object : Model {
    override fun generate(request: Request): Response =
        Response.of(Message.of("assistant", "hello"))
}

val result = Agent(AgentOptions.legacy(model)).run(Session("demo"), "hello")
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

No separate tag. Kotlin ships with the Java package `java/v0.2.1`.
