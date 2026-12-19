import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default="v")
    parser.add_argument("--temp-dir")
    args = parser.parse_args()
    if os.name != "nt":
        parser.error("Windows pipe verification requires a native Windows runner")
    source = (ROOT / "praxo/plugin_process_io_windows.c.v").read_text(encoding="utf-8")
    tests = (ROOT / "praxo/plugin_process_io_test.v").read_text(encoding="utf-8")
    imports = sorted(set(re.findall(r"^import .+$", source + "\n" + tests, re.M)))
    bodies = [
        re.sub(r"^(module praxo|import .+)\n", "", text, flags=re.M)
        for text in (source, tests)
    ]
    error_type = """
struct PluginProcessError {
    code string
    message string
}
fn (err PluginProcessError) code() int { return 0 }
fn (err PluginProcessError) msg() string { return '${err.code}: ${err.message}' }
"""
    program = "\n".join([
        "module main", *imports, error_type, *bodies,
        "fn main() { test_windows_pipe_write_budget()",
        "test_windows_pipe_write_progress()",
        "println('Windows pipe I/O tests passed') }",
    ])
    with tempfile.TemporaryDirectory(prefix="praxo-v-pipe-", dir=args.temp_dir) as directory:
        work = Path(directory)
        generated = work / "main.v"
        generated.write_text(program, encoding="utf-8")
        binary = work / "pipe-tests.exe"
        subprocess.run([args.compiler, "-o", str(binary), str(generated)],
                       check=True, stdin=subprocess.DEVNULL, timeout=120)
        subprocess.run([str(binary)], check=True, stdin=subprocess.DEVNULL, timeout=15)


if __name__ == "__main__":
    main()
