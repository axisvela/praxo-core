from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCENARIOS = ("named-allow", "policy-deny", "late-registration")


def run(command: list[str]) -> dict:
    completed = subprocess.run(
        command, cwd=ROOT, text=True, capture_output=True, timeout=120
    )
    if completed.returncode != 0:
        raise SystemExit(
            f"command failed: {' '.join(command)}\n{completed.stderr.strip()}"
        )
    return json.loads(completed.stdout.strip().splitlines()[-1])


def main() -> int:
    failures = 0
    for scenario in SCENARIOS:
        go = run(["go", "run", "./tests/portable-config/go-transcript", "-scenario", scenario])
        py = run([sys.executable, "tests/portable-config/python-transcript.py", scenario])
        match = go == py
        print(f"{scenario}: {'match' if match else 'MISMATCH'}")
        if not match:
            failures += 1
            print("  go:", json.dumps(go, sort_keys=True))
            print("  py:", json.dumps(py, sort_keys=True))
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
