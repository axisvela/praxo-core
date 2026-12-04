# KELIVELA Sandbox

Standalone C++ example: `main.cpp` uses `praxo::KelivelaConfig`,
`praxo::kelivela_open`, and the five `fs.*` tools with an in-process transport.

Build it with the C++ Core using the same flags as
`language/cpp/tests/kelivela.cpp`. Do not compile locally if endpoint protection
blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
