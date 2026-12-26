from __future__ import annotations

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
version = (ROOT / "VERSION").read_text().strip()
snapshot = (ROOT / "api" / f"{version}.txt").read_text(encoding="utf-8")
parity = (REPO / "spec" / "parity" / "elixir.md").read_text(encoding="utf-8")
requirements = (REPO / "spec" / "contract-0.4.0" / "README.md").read_text(encoding="utf-8")
pattern = r"^(?:\| |- \*\*)((?:GOV4|CONFIG4|MCP4|DELEG4)-\d+)(?: \||\*\*:)"
expected = set(re.findall(pattern, requirements, re.MULTILINE))
actual = re.findall(pattern, parity, re.MULTILINE)
assert len(expected) == 16
assert len(actual) == len(set(actual)) and set(actual) == expected
assert "- SPEC_VERSION: 0.4.0" in parity
assert f"elixir/v{version}" in parity
assert f"# PRAXO-CORE Elixir API {version}\n# SPEC_VERSION 0.4.0\n" in snapshot
symbols = [
    "Praxo.spec_version", "Praxo.version", "Praxo.Contract04.Agent.new",
    "Praxo.Contract04.Agent.all_registered", "Praxo.Contract04.Agent.run",
    "Praxo.Contract04.Config.load", "Praxo.Contract04.Assembly.run",
    "Praxo.Contract04.Assembly.release", "Praxo.Contract04.Delegation.start",
    "Praxo.Contract04.Delegation.run_child", "Praxo.Contract04.Delegation.root",
    "Praxo.Contract04.Delegation.launch", "Praxo.Contract04.Delegation.reserve",
    "Praxo.Contract04.Delegation.dispatch", "Praxo.Contract04.Delegation.release",
    "Praxo.Contract04.Delegation.cancel", "Praxo.Contract04.Delegation.status",
    "Praxo.Contract04.Delegation.snapshot", "Praxo.Contract04.Delegation.await",
]
assert all(symbol in snapshot.splitlines() for symbol in symbols)
print(f"Elixir SPEC04 parity: {len(expected)} requirements and {len(symbols)} public symbols passed")
print("Go parity binary execution: blocked_by_user_no_exe (not run)")
