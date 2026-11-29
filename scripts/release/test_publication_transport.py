from email import policy
from email.parser import BytesParser
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import unittest
from unittest.mock import patch
import urllib.request
import zipfile

from scripts.release import artifact_digest, publish_payload


DEPLOYMENT = "28570f16-da32-4c14-bd2e-c1acc0782365"


class PublicationTransportTests(unittest.TestCase):
    def setUp(self):
        self.requests = []
        self.responses = []
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
                owner.requests.append((self.path, dict(self.headers), body))
                status, headers, response = owner.responses.pop(0)
                self.send_response(status)
                for key, value in headers.items():
                    self.send_header(key, value)
                self.send_header("Content-Length", str(len(response)))
                self.end_headers()
                self.wfile.write(response)

            def log_message(self, *args):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()

        def cleanup():
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)

        self.addCleanup(cleanup)

        class LoopbackTLS(urllib.request.HTTPSHandler):
            def https_open(self, request):
                return self.do_open(lambda host, **kwargs: http.client.HTTPConnection(
                    "127.0.0.1", server.server_port, **kwargs), request)

        build_opener = urllib.request.build_opener
        transport = patch.object(publish_payload.urllib.request, "build_opener",
                                 side_effect=lambda *handlers: build_opener(
                                     urllib.request.ProxyHandler({}), LoopbackTLS(), *handlers))
        transport.start()
        self.addCleanup(transport.stop)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        output = patch("sys.stdout", new_callable=io.StringIO)
        output.start()
        self.addCleanup(output.stop)

    def seal(self):
        artifact_digest.main(["seal", str(self.root)])

    def test_hex_raw_post_and_documentation_bytes_over_real_http(self):
        (self.root / "praxo_core-1.2.3.tar").write_bytes(b"package\x00bytes")
        (self.root / "docs.tar.gz").write_bytes(b"docs\x00bytes")
        self.seal()
        self.responses = [(201, {}, b'{"version":"1.2.3"}'), (201, {}, b"")]
        with patch.dict(os.environ, {"HEX_API_KEY": "fixture-key"}):
            publish_payload.main(["hex", str(self.root), "--package", "praxo_core", "--version", "1.2.3"])
        self.assertEqual([row[0] for row in self.requests], [
            "/api/packages/praxo_core/releases?replace=false", "/api/packages/praxo_core/releases/1.2.3/docs"])
        self.assertEqual([row[2] for row in self.requests], [b"package\x00bytes", b"docs\x00bytes"])
        for _, headers, _ in self.requests:
            self.assertEqual(headers["Content-Type"], "application/octet-stream")
            self.assertEqual(headers["Authorization"], "fixture-key")
            self.assertEqual(headers["Accept"], "application/json")

    def test_redirect_never_forwards_authorization_or_changes_post_to_get(self):
        for code in (301, 302, 303, 307, 308):
            self.responses = [(code, {"Location": "https://hex.pm/stolen"}, b"")]
            before = len(self.requests)
            with self.assertRaises(publish_payload.PublicationError):
                publish_payload.request("https://central.sonatype.com/api/v1/publisher/upload", "secret", b"payload")
            self.assertEqual(len(self.requests), before + 1)

    def test_http_errors_do_not_echo_secrets_and_never_retry_publication(self):
        self.responses = [(403, {}, b"fixture-secret in error body")]
        with self.assertRaises(publish_payload.PublicationError) as error:
            publish_payload.request("https://hex.pm/api/packages/praxo_core/releases", "fixture-secret", b"payload")
        self.assertNotIn("fixture-secret", str(error.exception))
        self.assertIn("HTTP 403", str(error.exception))
        self.assertEqual(len(self.requests), 1)

    def test_untrusted_destinations_and_empty_credentials_never_connect(self):
        for url, token in (("http://hex.pm/api/publish", "secret"),
                           ("https://hex.pm.attacker.example/api/publish", "secret"),
                           ("https://secret@example.com/api/publish", "secret"),
                           ("https://hex.pm/api/publish", "")):
            with self.assertRaises(publish_payload.PublicationError):
                publish_payload.request(url, token, b"payload")
        self.assertEqual(self.requests, [])

    def test_staged_hex_upload_is_not_reported_as_published(self):
        (self.root / "praxo_core-1.2.3.tar").write_bytes(b"package")
        (self.root / "docs.tar.gz").write_bytes(b"docs")
        self.seal()
        self.responses = [(202, {}, b'{"status":"staged","version":"1.2.3"}')]
        with patch.dict(os.environ, {"HEX_API_KEY": "fixture"}):
            with self.assertRaisesRegex(publish_payload.PublicationError, "not confirmed"):
                publish_payload.main(["hex", str(self.root), "--package", "praxo_core", "--version", "1.2.3"])
        self.assertEqual(len(self.requests), 1)

    def test_central_multipart_and_status_post_over_real_http(self):
        (self.root / "pom.xml").write_text(
            '<project xmlns="http://maven.apache.org/POM/4.0.0"><groupId>com.axisvela</groupId>'
            '<artifactId>praxo-core</artifactId><version>1.2.3</version></project>', encoding="utf-8")
        for suffix in ("", "-sources", "-javadoc"):
            (self.root / f"praxo-core-1.2.3{suffix}.jar").write_bytes(b"jar" + suffix.encode())
        self.seal()
        self.responses = [(201, {}, DEPLOYMENT.encode()), (200, {}, json.dumps(
            {"deploymentId": DEPLOYMENT, "deploymentState": "PUBLISHED"}).encode())]

        def sign(path, signature):
            signature.write_bytes(b"signature")

        with patch.dict(os.environ, {"MAVEN_CENTRAL_USERNAME": "user", "MAVEN_CENTRAL_PASSWORD": "password"}), patch.object(
                publish_payload, "sign_artifact", side_effect=sign):
            publish_payload.main(["java", str(self.root)])
        path, headers, body = self.requests[0]
        self.assertEqual(path, "/api/v1/publisher/upload?publishingType=AUTOMATIC")
        self.assertEqual(headers["Accept"], "*/*")
        mime = BytesParser(policy=policy.default).parsebytes(
            ("Content-Type: " + headers["Content-Type"] + "\r\nMIME-Version: 1.0\r\n\r\n").encode() + body)
        parts = list(mime.iter_parts())
        self.assertEqual(len(parts), 1)
        self.assertEqual(parts[0].get_param("name", header="content-disposition"), "bundle")
        self.assertEqual(parts[0].get_content_type(), "application/octet-stream")
        with zipfile.ZipFile(io.BytesIO(parts[0].get_payload(decode=True))) as archive:
            prefix = "com/axisvela/praxo-core/1.2.3/praxo-core-1.2.3.jar"
            self.assertEqual(archive.read(prefix), b"jar")
            self.assertEqual(archive.read(prefix + ".sha256").decode(), hashlib.sha256(b"jar").hexdigest())
        self.assertEqual(self.requests[1][0], "/api/v1/publisher/status?id=" + DEPLOYMENT)
        self.assertEqual(self.requests[1][2], b"")


