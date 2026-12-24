# Independent Python Consumer

This starter installs `praxo-core==0.25.0` from PyPI in a dedicated virtual
environment. It does not import the repository's Python implementation.
Use Python 3.11 or newer. No runtime dependency other than PRAXO-CORE is needed.

On POSIX, from this directory:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install --index-url https://pypi.org/simple -r requirements.txt
.venv/bin/python -I -m unittest discover -s . -v
.venv/bin/python -I starter.py
```

On PowerShell:

```powershell
python -m venv .venv
.venv\Scripts\python.exe -m pip install --index-url https://pypi.org/simple -r requirements.txt
.venv\Scripts\python.exe -I -m unittest discover -s . -v
.venv\Scripts\python.exe -I starter.py
```

Expected program output:

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
```

The deterministic model requests a tool; an explicit tool scope and policy
restrict the target. A rejected call must not increment the in-memory counter.
The tests verify both behavior and import provenance. Installation needs PyPI
access or a cached wheel; execution needs no credentials or model service.
This does not prove live-model quality, authentic identity, isolation, or
durable effects.

## Governed Acceptance

```sh
.venv/bin/python -I -m unittest discover -s . -p "test_governed.py" -v
```

`test_governed.py` adds five negative checks against the published package:
missing mandatory policy, empty tool scope, middleware final-argument change,
approval-edit reauthorization, and policy-service failure. Every rejected path
must leave the tool's in-memory counter at zero. The application-level fixture
guard rejects an empty list, unlike Core's valid explicit None scope. Governed
construction requires Policy and scope; legacy and policy opt-out paths are
explicit choices. This is not a general security profile.

For a new application outside this repository, use the
[consumer guide](../../docs/getting-started/consumer-python.md). From the repository
root, `python -m scripts.consumers.python.test_python_consumer -v` reproduces the flow in a fresh
temporary application and virtual environment.
