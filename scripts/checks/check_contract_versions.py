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
    record_dirs = [(spec / name).resolve() for name in ("proposals", "release-records")]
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
        if status != "proposed" and any(target.is_relative_to(record) for record in record_dirs):
            raise ValueError("active or supported vectors cannot come from proposals or release-records")
        if "components" in entry:
            components = entry["components"]
            if status == "proposed" or not isinstance(components, str) or not components:
                raise ValueError("invalid contract components directory")
            directory = (spec / components).resolve()
            if (not directory.is_relative_to(spec.resolve())
                    or not directory.is_dir()
                    or not list(directory.glob("*.json"))):
                raise ValueError("invalid contract components directory")
            if any(directory.is_relative_to(record) for record in record_dirs):
                raise ValueError("active or supported components cannot come from proposals or release-records")
            if version == "0.4.0":
                for name in ("configuration.json", "delegation.json", "config-manifest.json"):
                    fixture = json.loads((directory / name).read_text(encoding="utf-8"))
                    if fixture.get("status") != "active" or not fixture.get("cases"):
                        raise ValueError(f"{name} must be active with cases")
                governance = json.loads((directory / "governance.json").read_text(encoding="utf-8"))
                vectors = governance.get("vectors", [])
                common = [v for v in vectors if isinstance(v, dict) and v.get("scope") == "common"]
                ids = [v.get("id") for v in vectors if isinstance(v, dict)]
                if (governance.get("status") != "active"
                        or governance.get("targetSpecVersion") != "0.4.0"
                        or len(common) != 11
                        or len(ids) != len(set(ids))):
                    raise ValueError("active 0.4.0 governance fixture must have 11 unique common vectors")
            if version == "0.5.0":
                for name in ("profile.json",):
                    fixture = json.loads((directory / name).read_text(encoding="utf-8"))
                    if fixture.get("specVersion") != "0.5.0" or fixture.get("profile") != "execution-correlation":
                        raise ValueError(f"{name} must declare the 0.5.0 execution-correlation profile")
                for name in ("correlation.json", "propagation.json", "mapping.json", "cor.json"):
                    fixture = json.loads((directory / name).read_text(encoding="utf-8"))
                    cases = fixture.get("cases")
                    if fixture.get("specVersion") != "0.5.0" or not isinstance(cases, list) or not cases:
                        raise ValueError(f"{name} must be a non-empty 0.5.0 fixture")
                    ids = [case.get("id") for case in cases if isinstance(case, dict)]
                    if len(ids) != len(cases) or len(ids) != len(set(ids)) or not all(isinstance(i, str) and i for i in ids):
                        raise ValueError(f"{name} cases must have unique non-empty ids")
                cor = json.loads((directory / "cor.json").read_text(encoding="utf-8"))
                if [case.get("id") for case in cor["cases"]] != [f"COR-{i:02d}" for i in range(1, 25)]:
                    raise ValueError("0.5.0 cor fixture must contain COR-01 through COR-24 in order")
        if status == "active":
            selected.append(version)
        if "wire" in entry:
            wire = entry["wire"]
            if status == "proposed" or not isinstance(wire, str) or not wire:
                raise ValueError("invalid contract wire directory")
            directory = (spec / wire).resolve()
            if not directory.is_relative_to(spec.resolve()) or not directory.is_dir():
                raise ValueError("invalid contract wire directory")
            if any(directory.is_relative_to(record) for record in record_dirs):
                raise ValueError("active or supported wire cannot come from proposals or release-records")
        if "execution" in entry:
            execution = entry["execution"]
            if status == "proposed" or not isinstance(execution, str) or not execution:
                raise ValueError("invalid contract execution directory")
            directory = (spec / execution).resolve()
            if (not directory.is_relative_to(spec.resolve()) or not directory.is_dir()
                    or not list(directory.glob("*.json"))):
                raise ValueError("invalid contract execution directory")
            if any(directory.is_relative_to(record) for record in record_dirs):
                raise ValueError("active or supported execution cannot come from proposals or release-records")
    if selected != [active]:
        raise ValueError("catalog active version must match SPEC_VERSION")


if __name__ == "__main__":
    validate(ROOT)
    print("contract version catalog and active component fixtures are current")
