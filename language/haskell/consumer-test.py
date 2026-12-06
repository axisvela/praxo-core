from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
CONSUMER = ROOT / "consumer"
VERSION = "0.13.0"


def main():
    cabal = shutil.which("cabal")
    if not cabal:
        print("consumer: BLOCKED (cabal-install not found); isolated packaged consumer not verified", file=sys.stderr)
        return 0
    build = ROOT / "build"
    dist = build / "consumer-dist"
    if dist.exists():
        shutil.rmtree(dist)
    dist.mkdir(parents=True)
    subprocess.run([cabal, "sdist", "--output-directory", str(dist)], cwd=ROOT, check=True)
    tarballs = sorted(dist.glob("praxo-core-" + VERSION + ".tar.gz"))
    if not tarballs:
        print("consumer: FAIL (sdist not produced)", file=sys.stderr)
        return 1
    staged = build / "consumer-staged"
    if staged.exists():
        shutil.rmtree(staged)
    staged.mkdir(parents=True)
    shutil.copy(CONSUMER / "Main.hs", staged / "Main.hs")
    shutil.copy(CONSUMER / "praxo-consumer.cabal", staged / "praxo-consumer.cabal")
    project = staged / "cabal.project"
    project.write_text("packages: .\n          " + tarballs[0].as_posix() + "\n", encoding="utf-8")
    result = subprocess.run(
        [cabal, "run", "--offline", "--project-file", str(project), "praxo-consumer"],
        cwd=staged,
        capture_output=True,
        text=True,
    )
    output = result.stdout + result.stderr
    print(output, end="")
    if result.returncode != 0:
        return 1
    if "allow: recorded; effects=1" not in output or "deny: policy rejected; effects=0" not in output:
        print("consumer: FAIL (allow/deny evidence missing)", file=sys.stderr)
        return 1
    print("consumer: packaged allow/deny verified")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
