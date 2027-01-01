"""Stage, verify, or synchronize the canonical Ruby split artifact."""

import argparse
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[3]

EXTRA_SPEC_FILES = (
    "spec/contract-versions.json",
    "spec/contract-0.4.0/config-manifest.json",
    "spec/contract-0.4.0/configuration.json",
    "spec/contract-0.4.0/delegation.json",
    "spec/contract-0.4.0/governance.json",
    "spec/contract-0.5.0/cor.json",
    "spec/contract-0.5.0/correlation.json",
    "spec/contract-0.5.0/mapping.json",
    "spec/contract-0.5.0/profile.json",
    "spec/contract-0.5.0/propagation.json",
)

SOURCE_DIRS = ("lib", "api", "tests")
FILES = (
    "README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE", "CHANGELOG.md",
    "VERSION", "CANDIDATE_VERSION", "PUBLISHING.md", "praxo-core.gemspec",
)

def portable(data):
    return data.replace(b"\r\n", b"\n")

IGNORED_PARTS = {"__pycache__", ".pytest_cache"}
IGNORED_SUFFIXES = {".pyc", ".pyo"}

def package_input(path):
    return (
        path.is_file()
        and not any(part in IGNORED_PARTS for part in path.parts)
        and path.suffix not in IGNORED_SUFFIXES
    )

def payload(root=ROOT):
    sdk = root / "language/ruby"
    version = (sdk / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Ruby VERSION must be plain X.Y.Z")
    gemspec = (sdk / "praxo-core.gemspec").read_text(encoding="utf-8")
    if 'spec.name = "praxo-core"' not in gemspec:
        raise ValueError("Expected the praxo-core gemspec")
    files = {}
    for directory in SOURCE_DIRS:
        source = sdk / directory
        if not source.is_dir() or source.is_symlink():
            raise ValueError(f"Missing regular source directory: {source}")
        for path in sorted(source.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"Symlink is not a package input: {path}")
            if package_input(path):
                files[path.relative_to(sdk).as_posix()] = portable(path.read_bytes())
    for path in sorted((root / "spec/portable-config").rglob("*")):
        if package_input(path):
            files[path.relative_to(root).as_posix()] = portable(path.read_bytes())
    for rel in EXTRA_SPEC_FILES:
        path = root / rel
        if path.is_file() and not path.is_symlink():
            files[rel] = portable(path.read_bytes())
    for name in FILES:
        path = sdk / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular package file: {path}")
        files[name] = portable(path.read_bytes())
    if "lib/praxo.rb" not in files:
        raise ValueError("Missing lib/praxo.rb")
    if f"api/{version}.txt" not in files:
        raise ValueError(f"Missing api/{version}.txt")
    return version, files

def _actual(output, managed_only):
    actual = {}
    managed_files = set(FILES)
    for path in output.rglob("*"):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        if managed_only and not (
            relative.parts[0] in SOURCE_DIRS or relative.parts[0] == "spec" or relative.as_posix() in managed_files
        ):
            continue
        if path.is_symlink():
            raise ValueError(f"Symlink is not a package file: {path}")
        if path.is_file():
            actual[relative.as_posix()] = portable(path.read_bytes())
    return actual

def check(output, files, managed_only=False):
    output = Path(output)
    if output.is_symlink() or not output.is_dir():
        raise ValueError(f"Not a regular package directory: {output}")
    actual = _actual(output, managed_only)
    missing = sorted(files.keys() - actual.keys())
    extra = sorted(actual.keys() - files.keys())
    changed = sorted(name for name in files.keys() & actual.keys() if files[name] != actual[name])
    if missing or extra or changed:
        raise ValueError(f"Package mismatch: missing={missing}, extra={extra}, changed={changed}")

def stage(output, files):
    output = Path(output)
    if output.is_symlink() or (output.exists() and (not output.is_dir() or any(output.iterdir()))):
        raise ValueError(f"Refusing to overwrite nonempty output: {output}")
    output.mkdir(parents=True, exist_ok=True)
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(portable(data))
    check(output, files)

def sync_checkout(output, files):
    output = Path(output).resolve()
    if not (output / ".git").is_dir():
        raise ValueError("Split synchronization requires a standalone Git checkout")

    def git(*arguments):
        return subprocess.check_output(["git", "-C", str(output), *arguments], text=True).strip()

    if Path(git("rev-parse", "--show-toplevel")).resolve() != output:
        raise ValueError("Output must be the split repository root")
    remote = git("remote", "get-url", "origin")
    if "://" in remote:
        parsed = urlsplit(remote)
        host, path = parsed.hostname or "", parsed.path
    else:
        prefix, _, path = remote.partition(":")
        host = prefix.rsplit("@", 1)[-1]
    if host != "github.com" or path.strip("/").removesuffix(".git") != "axisvela/praxo-core-ruby":
        raise ValueError("Refusing to synchronize an unexpected split remote")
    if git("status", "--porcelain", "--untracked-files=all", "--ignored"):
        raise ValueError("Refusing to synchronize a dirty split checkout")
    managed_roots = set(SOURCE_DIRS) | {"spec"}
    managed = set(FILES)
    for path in sorted(output.rglob("*"), key=lambda item: len(item.parts), reverse=True):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        if relative.as_posix() in managed or relative.parts[0] in managed_roots:
            if path.is_dir():
                path.rmdir()
            else:
                path.unlink()
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(portable(data))
    check(output, files, managed_only=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--check-managed", action="store_true")
    mode.add_argument("--sync-split", action="store_true")
    args = parser.parse_args()
    try:
        version, files = payload()
        if args.check:
            check(args.output, files)
        elif args.check_managed:
            check(args.output, files, managed_only=True)
        elif args.sync_split:
            sync_checkout(args.output, files)
        else:
            stage(args.output, files)
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"{error}\n")
    action = "verified" if (args.check or args.check_managed) else ("synchronized" if args.sync_split else "staged")
    print(f"Ruby {version}: {action} {len(files)} files at {args.output}")

if __name__ == "__main__":
    main()
