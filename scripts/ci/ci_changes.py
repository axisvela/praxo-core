from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LANGUAGES = sorted(
    path.name for path in (ROOT / "language").iterdir()
    if path.is_dir() and path.name != "matlab-octave-core"
)
DOCS_SCRIPT_PREFIXES = (
    "scripts/discovery/",
    "scripts/checks/",
    "scripts/release/",
    "scripts/execution/",
    "scripts/metrics/",
    "scripts/validation/",
)
CI_SCRIPT_PREFIXES = ("scripts/ci/",)
LAB_SCRIPT_PREFIXES = ("scripts/labs/",)
ADAPTER_CONSUMER_FILES = {"scripts/consumers/go/test_go_sandbox_candidate.py"}
ADAPTER_CONSUMER_PREFIXES = ("language/go/tests/sandbox-consumer/", "language/go/tests/governance-consumer/")
LANGUAGE_SCRIPT_PREFIXES = {
    "scripts/languages/julia/": "julia",
    "scripts/languages/ruby/": "ruby",
    "scripts/languages/lua/": "lua",
    "scripts/languages/swift/": "swift",
    "scripts/languages/v/": "v",
    "scripts/languages/nim/": "nim",
    "scripts/languages/d/": "d",
    "scripts/languages/php/": "php",
    "scripts/languages/ocaml/": "ocaml",
    "scripts/consumers/go/": "go",
    "scripts/consumers/longrunning/": "go",
    "scripts/consumers/python/": "python",
    "scripts/consumers/java/": "java",
    "scripts/consumers/ruby/": "ruby",
    "scripts/consumers/typescript/": "typescript",
}
SHARED_CONSUMER_FILES = {
    "scripts/consumers/upgrade_baseline.py": {"go", "python", "typescript", "java"},
}
DISCOVERY_INPUTS = {"language/discovery.json", "language/registry-metadata.json", "spec/languages.md",
                    "spec/implementation-bindings.json", "spec/published-package-bindings.json"}
LANGUAGE_DOC_FILES = {"README.md", "README.zh-CN.md", "README.pod", "REGISTRY.md", "llms.md", "llms.txt",
                      "PUBLISHING.md", "CONTRIBUTING.md", "SECURITY.md", "LICENSE.md", "AGENTS.md"}
DOC_MARKDOWN_PATTERNS = [f"language/**/{name}" for name in sorted(LANGUAGE_DOC_FILES) if name.endswith(".md")]
DOC_MARKDOWN_PATTERNS += ["language/**/README*.md", "language/**/CHANGELOG*.md", "language/**/docs/**/*.md"]
LAB_LANGUAGES = {
    "compatibility": ("python", "typescript", "java", "rust", "fortran", "cobol"),
    "behavior": ("go", "python", "typescript", "java", "rust", "fortran", "cobol", "ruby",
                 "elixir", "erlang", "cpp", "php", "csharp", "lua", "r", "c"),
}
APPLICATION_SOURCE_PREFIXES = {
    "erlang": ("language/erlang/src/",),
    "rust": ("language/rust/src/", "language/rust/Cargo.toml", "language/rust/Cargo.lock"),
    "julia": ("language/julia/src/", "language/julia/Project.toml", "language/julia/Manifest.toml"),
    "cpp": ("language/cpp/src/", "language/cpp/include/", "language/cpp/cmake/",
            "language/cpp/CMakeLists.txt"),
    "ruby": ("language/ruby/lib/",),
    "cobol": ("language/cobol/src/", "language/cobol/copy/"),
}


def git_diff(base: str, head: str) -> list[str]:
    revisions = [f"{base}...{head}"] if os.environ.get("EVENT_NAME") == "pull_request" else [base, head]
    output = subprocess.check_output(
        ["git", "diff", "--name-only", "--no-renames", "-z", *revisions],
        cwd=ROOT,
        text=True,
    )
    return [name for name in output.split("\0") if name]


def changed_files() -> list[str]:
    override = os.environ.get("CI_CHANGED_FILES")
    if override is not None:
        return [line for line in override.splitlines() if line]
    event = os.environ.get("EVENT_NAME", "")
    ref_type = os.environ.get("REF_TYPE", "")
    if event in {"schedule", "workflow_dispatch"} or ref_type == "tag":
        return []
    if event == "pull_request":
        base = os.environ.get("PR_BASE_SHA", "")
        head = os.environ.get("HEAD_SHA", "")
        if base and head:
            return git_diff(base, head)
    if event == "push":
        base = os.environ.get("PUSH_BEFORE", "")
        head = os.environ.get("HEAD_SHA", "")
        if base and set(base) != {"0"}:
            return git_diff(base, head)
        return git_diff(f"{head}^", head)
    return git_diff("HEAD^", "HEAD")


