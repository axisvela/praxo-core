from __future__ import annotations

import json
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT, validate


RECORD_DIR = Path("spec") / "proposals" / "0.4.0"
CLAIM_KEYS = ("governance", "portable-configuration", "governed-delegation")


def release_binding(root: Path, implementation: str, release: str) -> tuple[str, Path]:
    validate(root)
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    if bindings.get("schema") != 1:
        raise ValueError("unsupported implementation binding schema")
    groups = bindings.get("releaseGroups")
    if not isinstance(groups, list) or not groups:
        raise ValueError("implementation bindings must not be empty")
    seen = set()
    selected = None
    for group in groups:
        if not isinstance(group, dict):
            raise ValueError("invalid release group")
        version = group.get("specVersion")
        if not isinstance(version, str):
            raise ValueError("missing specification version")
        contract = catalog["versions"].get(version)
        if contract is None or contract["status"] == "proposed":
            raise ValueError("release binding requires an active or supported contract")
        releases = group.get("releases")
        if not isinstance(releases, dict) or not releases:
            raise ValueError("releases must not be empty")
        for language, tag in releases.items():
            if not isinstance(language, str) or not language or not isinstance(tag, str) or not tag:
                raise ValueError("release binding requires implementation and tag")
            key = (language, tag)
            if key in seen:
                raise ValueError("duplicate release binding")
            seen.add(key)
            if key == (implementation, release):
                selected = (version, spec / contract["vectors"])
    if selected is None:
        raise ValueError("unknown implementation or release; no global fallback")
    return selected


def check_inventory(root: Path) -> None:
    matrix = (root / "spec" / "languages.md").read_text(encoding="utf-8")
    count = 0
    for line in matrix.splitlines():
        cells = [cell.strip() for cell in line.split("|")]
        if len(cells) >= 7 and cells[3] == "released":
            release_binding(root, cells[1], cells[4].strip("`"))
            count += 1
    if not count:
        raise ValueError("released implementation matrix must not be empty")


def check_runner_inventory(root: Path) -> None:
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    record = root / RECORD_DIR
    runners_doc = json.loads((record / "runners.json").read_text(encoding="utf-8"))
    contract = json.loads((record / "contract.json").read_text(encoding="utf-8"))
    migration = json.loads((record / "migration.json").read_text(encoding="utf-8"))

    expected: dict[tuple[str, str], str] = {}
    for group in bindings["releaseGroups"]:
        for language, tag in group["releases"].items():
            key = (language, tag)
            if key in expected:
                raise ValueError(f"duplicate implementation binding: {key}")
            expected[key] = group["specVersion"]

    rows = runners_doc["runners"]
    actual: dict[tuple[str, str], dict] = {}
    for row in rows:
        key = (row["language"], row["releaseTag"])
        if key in actual:
            raise ValueError(f"duplicate runner inventory entry: {key}")
        actual[key] = row
    if set(actual) != set(expected):
        missing = sorted(set(expected) - set(actual))
        extra = sorted(set(actual) - set(expected))
        raise ValueError(f"runner inventory mismatch: missing={missing}, extra={extra}")

    release_claims = migration.get("releaseClaims", {})
    claim_tags = {entry["releaseTag"]: lang for lang, entry in release_claims.items()}
    group_04 = next(
        (g["releases"] for g in bindings["releaseGroups"] if g["specVersion"] == "0.4.0"), {}
    )
    if len(claim_tags) != len(release_claims) or set(claim_tags.values()) != set(group_04):
        raise ValueError("releaseClaims must map one-to-one to languages in the 0.4.0 binding group")
    if set(claim_tags) != set(group_04.values()):
        raise ValueError("releaseClaims releaseTag set does not match the 0.4.0 binding group tags")

    staged_tags = {
        tag
        for expansion in contract.get("expansions", [])
        if not expansion.get("sourceTagsCreated", False)
        for tag in expansion.get("plannedSourceTags", {}).values()
    }
    for key, version in expected.items():
        row = actual[key]
        language = key[0]
        if row["boundSpecVersion"] != version:
            raise ValueError(f"{key}: boundSpecVersion {row['boundSpecVersion']} != {version}")
        if row["currentVectorDirectory"] != catalog["versions"][version]["vectors"]:
            raise ValueError(f"{key}: currentVectorDirectory mismatch")
        if version == "0.4.0":
            if row.get("spec04Action") != "bound-0.4.0" or row.get("spec04TargetGroup") != "0.4.0":
                raise ValueError(f"{key}: 0.4.0 row must use bound-0.4.0 action and target group")
            claims = release_claims[language]
            if claims["releaseTag"] != key[1]:
                raise ValueError(f"{key}: releaseClaims releaseTag mismatch")
            if row.get("spec04Claims") != claims["publicReleaseClaims"]:
                raise ValueError(f"{key}: spec04Claims != publicReleaseClaims")
            if row.get("firstPartyPraxoCoreClaims") != claims["firstPartyPraxoCoreClaims"]:
                raise ValueError(f"{key}: firstPartyPraxoCoreClaims mismatch")
            if row["spec04Claims"]["governance"] is not True:
                raise ValueError(f"{key}: 0.4.0 binding requires governance claim")
            expected_status = (
                "planned-source-tag-not-created" if key[1] in staged_tags else "pushed-source-tag"
            )
            if row.get("sourceTagStatus") != expected_status:
                raise ValueError(f"{key}: sourceTagStatus {row.get('sourceTagStatus')} != {expected_status}")
        elif row.get("spec04Action") != "keep-bound-until-upgraded":
            raise ValueError(f"{key}: non-0.4.0 row must keep bound until upgraded")


if __name__ == "__main__":
    check_inventory(ROOT)
    check_runner_inventory(ROOT)
    print("released implementation bindings and runner inventory match the matrix and catalog")
