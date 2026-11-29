import argparse
import hashlib
import json
from pathlib import Path


def inventory(directory):
    directory = Path(directory)
    files = sorted(path for path in directory.rglob("*") if path.is_file()
                   and path != directory / "SHA256.json")
    if not files:
        raise ValueError("empty release artifact")
    if any(path.is_symlink() for path in directory.rglob("*")):
        raise ValueError("release artifacts must not contain symlinks")
    return {path.relative_to(directory).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in files}


def main(argv=None):
    parser = argparse.ArgumentParser(description="Seal or verify exact release payload bytes")
    parser.add_argument("operation", choices=("seal", "verify"))
    parser.add_argument("directory", type=Path)
    args = parser.parse_args(argv)
    manifest = args.directory / "SHA256.json"
    actual = inventory(args.directory)
    if args.operation == "seal":
        manifest.write_text(json.dumps(actual, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    elif actual != json.loads(manifest.read_text(encoding="utf-8")):
        raise ValueError("release artifact digest mismatch")
    print(json.dumps(actual, sort_keys=True))


if __name__ == "__main__":
    main()
