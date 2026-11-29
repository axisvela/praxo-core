import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import urllib.request
import urllib.error
import urllib.parse
import uuid
import xml.etree.ElementTree as ET
import zipfile

from scripts.release.artifact_digest import main as verify_digest


class PublicationError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise PublicationError("Registry redirects are not allowed")


def request(url, token, data=None, content_type="application/octet-stream"):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or parsed.netloc not in {"central.sonatype.com", "hex.pm"}:
        raise PublicationError("Unexpected registry destination")
    if not token or "\n" in token or "\r" in token:
        raise PublicationError("Missing or invalid registry credentials")
    headers = {"Authorization": token, "Content-Type": content_type,
               "Accept": "application/json" if parsed.netloc == "hex.pm" else "*/*"}
    opener = urllib.request.build_opener(NoRedirect())
    try:
        with opener.open(urllib.request.Request(url, data=data, headers=headers, method="POST"), timeout=120) as response:
            if response.status == 202:
                raise PublicationError("Registry publication is not confirmed (HTTP 202)")
            return response.read()
    except urllib.error.HTTPError as error:
        status = error.code
        error.close()
        raise PublicationError(f"Registry request failed (HTTP {status})") from None
    except (urllib.error.URLError, OSError):
        raise PublicationError("Registry request failed") from None


def sign_artifact(path, signature):
    passphrase = os.environ.get("MAVEN_GPG_PASSPHRASE", "")
    if "\n" in passphrase or "\r" in passphrase:
        raise PublicationError("GPG passphrase must be a single line")
    command = ["gpg", "--batch", "--yes", "--no-tty", "--pinentry-mode", "loopback",
               "--passphrase-fd", "0", "--armor", "--detach-sign", "--output", str(signature), str(path)]
    try:
        result = subprocess.run(command, input=(passphrase + "\n").encode(), capture_output=True, timeout=120)
    except (OSError, subprocess.SubprocessError):
        raise PublicationError("GPG signing failed") from None
    if result.returncode:
        raise PublicationError("GPG signing failed")


def publish_java(directory):
    pom = directory / "pom.xml"
    root = ET.parse(pom).getroot()
    ns = "{http://maven.apache.org/POM/4.0.0}"
    group, artifact, version = (root.findtext(ns + field) for field in ("groupId", "artifactId", "version"))
    prefix = f"{group.replace('.', '/')}/{artifact}/{version}/"
    expected = {f"{artifact}-{version}{suffix}.jar" for suffix in ("", "-sources", "-javadoc")}
    if {path.name for path in directory.glob("*.jar")} != expected:
        raise ValueError("missing or unexpected Maven JARs")
    if not os.environ.get("MAVEN_CENTRAL_USERNAME") or not os.environ.get("MAVEN_CENTRAL_PASSWORD"):
        raise PublicationError("Maven Central credentials are required")
    token = "Bearer " + base64.b64encode(
        f"{os.environ['MAVEN_CENTRAL_USERNAME']}:{os.environ['MAVEN_CENTRAL_PASSWORD']}".encode()).decode()
    with tempfile.TemporaryDirectory(prefix="praxo-central-") as temp:
        bundle = Path(temp) / "bundle.zip"
        with zipfile.ZipFile(bundle, "w", zipfile.ZIP_DEFLATED) as archive:
            for path in [pom, *(directory / name for name in sorted(expected))]:
                name = f"{artifact}-{version}.pom" if path == pom else path.name
                signature = Path(temp) / (name + ".asc")
                sign_artifact(path, signature)
                payload = path.read_bytes()
                archive.writestr(prefix + name, payload)
                archive.writestr(prefix + name + ".asc", signature.read_bytes())
                for algorithm in ("md5", "sha1", "sha256", "sha512"):
                    archive.writestr(prefix + name + "." + algorithm,
                                     hashlib.new(algorithm, payload).hexdigest())
        boundary = uuid.uuid4().hex
        data = (f'--{boundary}\r\nContent-Disposition: form-data; name="bundle"; filename="bundle.zip"\r\n'
                'Content-Type: application/octet-stream\r\n\r\n').encode() + bundle.read_bytes() + f"\r\n--{boundary}--\r\n".encode()
        base = "https://central.sonatype.com/api/v1/publisher"
        deployment = request(base + "/upload?publishingType=AUTOMATIC", token, data,
                             "multipart/form-data; boundary=" + boundary).decode().strip()
        if not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", deployment):
            raise PublicationError("Invalid Central deployment identifier")
        for _ in range(120):
            state = json.loads(request(base + "/status?id=" + deployment, token, b""))
            if not isinstance(state, dict) or state.get("deploymentId") != deployment:
                raise PublicationError("Unexpected Central deployment status")
            if state.get("deploymentState") == "PUBLISHED":
                print("Maven Central published validated bundle: " + deployment)
                return
            if state.get("deploymentState") == "FAILED":
                raise PublicationError("Central deployment failed: " + deployment)
            time.sleep(10)
        raise TimeoutError("Central publication not confirmed: " + deployment)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Publish sealed payloads without rebuilding")
    parser.add_argument("kind", choices=("java", "hex"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--package")
    parser.add_argument("--version")
    args = parser.parse_args(argv)
    verify_digest(["verify", str(args.directory)])
    if args.kind == "java":
        publish_java(args.directory)
    else:
        if not args.package or not re.fullmatch(r"[a-z][a-z0-9_]*", args.package):
            parser.error("a valid Hex --package is required")
        if not args.version or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.version):
            parser.error("a plain release --version is required")
        package = args.directory / f"{args.package}-{args.version}.tar"
        result = json.loads(request(f"https://hex.pm/api/packages/{args.package}/releases?replace=false",
                                    os.environ.get("HEX_API_KEY", ""), package.read_bytes()))
        if not isinstance(result, dict) or result.get("status") not in (None, "published") or result.get("version") != args.version:
            raise PublicationError("Hex release publication is not confirmed")
        docs = args.directory / "docs.tar.gz"
        if docs.exists():
            response = request(f"https://hex.pm/api/packages/{args.package}/releases/{args.version}/docs",
                               os.environ.get("HEX_API_KEY", ""), docs.read_bytes())
            if response and isinstance(result := json.loads(response), dict) and result.get("status") not in (None, "published"):
                raise PublicationError("Hex documentation publication requires approval")


if __name__ == "__main__":
    main()
