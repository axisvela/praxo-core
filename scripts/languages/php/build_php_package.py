import argparse
import json
from pathlib import Path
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

DOCUMENTS = (
    "README.md", "README.zh-CN.md", "REGISTRY.md", "llms.md", "llms.txt", "LICENSE", "CHANGELOG.md",
)
IGNORED_PARTS = {"__pycache__", ".pytest_cache"}
IGNORED_SUFFIXES = {".pyc", ".pyo"}

def package_input(path):
    return (
        path.is_file()
        and not any(part in IGNORED_PARTS for part in path.parts)
        and path.suffix not in IGNORED_SUFFIXES
    )

def payload(root=ROOT):
    sdk = root / "language/php"
    metadata = json.loads((sdk / "composer.json").read_text(encoding="utf-8"))
    version = metadata.pop("version")
    metadata.pop("scripts", None)
    files = {}
    for directory in ("src", "api", "tests"):
        source = sdk / directory
        if not source.is_dir() or source.is_symlink():
            raise ValueError(f"Missing regular source directory: {source}")
        for path in sorted(source.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"Symlink is not a package input: {path}")
            if package_input(path):
                files[path.relative_to(sdk).as_posix()] = path.read_bytes()
    for path in sorted((root / "spec/portable-config").rglob("*")):
        if package_input(path):
            files[path.relative_to(root).as_posix()] = path.read_bytes()
    for rel in EXTRA_SPEC_FILES:
        path = root / rel
        if path.is_file() and not path.is_symlink():
            files[rel] = path.read_bytes()
    for name in DOCUMENTS:
        path = sdk / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular document: {path}")
        files[name] = path.read_bytes()
    for name in ("src/autoload.php", "src/PluginProcessHost.php", f"api/{version}.txt"):
        if name not in files:
            raise ValueError(f"Missing required package input: {name}")
    for name in metadata["autoload"]["files"]:
        if name not in files:
            raise ValueError(f"Missing Composer autoload input: {name}")
    files["composer.json"] = (json.dumps(metadata, indent=2) + "\n").encode()
    return version, files

def check(output, files, managed_only=False):
    if output.is_symlink() or not output.is_dir():
        raise ValueError(f"Not a regular package directory: {output}")
    managed_files = set(DOCUMENTS) | {"composer.json"}
    actual = {}
    for path in output.rglob("*"):
        relative = path.relative_to(output)
        if relative.parts[0] == ".git":
            continue
        if managed_only and not (
            relative.parts[0] in {"src", "api", "tests", "spec"} or relative.as_posix() in managed_files
        ):
            continue
        if path.is_symlink():
            raise ValueError(f"Symlink is not a package file: {path}")
        if path.is_file():
            actual[relative.as_posix()] = path.read_bytes()
    missing = sorted(files.keys() - actual.keys())
    extra = sorted(actual.keys() - files.keys())
    changed = sorted(name for name in files.keys() & actual.keys() if files[name] != actual[name])
    if missing or extra or changed:
        raise ValueError(f"Package mismatch: missing={missing}, extra={extra}, changed={changed}")

def stage(output, files):
    if output.is_symlink() or (output.exists() and (not output.is_dir() or any(output.iterdir()))):
        raise ValueError(f"Refusing to overwrite nonempty output: {output}")
    output.mkdir(parents=True, exist_ok=True)
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    check(output, files)

def sync_checkout(output, files):
    output = output.resolve()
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
    if host != "github.com" or path.strip("/").removesuffix(".git") != "axisvela/praxo-core-php":
        raise ValueError("Refusing to synchronize an unexpected split remote")
    if git("status", "--porcelain", "--untracked-files=all", "--ignored"):
        raise ValueError("Refusing to synchronize a dirty split checkout")
    managed_roots = {Path("src"), Path("api"), Path("spec")}
    managed_files = set(DOCUMENTS) | {"composer.json"}
    managed = [
        path for path in output.rglob("*")
        if ".git" not in path.relative_to(output).parts
        and (path.relative_to(output).parts[0] in {root.name for root in managed_roots}
             or path.relative_to(output).as_posix() in managed_files)
    ]
    if any(path.is_symlink() for path in managed):
        raise ValueError("Refusing symlinked split contents")
    for path in sorted(managed, key=lambda item: len(item.parts), reverse=True):
        if path.is_dir():
            path.rmdir()
        else:
            path.unlink()
    for name, data in sorted(files.items()):
        target = output / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    check(output, files, managed_only=True)

def main():
    parser = argparse.ArgumentParser(description="Stage or verify the canonical PHP split artifact.")
    parser.add_argument("--output", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--check-managed", action="store_true", help="verify managed payload in a split checkout with extra content")
    mode.add_argument("--sync-split", action="store_true", help="replace a clean PHP split checkout payload, preserving .git")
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
    print(f"PHP {version}: {'verified' if args.check else 'staged'} {len(files)} files at {args.output}")

if __name__ == "__main__":
    main()
