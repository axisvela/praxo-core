# KELIVELA Sandbox

The C Core exposes `px_kelivela_config`, `px_kelivela_open`, `px_kelivela_read`,
`px_kelivela_write`, `px_kelivela_list`, `px_kelivela_delete`,
`px_kelivela_execute`, `px_kelivela_tools`, and `px_kelivela_close` in
`language/c/src/kelivela.h`.

The runnable deterministic walkthrough is the adapter test:

```bash
cmake -S language/c -B build/c
cmake --build build/c --target praxo-c-kelivela-tests
./build/c/praxo-c-kelivela-tests
```

The test uses an in-process transport and covers file, command, cleanup, and
error paths. Do not compile locally if endpoint protection blocks new
executables; run the build on a CI runner instead.

The adapter validates endpoint scheme, token, template, TTL, cleanup mode, and
capabilities. It does not certify isolation or provide live-provider evidence.
