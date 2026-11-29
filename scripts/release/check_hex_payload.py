import argparse
import io
from pathlib import Path, PurePosixPath
import tarfile


def members(archive):
    result = {}
    for member in archive.getmembers():
        path = PurePosixPath(member.name)
        if path.is_absolute() or ".." in path.parts or "\\" in member.name:
            raise ValueError("unsafe Hex archive path")
        if member.isdir():
            continue
        if not member.isfile() or str(path) in result:
            raise ValueError("linked or duplicate Hex archive member")
        result[str(path)] = archive.extractfile(member).read()
    return result


def check_payload(sdk, source, package):
    with tarfile.open(package, "r:") as archive:
        outer = members(archive)
    if set(outer) != {"VERSION", "CHECKSUM", "metadata.config", "contents.tar.gz"}:
        raise ValueError("unexpected Hex envelope")
    with tarfile.open(fileobj=io.BytesIO(outer["contents.tar.gz"]), mode="r:gz") as archive:
        payload = members(archive)
    directories = ("lib",) if sdk == "elixir" else ("src", "include")
    required = [source / ("mix.exs" if sdk == "elixir" else "rebar.config")]
    for directory in directories:
        required.extend(path for path in (source / directory).rglob("*")
                        if path.is_file() and not path.name.endswith(".app.src"))
    if sdk == "erlang" and not payload.get("src/praxo_core.app.src"):
        raise ValueError("Hex payload missing generated Erlang application descriptor")
    if len(required) < 2:
        raise ValueError("no tested SDK sources found")
    for path in required:
        name = path.relative_to(source).as_posix()
        if payload.get(name) != path.read_bytes():
            raise ValueError("Hex payload missing or differs from tested source: " + name)
    print(f"{sdk}: packaged sources match tested checkout ({len(required)} files)")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check Hex payload source bytes against the gated checkout")
    parser.add_argument("sdk", choices=("elixir", "erlang"))
    parser.add_argument("source", type=Path)
    parser.add_argument("package", type=Path)
    args = parser.parse_args(argv)
    check_payload(args.sdk, args.source, args.package)


if __name__ == "__main__":
    main()
