# KELIVELA Sandbox

Standalone Objective-C example: `main.m` uses `PXRKelivelaConfigCreate`,
`PXRKelivelaOpen`, and the five `fs.*` tool functions with an in-process
transport.

Build it with the Objective-C Core using the same flags as
`language/objc/tests/kelivela.m`. Do not compile locally if endpoint protection
blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
