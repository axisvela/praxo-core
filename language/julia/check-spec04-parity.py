from __future__ import annotations

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
snapshot = (ROOT / "api" / f"{version}.txt").read_text(encoding="utf-8")
parity = (REPO / "spec" / "parity" / "julia.md").read_text(encoding="utf-8")
requirements = (REPO / "spec" / "contract-0.4.0" / "README.md").read_text(encoding="utf-8")
pattern = r"^\| ((?:GOV4|CONFIG4|MCP4|DELEG4)-\d+) \|"
expected = set(re.findall(pattern, requirements, re.MULTILINE))
mentioned = set(re.findall(r"(?:GOV4|CONFIG4|MCP4|DELEG4)-\d+", parity))
assert len(expected) == 16
assert mentioned == expected, sorted(expected - mentioned)
assert "- SPEC_VERSION: 0.4.0\n" in parity
assert f"julia/v{version}" in parity
assert "# PRAXO-CORE Julia API 0.4.0" not in snapshot
assert f"# PRAXO-CORE Julia API {version}\n# SPEC_VERSION 0.4.0\n" in snapshot
symbols = [
    "SPEC_VERSION", "spec_version", "Contract04",
    "Contract04.validate", "Contract04.validate_bytes", "Contract04.load",
    "Contract04.assemble", "Contract04.run", "Contract04.release",
    "Contract04.Bindings", "Contract04.McpServerBinding",
    "Contract04.McpPlan", "Contract04.ExtensionInstaller",
    "Contract04.AssemblyHandle", "Contract04.DelegationManager",
    "Contract04.admit", "Contract04.reserve", "Contract04.dispatch",
    "Contract04.call", "Contract04.cancel", "Contract04.snapshot",
    "Contract04.launch_agent", "Contract04.await_task",
]
lines = set(snapshot.splitlines())
assert all(symbol in lines for symbol in symbols), [
    symbol for symbol in symbols if symbol not in lines
]
for line in parity.splitlines():
    if not line.startswith("|") or line.startswith(("| Go symbol", "| ---")):
        continue
    cells = line.split("|")
    assert len(cells) == 6, f"malformed parity table row: {line}"
print(
    f"Julia SPEC04 parity: {len(expected)} requirements and {len(symbols)} "
    f"public symbols passed"
)
print("Go parity binary execution: blocked_by_user_no_exe (not run)")
