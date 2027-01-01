"""Build or synchronize a standalone Julia package; never publish tags."""

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import tomllib
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[3]
GENERATOR = "scripts/languages/julia/build_julia_package.py"
ROOT_LOOKUP = b'joinpath(@__DIR__, "..", "..", "..")'
RELOCATED = ("test/candidate_errors.jl", "test/portable_config.jl", "conformance/run.jl")
IGNORED_PARTS = {"__pycache__", ".pytest_cache"}
IGNORED_SUFFIXES = {".pyc", ".pyo"}
MANAGED_DIRS = ("src", "test", "conformance", "tool", "spec")
MANAGED_FILES = {
    "Project.toml", "VERSION", "LICENSE", "CHANGELOG.md", "README.md",
    "README.zh-CN.md", "PROVENANCE.json",
}
SPLIT_REMOTE = "axisvela/PraxoCore.jl"


def package_input(path):
    return (
        path.is_file()
        and not any(part in IGNORED_PARTS for part in path.parts)
        and path.suffix not in IGNORED_SUFFIXES
    )


def portable(data):
    return data.replace(b"\r\n", b"\n")


def safe_path(path):
    for part in (path, *path.parents):
        if part.is_symlink() or part.is_junction():
            raise ValueError(f"Refusing linked path: {part}")


def payload(root=ROOT):
    root = Path(root)
    sdk = root / "language/julia"
    files = {}
    inputs = {}

    def copy(source, destination):
        safe_path(source)
        if not source.is_file():
            raise ValueError(f"Missing regular source file: {source}")
        data = portable(source.read_bytes())
        inputs[source.relative_to(root).as_posix()] = hashlib.sha256(data).hexdigest()
        files[destination] = data

    def tree(source, destination):
        safe_path(source)
        if not source.is_dir():
            raise ValueError(f"Missing source directory: {source}")
        for path in sorted(source.rglob("*")):
            safe_path(path)
            if package_input(path):
                copy(path, destination + "/" + path.relative_to(source).as_posix())

    for name in ("Project.toml", "VERSION", "LICENSE", "CHANGELOG.md"):
        copy(sdk / name, name)
    project = tomllib.loads(files["Project.toml"].decode())
    version = files["VERSION"].decode().strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or project["version"] != version:
        raise ValueError("Project.toml and VERSION must agree on plain X.Y.Z")
    if project["name"] != "PraxoCore":
        raise ValueError("Expected PraxoCore package")
    for name in ("src", "test", "conformance", "tool"):
        tree(sdk / name, name)
    for name in RELOCATED:
        if files[name].count(ROOT_LOOKUP) != 1:
            raise ValueError(f"Review standalone fixture root relocation: {name}")
        files[name] = files[name].replace(ROOT_LOOKUP, b'joinpath(@__DIR__, "..")')
    for name in ("SPEC_VERSION", "contract-versions.json", "execution/errors.json", "parity/julia.md"):
        copy(root / "spec" / name, "spec/" + name)
    tree(root / "spec/portable-config", "spec/portable-config")
    catalog = json.loads(files["spec/contract-versions.json"])
    for entry in catalog["versions"].values():
        if entry.get("status") == "proposed":
            continue
        components = entry.get("components")
        if components:
            component_path = PurePosixPath(components)
            if component_path.is_absolute() or ".." in component_path.parts or not component_path.parts or "\\" in components:
                raise ValueError("Unsafe contract component directory")
            tree(root / "spec" / components, "spec/" + components)
        directory = entry["vectors"]
        path = PurePosixPath(directory)
        if path.is_absolute() or ".." in path.parts or not path.parts or "\\" in directory:
            raise ValueError("Unsafe contract vector directory")
        tree(root / "spec" / directory, "spec/" + directory)
        exec_dir = entry.get("execution")
        if exec_dir:
            exec_path = PurePosixPath(exec_dir)
            if exec_path.is_absolute() or ".." in exec_path.parts or not exec_path.parts or "\\" in exec_dir:
                raise ValueError("Unsafe contract execution directory")
            tree(root / "spec" / exec_dir, "spec/" + exec_dir)
    template = root / "scripts/languages/julia/README.md"
    copy(template, "README.md")
    files["README.md"] = files["README.md"].replace(b"__VERSION__", version.encode())
    template_zh = root / "scripts/languages/julia/README.zh-CN.md"
    copy(template_zh, "README.zh-CN.md")
    files["README.zh-CN.md"] = files["README.zh-CN.md"].replace(b"__VERSION__", version.encode())
    inputs[GENERATOR] = hashlib.sha256(portable((root / GENERATOR).read_bytes())).hexdigest()
    files["PROVENANCE.json"] = (json.dumps({
        "generator": GENERATOR, "version": version, "inputs_lf_sha256": inputs,
        "relocated_fixture_roots": list(RELOCATED),
        "note": "Local worktree snapshot, normalized to LF; not proof of remote or registry synchronization.",
    }, indent=2, sort_keys=True) + "\n").encode()
    return version, files


