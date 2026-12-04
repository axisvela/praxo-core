# KELIVELA Sandbox

The Delphi / Free Pascal Core exposes `TPraxoKelivela` in
`language/delphi/praxo_kelivela.pas` with open, attach, read, write, list,
delete, execute, tools, and close methods.

The runnable deterministic walkthrough is the adapter test:

```bash
cd language/delphi
python run-tests.py
```

The test uses a caller-supplied `TPraxoKelivelaTransport`. Do not compile
locally if endpoint protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
