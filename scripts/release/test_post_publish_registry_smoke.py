from __future__ import annotations

import contextlib
import hashlib
import io
import json
from pathlib import Path
import unittest
from unittest.mock import patch
import urllib.error

from scripts.release import post_publish_registry_smoke as smoke

ROOT = Path(__file__).resolve().parents[2]
SHA256 = hashlib.sha256(b"artifact").hexdigest()
SHA1 = "a" * 40


class RegistryUrlTests(unittest.TestCase):
    def test_urls_are_built_for_every_supported_registry(self):
        expected = {
            ("pypi", "praxo-core", "0.28.0"): "https://pypi.org/pypi/praxo-core/0.28.0/json",
            ("npm", "@axisvela/praxo-core", "0.28.0"): "https://registry.npmjs.org/@axisvela%2Fpraxo-core/0.28.0",
            ("crates", "praxo-core", "0.27.0"): "https://crates.io/api/v1/crates/praxo-core/0.27.0",
            ("rubygems", "praxo-core", "0.26.0"): "https://rubygems.org/api/v2/rubygems/praxo-core/versions/0.26.0.json",
            ("nuget", "Praxo.Core", "0.25.0"): "https://api.nuget.org/v3-flatcontainer/praxo.core/0.25.0/praxo.core.0.25.0.nupkg",
            ("luarocks", "praxo-core", "0.23.0-1"): "https://luarocks.org/manifests/hanhhuiwen/praxo-core-0.23.0-1.rockspec",
            ("maven", "com.axisvela:praxo-core", "0.28.0"): "https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.28.0/praxo-core-0.28.0.jar",
            ("hex", "praxo_core", "0.26.0"): "https://hex.pm/api/packages/praxo_core/releases/0.26.0",
            ("packagist", "axisvela/praxo-core", "0.27.0"): "https://repo.packagist.org/p2/axisvela/praxo-core.json",
            ("pub", "praxo_core", "0.22.0"): "https://pub.dev/api/packages/praxo_core/versions/0.22.0",
        }
        for args, url in expected.items():
            with self.subTest(args=args):
                self.assertEqual(smoke.registry_url(*args), url)

    def test_invalid_registry_package_or_version_rejected(self):
        cases = [
            ("unknown", "pkg", "1.0.0"),
            ("pypi", "", "1.0.0"),
            ("pypi", "../evil", "1.0.0"),
            ("pypi", "pkg?x=1", "1.0.0"),
            ("pypi", "pkg", ""),
            ("pypi", "pkg", "1.0.0?x"),
            ("npm", "@scope-only", "1.0.0"),
            ("maven", "no-colon", "1.0.0"),
            ("packagist", "noslash", "1.0.0"),
        ]
        for args in cases:
            with self.subTest(args=args), self.assertRaises(smoke.SmokeError):
                smoke.registry_url(*args)


