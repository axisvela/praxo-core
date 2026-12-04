# KELIVELA Sandbox

The MATLAB Core exposes `praxo.kelivela_session`, `praxo.kelivela_tools`, and
the five `fs.*` tools from the shared `matlab-octave-core` implementation.

The deterministic walkthrough is the shared adapter test:

```bash
python language/matlab/run-tests.py
```

The test uses an in-process transport and does not call a provider. MATLAB
runtime compatibility is not claimed from an Octave run.

The adapter does not certify isolation or provide live-provider evidence.
