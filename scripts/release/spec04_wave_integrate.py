"""Record a verified SPEC 0.4.0 wave in shared bindings, claims, inventory and seed.

Central integrator use only, after language branches have been merged and their
native plus packaged-artifact tests have actually passed. Never creates git tags,
never pushes and never publishes registries.
"""

from __future__ import annotations

import argparse
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from scripts.checks.check_implementation_bindings import check_runner_inventory
from scripts.release.bump_language_versions import ReleaseEntry, _update_seed

CLAIM_KEYS = ("governance", "portable-configuration", "governed-delegation")
RECORD = Path("spec/release-records/0.4.0")
METADATA_PATHS = (
    Path("spec/implementation-bindings.json"),
    RECORD / "migration.json",
    RECORD / "contract.json",
    RECORD / "runners.json",
    Path("scripts/discovery/sync_language_registry_docs.py"),
    Path("spec/languages.md"),
    Path("docs/languages/registry-status.md"),
)


def _read_json(root: Path, rel: str) -> dict:
    return json.loads((root / rel).read_text(encoding="utf-8"))


def _write_json(root: Path, rel: str, data: dict) -> None:
    (root / rel).write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8", newline="\n",
    )


def _true_claims() -> dict[str, bool]:
    return {key: True for key in CLAIM_KEYS}


def _native_list_for(item: dict, cid: str) -> list[str]:
    nt = item["nativeTests"]
    if isinstance(nt, dict):
        nt = nt.get(cid, [])
    if not isinstance(nt, list):
        raise ValueError(f"{item['bindingKey']}: nativeTests must contain lists of paths")
    return list(nt)


def apply_wave_metadata(root: Path, spec: dict) -> None:
    items = spec["languages"]
    if not items:
        raise ValueError("wave spec must list at least one language")
    for field in ("bindingKey", "tag", "seedName", "dirName"):
        values = [item[field] for item in items]
        if len(values) != len(set(values)):
            raise ValueError(f"duplicate wave {field}")
    for item in items:
        if item.get("acceptance") != {"native": "passed", "artifact": "passed"}:
            raise ValueError(f"{item['bindingKey']}: explicit native and artifact acceptance required")
        if not item.get("regressionStatus"):
            raise ValueError(f"{item['bindingKey']}: explicit regressionStatus required")
        for cid in CLAIM_KEYS:
            paths = _native_list_for(item, cid)
            if not paths or any(not isinstance(p, str) or not p.strip() for p in paths):
                raise ValueError(f"{item['bindingKey']}: missing nativeTests for {cid}")
        paths = item["artifactTests"]
        if not isinstance(paths, list) or not paths or any(
            not isinstance(p, str) or not p.strip() for p in paths
        ):
            raise ValueError(f"{item['bindingKey']}: missing artifactTests")
    with tempfile.TemporaryDirectory(prefix="praxo-spec04-wave-") as directory:
        staged = Path(directory)
        for rel in (*METADATA_PATHS, Path("spec/contract-versions.json")):
            target = staged / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root / rel, target)
        _apply_wave_metadata(staged, spec)
        for rel in METADATA_PATHS:
            updated = (staged / rel).read_bytes()
            if updated != (root / rel).read_bytes():
                (root / rel).write_bytes(updated)