class VerifyPayloadTests(unittest.TestCase):
    def test_json_registries_verify_exact_version(self):
        success = [
            ("pypi", "praxo-core", "0.28.0", {"info": {"version": "0.28.0"}, "urls": [{"digests": {"sha256": SHA256}}]}, {"expected_sha256": SHA256}),
            ("npm", "@axisvela/praxo-core", "0.28.0", {"version": "0.28.0", "dist": {"shasum": SHA1, "integrity": "sha512-abc"}}, {"expected_sha1": SHA1}),
            ("crates", "praxo-core", "0.27.0", {"version": {"num": "0.27.0", "checksum": SHA256}}, {"expected_sha256": SHA256}),
            ("rubygems", "praxo-core", "0.26.0", {"version": "0.26.0", "sha": SHA256}, {"expected_sha256": SHA256}),
            ("hex", "praxo_core", "0.26.0", {"version": "0.26.0"}, {}),
            ("packagist", "axisvela/praxo-core", "0.27.0", {"packages": {"axisvela/praxo-core": [{"version": "v0.27.0"}]}}, {}),
            ("pub", "praxo_core", "0.22.0", {"version": "0.22.0"}, {}),
        ]
        for registry, package, version, payload, kwargs in success:
            with self.subTest(registry=registry):
                smoke.verify_payload(registry, package, version, json.dumps(payload).encode(), **kwargs)

    def test_binary_registries_verify_artifact_digest(self):
        body = b"artifact"
        for registry, package, version in (
            ("luarocks", "praxo-core", "0.23.0-1"),
            ("maven", "com.axisvela:praxo-core", "0.28.0"),
        ):
            with self.subTest(registry=registry):
                smoke.verify_payload(registry, package, version, body, expected_sha256=SHA256)
                with self.assertRaisesRegex(smoke.SmokeError, "mismatch"):
                    smoke.verify_payload(registry, package, version, body, expected_sha256="0" * 64)
                with self.assertRaisesRegex(smoke.SmokeError, "empty"):
                    smoke.verify_payload(registry, package, version, b"")

    def test_nuget_verifies_package_identity_and_version(self):
        import zipfile
        def package(document):
            body = io.BytesIO()
            with zipfile.ZipFile(body, "w") as archive:
                archive.writestr("Praxo.Core.nuspec", document)
            return body.getvalue()
        valid = package(
            "<package><metadata><id>Praxo.Core</id><version>0.26.1</version>"
            "</metadata></package>")
        smoke.verify_payload("nuget", "Praxo.Core", "0.26.1", valid)
        with self.assertRaisesRegex(smoke.SmokeError, "archive digest"):
            smoke.verify_payload("nuget", "Praxo.Core", "0.26.1", valid, expected_sha256=SHA256)
        with self.assertRaisesRegex(smoke.RegistryNotFound, "id mismatch"):
            smoke.verify_payload("nuget", "Praxo.Core", "0.26.1", package(
                "<package><metadata><id>Other</id><version>0.26.1</version></metadata></package>"))
        with self.assertRaisesRegex(smoke.RegistryNotFound, "version mismatch"):
            smoke.verify_payload("nuget", "Praxo.Core", "0.26.1", package(
                "<package><metadata><id>Praxo.Core</id><version>0.26.0</version></metadata></package>"))
        with self.assertRaisesRegex(smoke.SmokeError, "malformed"):
            smoke.verify_payload("nuget", "Praxo.Core", "0.26.1", b"not a zip")

    def test_missing_or_mismatched_metadata_fails_closed(self):
        cases = [
            ("pypi", "praxo-core", "0.28.0", {"info": {"version": "0.27.0"}}, {}),
            ("npm", "@axisvela/praxo-core", "0.28.0", {"version": "0.27.0"}, {}),
            ("crates", "praxo-core", "0.27.0", {"version": {"num": "0.26.0"}}, {}),
            ("rubygems", "praxo-core", "0.26.0", {"version": "0.25.0"}, {}),
            ("hex", "praxo_core", "0.26.0", {"version": "0.25.0"}, {}),
            ("packagist", "axisvela/praxo-core", "0.27.0", {"packages": {"axisvela/praxo-core": [{"version": "v0.26.0"}]}}, {}),
            ("pub", "praxo_core", "0.22.0", {"version": "0.21.0"}, {}),
        ]
        for registry, package, version, payload, kwargs in cases:
            with self.subTest(registry=registry), self.assertRaises(smoke.RegistryNotFound):
                smoke.verify_payload(registry, package, version, json.dumps(payload).encode(), **kwargs)

        mismatches = [
            ("pypi", "praxo-core", "0.28.0", {"info": {"version": "0.28.0"}, "urls": [{"digests": {"sha256": "0" * 64}}]}, {"expected_sha256": SHA256}),
            ("npm", "@axisvela/praxo-core", "0.28.0", {"version": "0.28.0", "dist": {"shasum": "b" * 40}}, {"expected_sha1": SHA1}),
            ("crates", "praxo-core", "0.27.0", {"version": {"num": "0.27.0", "checksum": "0" * 64}}, {"expected_sha256": SHA256}),
            ("rubygems", "praxo-core", "0.26.0", {"version": "0.26.0", "sha": "0" * 64}, {"expected_sha256": SHA256}),
            ("pypi", "praxo-core", "0.28.0", {"info": {"version": "0.28.0"}}, {"expected_sha256": "not-hex"}),
            ("npm", "@axisvela/praxo-core", "0.28.0", {"version": "0.28.0", "dist": {"shasum": SHA1}}, {"expected_sha256": SHA256}),
        ]
        for registry, package, version, payload, kwargs in mismatches:
            with self.subTest(registry=registry, kwargs=kwargs), self.assertRaises(smoke.SmokeError):
                smoke.verify_payload(registry, package, version, json.dumps(payload).encode(), **kwargs)

    def test_malformed_json_rejected(self):
        for registry, package, version in (
            ("pypi", "praxo-core", "0.28.0"),
            ("crates", "praxo-core", "0.27.0"),
            ("packagist", "axisvela/praxo-core", "0.27.0"),
        ):
            with self.subTest(registry=registry), self.assertRaisesRegex(smoke.SmokeError, "malformed"):
                smoke.verify_payload(registry, package, version, b"{bad")


