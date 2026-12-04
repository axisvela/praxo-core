# PRAXO-CORE OPM sample

This Lazarus console project opens `PRAXO-CORE.lpk`, runs one deterministic
allow path and one policy-denied path, and prints the result. It does not use a
network or a live model.

1. Open `opm_sample.lpi` in Lazarus.
2. Build and run it.
3. Expected output:

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
```

From the repository root with Free Pascal:

```bash
mkdir -p build/delphi
fpc -Mobjfpc -Fulanguage/delphi \
  -FEbuild/delphi language/delphi/examples/opm-sample/opm_sample.lpr
./build/delphi/opm_sample
```

On Windows use `build\delphi\opm_sample.exe`.
