from __future__ import annotations

import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]


def validate(root: Path) -> None:
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    if catalog.get("schema") != 1:
        raise ValueError("unsupported contract catalog schema")
    versions = catalog.get("versions")
    if not isinstance(versions, dict) or not versions:
        raise ValueError("contract versions must not be empty")
    active = (spec / "SPEC_VERSION").read_text(encoding="utf-8").strip()
    selected = []
    for version, entry in versions.items():
        if not re.fullmatch(r"\d+\.\d+\.\d+", version):
            raise ValueError("invalid contract version")
        if not isinstance(entry, dict):
            raise ValueError("invalid contract entry")
        status = entry.get("status")
        if status not in {"active", "proposed", "supported"}:
            raise ValueError("unknown contract status")
        field = "proposal" if status == "proposed" else "vectors"
        path = entry.get(field)
        if not isinstance(path, str) or not path:
            raise ValueError(f"missing {field}")
        target = (spec / path).resolve()
        if not target.is_relative_to(spec.resolve()):
            raise ValueError("contract path escapes spec")
        if status == "proposed":
            if "vectors" in entry or not target.is_file():
                raise ValueError("proposal cannot declare active vectors")
        elif not target.is_dir() or not list(target.rglob("*.json")):
            raise ValueError("contract vectors must not be empty")
        if status != "proposed" and target.is_relative_to((spec / "proposals").resolve()):
            raise ValueError("active or supported vectors cannot come from proposals")
        if status == "active":
            selected.append(version)
        if "wire" in entry:
            wire = entry["wire"]
            if status == "proposed" or not isinstance(wire, str) or not wire:
                raise ValueError("invalid contract wire directory")
            directory = (spec / wire).resolve()
            if not directory.is_relative_to(spec.resolve()) or not directory.is_dir():
                raise ValueError("invalid contract wire directory")
            if directory.is_relative_to((spec / "proposals").resolve()):
                raise ValueError("active or supported wire cannot come from proposals")
        if "execution" in entry:
            execution = entry["execution"]
            if status == "proposed" or not isinstance(execution, str) or not execution:
                raise ValueError("invalid contract execution directory")
            directory = (spec / execution).resolve()
            if (not directory.is_relative_to(spec.resolve()) or not directory.is_dir()
                    or not list(directory.glob("*.json"))):
                raise ValueError("invalid contract execution directory")
            if directory.is_relative_to((spec / "proposals").resolve()):
                raise ValueError("active or supported execution cannot come from proposals")
    if selected != [active]:
        raise ValueError("catalog active version must match SPEC_VERSION")


if __name__ == "__main__":
    validate(ROOT)
    print("contract version catalog is current; runner isolation is not implied")