class SmokeRetryTests(unittest.TestCase):
    def test_retries_missing_version_until_available(self):
        calls = []
        sleeps = []

        def fetch(url, timeout=60):
            calls.append(url)
            if len(calls) < 3:
                raise smoke.RegistryNotFound("not found (HTTP 404)")
            return json.dumps({"version": {"num": "0.27.0"}}).encode()

        attempt = smoke.smoke(
            "crates", "praxo-core", "0.27.0", attempts=5, delay=7,
            fetch=fetch, sleep=sleeps.append,
        )
        self.assertEqual(attempt, 3)
        self.assertEqual(len(calls), 3)
        self.assertEqual(sleeps, [7, 7])

    def test_unavailable_errors_retry_and_exhaust_fail_closed(self):
        calls = []
        sleeps = []

        def fetch(url, timeout=60):
            calls.append(url)
            if len(calls) == 1:
                raise smoke.RegistryUnavailable("HTTP 503")
            raise smoke.RegistryNotFound("HTTP 404")

        with self.assertRaisesRegex(smoke.SmokeError, "after 3 attempt"):
            smoke.smoke("crates", "praxo-core", "0.27.0", attempts=3, delay=1,
                        fetch=fetch, sleep=sleeps.append)
        self.assertEqual(len(calls), 3)
        self.assertEqual(sleeps, [1, 1])

    def test_digest_mismatch_fails_immediately_without_retry(self):
        calls = []

        def fetch(url, timeout=60):
            calls.append(url)
            return json.dumps({"version": {"num": "0.27.0", "checksum": "0" * 64}}).encode()

        with self.assertRaisesRegex(smoke.SmokeError, "checksum mismatch"):
            smoke.smoke("crates", "praxo-core", "0.27.0", expected_sha256=SHA256,
                        attempts=4, delay=0, fetch=fetch, sleep=lambda _: None)
        self.assertEqual(len(calls), 1)

    def test_arguments_and_delays_validated(self):
        for kwargs in ({"attempts": 0}, {"attempts": True}, {"delay": -1}):
            with self.subTest(kwargs=kwargs), self.assertRaises(smoke.SmokeError):
                smoke.smoke("crates", "praxo-core", "0.27.0", fetch=lambda *a, **k: b"", **kwargs)

    def test_fetch_url_handles_http_errors_and_network_failures(self):
        class Response:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self):
                return b"payload"

        with patch.object(smoke.urllib.request, "urlopen", return_value=Response()):
            self.assertEqual(smoke.fetch_url("https://example.com/x"), b"payload")

        def http_error(code):
            return urllib.error.HTTPError("https://example.com/x", code, "error", {}, None)

        for code, error_type in ((404, smoke.RegistryNotFound), (500, smoke.RegistryUnavailable),
                                 (429, smoke.RegistryUnavailable), (403, smoke.SmokeError)):
            with self.subTest(code=code):
                with patch.object(smoke.urllib.request, "urlopen", side_effect=http_error(code)):
                    with self.assertRaises(error_type):
                        smoke.fetch_url("https://example.com/x")
        with patch.object(smoke.urllib.request, "urlopen",
                          side_effect=urllib.error.URLError("offline")):
            with self.assertRaises(smoke.RegistryUnavailable):
                smoke.fetch_url("https://example.com/x")


class SmokeCliAndWorkflowTests(unittest.TestCase):
    def test_cli_success_and_failure_exit_codes(self):
        payload = json.dumps({"version": {"num": "0.27.0"}}).encode()
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(smoke, "fetch_url", return_value=payload), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = smoke.main(["--registry", "crates", "--package", "praxo-core",
                               "--version", "0.27.0", "--attempts", "1"])
        self.assertEqual(code, 0)
        self.assertIn("attempt 1", stdout.getvalue())

        with patch.object(smoke, "fetch_url", side_effect=smoke.RegistryNotFound("missing")), \
                contextlib.redirect_stderr(stderr):
            code = smoke.main(["--registry", "crates", "--package", "praxo-core",
                               "--version", "0.27.0", "--attempts", "1", "--delay", "0"])
        self.assertEqual(code, 1)
        self.assertIn("post-publish registry smoke failed", stderr.getvalue())

    def test_release_workflows_wire_post_publish_registry_retrieval(self):
        expected = {
            "release-rust.yml": ("--registry crates", "--package praxo-core"),
            "release-csharp.yml": ("--registry nuget", "--package Praxo.Core"),
            "release-ruby.yml": ("--registry rubygems", "--package praxo-core"),
            "release-lua.yml": ("--registry luarocks", "--package praxo-core"),
            "release-java.yml": ("--registry maven", "--package com.axisvela:praxo-core"),
            "release-typescript.yml": ("--registry npm", "--package @axisvela/praxo-core"),
        }
        for name, tokens in expected.items():
            with self.subTest(workflow=name):
                text = (ROOT / ".github/workflows" / name).read_text(encoding="utf-8")
                self.assertIn("scripts.release.post_publish_registry_smoke", text)
                for token in tokens:
                    self.assertIn(token, text)
                if name == "release-csharp.yml":
                    self.assertNotIn("--expected-sha256", text)


if __name__ == "__main__":
    unittest.main()
