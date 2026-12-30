from __future__ import annotations

import json
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT

FIELDS = ("language", "registry", "package", "publishedVersion", "sourceTag", "specVersion")


def load_bindings(root: Path = ROOT) -> dict:
    path = root / "spec" / "published-package-bindings.json"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"published package bindings are unreadable: {error}") from error
    if not isinstance(data, dict) or data.get("schema") != 1:
        raise ValueError("unsupported published package binding schema")
    return data


def _base_version(version: str) -> str:
    base = version[1:] if version.startswith("v") else version
    return base.removesuffix("-1")


def validate_bindings(root: Path = ROOT, bindings: dict | None = None) -> int:
    bindings = load_bindings(root) if bindings is None else bindings
    if not isinstance(bindings, dict) or bindings.get("schema") != 1:
        raise ValueError("unsupported published package binding schema")
    rows = bindings.get("bindings")
    if not isinstance(rows, list) or not rows:
        raise ValueError("published package bindings must not be empty")
    catalog = json.loads((root / "spec" / "contract-versions.json").read_text(encoding="utf-8"))
    versions = catalog.get("versions")
    metadata = json.loads((root / "language" / "registry-metadata.json").read_text(encoding="utf-8"))
    if not isinstance(versions, dict) or not isinstance(metadata, dict):
        raise ValueError("missing catalog versions or registry metadata")

    expected = {
        language: entry for language, entry in metadata.items()
        if isinstance(entry, dict) and entry.get("published_version")
    }
    seen_languages = set()
    seen_packages = set()
    for index, row in enumerate(rows):
        if not isinstance(row, dict):
            raise ValueError(f"published package binding {index} must be an object")
        missing = [field for field in FIELDS if not isinstance(row.get(field), str) or not row[field].strip()]
        if missing:
            raise ValueError(f"published package binding {index} missing fields: {', '.join(missing)}")
        unknown = sorted(set(row) - set(FIELDS))
        if unknown:
            raise ValueError(f"published package binding {index} has unexpected fields: {', '.join(unknown)}")
        language = row["language"]
        if language in seen_languages:
            raise ValueError(f"duplicate published package binding for {language}")
        if (row["registry"], row["package"]) in seen_packages:
            raise ValueError(f"duplicate published package registry target: {row['registry']}/{row['package']}")
        if language not in expected:
            raise ValueError(f"published package binding {language} has no published registry metadata")
        entry = expected[language]
        seen_languages.add(language)
        seen_packages.add((row["registry"], row["package"]))
        if row["registry"] != entry.get("registry"):
            raise ValueError(f"{language}: registry {row['registry']!r} != {entry.get('registry')!r}")
        if row["package"] != entry.get("package"):
            raise ValueError(f"{language}: package {row['package']!r} != {entry.get('package')!r}")
        if row["publishedVersion"] != entry.get("published_version"):
            raise ValueError(
                f"{language}: publishedVersion {row['publishedVersion']!r} != {entry.get('published_version')!r}"
            )
        spec_version = row["specVersion"]
        contract = versions.get(spec_version)
        if not isinstance(contract, dict) or contract.get("status") not in {"active", "supported"}:
            raise ValueError(f"{language}: specVersion {spec_version!r} is not an active or supported contract")
        vectors = root / "spec" / contract.get("vectors", "")
        if not contract.get("vectors") or not vectors.is_dir():
            raise ValueError(f"{language}: specVersion {spec_version!r} vectors directory is missing")
        metadata_tag = entry.get("tag")
        if not isinstance(metadata_tag, str) or "/" not in metadata_tag:
            raise ValueError(f"{language}: registry metadata has no source tag prefix")
        prefix = metadata_tag.split("/", 1)[0]
        expected_tag = f"{prefix}/v{_base_version(row['publishedVersion'])}"
        if row["sourceTag"] != expected_tag:
            raise ValueError(f"{language}: sourceTag {row['sourceTag']!r} != {expected_tag!r}")
        if row["sourceTag"] == metadata_tag and spec_version != entry.get("spec_version"):
            raise ValueError(
                f"{language}: specVersion {spec_version!r} != current source binding {entry.get('spec_version')!r}"
            )
    missing_languages = sorted(set(expected) - seen_languages)
    if missing_languages:
        raise ValueError(f"published package bindings missing languages: {missing_languages}")
    return len(rows)


def main() -> None:
    count = validate_bindings(ROOT)
    print(f"validated {count} published package bindings")


if __name__ == "__main__":
    main()
