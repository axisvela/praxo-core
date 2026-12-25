from __future__ import annotations

import ast
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]


def main() -> None:
    ast.parse((ROOT / "tests/run_spec04_artifact_consumer.py").read_text(encoding="utf-8"))
    paths = (list((ROOT / "src").glob("contract04*")) +
             list((ROOT / "include/praxo").glob("contract04*")) +
             list((ROOT / "tests").glob("contract04*")))
    for path in paths:
        lines = path.read_text(encoding="utf-8").splitlines()
        assert len(lines) < 500, (path, len(lines))
        assert not any(re.match(r"\s*(//|/\*)", line) for line in lines), path
    for build in ("CMakeLists.txt", "meson.build"):
        text = (ROOT / build).read_text(encoding="utf-8")
        for source in (ROOT / "src").glob("contract04*.cpp"):
            assert f"src/{source.name}" in text, (build, source)
    assert (ROOT / "VERSION").read_text().strip() == "0.24.0"
    assert 'kSpecVersion = "0.4.0"' in (ROOT / "conformance/contract.hpp").read_text()
    assert 'kContractVersion = "0.3.0"' in (ROOT / "src/portable_shared.hpp").read_text()
    assert 'kTargetSpecVersion = "0.3.0"' in (ROOT / "include/praxo/candidate.hpp").read_text()
    assert "# SPEC_VERSION 0.4.0" in (ROOT / "api/0.24.0.txt").read_text()
    version = (REPO / "language/go/VERSION").read_text().strip()
    api = (REPO / f"language/go/api/{version}.txt").read_text(encoding="utf-8")
    symbols: dict[str, set[str]] = {}
    package, owner, group = "", "", False
    for line in api.splitlines():
        if line.startswith("### github.com/axisvela/praxo-core-go/v2/"):
            package = line.split("/v2/", 1)[1]
            symbols.setdefault(package, set())
            owner, group = "", False
            continue
        if not package:
            continue
        declaration = re.match(r"^(?:type|func|const|var) ([A-Z]\w*)\b", line)
        if declaration:
            symbols[package].add(declaration[1])
            if line.startswith("type ") and line.endswith("{"):
                owner = declaration[1]
        method = re.match(r"^func \((?:[A-Za-z_]\w*\s+)?\*?([A-Z]\w*)(?:\[[^\]]*\])?\) ([A-Z]\w*)\(", line)
        if method:
            symbols[package].add(method[1] + "." + method[2])
        if line in ("const (", "var ("):
            group = True
        member = re.match(r"^\s+([A-Z]\w*)\b", line)
        if member and (group or owner):
            symbols[package].add(member[1] if group else owner + "." + member[1])
        if line in ("}", ")"):
            owner, group = "", False
    parity = (REPO / "spec/parity/cpp.md").read_text(encoding="utf-8")
    assert "- Tier: core" in parity and "- SPEC_VERSION: 0.4.0" in parity
    seen: set[str] = set()
    for line in parity.splitlines():
        if not line.startswith("|") or line.startswith(("| Go symbol", "| ---")):
            continue
        cells = line.split("|")
        assert len(cells) == 6, line
        symbol, native, status, phase = (cell.strip(" `") for cell in cells[1:5])
        assert symbol not in seen, symbol
        seen.add(symbol)
        assert native and status in ("planned", "partial", "parity", "n/a"), line
        assert phase in ("P1", "P2", "P3", "P4", "n/a"), line
        symbol = symbol.removeprefix("github.com/axisvela/praxo-core-go/v2/")
        if not symbol.startswith("pkg/"):
            symbol = "pkg/" + symbol
        package, name = symbol.split(".", 1)
        assert name in symbols.get(package, set()), symbol
    print(f"static checks passed: {len(paths)} contract04 files <500 lines; "
          f"{len(seen)} parity mappings; CMake/Meson sources; versions; legacy constants; artifact AST")
    print("Go parity runtime/binding integration and final native/artifact acceptance: blocked_by_user_no_exe")


if __name__ == "__main__":
    main()
