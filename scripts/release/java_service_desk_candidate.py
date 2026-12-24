import argparse
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape
import zipfile

from scripts.consumers.java.test_java_consumer import maven_command
from scripts.consumers.java.test_java_service_desk_upgrade import IDENTITY_TEST, SOURCE


NS = {"m": "http://maven.apache.org/POM/4.0.0"}


def prepare_repository(jar: Path, repository: Path, expected: str) -> str:
    if not re.fullmatch(r"\d+\.\d+\.\d+", expected):
        raise ValueError("candidate version must be an exact release version")
    with zipfile.ZipFile(jar) as archive:
        pom = archive.read("META-INF/maven/com.axisvela/praxo-core/pom.xml")
    parsed = ET.fromstring(pom)
    for field, value in (("groupId", "com.axisvela"), ("artifactId", "praxo-core"), ("version", expected)):
        if parsed.findtext("m:" + field, namespaces=NS) != value:
            raise ValueError("candidate POM identity mismatch")
    destination = repository / "com/axisvela/praxo-core" / expected
    destination.mkdir(parents=True)
    shutil.copyfile(jar, destination / f"praxo-core-{expected}.jar")
    (destination / f"praxo-core-{expected}.pom").write_bytes(pom)
    return hashlib.sha256(jar.read_bytes()).hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test Spring Boot against an isolated final candidate JAR")
    parser.add_argument("jar", type=Path)
    parser.add_argument("--expected-version", required=True)
    parser.add_argument("--maven-cache", type=Path, default=Path.home() / ".m2/repository")
    args = parser.parse_args(argv)
    jar = args.jar.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="praxo-spring-candidate-") as directory:
        root = Path(directory)
        remote = root / "candidate-repository"
        digest = prepare_repository(jar, remote, args.expected_version)
        app = root / "app"
        app.mkdir()
        shutil.copytree(SOURCE / "src", app / "src")
        identity = app / "src/test/java/com/axisvela/desk/ArtifactIdentityTest.java"
        identity.write_text(IDENTITY_TEST, encoding="utf-8")
        pom = (SOURCE / "pom.xml").read_text(encoding="utf-8")
        parsed = ET.fromstring(pom)
        dependencies = parsed.findall("m:dependencies/m:dependency", NS)
        versions = [item.findtext("m:version", namespaces=NS) for item in dependencies
                    if item.findtext("m:groupId", namespaces=NS) == "com.axisvela"
                    and item.findtext("m:artifactId", namespaces=NS) == "praxo-core"]
        if len(versions) != 1:
            raise ValueError("service desk must declare one framework dependency")
        pom = pom.replace(
            f"<artifactId>praxo-core</artifactId><version>{versions[0]}</version>",
            f"<artifactId>praxo-core</artifactId><version>{args.expected_version}</version>"
        )
        cache_url = escape(args.maven_cache.resolve(strict=True).as_uri())
        candidate_url = escape(remote.as_uri())
        repositories = (
            "<repositories><repository><id>candidate</id><url>" + candidate_url
            + "</url></repository><repository><id>cached-dependencies</id><url>"
            + cache_url + "</url></repository></repositories>"
            + "<pluginRepositories><pluginRepository><id>cached-plugins</id><url>"
            + cache_url + "</url></pluginRepository></pluginRepositories>"
        )
        (app / "pom.xml").write_text(
            pom.replace("</project>", repositories + "</project>"), encoding="utf-8"
        )
        command = [
            *maven_command(), "-B", "-ntp", f"-Dmaven.repo.local={root / 'isolated-cache'}",
            f"-Dpraxo.expected.version={args.expected_version}",
            f"-Dpraxo.expected.sha256={digest}", "test"
        ]
        result = subprocess.run(
            command, cwd=app, stdin=subprocess.DEVNULL, capture_output=True,
            text=True, encoding="utf-8", errors="replace", timeout=600
        )
        output = (result.stdout or "") + (result.stderr or "")
        if result.returncode != 0 or "Tests run: 9, Failures: 0, Errors: 0, Skipped: 0" not in output:
            raise RuntimeError(output)
        print(f"Spring Boot candidate {args.expected_version}: 9 checks passed; sha256={digest}; "
              "isolated candidate repository, loopback provider only; not registry acceptance")


if __name__ == "__main__":
    main()
