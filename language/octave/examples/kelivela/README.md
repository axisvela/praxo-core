# KELIVELA Sandbox

Standalone GNU Octave example: `main.m` uses `praxo.kelivela_session` and the
five `fs.*` tools with an in-process transport.

From the repository root:

```bash
octave-cli --no-gui --quiet --eval \
  "addpath('language/matlab-octave-core'); addpath('language/octave/examples/kelivela'); main"
```

Expected output ends with `kelivela example: ok`. Octave results do not establish
MATLAB runtime compatibility.

The adapter does not certify isolation or provide live-provider evidence.
