# Java API Gates

Run from `language/java` after compiling current sources:

```shell
mvn -q -DskipTests test-compile
java -cp target/classes com.axisvela.praxo.conformance.ApiSnapshot --check
java -cp target/classes com.axisvela.praxo.conformance.ApiSignatures --check
```

`ApiSnapshot` preserves the published versioned symbol-name baselines unchanged.
`ApiSignatures` checks `api/signatures.txt`, the current full-signature baseline:
visible types and enclosing visibility, generic bounds, superclass/interfaces,
permitted subclasses, public/protected constructors, methods and fields,
overloads, parameter and return types, checked exceptions, modifiers, and public
primitive/String constant values. It loads the specified compiled directory in
an isolated class loader, fails on missing/empty classes and class-loading errors,
and never falls back to stale `out` classes. An optional positional directory
argument replaces `target/classes` for either signature operation.

Update the signature baseline only after reviewing an intentional API change:

```shell
java -cp target/classes com.axisvela.praxo.conformance.ApiSignatures --write
```

The current signature filename is independent of the SDK version. A release owner
bumping `Version` must regenerate it after recompilation because version constant
values are signatures too. Generate the new versioned symbol snapshot separately;
do not rewrite previously published baselines.

On Windows, redirect stdin from `NUL` using `cmd /d /c`, or use a subprocess with
`stdin=DEVNULL`, captured output and a timeout. If the installed `java.exe` launcher
hangs even for `-version` but `javac.exe` and `jshell.exe` work, the same compiled
Java tests and gates can run in JShell's local JVM:

```shell
jshell -J--add-modules=java.net.http,jdk.httpserver --execution local --class-path "target/classes;target/test-classes" tests/verify.jsh
```

This runs focused agent, checkpoint, process-host, signature tests and conformance,
then both API gates; failure exits nonzero. The process fixtures require Python
(`PYTHON` can select its executable). Explicitly adding
`-J-Dpraxo.api.write=true` regenerates current signatures before verification.

Agent cancellation is cooperative: aborts cancel sibling futures, interrupt
running tasks and prevent cancelled semaphore waiters from invoking tools. Run
cleanup waits at most 250 ms for executor termination, preserving caller
interruption. Tools/models that ignore interruption may outlive the run; this is
not forced termination or rollback. Synchronous middleware and event callbacks
are not time-bounded by that executor cleanup limit. Plugin timeout cancellation is best effort
and asynchronous; process termination never waits for the cancel-frame write.
