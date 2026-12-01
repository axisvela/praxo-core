import argparse
import hashlib
from pathlib import Path
import subprocess
import tomllib


def main(argv=None):
    parser = argparse.ArgumentParser(description="Compare regenerated Cargo package before publication")
    parser.add_argument("validated", type=Path)
    args = parser.parse_args(argv)
    package = tomllib.loads(Path("Cargo.toml").read_text(encoding="utf-8"))["package"]
    name = f"{package['name']}-{package['version']}.crate"
    validated = args.validated / name
    if list(args.validated.glob("*.crate")) != [validated]:
        raise ValueError("expected exactly the validated crate")
    digest = hashlib.sha256(validated.read_bytes()).digest()
    subprocess.run(["cargo", "publish", "--locked", "--no-verify", "--dry-run"], check=True, timeout=600)
    regenerated = Path("target/package") / name
    if hashlib.sha256(regenerated.read_bytes()).digest() != digest:
        raise ValueError("regenerated crate differs from validated build; refusing publication")
    subprocess.run(["cargo", "publish", "--locked"], check=True, timeout=600)
    if hashlib.sha256(regenerated.read_bytes()).digest() != digest:
        raise ValueError("Cargo publication regenerated different bytes")


if __name__ == "__main__":
    main()
