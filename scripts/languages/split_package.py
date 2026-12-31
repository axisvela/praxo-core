"""Canonical builders for split source packages; never edit split repositories by hand."""

import argparse
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[2]

SPECS = {
    "lua": {
        "remote": "axisvela/praxo-core-lua",
        "dirs": ("praxo", "tool", "tests", "api"),
        "root_dirs": ("spec/portable-config", "spec/contract-0.4.0"),
        "root_files": ("spec/contract-versions.json", "spec/execution/errors.json", "spec/parity/lua.md"),
        "files": ("README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE",
                  "CHANGELOG.md", "VERSION", "CANDIDATE_VERSION",
                  "praxo-core-{version}-1.rockspec"),
        "required": ("praxo",),
    },
    "swift": {
        "remote": "axisvela/praxo-core-swift",
        "dirs": ("Sources", "Tests", "examples", "Tutorial", "application", "api"),
        "root_dirs": ("spec/portable-config", "spec/contract-0.4.0"),
        "root_files": ("spec/contract-versions.json", "spec/execution/errors.json"),
        "files": ("README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE",
                  "CHANGELOG.md", "VERSION", "CANDIDATE.md", "PUBLISHING.md",
                  "Package.swift"),
        "required": ("Sources/PraxoCore",),
    },
    "v": {
        "remote": "axisvela/praxo-core-v",
        "dirs": ("praxo", "candidate", "api", "tests"),
        "root_dirs": ("spec/portable-config", "spec/contract-0.4.0"),
        "root_files": ("spec/contract-versions.json", "spec/execution/errors.json"),
        "files": ("README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE",
                  "CHANGELOG.md", "VERSION", "CANDIDATE.md", "SETUP.md", "v.mod"),
        "required": ("praxo", "v.mod"),
    },
    "nim": {
        "remote": "axisvela/praxo-core-nim",
        "dirs": ("src", "tests", "conformance", "examples", "Tutorial", "api"),
        "root_dirs": ("spec/portable-config", "spec/contract-0.4.0"),
        "root_files": ("spec/contract-versions.json", "spec/execution/errors.json"),
        "files": ("README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE",
                  "CHANGELOG.md", "VERSION", "CANDIDATE.md", "CANDIDATE_VERSION",
                  "PUBLISHING.md", "SETUP.md", "praxo_core.nimble", "api-snapshot.py"),
        "required": ("src/praxo", "praxo_core.nimble"),
    },
    "d": {
        "remote": "axisvela/praxo-core-d",
        "dirs": ("source", "tests", "examples", "Tutorial", "api"),
        "root_dirs": ("spec/portable-config", "spec/contract-0.4.0"),
        "root_files": ("spec/contract-versions.json", "spec/execution/errors.json"),
        "files": ("README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE",
                  "CHANGELOG.md", "VERSION", "dub.json"),
        "required": ("source/praxo", "dub.json"),
    },
}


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


def _validate(language, version, files):
    if language == "lua":
        rockspec = f"praxo-core-{version}-1.rockspec"
        if rockspec not in files:
            raise ValueError(f"Missing Lua rockspec: {rockspec}")
        if f'version = "{version}-1"'.encode() not in files[rockspec]:
            raise ValueError("Lua rockspec version does not match VERSION")
    elif language == "v":
        if f"version: '{version}'".encode() not in files["v.mod"]:
            raise ValueError("V v.mod version does not match VERSION")
    elif language == "nim":
        if f'version = "{version}"'.encode() not in files["praxo_core.nimble"]:
            raise ValueError("Nim nimble version does not match VERSION")
    elif language == "d":
        try:
            metadata = json.loads(files["dub.json"].decode())
        except json.JSONDecodeError as error:
            raise ValueError(f"Invalid dub.json: {error}") from error
        if metadata.get("name") != "praxo-core":
            raise ValueError("Expected the praxo-core D package")


