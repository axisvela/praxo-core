# KELIVELA Sandbox

The COBOL Core exposes the `praxo-kelivela` program and copybooks under
`language/cobol/`. Operations cover open, attach, read, write, list, delete,
execute, and close.

The runnable deterministic walkthrough is the adapter test:

```bash
python language/cobol/run-tests.py
```

The test supplies a caller-owned transport and does not call a provider. Do not
compile locally if endpoint protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
