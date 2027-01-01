from __future__ import annotations

import json
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT, validate


RECORD_DIR = Path("spec") / "release-records" / "0.4.0"
CLAIM_KEYS = ("governance", "portable-configuration", "governed-delegation")


def _contract(catalog: dict, version: object, spec: Path, root: Path) -> tuple[str, Path]:
    if not isinstance(version, str):
        raise ValueError("missing specification version")
    contract = catalog["versions"].get(version)
    if contract is None or contract["status"] == "proposed":
        raise ValueError("release binding requires an active or supported contract")
    return version, spec / contract["vectors"]


def all_binding_pairs(bindings: dict) -> list[tuple[str, str, str]]:
    groups = bindings.get("releaseGroups")
    if not isinstance(groups, list) or not groups:
        raise ValueError("implementation bindings must not be empty")
    pairs = []
    seen = set()
    for group in groups:
        if not isinstance(group, dict):
            raise ValueError("invalid release group")
        releases = group.get("releases")
        if not isinstance(releases, dict) or not releases:
            raise ValueError("releases must not be empty")
        version = group.get("specVersion")
        if not isinstance(version, str):
            raise ValueError("missing specification version")
        for language, tag in releases.items():
            if not isinstance(language, str) or not language or not isinstance(tag, str) or not tag:
                raise ValueError("release binding requires implementation and tag")
            key = (language, tag)
            if key in seen:
                raise ValueError("duplicate release binding")
            seen.add(key)
            pairs.append((version, language, tag))
    history = bindings.get("historicalReleaseBindings", [])
    if not isinstance(history, list):
        raise ValueError("historical release bindings must be a list")
    for row in history:
        if not isinstance(row, dict):
            raise ValueError("invalid historical release binding")
        language, tag, version = row.get("language"), row.get("releaseTag"), row.get("specVersion")
        if not all(isinstance(value, str) and value for value in (language, tag, version)):
            raise ValueError("historical release binding requires language, tag and spec version")
        key = (language, tag)
        if key in seen:
            raise ValueError("duplicate release binding")
        if keyword_in_group(bindings, version, language, tag):
            raise ValueError("historical release binding duplicates a current group binding")
        seen.add(key)
        pairs.append((version, language, tag))
    return pairs


def keyword_in_group(bindings: dict, version: str, language: str, tag: str) -> bool:
    for group in bindings.get("releaseGroups", []):
        if group.get("specVersion") == version and group.get("releases", {}).get(language) == tag:
            return True
    return False


def release_binding(root: Path, implementation: str, release: str) -> tuple[str, Path]:
    validate(root)
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    if bindings.get("schema") != 1:
        raise ValueError("unsupported implementation binding schema")
    selected = None
    for version, language, tag in all_binding_pairs(bindings):
        if (language, tag) == (implementation, release):
            selected = _contract(catalog, version, spec, root)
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


def _staged_tags(root: Path) -> set[str]:
    tags: set[str] = set()
    records = root / "spec" / "release-records"
    if not records.is_dir():
        return tags
    for contract_path in sorted(records.glob("*/contract.json")):
        contract = json.loads(contract_path.read_text(encoding="utf-8"))
        for expansion in contract.get("expansions", []):
            if not expansion.get("sourceTagsCreated", False):
                tags.update(expansion.get("plannedSourceTags", {}).values())
        for field in ("publicCapabilityExpansion", "deliverySnapshotExpansion", "minorSourceBump"):
            expansion = contract.get(field)
            if isinstance(expansion, dict) and not expansion.get("sourceTagsCreated", False):
                tags.update(expansion.get("plannedSourceTags", {}).values())
        staged_declared = contract.get("stagedSourceTags", {})
        if isinstance(staged_declared, dict):
            tags.update(value for value in staged_declared.values() if isinstance(value, str))
    return tags


def _record_claims(root: Path, version: str) -> dict[str, dict]:
    path = root / "spec" / "release-records" / version / "migration.json"
    if not path.is_file():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    claims = data.get("releaseClaims", {})
    if not isinstance(claims, dict):
        raise ValueError(f"{path}: releaseClaims must be an object")
    return claims


