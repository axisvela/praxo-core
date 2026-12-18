"""Create and verify language source tags from a release plan.

Run only after the version-bump PR is merged. Registry release workflows trigger
from the pushed tags. Implementations without a registry workflow also receive a
GitHub Release from the tag.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

from scripts.release.release_notes import canonical_release_body
from scripts.release.release_plan import ReleaseEntry, load_plan

ROOT = Path(__file__).resolve().parents[2]
IDENTITY = ["-c", "user.name=hanhuiwen", "-c", "user.email=hanhuiwen@axisvela.com"]


def run(argv: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        argv, cwd=ROOT, capture_output=True, text=True, check=check
    )


def local_tag_exists(tag: str) -> bool:
    result = run(["git", "rev-parse", "-q", "--verify", f"refs/tags/{tag}"], check=False)
    return result.returncode == 0


def remote_tag_exists(tag: str) -> bool:
    result = run(["git", "ls-remote", "--tags", "origin", f"refs/tags/{tag}"])
    return bool(result.stdout.strip())


def release_details(tag: str) -> dict | None:
    result = run(["gh", "release", "view", tag, "--json", "body"], check=False)
    if result.returncode != 0 or not result.stdout.strip():
        return None
    data = json.loads(result.stdout)
    return data if isinstance(data, dict) else None


def release_exists(tag: str) -> bool:
    return release_details(tag) is not None


def create_tag(entry: ReleaseEntry, commit: str, apply: bool) -> None:
    message = f"PRAXO-CORE {entry.name} {entry.target}"
    print(f"+ git tag -a {entry.source_tag} -m {message!r} {commit}")
    if not apply:
        return
    if not local_tag_exists(entry.source_tag):
        run(["git", *IDENTITY, "tag", "-a", entry.source_tag, "-m", message, commit])
    run(["git", "push", "origin", entry.source_tag])


def release_body(entry: ReleaseEntry) -> str:
    return canonical_release_body(entry.name, entry.target, entry.source_tag)


def sync_source_release(entry: ReleaseEntry, apply: bool) -> None:
    body = release_body(entry)
    existing = release_details(entry.source_tag)
    if existing is not None:
        if existing.get("body") == body:
            print(f"= release {entry.source_tag} already exists")
            return
        print(f"~ gh release edit {entry.source_tag} --notes <changelog>")
        if apply:
            run(["gh", "release", "edit", entry.source_tag, "--notes", body])
        return
    if entry.registry_workflow is not None:
        return
    print(f"+ gh release create {entry.source_tag} --verify-tag --notes <changelog> --latest=false")
    if apply:
        run([
            "gh", "release", "create", entry.source_tag,
            "--verify-tag", "--notes", body, "--latest=false",
        ])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True)
    parser.add_argument("--commit", default="HEAD")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--languages", help="comma-separated implementation names")
    args = parser.parse_args(argv)
    entries = load_plan(args.plan)
    if args.languages:
        wanted = {item.strip() for item in args.languages.split(",") if item.strip()}
        entries = [entry for entry in entries if entry.name in wanted]
        if not entries:
            print("no matching implementations", file=sys.stderr)
            return 2

    missing = []
    if args.check:
        for entry in entries:
            if not remote_tag_exists(entry.source_tag):
                missing.append(entry.source_tag)
                continue
            existing = release_details(entry.source_tag)
            if entry.registry_workflow is None:
                if existing is None:
                    missing.append(f"release:{entry.source_tag}")
                elif existing.get("body") != release_body(entry):
                    missing.append(f"notes:{entry.source_tag}")
            elif existing is not None and existing.get("body") != release_body(entry):
                missing.append(f"notes:{entry.source_tag}")
        for item in missing:
            print(f"missing {item}")
        print(f"{len(entries) - len(missing)}/{len(entries)} source tags/releases present")
        return 1 if missing else 0

    if not args.apply:
        print("dry run; pass --apply to create and push tags")
    for entry in entries:
        if remote_tag_exists(entry.source_tag):
            print(f"= {entry.source_tag} already exists")
        else:
            create_tag(entry, args.commit, args.apply)
        sync_source_release(entry, args.apply)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
