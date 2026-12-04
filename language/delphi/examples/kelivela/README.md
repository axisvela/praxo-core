# KELIVELA Sandbox

Standalone Delphi / Free Pascal example: `main.lpr` uses `TPraxoKelivela` with a
caller-supplied `TPraxoKelivelaTransport`.

From the repository root:

```bash
fpc -Mobjfpc -Scghi -Fulanguage/delphi -FEbuild/delphi \
  language/delphi/examples/kelivela/main.lpr
./build/delphi/main
```

Do not compile locally if endpoint protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
