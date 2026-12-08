import hashlib
import io
import os
from pathlib import Path
import subprocess
import tempfile
import tarfile
import unittest
from unittest.mock import patch
import urllib.error
import zipfile

from scripts.release import artifact_digest, check_hex_payload, java_artifact_consumer, publish_payload


ROOT = Path(__file__).resolve().parents[2]
DEPLOYMENT = "28570f16-da32-4c14-bd2e-c1acc0782365"


class ReleasePayloadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        output = patch("sys.stdout", new_callable=io.StringIO)
        output.start()
        self.addCleanup(output.stop)

    def seal(self):
        with patch("sys.stdout", new_callable=io.StringIO):
            artifact_digest.main(["seal", str(self.root)])

    def test_digest_roundtrip_and_modified_missing_extra_files(self):
        payload = self.root / "sdk.jar"
        payload.write_bytes(b"validated")
        self.seal()
        with patch("sys.stdout", new_callable=io.StringIO):
            artifact_digest.main(["verify", str(self.root)])
        payload.write_bytes(b"recompiled")
        with self.assertRaisesRegex(ValueError, "digest mismatch"):
            artifact_digest.main(["verify", str(self.root)])
        payload.write_bytes(b"validated")
        extra = self.root / "extra.jar"
        extra.write_bytes(b"unexpected")
        with self.assertRaisesRegex(ValueError, "digest mismatch"):
            artifact_digest.main(["verify", str(self.root)])
        extra.unlink()
        payload.rename(self.root / "renamed.jar")
        with self.assertRaisesRegex(ValueError, "digest mismatch"):
            artifact_digest.main(["verify", str(self.root)])

    def test_empty_payload_rejected(self):
        with self.assertRaisesRegex(ValueError, "empty"):
            self.seal()

    def hex_fixture(self, sources):
        contents = io.BytesIO()
        with tarfile.open(fileobj=contents, mode="w:gz") as archive:
            for name, data in sources.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        package = self.root / "package.tar"
        with tarfile.open(package, mode="w") as archive:
            for name, data in {"VERSION": b"3", "metadata.config": b"metadata", "CHECKSUM": b"checksum",
                               "contents.tar.gz": contents.getvalue()}.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        return package

    def test_hex_source_payload_equality_and_missing_or_changed_sources(self):
        source = self.root / "checkout"
        (source / "lib").mkdir(parents=True)
        (source / "lib/sdk.ex").write_bytes(b"tested source")
        (source / "mix.exs").write_bytes(b"tested descriptor")
        files = {"lib/sdk.ex": b"tested source", "mix.exs": b"tested descriptor"}
        check_hex_payload.check_payload("elixir", source, self.hex_fixture(files))
        for broken in ({"mix.exs": b"tested descriptor"}, dict(files, **{"lib/sdk.ex": b"changed"})):
            with self.assertRaisesRegex(ValueError, "missing or differs"):
                check_hex_payload.check_payload("elixir", source, self.hex_fixture(broken))

    def test_hex_source_payload_rejects_traversal_and_duplicate_paths(self):
        with self.assertRaisesRegex(ValueError, "unsafe"):
            check_hex_payload.check_payload("erlang", self.root, self.hex_fixture({"../src/file.erl": b"bad"}))
        data = io.BytesIO()
        with tarfile.open(fileobj=data, mode="w") as archive:
            archive.addfile(tarfile.TarInfo("duplicate"))
            archive.addfile(tarfile.TarInfo("duplicate"))
        with tarfile.open(fileobj=io.BytesIO(data.getvalue()), mode="r:") as archive:
            with self.assertRaisesRegex(ValueError, "duplicate"):
                check_hex_payload.members(archive)

    def test_erlang_sources_match_but_generated_application_descriptor_may_differ(self):
        source = self.root / "checkout"
        (source / "src").mkdir(parents=True)
        (source / "src/sdk.erl").write_bytes(b"tested source")
        (source / "src/praxo_core.app.src").write_bytes(b"original descriptor")
        (source / "rebar.config").write_bytes(b"tested descriptor")
        files = {"src/sdk.erl": b"tested source", "src/praxo_core.app.src": b"generated descriptor",
                 "rebar.config": b"tested descriptor"}
        check_hex_payload.check_payload("erlang", source, self.hex_fixture(files))
        del files["src/praxo_core.app.src"]
        with self.assertRaisesRegex(ValueError, "application descriptor"):
            check_hex_payload.check_payload("erlang", source, self.hex_fixture(files))

    def test_hex_publishes_exact_tar_and_docs_bytes(self):
        (self.root / "praxo_core-1.2.3.tar").write_bytes(b"tested package bytes")
        (self.root / "docs.tar.gz").write_bytes(b"tested docs bytes")
        self.seal()
        with patch.dict(os.environ, {"HEX_API_KEY": "fixture"}), patch.object(
                publish_payload, "request", return_value=b'{"version":"1.2.3"}') as request:
            publish_payload.main(["hex", str(self.root), "--package", "praxo_core", "--version", "1.2.3"])
        self.assertEqual(request.call_args_list[0].args,
                          ("https://hex.pm/api/packages/praxo_core/releases?replace=false", "fixture", b"tested package bytes"))
        self.assertEqual(request.call_args_list[1].args,
                         ("https://hex.pm/api/packages/praxo_core/releases/1.2.3/docs", "fixture", b"tested docs bytes"))

    def test_tampered_payload_never_reaches_registry(self):
        package = self.root / "praxo_core-1.2.3.tar"
        package.write_bytes(b"validated")
        self.seal()
        package.write_bytes(b"changed")
        with patch.object(publish_payload, "request") as request:
            with self.assertRaises(ValueError):
                publish_payload.main(["hex", str(self.root), "--package", "praxo_core", "--version", "1.2.3"])
            request.assert_not_called()

    def test_hex_upload_failure_does_not_publish_docs_or_fake_success(self):
        (self.root / "praxo_core-1.2.3.tar").write_bytes(b"package")
        (self.root / "docs.tar.gz").write_bytes(b"docs")
        self.seal()
        conflict = urllib.error.HTTPError("https://hex.pm", 409, "conflict", {}, None)
        self.addCleanup(conflict.close)
        with patch.dict(os.environ, {"HEX_API_KEY": "fixture"}), patch.object(
                publish_payload, "request", side_effect=conflict) as request:
            with self.assertRaises(urllib.error.HTTPError):
                publish_payload.main(["hex", str(self.root), "--package", "praxo_core", "--version", "1.2.3"])
            self.assertEqual(request.call_count, 1)

    def maven_fixture(self):
        (self.root / "pom.xml").write_text(
            '<project xmlns="http://maven.apache.org/POM/4.0.0"><groupId>com.axisvela</groupId>'
            '<artifactId>praxo-core</artifactId><version>1.2.3</version></project>', encoding="utf-8")
        for suffix in ("", "-sources", "-javadoc"):
            (self.root / f"praxo-core-1.2.3{suffix}.jar").write_bytes(b"validated" + suffix.encode())
        self.seal()

    def fake_sign(self, command, **kwargs):
        self.assertEqual(command[0], "gpg")
        self.assertIn("--passphrase-fd", command)
        self.assertTrue(kwargs["capture_output"])
        self.assertTrue(kwargs["input"].endswith(b"\n"))
        Path(command[command.index("--output") + 1]).write_bytes(b"signature")
        return subprocess.CompletedProcess(command, 0)

    def test_maven_bundle_contains_exact_validated_payload_and_checksums(self):
        self.maven_fixture()
        uploads = []

        def request(url, token, data, content_type="application/octet-stream"):
            self.assertTrue(token.startswith("Bearer "))
            if "/upload?" in url:
                boundary = content_type.split("boundary=", 1)[1].encode()
                body = data.split(b"\r\n\r\n", 1)[1].rsplit(b"\r\n--" + boundary, 1)[0]
                with zipfile.ZipFile(io.BytesIO(body)) as archive:
                    uploads.append(archive.namelist())
                    for path in self.root.glob("*.jar"):
                        prefix = "com/axisvela/praxo-core/1.2.3/" + path.name
                        self.assertEqual(archive.read(prefix), path.read_bytes())
                        self.assertEqual(archive.read(prefix + ".asc"), b"signature")
                        self.assertEqual(archive.read(prefix + ".sha256").decode(), hashlib.sha256(path.read_bytes()).hexdigest())
                return DEPLOYMENT.encode()
            return ('{"deploymentId":"' + DEPLOYMENT + '","deploymentState":"PUBLISHED"}').encode()

        with patch.dict(os.environ, {"MAVEN_CENTRAL_USERNAME": "fixture", "MAVEN_CENTRAL_PASSWORD": "fixture"}), patch.object(
                publish_payload.subprocess, "run", side_effect=self.fake_sign), patch.object(
                publish_payload, "request", side_effect=request):
            publish_payload.main(["java", str(self.root)])
        self.assertEqual(len(uploads), 1)
        self.assertIn("com/axisvela/praxo-core/1.2.3/praxo-core-1.2.3.pom", uploads[0])

    def test_maven_rejects_missing_sources_before_signing_or_upload(self):
        self.maven_fixture()
        (self.root / "praxo-core-1.2.3-sources.jar").unlink()
        self.seal()
        with patch.object(publish_payload, "request") as request, patch.object(publish_payload.subprocess, "run") as sign:
            with self.assertRaisesRegex(ValueError, "Maven JARs"):
                publish_payload.main(["java", str(self.root)])
            request.assert_not_called()
            sign.assert_not_called()

    def test_maven_remote_failure_blocks(self):
        self.maven_fixture()
        with patch.dict(os.environ, {"MAVEN_CENTRAL_USERNAME": "fixture", "MAVEN_CENTRAL_PASSWORD": "fixture"}), patch.object(
                publish_payload.subprocess, "run", side_effect=self.fake_sign), patch.object(
                publish_payload, "request", side_effect=[DEPLOYMENT.encode(),
                    ('{"deploymentId":"' + DEPLOYMENT + '","deploymentState":"FAILED"}').encode()]):
            with self.assertRaisesRegex(publish_payload.PublicationError, "deployment failed"):
                publish_payload.main(["java", str(self.root)])

    def test_maven_invalid_identifier_and_unrelated_status_are_not_success(self):
        self.maven_fixture()
        responses = ([b"unexpected-response?token=secret"],
                     [DEPLOYMENT.encode(), b'{"deploymentId":"other","deploymentState":"PUBLISHED"}'])
        for response in responses:
            with patch.dict(os.environ, {"MAVEN_CENTRAL_USERNAME": "fixture", "MAVEN_CENTRAL_PASSWORD": "fixture"}), patch.object(
                    publish_payload.subprocess, "run", side_effect=self.fake_sign), patch.object(
                    publish_payload, "request", side_effect=response):
                with self.assertRaises(publish_payload.PublicationError) as error:
                    publish_payload.main(["java", str(self.root)])
                self.assertNotIn("secret", str(error.exception))

    def test_signing_failure_prevents_any_upload(self):
        self.maven_fixture()
        with patch.dict(os.environ, {"MAVEN_CENTRAL_USERNAME": "fixture", "MAVEN_CENTRAL_PASSWORD": "fixture",
                                     "MAVEN_GPG_PASSPHRASE": "sensitive-passphrase"}), patch.object(
                publish_payload.subprocess, "run", return_value=subprocess.CompletedProcess("gpg", 2)) as sign, patch.object(
                publish_payload, "request") as request:
            with self.assertRaises(publish_payload.PublicationError) as error:
                publish_payload.main(["java", str(self.root)])
            self.assertNotIn("sensitive-passphrase", str(error.exception))
            self.assertNotIn("sensitive-passphrase", str(sign.call_args.args))
            self.assertEqual(sign.call_args.kwargs["input"], b"sensitive-passphrase\n")
            request.assert_not_called()

    def test_consumer_uses_only_jar_outside_checkout_and_checks_failures(self):
        jar = self.root / "sdk.jar"
        with zipfile.ZipFile(jar, "w") as archive:
            for name in java_artifact_consumer.REQUIRED_FILES:
                archive.writestr(name, b"fixture")
        payload = jar.read_bytes()
        commands = []

        def run(command, **kwargs):
            commands.append(command)
            cwd = Path(kwargs["cwd"])
            self.assertNotEqual(cwd, ROOT)
            self.assertEqual((cwd / "sdk.jar").read_bytes(), payload)
            self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
            self.assertTrue(kwargs["check"])
            self.assertNotIn("target/classes", str(command))

        with patch.object(java_artifact_consumer.subprocess, "run", side_effect=run):
            java_artifact_consumer.main([str(jar)])
        self.assertEqual([command[0] for command in commands],
                         [os.environ.get("JAVAC", "javac"), os.environ.get("JAVA", "java")])
        self.assertIn("--release", commands[0])
        with patch.object(java_artifact_consumer.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "java")):
            with self.assertRaises(subprocess.CalledProcessError):
                java_artifact_consumer.main([str(jar)])

    def test_consumer_supports_explicit_toolchains_and_rejects_incomplete_payload(self):
        jar = self.root / "sdk.jar"
        with zipfile.ZipFile(jar, "w") as archive:
            for name in java_artifact_consumer.REQUIRED_FILES:
                archive.writestr(name, b"fixture")
        with patch.object(java_artifact_consumer.subprocess, "run") as run:
            java_artifact_consumer.main([str(jar), "--java", "path with spaces/runtime", "--javac", "compiler",
                                         "--expected-version", "0.15.2"])
        self.assertEqual(run.call_args_list[0].args[0][0], "compiler")
        self.assertEqual(run.call_args_list[1].args[0][0], "path with spaces/runtime")
        self.assertEqual(run.call_args_list[1].args[0][-1], "0.15.2")
        for missing in java_artifact_consumer.REQUIRED_FILES:
            with self.subTest(missing=missing):
                with zipfile.ZipFile(jar, "w") as archive:
                    for name in java_artifact_consumer.REQUIRED_FILES:
                        if name != missing:
                            archive.writestr(name, b"fixture")
                with patch.object(java_artifact_consumer.subprocess, "run") as run:
                    with self.assertRaisesRegex(ValueError, "missing required files"):
                        java_artifact_consumer.main([str(jar)])
                    run.assert_not_called()

    def test_java_consumers_use_closed_stdin_and_explicit_maven(self):
        import ast
        from scripts.consumers.java import test_java_consumer, test_java_upgrade, test_java_service_desk_consumer

        for module in (test_java_consumer, test_java_upgrade, test_java_service_desk_consumer):
            with self.subTest(module=module.__name__):
                with patch.dict(os.environ, {"PRAXO_MVN": "tool path/mvn.cmd"}), patch.object(
                        module.shutil, "which", return_value=None):
                    self.assertEqual(module.maven_command()[-1], "tool path/mvn.cmd")
                source = ast.parse(Path(module.__file__).read_text(encoding="utf-8"))
                calls = [node for node in ast.walk(source) if isinstance(node, ast.Call)
                         and isinstance(node.func, ast.Attribute) and node.func.attr == "run"
                         and isinstance(node.func.value, ast.Name) and node.func.value.id == "subprocess"]
                self.assertTrue(calls)
                for call in calls:
                    keywords = {item.arg: item.value for item in call.keywords}
                    self.assertEqual(ast.unparse(keywords["stdin"]), "subprocess.DEVNULL")
                    self.assertIn("timeout", keywords)

    def test_candidate_upgrade_reuses_baseline_compiled_starter(self):
        candidate = self.root / "candidate.jar"
        baseline = self.root / "baseline.jar"
        for target in (candidate, baseline):
            with zipfile.ZipFile(target, "w") as archive:
                for name in java_artifact_consumer.REQUIRED_FILES:
                    archive.writestr(name, target.name.encode())
        with patch.object(java_artifact_consumer.subprocess, "run") as run:
            java_artifact_consumer.main([str(candidate), "--baseline-jar", str(baseline)])
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(len(commands), 5)
        self.assertEqual(commands[2][-1], "App.java")
        self.assertIn("baseline.jar", commands[2])
        self.assertNotIn("sdk.jar", commands[2])
        self.assertEqual(commands[3][-1], "starter.App")
        self.assertEqual(commands[4][-1], "starter.App")
        self.assertEqual(commands[3][-2], "compat-classes" + os.pathsep + "baseline.jar")
        self.assertEqual(commands[4][-2], "compat-classes" + os.pathsep + "sdk.jar")
        with patch.object(java_artifact_consumer.subprocess, "run") as run:
            with self.assertRaisesRegex(ValueError, "distinct baseline"):
                java_artifact_consumer.main([str(candidate), "--baseline-jar", str(candidate)])
            run.assert_not_called()

    def test_workflows_promote_sealed_payloads_from_protected_tags(self):
        for language, artifact in (("java", "java-package"), ("elixir", "elixir-hex"), ("erlang", "erlang-hex")):
            text = (ROOT / f".github/workflows/release-{language}.yml").read_text(encoding="utf-8")
            build, publish = text.split("\n  publish:\n", 1)
            self.assertIn("scripts.release.artifact_digest seal", build)
            self.assertIn("actions/download-artifact@", publish)
            self.assertIn("name: " + artifact, publish)
            self.assertIn("github.repository == 'axisvela/praxo-core'", publish)
            self.assertIn("github.ref_type == 'tag'", publish)
            self.assertIn(f"startsWith(github.ref, 'refs/tags/{language}/v')", publish)
            self.assertIn("github.ref_protected", publish)
            self.assertIn("scripts.release.publish_payload", publish)
            for rebuild in ("mvn ", "mix ", "rebar3 "):
                self.assertNotIn(rebuild, publish)
            self.assertNotIn("continue-on-error", text)
        java = (ROOT / ".github/workflows/release-java.yml").read_text(encoding="utf-8")
        self.assertIn("ApiSignatures --check", java)
        self.assertIn("ApiSignaturesSelfTest", java)
        for name in ("AgentSafeDefaultsSelfTest", "AgentGovernanceCandidateSelfTest",
                     "AgentGovernanceSelfTest", "ErrorClassifierSelfTest", "AgentLifecycleContractSelfTest"):
            self.assertIn(name, java)
        self.assertIn("MAVEN_GPG_PASSPHRASE: ${{ secrets.MAVEN_GPG_PASSPHRASE }}", java)
        for workflow in (java, (ROOT / ".github/workflows/ci-java.yml").read_text(encoding="utf-8")):
            self.assertIn("com.axisvela.praxo.plugin.ProcessHostBackpressureSelfTest", workflow)
        self.assertLess(java.index("scripts.release.artifact_digest seal"), java.index("scripts.release.java_artifact_consumer"))
        self.assertLess(java.index("scripts.release.java_artifact_consumer"), java.index("scripts.release.artifact_digest verify"))
        self.assertIn('java -cp "dist/java/praxo-core-${version}.jar" com.axisvela.praxo.conformance.Run', java)


if __name__ == "__main__":
    unittest.main()
