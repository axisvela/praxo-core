"""Compare spec-model, Go native-boundary and Python native-boundary 0.4.0 replays.

Development gate evidence only; does not modify SPEC_VERSION or release bindings.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from scripts.validation.spec04_config import evaluate as evaluate_config
from scripts.validation.spec04_delegation import evaluate as evaluate_delegation

ROOT = Path(__file__).resolve().parents[2]
SPEC04 = ROOT / "spec/proposals/0.4.0"


def model_results():
    delegation = json.loads((SPEC04 / "delegation.json").read_text(encoding="utf-8"))
    configuration = json.loads((SPEC04 / "configuration.json").read_text(encoding="utf-8"))
    traces = []
    for case in delegation["cases"]:
        actual = evaluate_delegation(delegation["root"], case)
        traces.append({
            "id": case["id"], "outcomes": actual["outcomes"],
            "consumed": [actual["consumed"]["childRuns"], actual["consumed"]["modelCalls"], actual["consumed"]["toolCalls"]],
            "effects": actual["effects"],
        })
    configs = [{"id": case["id"], "result": evaluate_config(configuration, case)} for case in configuration["cases"]]
    return {"delegation": traces, "configuration": configs}


def go_results():
    go = shutil.which("go") or r"D:\dev\Go\bin\go.exe"
    with tempfile.TemporaryDirectory(prefix="praxo-spec04-crosscheck-") as directory:
        trace_target = Path(directory) / "go-native.json"
        config_target = Path(directory) / "go-config.json"
        env = dict(os.environ, GOWORK="off", PRAXO_SPEC04_TRANSCRIPT=str(trace_target),
                   PRAXO_SPEC04_CONFIG_TRANSCRIPT=str(config_target))
        proc = subprocess.run(
            [go, "test", "./internal/governeddelegation", "-run", "^TestExportNativeDelegationTranscript$", "-count=1", "-timeout", "60s"],
            cwd=ROOT / "language/go", env=env, capture_output=True, text=True, timeout=90,
        )
        if proc.returncode != 0 or not trace_target.is_file():
            raise RuntimeError(f"Go native delegation replay failed: {proc.stdout}\n{proc.stderr}")
        proc = subprocess.run(
            [go, "test", "./internal/portableconfig", "-run", "^TestExportNativeConfigurationTranscript$", "-count=1", "-timeout", "60s"],
            cwd=ROOT / "language/go", env=env, capture_output=True, text=True, timeout=90,
        )
        if proc.returncode != 0 or not config_target.is_file():
            raise RuntimeError(f"Go native configuration replay failed: {proc.stdout}\n{proc.stderr}")
        return {
            "delegation": json.loads(trace_target.read_text(encoding="utf-8")),
            "configuration": json.loads(config_target.read_text(encoding="utf-8")),
        }


def python_results():
    proc = subprocess.run(
        [sys.executable, "-m", "scripts.validation.spec04_native_python"],
        cwd=ROOT, capture_output=True, text=True, timeout=60,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"Python native replay failed: {proc.stdout}\n{proc.stderr}")
    return json.loads(proc.stdout)


def main() -> int:
    expected = model_results()
    go = go_results()
    py = python_results()
    if go["delegation"] != expected["delegation"]:
        raise SystemExit("Go native delegation replay diverges from specification model")
    if py["delegation"] != expected["delegation"]:
        raise SystemExit("Python native delegation replay diverges from specification model")
    if py["configuration"] != expected["configuration"]:
        raise SystemExit("Python native configuration replay diverges from specification model")
    if go["configuration"] != expected["configuration"]:
        raise SystemExit("Go native configuration replay diverges from specification model")
    print(json.dumps({
        "status": "matched",
        "delegationTraces": len(expected["delegation"]),
        "configurationCases": len(expected["configuration"]),
        "goNative": True, "pythonNative": True, "model": True,
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
