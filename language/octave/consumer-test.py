from pathlib import Path
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile


ROOT = Path(__file__).resolve().parent
VERSION = (ROOT / "VERSION").read_text(encoding="utf-8").strip()


def main():
    octave = shutil.which(os.environ.get("OCTAVE", "octave-cli"))
    if not octave:
        print("consumer: BLOCKED (Octave CLI not found); isolated packaged consumer not verified",
              file=sys.stderr)
        return 0
    subprocess.run([sys.executable, str(ROOT / "build_octave_package.py")],
                   cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    archive = ROOT / "build" / "octave" / ("praxo-core-" + VERSION + ".tar.gz")
    with tempfile.TemporaryDirectory() as temporary:
        target = Path(temporary)
        with tarfile.open(archive, "r:gz") as tar:
            tar.extractall(target)
        inst = target / ("praxo-core-" + VERSION) / "inst"
        shutil.copy2(ROOT / "tests" / "consumer_main.m", target / "consumer_main.m")
        result = subprocess.run(
            [octave, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
             "--path", str(inst), "--path", str(target),
             "--eval", "consumer_main"],
            cwd=target, capture_output=True, text=True, timeout=120)
        output = result.stdout + result.stderr
        print(output, end="")
        if result.returncode != 0:
            return 1
        if "allow: recorded; effects=1" not in output or \
                "deny: policy rejected; effects=0" not in output:
            print("consumer: FAIL (allow/deny evidence missing)", file=sys.stderr)
            return 1
        print("consumer: packaged allow/deny verified")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
