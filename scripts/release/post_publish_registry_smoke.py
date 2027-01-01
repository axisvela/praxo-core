from __future__ import annotations

import argparse
import hashlib
import io
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ElementTree
import zipfile

VERSION_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z.+_-]*$")
PACKAGE_RE = re.compile(r"^[A-Za-z0-9@][A-Za-z0-9_.@/:-]*$")
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")
HEX40_RE = re.compile(r"^[0-9a-f]{40}$")

REGISTRIES = (
    "pypi", "npm", "crates", "rubygems", "nuget", "luarocks",
    "maven", "hex", "packagist", "pub",
)


class SmokeError(Exception):
    pass


class RegistryNotFound(SmokeError):
    pass


class RegistryUnavailable(SmokeError):
    pass


def _validate_inputs(registry: str, package: str, version: str) -> None:
    if registry not in REGISTRIES:
        raise SmokeError(f"unsupported registry: {registry}")
    if not PACKAGE_RE.fullmatch(package or "") or ".." in package:
        raise SmokeError(f"invalid package name: {package!r}")
    if not VERSION_RE.fullmatch(version or ""):
        raise SmokeError(f"invalid version: {version!r}")
    if registry == "npm" and package.startswith("@") and package.count("/") != 1:
        raise SmokeError(f"invalid scoped npm package: {package!r}")
    if registry == "maven" and package.count(":") != 1:
        raise SmokeError(f"maven package must be group:artifact: {package!r}")
    if registry == "packagist" and package.count("/") != 1:
        raise SmokeError(f"packagist package must be vendor/name: {package!r}")


def registry_url(registry: str, package: str, version: str) -> str:
    _validate_inputs(registry, package, version)
    quoted = urllib.parse.quote
    if registry == "pypi":
        return f"https://pypi.org/pypi/{quoted(package)}/{quoted(version)}/json"
    if registry == "npm":
        return f"https://registry.npmjs.org/{quoted(package, safe='@')}/{quoted(version)}"
    if registry == "crates":
        return f"https://crates.io/api/v1/crates/{quoted(package)}/{quoted(version)}"
    if registry == "rubygems":
        return f"https://rubygems.org/api/v2/rubygems/{quoted(package)}/versions/{quoted(version)}.json"
    if registry == "nuget":
        lower = quoted(package.lower())
        return f"https://api.nuget.org/v3-flatcontainer/{lower}/{quoted(version)}/{lower}.{quoted(version)}.nupkg"
    if registry == "luarocks":
        return f"https://luarocks.org/manifests/hanhhuiwen/{quoted(package)}-{quoted(version)}.rockspec"
    if registry == "maven":
        group, artifact = package.split(":")
        group_path = "/".join(quoted(part) for part in group.split("."))
        return (
            f"https://repo1.maven.org/maven2/{group_path}/{quoted(artifact)}/"
            f"{quoted(version)}/{quoted(artifact)}-{quoted(version)}.jar"
        )
    if registry == "hex":
        return f"https://hex.pm/api/packages/{quoted(package)}/releases/{quoted(version)}"
    if registry == "packagist":
        return f"https://repo.packagist.org/p2/{quoted(package)}.json"
    return f"https://pub.dev/api/packages/{quoted(package)}/versions/{quoted(version)}"


def fetch_url(url: str, timeout: int = 60) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "praxo-core-registry-smoke/1"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.read()
    except urllib.error.HTTPError as error:
        error.close()
        if error.code == 404:
            raise RegistryNotFound(f"not found (HTTP 404): {url}") from error
        if error.code >= 500 or error.code == 429:
            raise RegistryUnavailable(f"registry unavailable (HTTP {error.code}): {url}") from error
        raise SmokeError(f"registry returned HTTP {error.code}: {url}") from error
    except (urllib.error.URLError, TimeoutError, OSError) as error:
        raise RegistryUnavailable(f"registry request failed: {url}: {error}") from error


def _json(body: bytes, url: str):
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise SmokeError(f"malformed registry response: {url}") from error


def _require_digest(actual, expected, label: str) -> None:
    if not isinstance(actual, str) or actual.lower() != expected:
        raise SmokeError(f"{label} mismatch: expected {expected}, got {actual!r}")


