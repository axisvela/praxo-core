# Nim Environment Setup

This page records the manual toolchain procedure used to verify the Nim Core.
Commands run from the repository root unless noted.

## Verified Local Layout

The verified Windows environment used:

- Nim `2.2.12`
- MinGW `gcc 15.2.0` from MSYS2
- Executables written to `build\` in the repository

The repository does not require these directories. CI and other developers may
use any location; only `nim` and a C compiler need to be on `PATH`.

## Manual Install On Windows

1. Download the x86_64 Windows archive from the official Nim download page:
   `https://nim-lang.org/install_windows.html`.
2. Extract the archive into a developer-controlled tools directory. The
   archive contains `bin\nim.exe`, `lib`, and `finish.exe`.
3. Add the `bin` directory and the Nimble binary directory to `PATH`:

   ```powershell
   $env:NIM_HOME = "$env:USERPROFILE\tools\nim"
   $env:Path = "$env:NIM_HOME\bin;$env:USERPROFILE\.nimble\bin;$env:Path"
   ```

   `finish.exe` can add these entries permanently and can install MinGW.
4. Install or locate a C compiler. The verified setup used MSYS2 MinGW:

   ```powershell
   $env:MSYS2_HOME = "$env:USERPROFILE\tools\msys64"
   $env:Path = "$env:MSYS2_HOME\mingw64\bin;$env:Path"
   gcc --version
   ```

5. Verify the compiler:

   ```powershell
   nim --version
   ```

Set the example variables to the actual installation directories. The Core
commands below provide the compilation check without creating a smoke-test file.

## Manual Install On Linux And CI

Install Nim from the official archive or a distribution package, then ensure
`gcc` is present:

```bash
sudo apt-get update
sudo apt-get install -y gcc
# install Nim 2.2.12 from the official archive or a setup action
nim --version
```

The configured `nim-conformance` CI job installs Nim `2.2.12` with
`jiro4989/setup-nim-action@v2`.

## Environment Variables

No repository-specific environment variable is required. `PATH` must contain
`nim` and the selected C compiler. Nim's cache may be redirected with
`NIMCACHE` if the default user cache is not writable.

## Test Scripts

Run the Core checks from the repository root in PowerShell:

```powershell
New-Item -ItemType Directory -Force -Path build | Out-Null
python language/nim/api-snapshot.py --check
nim c --path:language/nim/src --hints:off --out:build/praxo-nim-conformance.exe language/nim/conformance/run.nim
.\build\praxo-nim-conformance.exe
nim c --mm:atomicArc --path:language/nim/src --hints:off --out:build/praxo-nim-tests.exe language/nim/tests/run_tests.nim
.\build\praxo-nim-tests.exe
```

`--mm:atomicArc` is required for the governed delegation worker threads;
`language/nim/config.nims` selects it automatically for Nim 2 projects built
inside the package, while external consumer projects must pass it explicitly.
Nim 2.2.12 is the verified compiler; default ORC/ARC memory managers use
non-atomic reference counts that are not safe for references shared across
worker threads. On Linux omit the `.exe` suffix and use `./build/...`. For repository-wide
metadata and parity checks, run `python -m scripts.validation.test_layout` and
`$env:GOWORK = "off"; go test ./internal/spec/...` separately in PowerShell.

The tests cover the synchronous `callbackModel` adapter across agent steps,
errors, and fallback. Opt-in tool selection, PII redaction, structured output,
and per-run call limits are exercised in agent runs. In-tree provider adapters
(OpenAI-compatible, Anthropic, Gemini), SSE reassembly, and the process plugin
binding are also present. The default provider transport uses Nim standard
library sockets and enforces a monotonic total deadline plus 16 MiB normal /
64 MiB buffered-stream response limits.

To exercise HTTPS identity verification, rebuild the test binary with `-d:ssl`:

```powershell
nim c --mm:atomicArc -d:ssl --path:language/nim/src --hints:off --out:build/praxo-nim-tests.exe language/nim/tests/run_tests.nim
.\build\praxo-nim-tests.exe
```

HTTPS requires a loadable OpenSSL library (for example MSYS2 `libssl` /
`libcrypto` DLLs on `PATH` on Windows, or the system OpenSSL libraries on
Linux/macOS) and CA certificates. The transport uses `cacert.pem`, `SSL_CERT_FILE`,
or `SSL_CERT_DIR` through Nim `std/ssl_certs`; local TLS fixtures use an explicit
fictional CA file and do not prove system trust-store discovery. The no-SSL run
explicitly skips the five TLS identity fixtures. The synchronous standard
library resolver cannot be interrupted mid-call, so the request deadline is
checked around name resolution rather than cancelling a stalled resolver.

## Results

Local Windows testing with Nim 2.2.12 and MinGW GCC 15.2.0 passed the tests,
conformance vectors, and API snapshot check after the tool-selection and
middleware integrations, with unused-import warnings. The `nim-conformance`
remote job passed for commit `3ad6958`. The source release tag is `nim/v0.1.0`;
this does not establish package-registry publication or production readiness.
