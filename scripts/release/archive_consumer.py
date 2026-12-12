import argparse
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

from scripts.release.check_hex_payload import members


def consume(sdk, package, source=None):
    with tarfile.open(package) as archive:
        payload = members(archive)
    if sdk in {"elixir", "erlang"}:
        with tarfile.open(fileobj=io.BytesIO(payload["contents.tar.gz"]), mode="r:gz") as archive:
            payload = members(archive)
    with tempfile.TemporaryDirectory(prefix=f"praxo-{sdk}-consumer-") as temp:
        root = Path(temp)
        for name, data in payload.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        if sdk in {"haskell", "perl"}:
            roots = list(root.iterdir())
            if len(roots) != 1 or not roots[0].is_dir():
                raise ValueError("expected one distribution root")
            root = roots[0]
        if sdk in {"elixir", "erlang"}:
            if source is None:
                raise ValueError("Hex consumer requires existing test fixtures")
            shutil.copytree(source / "tests", root / "tests", dirs_exist_ok=True)
            build = root / "ebin"
            build.mkdir()
            if sdk == "elixir":
                sources = sorted((root / "lib").rglob("*.ex"))
                commands = [["elixirc", "-o", str(build), *map(str, sources)],
                            ["elixir", "-pa", str(build), "tests/run_tests.exs"]]
            else:
                sources = sorted((root / "src").rglob("*.erl"))
                sources += sorted((root / "tests").glob("*.erl"))
                commands = [["erlc", "-I", "src", "-I", "include", "-o", str(build), *map(str, sources)],
                            ["erl", "-noshell", "-pa", str(build), "-eval",
                             "praxo_tests:run().", "-s", "init", "stop"]]
            if not sources:
                raise ValueError("no packaged SDK sources")
        elif sdk == "haskell":
            commands = [["cabal", "test", "--offline", "all"]]
        else:
            commands = [["perl", "Makefile.PL"], ["make", "test"], ["perl", "tests/run.pl"]]
        env = dict(os.environ)
        if source is not None:
            for parent in (source, *source.parents):
                spec = parent / "spec"
                if spec.is_dir():
                    env["PRAXO_SPEC_ROOT"] = str(spec.resolve())
                    break
        for command in commands:
            command[0] = shutil.which(command[0]) or command[0]
            subprocess.run(
                command,
                cwd=root,
                stdin=subprocess.DEVNULL,
                check=True,
                timeout=600,
                env=env,
            )
    print(f"{sdk}: isolated packaged consumer passed")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Run existing tests against extracted release packages")
    parser.add_argument("sdk", choices=("elixir", "erlang", "haskell", "perl"))
    parser.add_argument("package", type=Path)
    parser.add_argument("--source", type=Path)
    args = parser.parse_args(argv)
    consume(args.sdk, args.package, args.source)


if __name__ == "__main__":
    main()
