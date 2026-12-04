# KELIVELA Sandbox

The Fortran Core exposes `kelivela_config_create`, `kelivela_open`,
`kelivela_attach`, `kelivela_read`, `kelivela_write`, `kelivela_list`,
`kelivela_delete`, `kelivela_execute`, `kelivela_tool_specs`, and
`kelivela_close` in `language/fortran/src/praxo_kelivela.f90`.

The runnable deterministic walkthrough is the adapter test:

```bash
python language/fortran/run-tests.py
```

The test supplies a caller-owned transport and does not call a provider. Do not
compile locally if endpoint protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
