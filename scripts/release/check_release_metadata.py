#!/usr/bin/env python3
"""Check canonical release metadata consistency.

The check is structural: it does not publish, tag, or prove that CI passed for the
current revision. It only prevents documentation and version files from drifting
apart before a release decision.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

SEMVER = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")
REVISION_ROW = re.compile(r"^\|\s*Revision\s*\|\s*`([0-9a-f]{40})`\s*\|", re.MULTILINE)
RELEASE_ROW = re.compile(r"^\|\s*(\d+\.\d+\.\d+)\s*\|", re.MULTILINE)


def _read(path: Path, errors: list[str]) -> str:
    try:
        return path.read_text(encoding="utf-8")
    except OSError:
        errors.append(f"missing file: {path}")
        return ""


def _check_version(root: Path, errors: list[str]) -> tuple[str, int | None]:
    version = _read(root / "language/go/VERSION", errors).strip()
    if not version:
        errors.append("VERSION: empty")
        return version, None
    match = SEMVER.fullmatch(version)
    if match is None:
        errors.append(f"VERSION: expected plain X.Y.Z without a pre-release suffix, got {version!r}")
        return version, None
    return version, int(match.group(1))


def _check_release_files(root: Path, version: str, errors: list[str]) -> None:
    for relative, label in (
        (f"language/go/api/{version}.txt", "API snapshot"),
        (f"docs/releases/{version}.md", "English release notes"),
        (f"docs/zh-CN/releases/{version}.md", "zh-CN release notes"),
    ):
        text = _read(root / relative, errors)
        if not text.strip():
            errors.append(f"{label}: empty or missing at {relative}")
        elif relative.startswith("docs/") and not text.lstrip().startswith(f"# PRAXO-CORE {version}"):
            errors.append(f"{label}: title must start with '# PRAXO-CORE {version}'")

    changelog = _read(root / "CHANGELOG.md", errors)
    if f"## [{version}]" not in changelog:
        errors.append(f"CHANGELOG.md: missing '## [{version}]' section")


def _published_version(root: Path, errors: list[str]) -> str:
    relative = "language/registry-metadata.json"
    try:
        data = json.loads(_read(root / relative, errors))
        published = data["Go"]["published_version"].removeprefix("v")
        if not SEMVER.fullmatch(published):
            raise ValueError("expected plain X.Y.Z")
        return published
    except (KeyError, TypeError, AttributeError, ValueError) as error:
        errors.append(f"{relative}: invalid Go published_version: {error}")
        return ""


def _check_release_indexes(root: Path, version: str, published: str, errors: list[str]) -> None:
    pending = version != published
    statuses = []
    for relative, marker in (
        ("docs/releases/index.md", f"Core `{published}` is the current framework release."),
        ("docs/zh-CN/releases/index.md", f"当前框架核心版本为 `{published}`"),
    ):
        text = _read(root / relative, errors)
        if marker not in text:
            errors.append(f"{relative}: missing current-version marker for published {published}")
        rows = RELEASE_ROW.findall(text)
        if not rows:
            errors.append(f"{relative}: missing release table")
        elif rows[0] != version:
            errors.append(f"{relative}: first release row is {rows[0]}, want {version}")
        if f"]({version}.md)" not in text:
            errors.append(f"{relative}: missing release-note link for {version}")
        notes = _read(root / str(Path(relative).parent / f"{version}.md"), errors)
        status = next((line.removeprefix("**Status:** ") for line in notes.splitlines()
                       if line.startswith("**Status:** ")), "")
        statuses.append(status)
        if pending:
            if status not in ("prepared", "source tagged"):
                errors.append(f"{relative}: source {version} release notes must declare prepared or source tagged status")
            row = next((line for line in text.splitlines() if re.match(r"^\|\s*" + re.escape(version) + r"\s*\|", line)), "")
            if f"**{status}**" not in row:
                errors.append(f"{relative}: source {version} row must be explicitly {status or 'prepared'}")
            stale = (
                f"Core `{version}` is the current framework release.",
                f"当前框架核心版本为 `{version}`",
            )
            if any(label in text for label in stale):
                errors.append(f"{relative}: pending version must not be represented as published")
        if not pending and status in ("prepared", "source tagged"):
            errors.append(f"{relative}: pending source status must not match published_version")
        if pending:
            claims = notes + "\n" + text
            if re.search(r"\*\*(?:Released|Published|已发布|发布日期)[：:]\*\*", claims):
                errors.append(f"{relative}: pending version must not claim release or publication evidence")
            tag = f"**Tag:** `v{version}`"
            if status == "source tagged" and tag not in notes.splitlines():
                errors.append(f"{relative}: source tagged notes require matching Tag field")
            if status == "prepared" and re.search(
                r"\*\*(?:Tag|标签)[：:]\*\*|"
                r"(?:Source tag|source tag|源码标签)\s*`v" + re.escape(version) + r"`", claims,
            ):
                errors.append(f"{relative}: prepared version must not claim release, publication, or tag evidence")
    if len(set(statuses)) != 1:
        errors.append("release notes: bilingual source statuses must match")


def _check_module(root: Path, major: int | None, errors: list[str]) -> None:
    go_mod = _read(root / "language/go/go.mod", errors)
    module = ""
    for line in go_mod.splitlines():
        if line.startswith("module "):
            module = line.split()[1]
            break
    if not module:
        errors.append("go.mod: missing module line")
        return
    if major is None:
        return
    if major >= 2:
        if not module.endswith(f"/v{major}"):
            errors.append(f"go.mod: module {module!r} must end with /v{major}")
    elif re.search(r"/v\d+$", module):
        errors.append(f"go.mod: module {module!r} must not carry a /vN suffix before v2")


def _check_agent_map(root: Path, version: str, errors: list[str]) -> None:
    spec_version = _read(root / "spec/SPEC_VERSION", errors).strip()
    if not SEMVER.fullmatch(spec_version):
        errors.append(f"spec/SPEC_VERSION: expected plain X.Y.Z, got {spec_version!r}")
    raw = _read(root / "docs/getting-started/agent-integration.json", errors)
    if not raw:
        return
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as error:
        errors.append(f"docs/getting-started/agent-integration.json: invalid JSON: {error}")
        return
    if data.get("specVersion") != spec_version:
        errors.append(
            "docs/getting-started/agent-integration.json: specVersion "
            f"{data.get('specVersion')!r} does not match {spec_version!r}"
        )
    entries = data.get("languages")
    if not isinstance(entries, list):
        errors.append("docs/getting-started/agent-integration.json: languages must be a list")
        return
    go_entry = next((entry for entry in entries if isinstance(entry, dict) and entry.get("language") == "Go"), None)
    if go_entry is None:
        errors.append("docs/getting-started/agent-integration.json: missing Go entry")
    elif go_entry.get("version") != version:
        errors.append(
            "docs/getting-started/agent-integration.json: Go version "
            f"{go_entry.get('version')!r} does not match source {version!r}"
        )


def _check_public_entry_points(root: Path, version: str, errors: list[str]) -> None:
    for relative in ("README.md", "docs/index.md", "docs/zh-CN/index.md"):
        text = _read(root / relative, errors)
        if "go get github.com/axisvela/praxo-core-go/v2" not in text:
            errors.append(f"{relative}: missing Go install command")
        if f"releases/{version}.md" not in text:
            errors.append(f"{relative}: missing release-note link for {version}")
        for pin in re.findall(r"github\.com/axisvela/praxo-core-go/v2@(v\d+\.\d+\.\d+)", text):
            if pin != f"v{version}":
                errors.append(
                    f"{relative}: stale Go install pin {pin}; use current v{version} or omit the version"
                )


def _check_evidence_labels(root: Path, errors: list[str]) -> None:
    for relative in ("docs/project/evaluation/verification-evidence.md", "docs/zh-CN/project/evaluation/verification-evidence.md"):
        text = _read(root / relative, errors)
        lowered = text.lower()
        if "current ci behavior job" in lowered or "当前 CI behavior job" in text:
            errors.append(f"{relative}: a recorded CI run must not be labeled current")
    for relative in ("docs/languages/behavior-lab-matrix.md", "docs/zh-CN/languages/behavior-lab-matrix.md"):
        text = _read(root / relative, errors)
        if REVISION_ROW.search(text) is None:
            errors.append(f"{relative}: missing a full 40-character Revision row")


def validate(root: Path) -> list[str]:
    errors: list[str] = []
    version, major = _check_version(root, errors)
    published = _published_version(root, errors)
    if version:
        _check_release_files(root, version, errors)
        if published:
            if SEMVER.fullmatch(version) and tuple(map(int, version.split("."))) < tuple(map(int, published.split("."))):
                errors.append("VERSION: source version must not precede published_version")
            _check_release_indexes(root, version, published, errors)
            _check_agent_map(root, version, errors)
            _check_public_entry_points(root, version, errors)
    _check_module(root, major, errors)
    _check_evidence_labels(root, errors)
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="repository root (default: the script's parent repository)",
    )
    args = parser.parse_args(argv)
    errors = validate(args.root)
    if errors:
        print("release metadata check failed:", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    version = (args.root / "language/go/VERSION").read_text(encoding="utf-8").strip()
    print(f"release metadata ok: {version} (snapshot, notes, changelog, indexes, module, agent map)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