@unittest.skipUnless(shutil.which("gpg") and shutil.which("gpgconf"), "GPG toolchain unavailable")
class EncryptedSigningTests(unittest.TestCase):
    def test_real_encrypted_key_sign_verify_wrong_passphrase_and_tampering(self):
        with tempfile.TemporaryDirectory(prefix="praxo-gpg-") as temp:
            root = Path(temp)
            home = root / "gnupg"
            home.mkdir(mode=0o700)
            phrase = "test-only encrypted key passphrase"
            cygpath = Path(shutil.which("gpg")).with_name("cygpath.exe")

            def gpg_path(path):
                if os.name == "nt" and cygpath.exists():
                    return subprocess.run([str(cygpath), "-u", str(path)], capture_output=True,
                                          text=True, timeout=15, check=True).stdout.strip()
                return str(path)

            environment = dict(os.environ, GNUPGHOME=gpg_path(home), MAVEN_GPG_PASSPHRASE=phrase)

            def gpg(*args, **kwargs):
                return subprocess.run(["gpg", "--homedir", gpg_path(home), *args], env=environment,
                                      capture_output=True, timeout=45, **kwargs)

            def stop_agent():
                subprocess.run(["gpgconf", "--homedir", gpg_path(home), "--kill", "gpg-agent"],
                               env=environment, capture_output=True, timeout=15, check=True)

            try:
                result = gpg("--batch", "--pinentry-mode", "loopback", "--passphrase-fd", "0",
                             "--quick-generate-key", "Release Test <release-test@example.com>", "ed25519", "sign", "0",
                             input=(phrase + "\n").encode())
                self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
                stop_agent()
                payload = root / "payload.jar"
                payload.write_bytes(b"validated bytes")
                signature = root / "payload.jar.asc"
                with patch.dict(os.environ, environment, clear=True):
                    publish_payload.sign_artifact(gpg_path(payload), gpg_path(signature))
                self.assertEqual(gpg("--verify", gpg_path(signature), gpg_path(payload)).returncode, 0)
                payload.write_bytes(b"tampered bytes")
                self.assertNotEqual(gpg("--verify", gpg_path(signature), gpg_path(payload)).returncode, 0)
                stop_agent()
                with patch.dict(os.environ, dict(environment, MAVEN_GPG_PASSPHRASE="wrong"), clear=True):
                    with self.assertRaisesRegex(publish_payload.PublicationError, "GPG signing failed") as error:
                        publish_payload.sign_artifact(gpg_path(payload), gpg_path(root / "wrong.asc"))
                self.assertNotIn(phrase, str(error.exception))
                self.assertNotIn("wrong", str(error.exception))
            finally:
                stop_agent()


if __name__ == "__main__":
    unittest.main()