def check_managed(output, root=ROOT):
    output = Path(os.path.abspath(output))
    safe_path(output)
    _, files = payload(root)
    differences = []
    for name, data in files.items():
        target = output / name
        safe_path(target)
        if not target.is_file():
            differences.append("missing: " + name)
        elif portable(target.read_bytes()) != data:
            differences.append("modified: " + name)
    for directory in MANAGED_DIRS:
        for path in sorted((output / directory).rglob("*")):
            safe_path(path)
            name = path.relative_to(output).as_posix()
            if path.is_file() and name not in files:
                differences.append("stale: " + name)
    if differences:
        raise ValueError("Managed package differs:\n" + "\n".join(differences))
    return files


def stage(output, root=ROOT):
    output = Path(os.path.abspath(output))
    safe_path(output)
    canonical = Path(root).resolve()
    if output == canonical or output in canonical.parents or ".git" in [p.lower() for p in output.parts]:
        raise ValueError("Output must be a separate package directory outside .git")
    if output.exists():
        raise ValueError("Output already exists; use a fresh directory or --check-managed")
    _, files = payload(root)
    output.mkdir(parents=True)
    for name, data in files.items():
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open("xb") as stream:
            stream.write(data)
    return files


def sync_checkout(output, root=ROOT):
    output = Path(os.path.abspath(output))
    safe_path(output)
    if not (output / ".git").is_dir():
        raise ValueError("Split synchronization requires a standalone Git checkout")

    def git(*arguments):
        result = subprocess.run(
            ["git", "--no-optional-locks", "-C", str(output), *arguments],
            capture_output=True, text=True, encoding="utf-8", check=False,
            stdin=subprocess.DEVNULL, timeout=30,
        )
        if result.returncode != 0:
            raise ValueError(result.stderr.strip() or f"git {arguments[0]} failed")
        return result.stdout.strip()

    if Path(git("rev-parse", "--show-toplevel")).resolve() != output:
        raise ValueError("Split output must be the exact git top-level")
    remote = git("remote", "get-url", "origin")
    if "://" in remote:
        parsed = urlsplit(remote)
        host, path = parsed.hostname or "", parsed.path
    else:
        prefix, _, path = remote.partition(":")
        host = prefix.rsplit("@", 1)[-1]
    if host != "github.com" or path.strip("/").removesuffix(".git") != SPLIT_REMOTE:
        raise ValueError("Refusing to synchronize an unexpected split remote")
    if git("status", "--porcelain", "--untracked-files=all", "--ignored"):
        raise ValueError("Refusing to synchronize a dirty split checkout")

    _, files = payload(root)
    managed = set(files) | MANAGED_FILES
    managed_dirs = set(MANAGED_DIRS)
    for path in sorted(output.rglob("*"), key=lambda item: len(item.parts), reverse=True):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        safe_path(path)
        if relative.as_posix() in managed or relative.parts[0] in managed_dirs:
            if path.is_dir():
                try:
                    path.rmdir()
                except OSError:
                    pass
            else:
                path.unlink()
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(portable(data))
        target.chmod(0o644)
    return check_managed(output, root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/julia-package")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-managed", action="store_true", help="read-only comparison with canonical inputs")
    mode.add_argument("--sync-split", action="store_true", help="synchronize an explicit clean PraxoCore.jl checkout")
    args = parser.parse_args()
    if args.sync_split and args.output == ROOT / "build/julia-package":
        parser.error("--sync-split requires an explicit --output checkout")
    try:
        if args.check_managed:
            files = check_managed(args.output)
        elif args.sync_split:
            files = sync_checkout(args.output)
        else:
            files = stage(args.output)
    except (ValueError, OSError, KeyError, subprocess.SubprocessError) as error:
        parser.error(str(error))
    action = "Checked" if args.check_managed else ("Synchronized" if args.sync_split else "Staged")
    print(f"{action} {len(files)} files in {args.output}; no tags or registry publication performed")


if __name__ == "__main__":
    main()