def check_runner_inventory(root: Path) -> None:
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    active_path = spec / "SPEC_VERSION"
    active = active_path.read_text(encoding="utf-8").strip() if active_path.is_file() else "0.4.0"
    record = root / "spec" / "release-records" / active
    runners_doc = json.loads((record / "runners.json").read_text(encoding="utf-8"))
    contract = json.loads((record / "contract.json").read_text(encoding="utf-8"))

    expected: dict[tuple[str, str], str] = {}
    for version, language, tag in all_binding_pairs(bindings):
        key = (language, tag)
        expected[key] = version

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

    staged_tags = _staged_tags(root)
    groups = {group["specVersion"]: group["releases"] for group in bindings["releaseGroups"]}
    claims_by_version = {version: _record_claims(root, version) for version in groups}
    for version, releases in groups.items():
        if version not in {"0.4.0", active}:
            continue
        claims = claims_by_version.get(version, {})
        claim_tags = {entry["releaseTag"]: lang for lang, entry in claims.items()}
        if len(claim_tags) != len(claims) or set(claim_tags.values()) != set(releases):
            raise ValueError(f"releaseClaims must map one-to-one to languages in the {version} binding group")
        if set(claim_tags) != set(releases.values()):
            raise ValueError(f"releaseClaims releaseTag set does not match the {version} binding group tags")

    claims_04 = claims_by_version.get("0.4.0", {})
    for key, version in expected.items():
        row = actual[key]
        language, tag = key
        if row["boundSpecVersion"] != version:
            raise ValueError(f"{key}: boundSpecVersion {row['boundSpecVersion']} != {version}")
        if row["currentVectorDirectory"] != catalog["versions"][version]["vectors"]:
            raise ValueError(f"{key}: currentVectorDirectory mismatch")
        if version == "0.4.0":
            claims = claims_04.get(language)
            current_row = claims is not None and claims["releaseTag"] == tag
            if current_row:
                if row.get("spec04Action") != "bound-0.4.0" or row.get("spec04TargetGroup") != "0.4.0":
                    raise ValueError(f"{key}: 0.4.0 row must use bound-0.4.0 action and target group")
                if row.get("spec04Claims") != claims["publicReleaseClaims"]:
                    raise ValueError(f"{key}: spec04Claims != publicReleaseClaims")
                if row.get("firstPartyPraxoCoreClaims") != claims["firstPartyPraxoCoreClaims"]:
                    raise ValueError(f"{key}: firstPartyPraxoCoreClaims mismatch")
                claim_values = claims["publicReleaseClaims"]
                if row.get("deliveryKind", "independent-core") == "independent-core":
                    if claim_values.get("governance") is not True:
                        raise ValueError(f"{key}: 0.4.0 binding requires governance claim")
                elif any(value is not False for value in claim_values.values()):
                    raise ValueError(f"{key}: Bridge/Sample snapshot must not claim Core capabilities")
            else:
                if row.get("spec04Action") != "retained-historical-binding-0.4.0" or row.get("spec04TargetGroup") != "0.4.0-historical":
                    raise ValueError(f"{key}: historical 0.4.0 row must be marked historical")
                historical_claims = row.get("spec04Claims")
                if not isinstance(historical_claims, dict) or not all(
                        isinstance(value, bool) for value in historical_claims.values()):
                    raise ValueError(f"{key}: historical release must retain boolean claims")
            expected_status = (
                "planned-source-tag-not-created" if tag in staged_tags else "pushed-source-tag"
            )
            if row.get("sourceTagStatus") != expected_status:
                raise ValueError(f"{key}: sourceTagStatus {row.get('sourceTagStatus')} != {expected_status}")
            continue
        if version == active:
            claims = claims_by_version.get(active, {}).get(language)
            if claims is None or claims["releaseTag"] != tag:
                raise ValueError(f"{key}: missing {active} release claim for current tag")
            if row.get("spec04Claims") != claims["publicReleaseClaims"]:
                raise ValueError(f"{key}: spec04Claims != publicReleaseClaims")
            if row.get("firstPartyPraxoCoreClaims") != claims["firstPartyPraxoCoreClaims"]:
                raise ValueError(f"{key}: firstPartyPraxoCoreClaims mismatch")
            expected_status = (
                "planned-source-tag-not-created" if tag in staged_tags else "pushed-source-tag"
            )
            if row.get("sourceTagStatus") != expected_status:
                raise ValueError(f"{key}: sourceTagStatus {row.get('sourceTagStatus')} != {expected_status}")
            continue
        if row.get("spec04Action") != "keep-bound-until-upgraded":
            raise ValueError(f"{key}: non-0.4.0 row must keep bound until upgraded")

if __name__ == "__main__":
    check_inventory(ROOT)
    check_runner_inventory(ROOT)
    print("released implementation bindings and runner inventory match the matrix and catalog")
