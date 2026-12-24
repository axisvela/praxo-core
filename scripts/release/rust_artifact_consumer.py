import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import tomllib


ROOT = Path(__file__).resolve().parents[2]
REQUIRED_FILES = (
    "Cargo.toml",
    "src/lib.rs",
    "README.md",
    "REGISTRY.md",
    "llms.txt",
    "llms.md",
    "LICENSE",
)
GOVERNED_PROGRAM = ROOT / "scripts/release/RustArtifactConsumer.rs"
STARTER_PROGRAM = ROOT / "language/rust/examples/consumer/src/main.rs"


def cargo_command(value):
    if os.name == "nt" and value.lower().endswith((".cmd", ".bat")):
        return ["cmd", "/d", "/c", value]
    return [value]


def inspect_crate(crate_path):
    with tarfile.open(crate_path, "r:gz") as archive:
        names = archive.getnames()
        cargo_names = [
            name for name in names
            if name.endswith("/Cargo.toml") and name.count("/") == 1
        ]
        if len(cargo_names) != 1:
            raise ValueError("crate must contain exactly one top-level Cargo.toml")
        cargo_name = cargo_names[0]
        crate_root = cargo_name[: -len("/Cargo.toml")]
        missing = [
            name for name in REQUIRED_FILES
            if f"{crate_root}/{name}" not in names
        ]
        if missing:
            raise ValueError("crate missing required files: " + ", ".join(missing))
        metadata = tomllib.loads(
            archive.extractfile(cargo_name).read().decode("utf-8")
        )
    package = metadata.get("package", {})
    if package.get("name") != "praxo-core":
        raise ValueError("crate has an unexpected package name")
    if package.get("license") != "MIT":
        raise ValueError("crate does not declare the MIT license")
    version = package.get("version")
    if not isinstance(version, str) or not version:
        raise ValueError("crate does not declare a package version")
    return crate_root, version, names


def extract_crate(crate_path, destination):
    crate_root, _version, _names = inspect_crate(crate_path)
    destination = destination.resolve()
    with tarfile.open(crate_path, "r:gz") as archive:
        for member in archive.getmembers():
            if member.name != crate_root and not member.name.startswith(crate_root + "/"):
                raise ValueError("crate archive escapes its top-level directory")
            target = (destination / member.name).resolve()
            if target != destination and destination not in target.parents:
                raise ValueError("crate archive contains an unsafe path")
        archive.extractall(destination)
    return destination / crate_root


def write_consumer(directory, crate_path, program):
    directory.mkdir(parents=True)
    (directory / "src").mkdir()
    crate_root, _version, _names = inspect_crate(crate_path)
    extract_crate(crate_path, directory / "vendor")
    (directory / "Cargo.toml").write_text(
        "[package]\n"
        'name = "praxo-artifact-consumer"\n'
        'version = "0.1.0"\n'
        'edition = "2021"\n'
        "publish = false\n"
        "\n"
        "[dependencies]\n"
        f'praxo-core = {{ path = "vendor/{crate_root}" }}\n'
        'serde_json = "1"\n',
        encoding="utf-8",
    )
    shutil.copyfile(program, directory / "src/main.rs")


def run_cargo(cargo, directory, target_dir, expected_version=None,
              expected_spec=None, timeout=300, offline=False):
    env = dict(os.environ)
    env["CARGO_TARGET_DIR"] = str(target_dir)
    env["CARGO_TERM_COLOR"] = "never"
    if expected_version:
        env["PRAXO_EXPECTED_VERSION"] = expected_version
    if expected_spec:
        env["PRAXO_EXPECTED_SPEC"] = expected_spec
    command = [*cargo_command(cargo), "run", "--quiet"]
    if offline:
        command.append("--offline")
    result = subprocess.run(
        command, cwd=directory, env=env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=timeout,
    )
    if result.returncode != 0:
        raise subprocess.CalledProcessError(
            result.returncode, command, result.stdout, result.stderr
        )
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test a Rust crate outside the checkout")
    parser.add_argument("crate", type=Path)
    parser.add_argument("--expected-version")
    parser.add_argument("--expected-spec")
    parser.add_argument("--baseline-crate", type=Path)
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--cargo", default=os.environ.get("CARGO") or shutil.which("cargo") or "cargo")
    args = parser.parse_args(argv)
    crate = args.crate.resolve(strict=True)
    baseline = args.baseline_crate.resolve(strict=True) if args.baseline_crate else None
    if baseline and baseline.read_bytes() == crate.read_bytes():
        raise ValueError("Rust upgrade requires distinct baseline and candidate crates")

    _crate_root, version, _names = inspect_crate(crate)
    if args.expected_version and version != args.expected_version:
        raise ValueError("crate version does not match the expected version")
    expected_spec = args.expected_spec or (ROOT / "spec/SPEC_VERSION").read_text(
        encoding="utf-8"
    ).strip()

    with tempfile.TemporaryDirectory(prefix="praxo-rust-consumer-") as directory:
        root = Path(directory)
        target_dir = root / "target"

        governed = root / "governed"
        write_consumer(governed, crate, GOVERNED_PROGRAM)
        governed_result = run_cargo(
            args.cargo, governed, target_dir,
            expected_version=version, expected_spec=expected_spec,
            offline=args.offline,
        )
        for marker in (
            "config: assembled; legacy rejected",
            "delegation: scope-denied; child completed; usage=1/2/1",
            "rust artifact consumer passed",
        ):
            if marker not in governed_result.stdout:
                raise ValueError("governed Rust artifact consumer did not report success: " + marker)

        upgrade = root / "upgrade"
        write_consumer(upgrade, crate, STARTER_PROGRAM)
        upgrade_result = run_cargo(
            args.cargo, upgrade, target_dir, offline=args.offline
        )
        if "allow: recorded; effects=1" not in upgrade_result.stdout:
            raise ValueError("unchanged starter did not run against the candidate crate")
        if "deny: policy rejected; effects=0" not in upgrade_result.stdout:
            raise ValueError("unchanged starter deny path did not run against the candidate crate")

        if baseline:
            baseline_version = inspect_crate(baseline)[1]
            baseline_consumer = root / "baseline"
            write_consumer(baseline_consumer, baseline, STARTER_PROGRAM)
            baseline_result = run_cargo(
                args.cargo, baseline_consumer, target_dir,
                expected_version=baseline_version, offline=args.offline,
            )
            if "allow: recorded; effects=1" not in baseline_result.stdout:
                raise ValueError("unchanged starter did not run against the baseline crate")
            if "deny: policy rejected; effects=0" not in baseline_result.stdout:
                raise ValueError("unchanged starter deny path did not run against the baseline crate")

    print("validated crate sha256=" + hashlib.sha256(crate.read_bytes()).hexdigest())
    if baseline:
        print("unchanged starter upgrade passed; baseline sha256="
              + hashlib.sha256(baseline.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
