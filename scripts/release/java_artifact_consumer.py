import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile


REQUIRED_FILES = (
    "LICENSE", "README.md", "REGISTRY.md", "llms.txt", "llms.md",
    "com/axisvela/praxo/Version.class",
    "com/axisvela/praxo/agent/Agent.class",
    "com/axisvela/praxo/agent/AgentOptions.class",
    "com/axisvela/praxo/agent/ToolScope.class",
)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test the final Java JAR outside the checkout")
    parser.add_argument("jar", type=Path)
    parser.add_argument("--java", default=os.environ.get("JAVA", "java"))
    parser.add_argument("--javac", default=os.environ.get("JAVAC", "javac"))
    parser.add_argument("--expected-version")
    parser.add_argument("--baseline-jar", type=Path)
    args = parser.parse_args(argv)
    jar = args.jar.resolve(strict=True)
    baseline = args.baseline_jar.resolve(strict=True) if args.baseline_jar else None
    if baseline and hashlib.sha256(baseline.read_bytes()).digest() == hashlib.sha256(jar.read_bytes()).digest():
        raise ValueError("Java upgrade requires distinct baseline and candidate artifacts")
    with zipfile.ZipFile(jar) as archive:
        missing = [name for name in REQUIRED_FILES if name not in archive.namelist()]
        if missing:
            raise ValueError("final Java JAR missing required files: " + ", ".join(missing))
    source = Path(__file__).with_name("JavaArtifactConsumer.java")
    with tempfile.TemporaryDirectory(prefix="praxo-jar-consumer-") as directory:
        root = Path(directory)
        shutil.copyfile(jar, root / "sdk.jar")
        shutil.copyfile(source, root / source.name)
        runtime = [args.java, "-cp", "." + os.pathsep + "sdk.jar", "JavaArtifactConsumer"]
        if args.expected_version:
            runtime.append(args.expected_version)
        for command in (
            [args.javac, "--release", "21", "-cp", "sdk.jar", source.name],
            runtime,
        ):
            subprocess.run(command, cwd=root, stdin=subprocess.DEVNULL, check=True, timeout=120)
        if baseline:
            shutil.copyfile(baseline, root / "baseline.jar")
            starter = source.parents[2] / "language/java/examples/consumer/src/main/java/starter/App.java"
            shutil.copyfile(starter, root / "App.java")
            (root / "compat-classes").mkdir()
            commands = [[args.javac, "--release", "21", "-cp", "baseline.jar", "-d", "compat-classes", "App.java"]]
            commands += [[args.java, "-cp", "compat-classes" + os.pathsep + package, "starter.App"]
                         for package in ("baseline.jar", "sdk.jar")]
            for command in commands:
                subprocess.run(command, cwd=root, stdin=subprocess.DEVNULL, check=True, timeout=120)
            print("unchanged starter binary upgrade passed; baseline sha256="
                  + hashlib.sha256(baseline.read_bytes()).hexdigest())
    print("validated JAR sha256=" + hashlib.sha256(jar.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