def _apply_wave_metadata(root: Path, spec: dict) -> None:
    items = spec["languages"]
    if not items:
        raise ValueError("wave spec must list at least one language")

    bindings_rel = "spec/implementation-bindings.json"
    bindings = _read_json(root, bindings_rel)
    groups = {g["specVersion"]: g["releases"] for g in bindings["releaseGroups"]}
    if "0.4.0" not in groups or "0.3.0" not in groups:
        raise ValueError("implementation-bindings must have 0.3.0 and 0.4.0 groups")
    before_03 = copy.deepcopy(groups["0.3.0"])
    before_02 = copy.deepcopy(groups.get("0.2.0", {}))

    group04 = groups["0.4.0"]
    for item in items:
        bkey = item["bindingKey"]
        tag = item["tag"]
        old_tag = item["oldTag"]
        if groups["0.3.0"].get(bkey) != old_tag:
            raise ValueError(f"{bkey}: 0.3.0 binding {groups['0.3.0'].get(bkey)!r} != expected old tag {old_tag!r}")
        if bkey in group04 and group04[bkey] != tag:
            raise ValueError(f"{bkey}: already bound in 0.4.0 to {group04[bkey]!r}, refusing overwrite with {tag!r}")
        for other_lang, other_tag in group04.items():
            if other_lang != bkey and other_tag == tag:
                raise ValueError(f"tag {tag} already bound to {other_lang} in 0.4.0 group")
        group04[bkey] = tag

    if groups["0.3.0"] != before_03 or groups.get("0.2.0", {}) != before_02:
        raise AssertionError("prior binding groups were modified")

    migration_rel = RECORD / "migration.json"
    migration = _read_json(root, migration_rel)
    release_claims = migration["releaseClaims"]
    claims = _true_claims()
    for item in items:
        bkey = item["bindingKey"]
        existing = release_claims.get(bkey)
        if existing and existing["releaseTag"] != item["tag"]:
            raise ValueError(f"{bkey}: releaseClaims already exists for {existing['releaseTag']}")
        release_claims[bkey] = {
            "releaseTag": item["tag"],
            "publicReleaseClaims": dict(claims),
            "firstPartyPraxoCoreClaims": dict(claims),
        }

    contract_rel = RECORD / "contract.json"
    contract = _read_json(root, contract_rel)
    for comp in contract["components"]:
        cid = comp["id"]
        if cid not in CLAIM_KEYS:
            continue
        for item in items:
            bkey = item["bindingKey"]
            for field in ("claimedBy", "publicReleaseClaimedBy"):
                if bkey not in comp[field]:
                    comp[field].append(bkey)
            if bkey in comp.get("notClaimedBy", []):
                raise ValueError(f"{bkey}: still listed in notClaimedBy for {cid}")
            comp.setdefault("sourceEvidence", {})[bkey] = {
                "status": "native-acceptance-complete",
                "nativeTests": _native_list_for(item, cid),
                "artifactTests": list(item["artifactTests"]),
            }

    expansions = contract.setdefault("expansions", [])
    planned = {item["bindingKey"]: item["tag"] for item in items}
    langs = [item["bindingKey"] for item in items]
    exp_entry = {
        "id": spec["id"],
        "date": spec.get("date", "2026-12-25"),
        "languages": langs,
        "plannedSourceTags": planned,
        "publicReleaseClaimsAllThree": list(langs),
        "sourceTagsCreated": False,
        "registryPublicationPerformed": False,
    }
    existing_idx = next((i for i, e in enumerate(expansions) if e["id"] == spec["id"]), None)
    if existing_idx is None:
        expansions.append(exp_entry)
    else:
        expansions[existing_idx] = exp_entry

    runners_rel = RECORD / "runners.json"
    runners_doc = _read_json(root, runners_rel)
    rows = runners_doc["runners"]
    by_key = {(r["language"], r["releaseTag"]): r for r in rows}
    for item in items:
        key = (item["bindingKey"], item["tag"])
        row = {
            "language": item["bindingKey"],
            "releaseTag": item["tag"],
            "boundSpecVersion": "0.4.0",
            "currentVectorDirectory": "vectors",
            "deliveryKind": item.get("deliveryKind", "independent-core"),
            "localRegressionStatus": item["regressionStatus"],
            "spec04Action": "bound-0.4.0",
            "spec04TargetGroup": "0.4.0",
            "spec04Claims": dict(claims),
            "firstPartyPraxoCoreClaims": dict(claims),
            "sourceTagStatus": "planned-source-tag-not-created",
        }
        if key in by_key:
            by_key[key].update(row)
        else:
            rows.append(row)
            by_key[key] = row

    _write_json(root, bindings_rel, bindings)
    _write_json(root, migration_rel, migration)
    _write_json(root, contract_rel, contract)
    _write_json(root, runners_rel, runners_doc)

    seed_errors: list[str] = []
    for item in items:
        old_base = item["oldVersion"]
        entry = ReleaseEntry(
            name=item["seedName"],
            current=old_base,
            target=item["version"],
            source_tag=item["tag"],
            mirror_repo=f"axisvela/praxo-core-{item['dirName']}",
            mirror_tag=f"v{item['version']}",
            registry_workflow=None,
            bump="minor",
        )
        _update_seed(entry, root, seed_errors)
    if seed_errors:
        raise ValueError("seed update failed: " + "; ".join(seed_errors))

    matrix_path = root / "spec" / "languages.md"
    text = matrix_path.read_text(encoding="utf-8")
    pre, rest = text.split("## Matrix\n", 1)
    mat, post = rest.split("\n## CI Coverage", 1)
    lines = mat.splitlines()
    for item in items:
        display = item["matrixDisplay"]
        matches = [i for i, line in enumerate(lines) if line.startswith(f"| {display} |")]
        if len(matches) != 1:
            raise ValueError(f"matrix row not uniquely found for {display}")
        i = matches[0]
        cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
        if len(cells) != 6:
            raise ValueError(f"matrix row has {len(cells)} cells: {display}")
        if cells[3].strip("`") not in (item["oldTag"], item["tag"]):
            raise ValueError(f"{display}: matrix tag {cells[3]} unexpected")
        cells[3] = f"`{item['tag']}`"
        notes = cells[5]
        notes = re.sub(
            r"((?:working\s+)?source\s+)`" + re.escape(item["oldVersion"]) + r"`",
            r"\g<1>`" + item["version"] + "`",
            notes,
        )
        notes = notes.replace(f"source tag `{item['oldTag']}`", f"source tag `{item['tag']}`")
        notes = notes.replace("execution contract 0.3.0", "execution contract 0.4.0")
        marker = f"staged 0.4.0 source tag {item['tag']} (tag not created, registry version unchanged)"
        if marker not in notes:
            notes = notes + f"; {marker}"
        cells[5] = notes
        lines[i] = "| " + " | ".join(cells) + " |"
    non_empty = [l for l in lines if l.strip()]
    new_mat = "\n\n" + "\n".join(non_empty) + "\n"
    matrix_path.write_text(pre + "## Matrix\n" + new_mat + "\n## CI Coverage" + post, encoding="utf-8", newline="\n")

    rs_path = root / "docs" / "languages" / "registry-status.md"
    rs_text = rs_path.read_text(encoding="utf-8")
    out_lines = []
    for line in rs_text.splitlines():
        if line.startswith("| "):
            for item in items:
                disp = item["matrixDisplay"]
                if line.startswith(f"| {disp} |") and item["oldTag"] in line:
                    cells = [c.strip() for c in line.strip().strip("|").split("|")]
                    if len(cells) == 5:
                        cells[4] = cells[4].replace(item["oldTag"], item["tag"])
                        if "staged source binding" not in cells[4]:
                            cells[4] += "; staged source binding (tag not pushed)"
                        line = "| " + " | ".join(cells) + " |"
                    break
        out_lines.append(line)
    rs_path.write_text("\n".join(out_lines) + "\n", encoding="utf-8", newline="\n")

    check_runner_inventory(root)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec-json", required=True)
    parser.add_argument("--skip-generators", action="store_true")
    args = parser.parse_args(argv)
    root = Path(__file__).resolve().parents[2]
    spec = json.loads(Path(args.spec_json).read_text(encoding="utf-8"))
    apply_wave_metadata(root, spec)
    if not args.skip_generators:
        for cmd in (
            [sys.executable, "-m", "scripts.discovery.sync_language_registry_docs"],
            [sys.executable, "-m", "scripts.discovery.sync_support_status"],
        ):
            subprocess.run(cmd, cwd=root, check=True, timeout=180, stdin=subprocess.DEVNULL)
    print(json.dumps({"status": "ok", "wave": spec["id"], "languages": [i["bindingKey"] for i in spec["languages"]]}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
