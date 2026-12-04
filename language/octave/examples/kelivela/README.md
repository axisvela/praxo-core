# KELIVELA Sandbox

GNU Octave shares the `matlab-octave-core` KELIVELA adapter. It exposes
`praxo.kelivela_session`, `praxo.kelivela_tools`, and the five `fs.*` tools.

The deterministic walkthrough is the shared adapter test:

```bash
python language/octave/run-tests.py --octave octave-cli
```

The test uses an in-process transport and does not call a provider. Octave
results do not establish MATLAB runtime compatibility.

The adapter does not certify isolation or provide live-provider evidence.