def verify_payload(registry: str, package: str, version: str, body: bytes, *,
                   expected_sha256: str | None = None,
                   expected_sha1: str | None = None) -> None:
    url = registry_url(registry, package, version)
    if expected_sha256 is not None and not HEX64_RE.fullmatch(expected_sha256):
        raise SmokeError(f"invalid expected SHA-256: {expected_sha256!r}")
    if expected_sha1 is not None and not HEX40_RE.fullmatch(expected_sha1):
        raise SmokeError(f"invalid expected SHA-1: {expected_sha1!r}")

    if registry == "pypi":
        data = _json(body, url)
        info = data.get("info") if isinstance(data, dict) else None
        if not isinstance(info, dict) or info.get("version") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in PyPI response")
        if expected_sha256 is not None:
            digests = [
                entry.get("digests", {}).get("sha256")
                for entry in data.get("urls", []) if isinstance(entry, dict)
            ]
            if expected_sha256 not in digests:
                raise SmokeError(f"PyPI artifact sha256 mismatch: expected {expected_sha256}, got {digests}")
        return

    if registry == "npm":
        data = _json(body, url)
        if not isinstance(data, dict) or data.get("version") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in npm response")
        dist = data.get("dist") if isinstance(data.get("dist"), dict) else {}
        if expected_sha1 is not None:
            _require_digest(dist.get("shasum"), expected_sha1, "npm shasum")
        if expected_sha256 is not None:
            integrity = dist.get("integrity")
            if not isinstance(integrity, str) or not integrity.startswith("sha512-"):
                raise SmokeError(f"npm integrity metadata missing for {package}@{version}")
        return

    if registry == "crates":
        data = _json(body, url)
        version_data = data.get("version") if isinstance(data, dict) else None
        if not isinstance(version_data, dict) or version_data.get("num") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in crates.io response")
        if expected_sha256 is not None:
            _require_digest(version_data.get("checksum"), expected_sha256, "crates.io checksum")
        return

    if registry == "rubygems":
        data = _json(body, url)
        if not isinstance(data, dict) or data.get("version") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in RubyGems response")
        if expected_sha256 is not None:
            _require_digest(data.get("sha"), expected_sha256, "RubyGems gem sha")
        return

    if registry == "hex":
        data = _json(body, url)
        if not isinstance(data, dict) or data.get("version") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in Hex response")
        return

    if registry == "packagist":
        data = _json(body, url)
        packages = data.get("packages") if isinstance(data, dict) else None
        versions = packages.get(package) if isinstance(packages, dict) else None
        if not isinstance(versions, list):
            raise RegistryNotFound(f"{package} metadata not found in Packagist response")
        found = any(
            isinstance(entry, dict) and str(entry.get("version", "")).lstrip("v") == version.lstrip("v")
            for entry in versions
        )
        if not found:
            raise RegistryNotFound(f"{package}@{version} not listed by Packagist")
        return

    if registry == "pub":
        data = _json(body, url)
        if not isinstance(data, dict) or data.get("version") != version:
            raise RegistryNotFound(f"{package}@{version} version metadata not found in pub.dev response")
        return

    if not body:
        raise SmokeError(f"empty package artifact from {url}")
    if registry == "nuget":
        if expected_sha256 is not None:
            raise SmokeError("nuget verification checks package metadata, not archive digest")
        try:
            with zipfile.ZipFile(io.BytesIO(body)) as archive:
                manifests = [name for name in archive.namelist() if name.lower().endswith(".nuspec")]
                if len(manifests) != 1:
                    raise SmokeError("nuget package must contain exactly one nuspec")
                root_element = ElementTree.fromstring(archive.read(manifests[0]))
        except (zipfile.BadZipFile, ElementTree.ParseError, KeyError) as error:
            raise SmokeError(f"malformed nuget package from {url}: {error}") from error
        fields = {}
        for element in root_element.iter():
            tag = element.tag.rsplit("}", 1)[-1]
            if tag in {"id", "version"} and element.text:
                fields[tag] = element.text.strip()
        if fields.get("id", "").lower() != package.lower():
            raise RegistryNotFound(f"nuget package id mismatch: expected {package}, got {fields.get('id')!r}")
        if fields.get("version") != version:
            raise RegistryNotFound(f"nuget package version mismatch: expected {version}, got {fields.get('version')!r}")
        return
    if registry in {"luarocks", "maven"} and expected_sha256 is not None:
        _require_digest(hashlib.sha256(body).hexdigest(), expected_sha256, f"{registry} artifact sha256")


def smoke(registry: str, package: str, version: str, *,
          expected_sha256: str | None = None,
          expected_sha1: str | None = None,
          attempts: int = 6,
          delay: float = 10,
          timeout: int = 60,
          fetch=None,
          sleep=None) -> int:
    fetch = fetch_url if fetch is None else fetch
    sleep = time.sleep if sleep is None else sleep
    _validate_inputs(registry, package, version)
    if type(attempts) is not int or attempts < 1:
        raise SmokeError("attempts must be a positive integer")
    if delay < 0:
        raise SmokeError("delay must be non-negative")
    if expected_sha256 is not None:
        expected_sha256 = expected_sha256.lower()
    if expected_sha1 is not None:
        expected_sha1 = expected_sha1.lower()
    url = registry_url(registry, package, version)
    last_error = None
    for attempt in range(1, attempts + 1):
        try:
            body = fetch(url, timeout=timeout)
            verify_payload(
                registry, package, version, body,
                expected_sha256=expected_sha256, expected_sha1=expected_sha1,
            )
            return attempt
        except (RegistryNotFound, RegistryUnavailable) as error:
            last_error = error
        if attempt < attempts:
            sleep(delay)
    raise SmokeError(f"{registry} {package}@{version} not verified after {attempts} attempt(s): {last_error}")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Verify a published package is retrievable from its registry")
    parser.add_argument("--registry", required=True, choices=REGISTRIES)
    parser.add_argument("--package", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--expected-sha256")
    parser.add_argument("--expected-sha1")
    parser.add_argument("--attempts", type=int, default=6)
    parser.add_argument("--delay", type=float, default=10)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args(argv)
    try:
        attempt = smoke(
            args.registry, args.package, args.version,
            expected_sha256=args.expected_sha256,
            expected_sha1=args.expected_sha1,
            attempts=args.attempts,
            delay=args.delay,
            timeout=args.timeout,
        )
    except (SmokeError, ValueError) as error:
        print(f"post-publish registry smoke failed: {error}", file=sys.stderr)
        return 1
    print(f"post-publish registry smoke verified {args.registry} {args.package}@{args.version} on attempt {attempt}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
