"""Verify SPEC 0.4.0 expansion claimants have complete native and artifact evidence wiring.

This is a static/metadata gate. Runtime execution is performed by each language's
native and packaged-artifact test commands locally and in owner CI jobs.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLAIM_KEYS = ("governance", "portable-configuration", "governed-delegation")
RECORD = Path("spec/release-records/0.4.0")
META_KEYS = {"Octave": "GNU Octave", "OCaml / Caml": "OCaml", "Delphi": "Delphi / Free Pascal"}


def _read_json(root: Path, rel: str) -> dict:
    return json.loads((root / rel).read_text(encoding="utf-8"))


def _module_or_path_refs(rel: str) -> set[str]:
    refs = {rel, rel.replace("/", "\\")}
    if rel.endswith(".py"):
        refs.add(rel[:-3].replace("/", "."))
    return refs


def check_expansions(root: Path = ROOT, languages: list[str] | None = None) -> list[str]:
    contract = _read_json(root, RECORD / "contract.json")
    migration = _read_json(root, RECORD / "migration.json")
    runners_doc = _read_json(root, RECORD / "runners.json")
    bindings = _read_json(root, "spec/implementation-bindings.json")
    metadata = _read_json(root, "language/registry-metadata.json")

    expansions = contract.get("expansions", [])
    planned_langs: list[str] = []
    staged_tags: set[str] = set()
    for exp in expansions:
        for lang in exp.get("languages", []):
            if lang not in planned_langs:
                planned_langs.append(lang)
        if not exp.get("sourceTagsCreated", False):
            staged_tags.update(exp.get("plannedSourceTags", {}).values())

    target_langs = list(languages) if languages is not None else planned_langs
    errors: list[str] = []

    binding_versions: dict[tuple[str, str], str] = {}
    for group in bindings.get("releaseGroups", []):
        for lang, tag in group["releases"].items():
            binding_versions[(lang, tag)] = group["specVersion"]
    for row in bindings.get("historicalReleaseBindings", []):
        binding_versions[(row["language"], row["releaseTag"])] = row["specVersion"]
    planned_by_lang: dict[str, str] = {}
    for exp in expansions:
        for lang, tag in exp.get("plannedSourceTags", {}).items():
            planned_by_lang[lang] = tag
            if binding_versions.get((lang, tag)) != "0.4.0":
                errors.append(f"{lang}: planned source tag {tag} is not bound to 0.4.0")

    release_claims = migration.get("releaseClaims", {})
    runner_rows = {(r["language"], r["releaseTag"]): r for r in runners_doc.get("runners", [])}
    components = {c["id"]: c for c in contract.get("components", [])}
    workflows_text = ""
    wf_dir = root / ".github" / "workflows"
    if wf_dir.is_dir():
        workflows_text = "\n".join(
            p.read_text(encoding="utf-8") for p in sorted(wf_dir.glob("*.yml"))
        )

    for lang in target_langs:
        if lang not in planned_langs and languages is not None:
            errors.append(f"{lang}: not listed in contract.json expansions")
            continue
        claims = release_claims.get(lang)
        tag = claims.get("releaseTag") if isinstance(claims, dict) else planned_by_lang.get(lang)
        if not tag:
            errors.append(f"{lang}: missing 0.4.0 binding tag")
            continue
        if claims:
            if claims.get("releaseTag") not in {t for (l, t) in binding_versions if l == lang}:
                errors.append(f"{lang}: releaseClaims releaseTag mismatch")
            expected_claim = {k: True for k in CLAIM_KEYS}
            if claims.get("publicReleaseClaims") != expected_claim:
                errors.append(f"{lang}: publicReleaseClaims must enable all three capabilities")
            if claims.get("firstPartyPraxoCoreClaims") != expected_claim:
                errors.append(f"{lang}: firstPartyPraxoCoreClaims must enable all three capabilities")

        expected_claims = {k: True for k in CLAIM_KEYS}
        rows = [runner_rows[(lang, t)] for (l, t) in runner_rows
                if l == lang and binding_versions.get((l, t)) == "0.4.0"
                and runner_rows[(l, t)].get("boundSpecVersion") == "0.4.0"]
        row = next((r for r in rows if r.get("spec04Claims") == expected_claims
                    and r.get("currentVectorDirectory") == "vectors"), None)
        if row is None:
            errors.append(f"{lang}: missing runner inventory row for {tag}")
        elif row.get("spec04Claims") != expected_claims:
            errors.append(f"{lang}: runner spec04Claims must be all true")

        for cid in CLAIM_KEYS:
            comp = components.get(cid)
            if not comp:
                errors.append(f"missing component {cid} in contract.json")
                continue
            if lang not in comp.get("claimedBy", []) or lang not in comp.get("publicReleaseClaimedBy", []):
                errors.append(f"{lang}: not in component {cid} claimedBy/publicReleaseClaimedBy")
            evidence = comp.get("sourceEvidence", {}).get(lang)
            if not isinstance(evidence, dict):
                errors.append(f"{lang}: missing sourceEvidence[{lang!r}] in component {cid}")
                continue
            if evidence.get("status") != "native-acceptance-complete":
                errors.append(f"{lang}/{cid}: sourceEvidence status must be native-acceptance-complete")
            native_tests = evidence.get("nativeTests", [])
            artifact_tests = evidence.get("artifactTests", [])
            if not native_tests:
                errors.append(f"{lang}/{cid}: nativeTests must be non-empty")
            if not artifact_tests:
                errors.append(f"{lang}/{cid}: artifactTests must be non-empty")

        native_paths: set[str] = set()
        artifact_paths: set[str] = set()
        for comp in components.values():
            ev = comp.get("sourceEvidence", {}).get(lang)
            if isinstance(ev, dict):
                native_paths.update(ev.get("nativeTests", []))
                artifact_paths.update(ev.get("artifactTests", []))

        native_blob = ""
        for rel in sorted(native_paths):
            p = root / rel
            if not p.is_file():
                errors.append(f"{lang}: native test file missing: {rel}")
            else:
                native_blob += p.read_text(encoding="utf-8", errors="replace") + "\n"
        for marker in ("delegation.json", "config-manifest.json", "configuration.json", "governance"):
            if marker not in native_blob:
                errors.append(f"{lang}: native tests do not reference shared fixture marker {marker}")

        for rel in sorted(artifact_paths):
            p = root / rel
            if not p.is_file():
                errors.append(f"{lang}: artifact test file missing: {rel}")
                continue
            if not any(ref in workflows_text for ref in _module_or_path_refs(rel)):
                errors.append(f"{lang}: artifact test {rel} is not wired into any .github/workflows/*.yml")

        meta_key = META_KEYS.get(lang, lang)
        meta_entry = metadata.get(meta_key)
        if not isinstance(meta_entry, dict):
            errors.append(f"{lang}: missing registry-metadata entry {meta_key}")
        else:
            if not meta_entry.get("tag"):
                errors.append(f"{lang}: registry-metadata tag is missing")
            if meta_entry.get("spec_version") not in ("0.4.0", "0.5.0"):
                errors.append(f"{lang}: registry-metadata spec_version must be 0.4.0 or 0.5.0")

    if errors:
        raise ValueError("SPEC 0.4.0 expansion check failed:\n- " + "\n- ".join(errors))
    return target_langs


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--languages", help="comma-separated language keys to validate (default: all expansions)")
    args = parser.parse_args(argv)
    langs = [s.strip() for s in args.languages.split(",") if s.strip()] if args.languages else None
    try:
        checked = check_expansions(ROOT, langs)
    except (ValueError, OSError, json.JSONDecodeError) as error:
        print(error, flush=True)
        return 1
    print(json.dumps({"status": "ok", "checked": checked, "count": len(checked)}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
