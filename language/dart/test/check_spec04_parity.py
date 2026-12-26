from __future__ import annotations

import re
from pathlib import Path


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]


def go_symbols() -> set[str]:
    go = REPO / "language" / "go"
    version = (go / "VERSION").read_text(encoding="utf-8").strip()
    snapshot = (go / "api" / f"{version}.txt").read_text(encoding="utf-8")
    result: set[str] = set()
    package = ""
    owner = ""
    group = False
    for line in snapshot.splitlines():
        if line.startswith("### "):
            package = line.split("/v2/pkg/", 1)[1].strip()
            owner, group = "", False
            continue
        declaration = re.match(r"^(type|func|const|var) ([A-Z]\w*)\b", line)
        if declaration:
            result.add(f"{package}.{declaration[2]}")
            if declaration[1] == "type" and line.endswith("{"):
                owner = declaration[2]
        method = re.match(r"^func \((?:\w+\s+)?\*?([A-Z]\w*)(?:\[[^\]]*\])?\) ([A-Z]\w*)\(", line)
        if method:
            result.add(f"{package}.{method[1]}.{method[2]}")
        if line in {"const (", "var ("}:
            group = True
        member = re.match(r"^\s+([A-Z]\w*)\b", line)
        if member and (group or owner):
            result.add(f"{package}.{'' if group else owner + '.'}{member[1]}")
        if line in {"}", ")"}:
            owner, group = "", False
    return result


def main() -> int:
    inventory = (REPO / "spec" / "parity" / "dart.md").read_text(encoding="utf-8")
    assert "- Tier: core\n" in inventory
    assert "- SPEC_VERSION: 0.4.0\n" in inventory
    symbols = go_symbols()
    seen: set[str] = set()
    for line in inventory.splitlines():
        if not line.startswith("|") or line.startswith(("| Go symbol", "| ---")):
            continue
        columns = [cell.strip() for cell in line.split("|")]
        assert len(columns) == 6, f"malformed row: {line}"
        source, target, status, phase = columns[1:5]
        symbol = source.strip("`")
        assert symbol in symbols, f"missing Go snapshot symbol: {symbol}"
        assert symbol not in seen, f"duplicate Go mapping: {symbol}"
        assert status in {"planned", "partial", "parity", "n/a"}
        assert phase in {"P1", "P2", "P3", "P4", "n/a"}
        assert target.strip("`") or status not in {"parity", "partial"}
        seen.add(symbol)
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    snapshot = (PACKAGE / "api" / f"{version}.txt").read_text(encoding="utf-8")
    assert f"# PRAXO-CORE Dart API {version}\n# SPEC_VERSION 0.4.0\n" in snapshot
    for symbol in [
        "Contract04Config", "Contract04Bindings", "Contract04Diagnostic",
        "Contract04AssemblyHandle", "Contract04Delegation", "Contract04Parent",
        "Contract04Reservation", "Contract04Task",
    ]:
        assert f"class {symbol}\n" in snapshot, f"missing Dart API symbol: {symbol}"
        assert f"`{symbol}" in inventory, f"missing parity documentation: {symbol}"
    assert seen
    print(f"Dart static parity passed: {len(seen)} Go snapshot mappings; native contract inventory/API 0.4.0")
    print("Canonical Go parity tests: blocked_by_user_no_exe; no Go compiler invoked")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
