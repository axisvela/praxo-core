# KELIVELA Sandbox

Standalone MATLAB example: `main.m` uses `praxo.kelivela_session` and the five
`fs.*` tools with an in-process transport.

From the repository root:

```matlab
addpath('language/matlab-octave-core');
addpath('language/matlab/examples/kelivela');
main
```

Expected output ends with `kelivela example: ok`. MATLAB runtime compatibility is
not claimed from an Octave run.

The adapter does not certify isolation or provide live-provider evidence.
