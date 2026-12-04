# KELIVELA Sandbox

The C++ Core exposes `praxo::KelivelaConfig`, `praxo::KelivelaSession`,
`praxo::kelivela_open`, `praxo::kelivela_attach`, and the five `fs.*` tools in
`language/cpp/include/praxo/kelivela.hpp`.

The runnable deterministic walkthrough is the adapter test:

```bash
cmake -S language/cpp -B build/cpp
cmake --build build/cpp --target praxo-cpp-kelivela-tests
./build/cpp/praxo-cpp-kelivela-tests
```

The test uses an in-process `KelivelaTransport` and covers file, command,
cleanup, detach, and invalid-config paths. Do not compile locally if endpoint
protection blocks new executables; run the build on a CI runner instead.

The adapter does not certify isolation or provide live-provider evidence.
