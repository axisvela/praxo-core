import argparse
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "src"
CONSUMER = Path(__file__).resolve().parent / "consumer.m"


def find_compiler(requested):
    found = shutil.which(requested)
    if found:
        return found
    if os.name == "nt":
        candidate = Path("D:/dev/msys64/mingw64/bin/clang.exe")
        if candidate.is_file():
            return str(candidate)
    return None


def stage(workdir):
    package = workdir / "PraxoCore"
    sources = package / "src"
    sources.mkdir(parents=True)
    for path in sorted(SOURCE.glob("Praxo*.h")):
        if path.name.startswith("PraxoPluginProcess."):
            continue
        shutil.copy2(path, sources / path.name)
    for path in sorted(SOURCE.glob("Praxo*.m")):
        if path.name.startswith("PraxoPluginProcess."):
            continue
        shutil.copy2(path, sources / path.name)
    staged_consumer = package / "consumer.m"
    shutil.copy2(CONSUMER, staged_consumer)
    return package, sources, staged_consumer


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("CLANG", "clang"))
    args = parser.parse_args()
    compiler = find_compiler(args.compiler)
    if not compiler:
        print("clang not found; set CLANG or pass --compiler", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="praxo-objc-consumer-") as temp:
        workdir = Path(temp)
        package, sources, consumer = stage(workdir)
        executable = workdir / ("consumer.exe" if os.name == "nt" else "consumer")
        command = [
            compiler,
            "-fobjc-arc",
            "-fblocks",
            "-I",
            str(sources),
            "-o",
            str(executable),
            str(consumer),
        ]
        command.extend(str(path) for path in sorted(sources.glob("Praxo*.m")))
        if platform.system() == "Darwin":
            command.extend(["-framework", "Foundation"])
        else:
            command.extend([
                "-fobjc-runtime=gnustep-2.0",
                "-fuse-ld=lld",
                "-lgnustep-base",
                "-lobjc",
                "-lstdc++",
            ])
        if os.name == "nt":
            command.extend(["-lws2_32", "-lbcrypt"])
        environment = os.environ.copy()
        compiler_dir = str(Path(compiler).resolve().parent)
        environment["PATH"] = compiler_dir + os.pathsep + environment.get("PATH", "")
        subprocess.run(command, check=True, env=environment, stdin=subprocess.DEVNULL)
        completed = subprocess.run(
            [str(executable)],
            cwd=str(workdir),
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
            env=environment,
            stdin=subprocess.DEVNULL,
        )
        output = completed.stdout.strip()
        expected = "allow: recorded; effects=1\ndeny: policy rejected; effects=0"
        if output != expected:
            print(output, file=sys.stderr)
            print("packaged consumer output mismatch", file=sys.stderr)
            return 1
        print("Objective-C packaged consumer allow+deny current")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
