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

## Usage

```groovy
def model = new Model() {
    Response generate(Request request) {
        return Response.of(Message.of("assistant", "hello"))
    }
}

def result = new Agent(AgentOptions.legacy(model)).run(new Session("demo"), "hello")
println result.output
```

Tools, middleware, memory, checkpoints, policy, and streaming are the Java Core
APIs; do not create a separate Groovy core.

## Representative Chain and Governance

Groovy uses the Java Core directly. Run the host language examples instead of
creating a separate Groovy chain:

- [Java representative chain](../../java/examples/representative-chain/)
- [Java advanced delegation](../../java/examples/advanced-delegation/README.md)

## Release

No separate tag. Groovy ships with the Java package `java/v0.2.1`.
