from __future__ import annotations

import json
from pathlib import Path


def select_vectors(root: Path, version: str) -> Path:
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    if catalog.get("schema") != 1:
        raise ValueError("unsupported contract catalog schema")
    versions = catalog.get("versions")
    if not isinstance(versions, dict):
        raise ValueError("missing contract versions")
    active = (spec / "SPEC_VERSION").read_text(encoding="utf-8").strip()
    if [key for key, entry in versions.items()
            if isinstance(entry, dict) and entry.get("status") == "active"] != [active]:
        raise ValueError("contract catalog does not match SPEC_VERSION")
    entry = versions.get(version)
    if not isinstance(entry, dict) or entry.get("status") not in {"active", "supported"}:
        raise ValueError(f"SDK contract {version!r} is not active or supported")
    path = entry.get("vectors")
    if not isinstance(path, str) or not path:
        raise ValueError("missing contract vector directory")
    vectors = (spec / path).resolve()
    if not vectors.is_relative_to(spec.resolve()) or not vectors.is_dir():
        raise ValueError("invalid contract vector directory")
    return vectors