def payload(language, root=ROOT):
    if language not in SPECS:
        raise ValueError(f"Unknown split language: {language}")
    spec = SPECS[language]
    sdk = root / "language" / language
    version = (sdk / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError(f"{language} VERSION must be plain X.Y.Z")
    files = {}
    files_spec = tuple(name.format(version=version) for name in spec["files"])
    for directory in spec["dirs"]:
        source = sdk / directory
        if not source.is_dir() or source.is_symlink():
            raise ValueError(f"Missing regular source directory: {source}")
        for path in sorted(source.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"Symlink is not a package input: {path}")
            if package_input(path):
                files[path.relative_to(sdk).as_posix()] = portable(path.read_bytes())
    for directory in spec.get("root_dirs", ()):
        source = root / directory
        if not source.is_dir() or source.is_symlink():
            raise ValueError(f"Missing regular source directory: {source}")
        for path in sorted(source.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"Symlink is not a package input: {path}")
            if package_input(path):
                files[path.relative_to(root).as_posix()] = portable(path.read_bytes())
    for name in spec.get("root_files", ()):
        path = root / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular package file: {path}")
        data = portable(path.read_bytes())
        if language == "lua" and name.endswith(".rockspec"):
            data = data.replace(b'"language/lua/', b'"')
        files[name] = data
    if "spec/contract-versions.json" in spec.get("root_files", ()):
        catalog = json.loads((root / "spec/contract-versions.json").read_text(encoding="utf-8"))
        for entry in catalog["versions"].values():
            if entry.get("status") == "proposed":
                continue
            for field in ("execution", "components"):
                contract_dir = entry.get(field)
                if not contract_dir:
                    continue
                contract_path = PurePosixPath(contract_dir)
                if contract_path.is_absolute() or ".." in contract_path.parts or not contract_path.parts or "\\" in contract_dir:
                    raise ValueError(f"Unsafe contract {field} directory: {contract_dir}")
                source = root / "spec" / contract_dir
                if not source.is_dir() or source.is_symlink():
                    raise ValueError(f"Missing regular {field} directory: {source}")
                for path in sorted(source.rglob("*")):
                    if path.is_symlink():
                        raise ValueError(f"Symlink is not a package input: {path}")
                    if package_input(path):
                        files[path.relative_to(root).as_posix()] = portable(path.read_bytes())
    for name in files_spec:
        path = sdk / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular package file: {path}")
        files[name] = portable(path.read_bytes())
    for name in spec["required"]:
        if name not in files and not any(key.startswith(name + "/") for key in files):
            raise ValueError(f"Missing required split input: {name}")
    _validate(language, version, files)
    return version, files, spec


def _actual(output, files, managed_only):
    actual = {}
    managed_files = set(files)
    managed_roots = {name.split("/", 1)[0] for name in files if "/" in name}
    for path in output.rglob("*"):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        name = relative.as_posix()
        if managed_only and not (relative.parts[0] in managed_roots or name in managed_files):
            continue
        if path.is_symlink():
            raise ValueError(f"Symlink is not a package file: {path}")
        if path.is_file():
            actual[name] = portable(path.read_bytes())
    return actual


def check(output, files, managed_only=False):
    output = Path(output)
    if output.is_symlink() or not output.is_dir():
        raise ValueError(f"Not a regular package directory: {output}")
    actual = _actual(output, files, managed_only)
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
        target.write_bytes(data)
    check(output, files)


def sync_checkout(output, files, spec):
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
    if host != "github.com" or path.strip("/").removesuffix(".git") != spec["remote"]:
        raise ValueError("Refusing to synchronize an unexpected split remote")
    if git("status", "--porcelain", "--untracked-files=all", "--ignored"):
        raise ValueError("Refusing to synchronize a dirty split checkout")
    managed = set(files)
    managed_roots = {name.split("/", 1)[0] for name in files if "/" in name}
    for path in sorted(output.rglob("*"), key=lambda item: len(item.parts), reverse=True):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        name = relative.as_posix()
        if name in managed or relative.parts[0] in managed_roots:
            if path.is_dir():
                path.rmdir()
            else:
                path.unlink()
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    check(output, files, managed_only=True)


def main(language):
    parser = argparse.ArgumentParser(description=f"Stage, verify, or synchronize the canonical {language} split.")
    parser.add_argument("--output", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--check-managed", action="store_true")
    mode.add_argument("--sync-split", action="store_true")
    args = parser.parse_args()
    try:
        version, files, spec = payload(language)
        if args.check:
            check(args.output, files)
        elif args.check_managed:
            check(args.output, files, managed_only=True)
        elif args.sync_split:
            sync_checkout(args.output, files, spec)
        else:
            stage(args.output, files)
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"{error}\n")
    action = "verified" if args.check or args.check_managed else ("synchronized" if args.sync_split else "staged")
    print(f"{language} {version}: {action} {len(files)} files at {args.output}")
