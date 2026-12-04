# KELIVELA Sandbox

Standalone C example: `main.c` opens a sandbox, writes and reads a UTF-8 file,
executes a command, lists entries, deletes a file, and closes the session using
an in-process transport.

Build it with the C Core using the same flags as the deterministic adapter test
in `language/c/tests/test_kelivela.c`. Do not compile locally if endpoint
protection blocks new executables.

The adapter validates endpoint scheme, token, template, TTL, cleanup mode, and
capabilities. It does not certify isolation or provide live-provider evidence.