def workflow_execution_changed(name: str, *, event: str | None = None, base: str | None = None, head: str | None = None) -> bool:
    event = os.environ.get("EVENT_NAME", "") if event is None else event
    head = os.environ.get("HEAD_SHA", "") if head is None else head
    base = os.environ.get("PR_BASE_SHA" if event == "pull_request" else "PUSH_BEFORE", "") if base is None else base
    if not base or not head or set(base) == {"0"}:
        return True
    try:
        before, after = [subprocess.check_output(
            ["git", "show", f"{revision}:{name}"], cwd=ROOT, text=True,
            stderr=subprocess.PIPE, timeout=30,
        ) for revision in (base, head)]
    except (OSError, subprocess.SubprocessError):
        return True
    execution = []
    for body in (before, after):
        if "\njobs:\n" not in body or "  changes:\n" not in body:
            return True
        body = body.replace("\r\n", "\n")
        body = re.sub(r"^on:\n.*?(?=^\w)", "", body, flags=re.M | re.S)
        body = re.sub(r"^concurrency:\n.*?(?=^\w)", "", body, flags=re.M | re.S)
        body = re.sub(r"^  changes:\n.*?(?=^  [\w-]+:\n|\Z)", "", body, flags=re.M | re.S)
        body = re.sub(r"^    (?:needs: changes|if: needs\.changes\.outputs\.[^\n]*)\n", "", body, flags=re.M)
        execution.append(body)
    return execution[0] != execution[1]


def proposal_only_contract_change(name: str, *, event: str | None = None, base: str | None = None, head: str | None = None) -> bool:
    if name != "spec/contract-versions.json":
        return False
    event = os.environ.get("EVENT_NAME", "") if event is None else event
    base = os.environ.get("PR_BASE_SHA" if event == "pull_request" else "PUSH_BEFORE", "") if base is None else base
    head = os.environ.get("HEAD_SHA", "") if head is None else head
    if event not in {"pull_request", "push"} or not base or not head or set(base) == {"0"}:
        return False
    try:
        before, after = [json.loads(subprocess.check_output(
            ["git", "show", f"{revision}:{name}"], cwd=ROOT, text=True,
            stderr=subprocess.PIPE, timeout=30,
        )) for revision in (base, head)]
        for catalog in (before, after):
            if not isinstance(catalog, dict) or not isinstance(catalog.get("versions"), dict):
                return False
        without_proposals = lambda catalog: {**catalog, "versions": {
            key: value for key, value in catalog["versions"].items()
            if not (isinstance(value, dict) and value.get("status") == "proposed")
        }}
        return before != after and without_proposals(before) == without_proposals(after)
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        return False


