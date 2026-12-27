# PRAXO-CORE Groovy Sample

Groovy consumes the Java Core; it is a sample, not a second contract
implementation. The sample runs on the JVM.

## Build and run

```bash
# Compile the Java Core first.
find language/java/src/main/java -name '*.java' > java-sources.txt
javac -d language/java/build/classes @java-sources.txt

# Then run the Groovy sample.
groovy -cp language/java/build/classes language/groovy/examples/sample.groovy
```

CI installs Groovy and runs the same sample.

## Gradle

Add the host Java Core from Maven Central:

```groovy
dependencies {
    implementation 'com.axisvela:praxo-core:0.20.0'
}
```

For `java/v0.27.0` before Maven Central publication, download
`praxo-core-0.27.0.jar` from the
[java/v0.27.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.27.0),
verify `SHA256.json`, and use
`implementation files('libs/praxo-core-0.27.0.jar')`. No separate Groovy package
is published.

## Usage

```groovy
def model = new Model() {
    Response generate(Request request) {
        return Response.of(Message.of("assistant", "hello"))
    }
}

def options = new AgentOptions(model)
options.tools = registry
options.policy = policyHook
options.scope = ToolScope.named("echo")
def result = new Agent(options).run(new Session("demo"), "hello")
println result.output
```

Tools, middleware, memory, checkpoints, policy, and streaming are the Java Core
APIs; do not create a separate Groovy core.

## Governance inheritance

This sample does not assemble or relax governance. It passes options to the Java
Core `Agent`, which enforces `requirePolicy`, `requireToolScope`, `ToolScope`,
policy authorization, and tool allow/deny checks. Groovy tool factories such as
`kelivela/KelivelaTools.groovy` implement the Java `Tool` interface only; they
cannot add tools to a governed scope or bypass the agent check. The minimal
sample uses governed `AgentOptions` with a policy and named tool scope; it
checks an allowed effect and a policy-denied zero-effect path.

## Representative Chain and Governance

Groovy uses the Java Core directly. Run the host language examples instead of
creating a separate Groovy chain:

- [Java representative chain](../../java/examples/representative-chain/)
- [Java advanced delegation](../../java/examples/advanced-delegation/README.md)

## Release

Sample source version `0.11.0`, bound to `SPEC_VERSION` `0.4.0` and
`java/v0.27.0`. No separate package; Groovy ships with the Java Core.
