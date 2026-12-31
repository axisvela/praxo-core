"""Verify version-scoped contract snapshots and active/supported path isolation.

This check never mutates SPEC_VERSION or the catalog. `plan_catalog_activation`
only builds the catalog transition dictionary for a separately reviewed
activation change.
"""

from __future__ import annotations

import copy
import json
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT, validate


def _tree_bytes(directory: Path) -> dict[str, bytes]:
    return {
        str(path.relative_to(directory)): path.read_bytes().replace(b"\r\n", b"\n")
        for path in sorted(directory.rglob("*"))
        if path.is_file() and path.name != "PROVENANCE.md"
    }


def _check_catalog_versions(catalog: dict, root: Path) -> None:
    spec = (root / "spec").resolve()
    record_dirs = [(spec / name).resolve() for name in ("proposals", "release-records")]
    for version, entry in catalog["versions"].items():
        if entry["status"] == "proposed":
            continue
        for key in ("vectors", "wire", "execution"):
            if key not in entry:
                continue
            directory = (spec / entry[key]).resolve()
            if (not directory.is_relative_to(spec) or any(directory.is_relative_to(record) for record in record_dirs)
                    or not directory.is_dir()):
                raise ValueError(f"{version} {key} escapes spec or is not a directory")
            if key == "vectors" and entry["status"] == "active":
                if entry[key] != key:
                    raise ValueError(f"active {version} vectors must resolve to {key}")
            if key == "vectors" and entry["status"] == "supported":
                if entry[key] != f"{key}-{version}":
                    raise ValueError(f"supported {version} must resolve to frozen {key}-{version}")
        vectors_dir = spec / entry["vectors"]
        for vector_file in sorted(vectors_dir.glob("*.json")):
            data = json.loads(vector_file.read_bytes().decode("utf-8"))
            if isinstance(data, dict) and "specVersion" in data and data["specVersion"] != version:
                raise ValueError(f"{vector_file.name} specVersion does not match {version}")


def check(root: Path = ROOT) -> None:
    validate(root)
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    _check_catalog_versions(catalog, root)
    versions = catalog["versions"]
    for version, entry in versions.items():
        if entry["status"] == "proposed":
            continue
        for key in ("vectors", "wire", "execution"):
            if key not in entry:
                continue
            if entry["status"] == "supported":
                expected = f"{key}-{version}"
                if entry[key] != expected:
                    raise ValueError(
                        f"supported {version} must resolve to its frozen version-scoped directories"
                    )
                if not (spec / expected).is_dir():
                    raise ValueError(f"missing frozen snapshot {expected}")
            elif entry["status"] == "active":
                if entry[key] != key:
                    raise ValueError(f"active {version} {key} must resolve to {key}")
                frozen_name = f"{key}-{version}"
                if (spec / frozen_name).is_dir():
                    if _tree_bytes(spec / key) != _tree_bytes(spec / frozen_name):
                        raise ValueError(f"frozen {frozen_name} diverges from active {key}")


def plan_catalog_activation(catalog: dict, old_version: str, new_version: str) -> dict:
    if not isinstance(catalog, dict) or catalog.get("schema") != 1:
        raise ValueError("unsupported contract catalog")
    versions = catalog.get("versions")
    if not isinstance(versions, dict):
        raise ValueError("catalog versions missing")
    if old_version == new_version:
        raise ValueError("old and new contract versions must differ")
    old, new = versions.get(old_version), versions.get(new_version)
    if not isinstance(old, dict) or old.get("status") != "active":
        raise ValueError("old contract must be the active version")
    if not isinstance(new, dict) or new.get("status") != "proposed" or not isinstance(new.get("proposal"), str):
        raise ValueError("new contract must be a proposed candidate with a proposal document")

    updated = copy.deepcopy(catalog)
    updated["versions"][old_version] = {
        "status": "supported",
        "vectors": f"vectors-{old_version}",
        "wire": f"wire-{old_version}",
        "execution": f"execution-{old_version}",
    }
    updated["versions"][new_version] = {
        "status": "active",
        "vectors": "vectors",
        "wire": "wire",
        "execution": "execution",
    }
    return updated


if __name__ == "__main__":
    check(ROOT)
    print("contract version isolation snapshots and catalog bindings are coherent")
