from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[3]
SDK = ROOT / "language" / "lua"


def run(command: list[str], cwd: Path, env: dict[str, str]) -> str:
    result = subprocess.run(
        command, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, timeout=180,
    )
    if result.returncode:
        raise RuntimeError(
            f"command failed ({result.returncode}): {command}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result.stdout


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--lua", default=shutil.which("lua"))
    parser.add_argument("--luarocks", default=shutil.which("luarocks"))
    args = parser.parse_args()
    if not args.lua or not args.luarocks:
        parser.error("provide existing --lua and --luarocks executables")
    lua = Path(args.lua).resolve()
    version = (SDK / "VERSION").read_text(encoding="utf-8").strip()
    manifest = SDK / f"praxo-core-{version}-1.rockspec"
    env = dict(os.environ)
    env["PATH"] = str(lua.parent) + os.pathsep + env.get("PATH", "")
    for name in ("LUA_PATH", "LUA_PATH_5_4", "LUA_CPATH", "LUA_CPATH_5_4", "LUA_INIT"):
        env.pop(name, None)
    approved = Path("D:/Users/hanhw1/AppData/Local/Temp/opencode")
    with tempfile.TemporaryDirectory(
        prefix="lua-lifecycle-package-", dir=approved if approved.is_dir() else None
    ) as directory:
        base = Path(directory)
        tree = base / "installed"
        run([
            args.luarocks, "--lua-version", "5.4", "--lua-dir", str(lua.parent.parent),
            "--tree", str(tree), "make", str(manifest), "--deps-mode=none",
        ], ROOT, env)
        search = (tree / "share/lua/5.4/?.lua").as_posix()
        test = (SDK / "tests/lifecycle_otel.lua").as_posix()
        script = (
            f"package.path = {json.dumps(search)}; package.cpath = ''; "
            "local path = assert(package.searchpath('praxo.adapters.otel_lifecycle', package.path)); "
            f"assert(path:find({json.dumps(tree.as_posix())}, 1, true)); "
            f"dofile({json.dumps(test)})"
        )
        output = run([str(lua), "-e", script], base, env)
        if "lua lifecycle OTLP tests passed" not in output:
            raise RuntimeError(f"missing isolated lifecycle success marker:\n{output}")
    print("lua installed-rock lifecycle consumer passed")


if __name__ == "__main__":
    main()
