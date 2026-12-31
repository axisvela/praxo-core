from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1]


def find_zig() -> str:
    candidates = [
        os.environ.get("ZIG"),
        shutil.which("zig"),
        r"D:\dev\zig\zig-x86_64-windows-0.17.0\zig.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("zig compiler not found; set ZIG or put zig on PATH")


def main() -> int:
    zig = find_zig()
    with tempfile.TemporaryDirectory(prefix="praxo-zig-spec05-") as tmp:
        env = os.environ.copy()
        env["ZIG_GLOBAL_CACHE_DIR"] = str(Path(tmp) / "global-cache")
        env["ZIG_LOCAL_CACHE_DIR"] = str(Path(tmp) / "local-cache")
        result = subprocess.run(
            [zig, "test", "src/spec05_runner.zig"],
            cwd=str(PACKAGE),
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=300,
        )
        sys.stdout.write(result.stdout)
        sys.stderr.write(result.stderr)
        if result.returncode != 0:
            return result.returncode
        if "SPEC05-ZIG-PASS vectors=56 cor=24" not in result.stdout + result.stderr:
            raise RuntimeError("SPEC05 Zig runner marker missing")
        print("Zig spec05 runner passed; vectors=56 cor=24")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
