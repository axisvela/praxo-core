"""Create and verify mirror/publication-source tags and GitHub Releases.

Requires GH_TOKEN with access to the target repositories. The workflow
`release-mirrors.yml` supplies PRAXO_MIRROR_TOKEN.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

from scripts.release.release_notes import mirror_release_body
from scripts.release.release_plan import ReleaseEntry, load_plan

ROOT = Path(__file__).resolve().parents[2]
MONOREPO_BINDING = re.compile(r"\bfrom monorepo ([0-9a-f]{40})\b")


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


def release_details(entry: ReleaseEntry) -> dict | None:
    release = gh_json(
        ["api", f"repos/{entry.mirror_repo}/releases/tags/{entry.mirror_tag}"],
        check=False,
    )
    return release if isinstance(release, dict) else None


def release_exists(entry: ReleaseEntry) -> bool:
    return release_details(entry) is not None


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


def resolve_source_tag(entry: ReleaseEntry) -> str:
    result = subprocess.run(
        ["git", "-C", str(ROOT), "rev-parse", "--verify",
         f"refs/tags/{entry.source_tag}^{{commit}}"],
        capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(f"missing canonical source tag {entry.source_tag}")
    return result.stdout.strip()


def is_canonical_ancestor(older: str, newer: str) -> bool:
    result = subprocess.run(
        ["git", "-C", str(ROOT), "merge-base", "--is-ancestor", older, newer],
        capture_output=True, text=True, check=False,
    )
    return result.returncode == 0


def mirror_tag_details(entry: ReleaseEntry) -> dict[str, str] | None:
    ref = gh_json(
        ["api", f"repos/{entry.mirror_repo}/git/ref/tags/{entry.mirror_tag}"],
        check=False,
    )
    if not isinstance(ref, dict):
        return None
    obj = ref.get("object")
    if not isinstance(obj, dict):
        return None
    kind = obj.get("type")
    sha = str(obj.get("sha", ""))
    if kind == "commit" and sha:
        return {"sha": sha, "annotation": ""}
    if kind != "tag" or not sha:
        return None
    tag = gh_json(
        ["api", f"repos/{entry.mirror_repo}/git/tags/{sha}"],
        check=False,
    )
    if not isinstance(tag, dict):
        return None
    target = tag.get("object")
    if not isinstance(target, dict) or target.get("type") != "commit":
        return None
    target_sha = str(target.get("sha", ""))
    if not target_sha:
        return None
    return {"sha": target_sha, "annotation": str(tag.get("message", ""))}


def commit_message(entry: ReleaseEntry, sha: str) -> str:
    return gh_text([
        "api", f"repos/{entry.mirror_repo}/git/commits/{sha}", "--jq", ".message"
    ])


def monorepo_commit(message: str) -> str | None:
    match = MONOREPO_BINDING.search(message)
    return match.group(1) if match else None


def verify_tag(entry: ReleaseEntry) -> str | None:
    try:
        source_commit = resolve_source_tag(entry)
        details = mirror_tag_details(entry)
        if details is None:
            return "tag target is not a commit"
        sha = details["sha"]
        sync_commit = monorepo_commit(commit_message(entry, sha))
        if sync_commit is None:
            return "tag target lacks monorepo sync binding"
        if not is_canonical_ancestor(source_commit, sync_commit):
            return (
                f"mirror sync {sync_commit[:12]} does not include "
                f"source tag commit {source_commit[:12]}"
            )
        annotation = details["annotation"]
        if annotation:
            if (f"source_tag: {entry.source_tag}" not in annotation
                    or f"source_commit: {source_commit}" not in annotation):
                return "annotated tag source binding mismatch"
        branch = default_branch(entry)
        status = gh_text([
            "api", f"repos/{entry.mirror_repo}/compare/{branch}...{sha}",
            "--jq", ".status",
        ])
        if status not in ("behind", "identical"):
            return f"tag target is not on {branch} ({status})"
        return None
    except RuntimeError as error:
        return str(error)


def ensure_tag(entry: ReleaseEntry, apply: bool) -> None:
    if tag_exists(entry):
        error = verify_tag(entry)
        if error is not None:
            raise RuntimeError(
                f"{entry.mirror_repo} {entry.mirror_tag}: {error}"
            )
        print(
            f"= {entry.mirror_repo} {entry.mirror_tag} tag exists and is bound "
            f"to {entry.source_tag}"
        )
        return
    source_commit = resolve_source_tag(entry)
    branch = default_branch(entry)
    sha = branch_sha(entry, branch)
    sync_commit = monorepo_commit(commit_message(entry, sha))
    if sync_commit is None:
        raise RuntimeError(
            f"{entry.mirror_repo} {branch}@{sha[:12]} lacks monorepo sync binding"
        )
    if not is_canonical_ancestor(source_commit, sync_commit):
        raise RuntimeError(
            f"{entry.mirror_repo} {branch}@{sha[:12]} does not include "
            f"source tag commit {source_commit[:12]}"
        )
    annotation = (
        f"PRAXO-CORE {entry.name} {entry.target}\n"
        f"source_tag: {entry.source_tag}\n"
        f"source_commit: {source_commit}\n"
        f"monorepo: {sync_commit}\n"
        f"mirror_branch: {branch}\n"
        f"mirror_commit: {sha}\n"
    )
    print(
        f"+ {entry.mirror_repo} tag {entry.mirror_tag} -> {branch}@{sha[:12]} "
        f"({entry.source_tag}@{source_commit[:12]})"
    )
    if apply:
        tag_object = gh_json([
            "api", f"repos/{entry.mirror_repo}/git/tags", "-f",
            f"tag={entry.mirror_tag}", "-f", f"message={annotation}", "-f",
            f"object={sha}", "-f", "type=commit",
            "-f", "tagger[name]=hanhuiwen",
            "-f", "tagger[email]=hanhuiwen@axisvela.com",
        ])
        if not isinstance(tag_object, dict) or not tag_object.get("sha"):
            raise RuntimeError(
                f"{entry.mirror_repo}: failed to create tag object"
            )
        gh_json([
            "api", f"repos/{entry.mirror_repo}/git/refs", "-f",
            f"ref=refs/tags/{entry.mirror_tag}", "-f",
            f"sha={tag_object['sha']}",
        ])


def desired_release_body(entry: ReleaseEntry) -> str:
    return mirror_release_body(entry.name, entry.target, entry.source_tag)


def ensure_release(entry: ReleaseEntry, apply: bool) -> None:
    body = desired_release_body(entry)
    existing = release_details(entry)
    if existing is not None:
        if existing.get("body") == body:
            print(f"= {entry.mirror_repo} {entry.mirror_tag} release exists")
            return
        print(f"~ {entry.mirror_repo} {entry.mirror_tag} release notes update")
        if apply:
            gh_json([
                "api", "--method", "PATCH",
                f"repos/{entry.mirror_repo}/releases/{existing['id']}",
                "-f", f"body={body}",
            ])
        return
    print(f"+ {entry.mirror_repo} release {entry.mirror_tag}")
    if apply:
        gh_json([
            "api", f"repos/{entry.mirror_repo}/releases", "-f",
            f"tag_name={entry.mirror_tag}", "-f",
            f"name=PRAXO-CORE {entry.name} {entry.target}", "-f", f"body={body}",
            "-f", "make_latest=false", "-F", "draft=false", "-F", "prerelease=false",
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
        issues = []
        bad_entries = set()
        for entry in entries:
            if not tag_exists(entry):
                issues.append(f"missing {entry.mirror_repo} tag {entry.mirror_tag}")
                bad_entries.add(entry.name)
            else:
                error = verify_tag(entry)
                if error is not None:
                    issues.append(
                        f"invalid {entry.mirror_repo} tag {entry.mirror_tag}: {error}"
                    )
                    bad_entries.add(entry.name)
            if entry.sample:
                continue
            release = release_details(entry)
            if release is None:
                issues.append(
                    f"missing {entry.mirror_repo} release {entry.mirror_tag}"
                )
                bad_entries.add(entry.name)
            elif release.get("body") != desired_release_body(entry):
                issues.append(
                    f"outdated {entry.mirror_repo} release notes {entry.mirror_tag}"
                )
                bad_entries.add(entry.name)
        for item in issues:
            print(item)
        print(
            f"{len(entries) - len(bad_entries)}/{len(entries)} mirror "
            "entries present and bound"
        )
        return 1 if issues else 0

    if not args.apply:
        print("dry run; pass --apply to create missing tags and releases")
    for entry in entries:
        ensure_tag(entry, args.apply)
        if not entry.sample:
            ensure_release(entry, args.apply)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
