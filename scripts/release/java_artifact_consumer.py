import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test the final Java JAR outside the checkout")
    parser.add_argument("jar", type=Path)
    args = parser.parse_args(argv)
    jar = args.jar.resolve(strict=True)
    source = Path(__file__).with_name("JavaArtifactConsumer.java")
    with tempfile.TemporaryDirectory(prefix="praxo-jar-consumer-") as directory:
        root = Path(directory)
        shutil.copyfile(jar, root / "sdk.jar")
        shutil.copyfile(source, root / source.name)
        for command in (
            ["javac", "-cp", "sdk.jar", source.name],
            ["java", "-cp", "." + os.pathsep + "sdk.jar", "JavaArtifactConsumer"],
        ):
            subprocess.run(command, cwd=root, stdin=subprocess.DEVNULL, check=True, timeout=120)


if __name__ == "__main__":
    main()
