"""Create and verify mirror/publication-source tags and GitHub Releases.

Requires GH_TOKEN with access to the target repositories. The workflow
`release-mirrors.yml` supplies PRAXO_MIRROR_TOKEN.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys

from scripts.release.release_plan import ReleaseEntry, load_plan


def gh_json(argv: list[str], *, check: bool = True) -> object | None:
    result = subprocess.run(
        ["gh", *argv], capture_output=True, text=True, check=False
    )
    if result.returncode != 0:
        if not check:
            return None
        raise RuntimeError(result.stderr.strip() or f"gh {' '.join(argv)} failed")
    return json.loads(result.stdout) if result.stdout.strip() else None


def tag_exists(entry: ReleaseEntry) -> bool:
    ref = gh_json(
        ["api", f"repos/{entry.mirror_repo}/git/ref/tags/{entry.mirror_tag}"],
        check=False,
    )
    return ref is not None


def release_exists(entry: ReleaseEntry) -> bool:
    release = gh_json(
        ["api", f"repos/{entry.mirror_repo}/releases/tags/{entry.mirror_tag}"],
        check=False,
    )
    return release is not None


def gh_text(argv: list[str]) -> str:
    result = subprocess.run(
        ["gh", *argv], capture_output=True, text=True, check=False
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"gh {' '.join(argv)} failed")
    return result.stdout.strip()


def default_branch(entry: ReleaseEntry) -> str:
    return gh_text(["api", f"repos/{entry.mirror_repo}", "--jq", ".default_branch"])


def branch_sha(entry: ReleaseEntry, branch: str) -> str:
    return gh_text([
        "api", f"repos/{entry.mirror_repo}/git/ref/heads/{branch}", "--jq", ".object.sha"
    ])


def ensure_tag(entry: ReleaseEntry, apply: bool) -> None:
    if tag_exists(entry):
        print(f"= {entry.mirror_repo} {entry.mirror_tag} tag exists")
        return
    branch = default_branch(entry)
    sha = branch_sha(entry, branch)
    print(f"+ {entry.mirror_repo} tag {entry.mirror_tag} -> {branch}@{sha[:12]}")
    if apply:
        gh_json([
            "api", f"repos/{entry.mirror_repo}/git/refs", "-f",
            f"ref=refs/tags/{entry.mirror_tag}", "-f", f"sha={sha}",
        ])


def ensure_release(entry: ReleaseEntry, apply: bool) -> None:
    if release_exists(entry):
        print(f"= {entry.mirror_repo} {entry.mirror_tag} release exists")
        return
    body = (
        f"PRAXO-CORE {entry.name} {entry.target}.\n\n"
        f"Source release: {entry.source_tag}\n"
        "Mirror content tracks the canonical monorepo; registry packages are "
        "published from the canonical source workflow."
    )
    print(f"+ {entry.mirror_repo} release {entry.mirror_tag}")
    if apply:
        gh_json([
            "api", f"repos/{entry.mirror_repo}/releases", "-f",
            f"tag_name={entry.mirror_tag}", "-f",
            f"name=PRAXO-CORE {entry.name} {entry.target}", "-f", f"body={body}",
            "-F", "draft=false", "-F", "prerelease=false",
        ])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True)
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

    if args.check:
        missing = []
        for entry in entries:
            if not tag_exists(entry):
                missing.append(f"{entry.mirror_repo} tag {entry.mirror_tag}")
            elif not release_exists(entry):
                missing.append(f"{entry.mirror_repo} release {entry.mirror_tag}")
        for item in missing:
            print(f"missing {item}")
        print(f"{len(entries) - len(missing)}/{len(entries)} mirror tags/releases present")
        return 1 if missing else 0

    if not args.apply:
        print("dry run; pass --apply to create missing tags and releases")
    for entry in entries:
        ensure_tag(entry, args.apply)
        ensure_release(entry, args.apply)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
