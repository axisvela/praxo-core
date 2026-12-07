from __future__ import annotations

import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]


def declared_version() -> str:
    text = (ROOT / "src" / "praxo.pas").read_text(encoding="utf-8")
    match = re.search(r"PraxoSpecVersion\s*=\s*'([^']+)'", text)
    if not match:
        raise ValueError("PraxoSpecVersion is missing")
    return match.group(1)


def vectors(root: Path = REPO) -> Path:
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    if catalog.get("schema") != 1:
        raise ValueError("unsupported contract catalog schema")
    versions = catalog.get("versions")
    if not isinstance(versions, dict):
        raise ValueError("missing contract versions")
    active = (spec / "SPEC_VERSION").read_text(encoding="utf-8").strip()
    selected = [key for key, entry in versions.items()
                if isinstance(entry, dict) and entry.get("status") == "active"]
    if selected != [active]:
        raise ValueError("contract catalog does not match SPEC_VERSION")
    entry = versions.get(declared_version())
    if not isinstance(entry, dict) or entry.get("status") not in {"active", "supported"}:
        raise ValueError("SDK contract is not active or supported")
    directory = entry.get("vectors")
    if not isinstance(directory, str) or not directory:
        raise ValueError("missing contract vector directory")
    path = (spec / directory).resolve()
    if not path.is_relative_to(spec.resolve()) or not path.is_dir():
        raise ValueError("invalid contract vector directory")
    return path
