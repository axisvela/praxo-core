# PRAXO-CORE Scala Sample

Scala consumes the Java Core; it is a sample, not a second contract
implementation. The sample runs on Scala 3 and the JVM.

## Build and run

```bash
# Compile the Java Core first.
find language/java/src/main/java -name '*.java' > java-sources.txt
javac -d language/java/build/classes @java-sources.txt

scala-cli run language/scala/examples/sample.scala --classpath language/java/build/classes --server=false
```

CI installs Scala CLI and runs the same sample.

## Gradle

Add the host Java Core from Maven Central:

```kotlin
dependencies {
    implementation("com.axisvela:praxo-core:0.20.0")
}
```

For `java/v0.28.0` before Maven Central publication, download
`praxo-core-0.28.0.jar` from the
[java/v0.28.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.28.0),
verify `SHA256.json`, and use
`implementation(files("libs/praxo-core-0.28.0.jar"))`. No separate Scala package
is published.

## Usage

```scala
import com.axisvela.praxo.agent.{Agent, AgentOptions, Session}
import com.axisvela.praxo.model.{Message, Model, Request, Response}

val model = new Model:
  override def generate(request: Request): Response =
    Response.of(Message.of("assistant", "hello"))

val options = new AgentOptions(model)
options.tools = registry
options.policy = policy
options.scope = ToolScope.named("echo")
val result = new Agent(options).run(new Session("demo"), "hello")
println(result.output)
```

Tools, middleware, memory, checkpoints, policy, and streaming are the Java Core
APIs; do not create a separate Scala core.

## Representative Chain and Governance

Scala uses the Java Core directly and does not reimplement governance. GOV-01
through GOV-05 (required policy, required tool scope, assembly-time scope
snapshot, direct-run enforcement, and independent opt-outs) are inherited from
`com.axisvela.praxo.agent.Agent` and `AgentOptions`; Scala code only assigns
those Java fields. The reference application sets `requirePolicy`,
`requireToolScope`, and `allowedTools` explicitly. Run the host language
examples instead of creating a separate Scala chain:

- [Java representative chain](../../java/examples/representative-chain/)
- [Java advanced delegation](../../java/examples/advanced-delegation/README.md)

## Release

Sample source version `0.11.0`, bound to `SPEC_VERSION` `0.4.0` and
`java/v0.28.0`. No separate package; Scala ships with the Java Core.
