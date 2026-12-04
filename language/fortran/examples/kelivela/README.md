# KELIVELA Sandbox

Standalone Fortran example: `main.f90` uses `kelivela_config_create`,
`kelivela_open`, `kelivela_invoke`, and `kelivela_close` with a caller-owned
transport.

Build it with the Fortran Core using the same flags as
`language/fortran/tests/kelivela.f90`. Do not compile locally if endpoint
protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
