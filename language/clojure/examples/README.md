# PRAXO-CORE Clojure Sample

Clojure consumes the Java Core; it is a sample, not a second contract
implementation. The sample runs on the JVM.

## Build and run

```bash
# Compile the Java Core first.
find language/java/src/main/java -name '*.java' > java-sources.txt
javac -d language/java/build/classes @java-sources.txt

# Then run the Clojure sample.
CLASSPATH=language/java/build/classes clojure language/clojure/examples/sample.clj
```

CI installs Clojure and runs the same sample.

## Gradle

Add the host Java Core from Maven Central:

```kotlin
dependencies {
    implementation("com.axisvela:praxo-core:0.20.0")
}
```

For `java/v0.27.0` before Maven Central publication, download
`praxo-core-0.27.0.jar` from the
[java/v0.27.0 release](https://github.com/axisvela/praxo-core/releases/tag/java/v0.27.0),
verify `SHA256.json`, and use
`implementation(files("libs/praxo-core-0.27.0.jar"))`. No separate Clojure
package is published.

## Usage

```clojure
(def model
  (reify Model
    (generate [_ request]
      (Response/of (Message/of "assistant" "hello")))))

(def options (doto (AgentOptions. model)
  (set! .policy policy)
  (set! .scope (ToolScope/named "echo"))
  (set! .tools registry)))
(def result (.run (Agent. options) (Session. "demo") "hello"))
(println (.output result))
```

Tools, middleware, memory, checkpoints, policy, and streaming are the Java Core
APIs; do not create a separate Clojure core.

## Representative Chain and Governance

Clojure uses the Java Core directly. Run the host language examples instead of
creating a separate Clojure chain:

- [Java representative chain](../../java/examples/representative-chain/)
- [Java advanced delegation](../../java/examples/advanced-delegation/README.md)

## Release

Sample source version `0.11.0`, bound to `SPEC_VERSION` `0.4.0` and
`java/v0.27.0`. No separate package; Clojure ships with the Java Core.