def classify(
    files: list[str] | None = None,
    *,
    event: str | None = None,
    ref_type: str | None = None,
    workflow_file: str | None = None,
    base: str | None = None,
    head: str | None = None,
) -> dict[str, str]:
    event = os.environ.get("EVENT_NAME", "") if event is None else event
    ref_type = os.environ.get("REF_TYPE", "") if ref_type is None else ref_type
    workflow_file = os.environ.get("WORKFLOW_FILE") if workflow_file is None else workflow_file
    full = event in {"schedule", "workflow_dispatch"} or ref_type == "tag"
    files = changed_files() if files is None and not full else list(files or [])
    languages = set(LANGUAGES) if full else set()
    core = full
    docs = full
    examples = full
    consumers = full
    adapters = full
    labs = full
    applications = set(LANGUAGES) if full else set()
    tutorials = set(LANGUAGES) if full else set()
    example_languages = set(LANGUAGES) if full else set()
    release_powershell = full

    for name in files:
        parts = name.split("/")
        if name in {
            "scripts/checks/check_contract04_public_candidates.py",
            "scripts/checks/test_contract04_public_candidates.py",
        }:
            core = docs = True
            languages.update({"python", "typescript", "java"})
            continue
        if name in SHARED_CONSUMER_FILES:
            languages.update(SHARED_CONSUMER_FILES[name])
            consumers = docs = True
            continue
        if name.startswith("scripts/release/powershell/"):
            release_powershell = True
        if name in {"spec/contract-0.4.0/delegation.json", "spec/contract-0.4.0/configuration.json"}:
            core = docs = True
            languages.update({"python", "typescript", "java"})
            continue
        if name == "spec/contract-0.4.0/config-manifest.json":
            docs = True
            languages.update({"go", "python", "typescript", "java"})
            continue
        if name.startswith("spec/portable-config/"):
            docs = True
            if name.endswith(".md"):
                continue
            languages.update({"c", "cpp", "d", "delphi", "go", "java", "nim", "objc", "ocaml",
                              "python", "swift", "typescript", "v", "zig"})
            continue
        if name == "spec/README.md" or proposal_only_contract_change(name, event=event, base=base, head=head):
            docs = True
            continue
        if name == "spec/parity.md" or (name.startswith("spec/parity/") and name.endswith(".md")):
            core = docs = True
            continue
        if name.startswith(("spec/proposals/", "spec/release-records/")) or name.startswith(DOCS_SCRIPT_PREFIXES) or name in DISCOVERY_INPUTS or (
            parts[0] == "language" and (parts[-1] in LANGUAGE_DOC_FILES or (
                name.endswith(".md") and (parts[-1].startswith(("README", "CHANGELOG")) or "docs" in parts[2:-1])))
        ):
            docs = True
            continue
        if name in ADAPTER_CONSUMER_FILES or name.startswith(ADAPTER_CONSUMER_PREFIXES):
            adapters = True
            continue
        if name.startswith("scripts/languages/") and name.endswith(".md"):
            docs = True
            continue
        script_language = next((language for prefix, language in LANGUAGE_SCRIPT_PREFIXES.items()
                                if name.startswith(prefix)), None)
        if script_language:
            languages.add(script_language)
            continue
        if name.startswith(CI_SCRIPT_PREFIXES):
            docs = True
            continue
        if name.startswith(LAB_SCRIPT_PREFIXES):
            labs = True
            continue
        if name == workflow_file and not workflow_execution_changed(name, event=event, base=base, head=head):
            docs = True
            continue
        for language, prefixes in APPLICATION_SOURCE_PREFIXES.items():
            if name.startswith(prefixes):
                applications.add(language)
        if name == "llms.txt":
            docs = True
        go_core = name.startswith((
            "language/go/pkg/", "language/go/internal/", "language/go/cmd/",
            "language/go/api/", "language/go/benchmarks/", "language/go/tests/",
            "language/go/contract04/",
        )) or name in {"language/go/go.mod", "language/go/go.sum", "language/go/VERSION"}
        go_adapter = name.startswith("language/go/adapters/")
        if len(parts) > 1 and parts[0] == "language" and not (go_core or go_adapter):
            language = parts[1]
            if len(parts) > 2 and parts[2] == "application":
                applications.add(language)
            elif language == "matlab-octave-core":
                languages.update({"matlab", "octave"})
            elif language in LANGUAGES:
                languages.add(language)
                if len(parts) > 2 and parts[2] == "Tutorial":
                    tutorials.add(language)
                if len(parts) > 2 and parts[2] == "examples" and (
                    len(parts) < 4 or parts[3] != "consumer"
                ):
                    example_languages.add(language)
        if name.startswith(("language/go/examples/consumer-", "language/go/examples/consumer-go/")):
            consumers = True
        elif name.startswith(("language/go/examples/", "language/go/examples/live-model/")):
            examples = True
            example_languages.add("go")
        if name.startswith("docs/") or name.endswith(".md"):
            docs = True
        if name.startswith(("spec/", "scripts/", ".github/actions/")) or name == workflow_file:
            full = True
            core = True
        if go_core or name.startswith(("bindings/", "tests/")) or name == "Makefile":
            core = True
            continue
        if go_adapter:
            adapters = True
            core = True
            continue
        if name == "global.json":
            languages.add("csharp")
        if name.endswith(".go") and not name.startswith("language/"):
            core = True

    if full:
        languages = set(LANGUAGES)
        applications = set(LANGUAGES)
        tutorials = set(LANGUAGES)
        example_languages = set(LANGUAGES)
        core = docs = examples = consumers = adapters = labs = True

    dependencies = {
        "c": {"cpp", "objc", "fortran", "cobol", "nim", "opencl"},
        "java": {"kotlin", "scala", "groovy", "clojure"},
        "typescript": {"javascript"},
        "csharp": {"powershell", "fsharp"},
    }
    for language in list(languages):
        languages.update(dependencies.get(language, set()))
    if core:
        examples = consumers = adapters = labs = True
        applications.add("go")

    values = {
        "full": str(full).lower(),
        "core": str(core).lower(),
        "docs": str(docs).lower(),
        "examples": str(examples).lower(),
        "consumers": str(consumers).lower(),
        "adapters": str(adapters).lower(),
        "labs": str(labs).lower(),
        "release_powershell": str(release_powershell).lower(),
        "languages": json.dumps(sorted(languages), separators=(",", ":")),
        "applications": json.dumps(sorted(applications), separators=(",", ":")),
        "tutorials": json.dumps(sorted(tutorials), separators=(",", ":")),
        "example_languages": json.dumps(sorted(example_languages), separators=(",", ":")),
    }
    selected = languages | ({"go"} if core else set())
    for lab, available in LAB_LANGUAGES.items():
        chosen = available if full or (labs and not selected) else selected
        values[f"{lab}_languages"] = json.dumps(
            [language for language in available if language in chosen], separators=(",", ":"))
    return values


def main() -> int:
    values = classify()
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            for key, value in values.items():
                stream.write(f"{key}={value}\n")
    else:
        for key, value in values.items():
            print(f"{key}={value}")
    return 0


def cli(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Classify changed files into CI routing outputs")
    parser.add_argument("--json", action="store_true", help="print routing values as one JSON object")
    parser.add_argument("--files", nargs="*", help="explicit changed file paths")
    parser.add_argument("--base", help="base revision for git diff")
    parser.add_argument("--head", default="HEAD", help="head revision for git diff")
    args = parser.parse_args(argv)
    if args.json or args.files is not None or args.base:
        files = None
        if args.files is not None:
            files = [item for chunk in args.files for item in re.split(r"[\n,]+", chunk) if item]
        elif args.base:
            files = git_diff(args.base, args.head)
        print(json.dumps(classify(files), separators=(",", ":")))
        return 0
    return main()


if __name__ == "__main__":
    raise SystemExit(cli())
