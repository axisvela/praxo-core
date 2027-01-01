import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import urllib.error
import zipfile

from scripts.release import archive_consumer, check_registry_content, rust_publish


ROOT = Path(__file__).resolve().parents[2]


class ReleaseCorrectnessTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_registry_not_found_is_distinct_from_network_and_server_failures(self):
        with patch.object(check_registry_content.urllib.request, "urlopen") as fetch:
            for status in (404, 403, 429, 500):
                error = urllib.error.HTTPError("https://example.com", status, "fixture", {}, None)
                self.addCleanup(error.close)
                fetch.side_effect = error
                if status == 404:
                    self.assertIsNone(check_registry_content.fetch("https://example.com"))
                else:
                    with self.assertRaises(urllib.error.HTTPError):
                        check_registry_content.fetch("https://example.com")
            fetch.side_effect = urllib.error.URLError("offline")
            with self.assertRaises(urllib.error.URLError):
                check_registry_content.fetch("https://example.com")

    def test_lua_exact_owner_version_and_bytes(self):
        local = self.root / "praxo-core-1.2.3-1.rockspec"
        local.write_bytes(b"validated rockspec\r\n")
        with patch.object(check_registry_content, "fetch", return_value=b"validated rockspec\n") as fetch:
            self.assertTrue(check_registry_content.check("lua", "praxo-core", "1.2.3-1", local))
            self.assertEqual(fetch.call_args.args[0],
                             "https://luarocks.org/manifests/hanhhuiwen/praxo-core-1.2.3-1.rockspec")
            fetch.return_value = b"different rockspec\n"
            with self.assertRaisesRegex(ValueError, "differs"):
                check_registry_content.check("lua", "praxo-core", "1.2.3-1", local)
            fetch.return_value = None
            self.assertFalse(check_registry_content.check("lua", "praxo-core", "1.2.3-1", local))

    def test_cocoapods_exact_version_and_full_normalized_spec(self):
        local = self.root / "spec.json"
        local.write_text('{"name":"PraxoCore","version":"1.2.3","source":{"tag":"objc/v1.2.3"}}')
        spec = json.loads(local.read_bytes())
        with patch.object(check_registry_content, "fetch", return_value=json.dumps(spec).encode()) as fetch:
            self.assertTrue(check_registry_content.check("cocoapods", "PraxoCore", "1.2.3", local))
            self.assertTrue(fetch.call_args.args[0].endswith("/PraxoCore/specs/1.2.3"))
            for field, value in (("version", "11.2.3"), ("source", {"tag": "other"})):
                fetch.return_value = json.dumps(dict(spec, **{field: value})).encode()
                with self.assertRaisesRegex(ValueError, "differs"):
                    check_registry_content.check("cocoapods", "PraxoCore", "1.2.3", local)

    def module_zip(self, files):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as archive:
            for name, content in files.items():
                archive.writestr(name, content)
        return data.getvalue()

    def test_powershell_exact_version_payload_and_allowed_gallery_metadata(self):
        local = self.root / "module"
        (local / "bin").mkdir(parents=True)
        files = {"module.psd1": b"manifest", "bin/bridge": b"binary"}
        for name, data in files.items():
            (local / name).write_bytes(data)
        with patch.object(check_registry_content, "fetch") as fetch:
            fetch.return_value = self.module_zip(dict(files, **{"module.nuspec": b"metadata"}))
            self.assertTrue(check_registry_content.check("powershell", "module", "1.2.3", local))
            self.assertTrue(fetch.call_args.args[0].endswith("/package/module/1.2.3"))
            fetch.return_value = self.module_zip(dict(files, **{
                "module.nuspec": b"<package><metadata><version>9.9.9</version></metadata></package>"
            }))
            self.assertFalse(check_registry_content.check("powershell", "module", "1.2.3", local))
            for broken in ({"module.psd1": b"manifest"}, dict(files, **{"bin/bridge": b"changed"}),
                           dict(files, **{"extra.psm1": b"unexpected"})):
                fetch.return_value = self.module_zip(broken)
                with self.assertRaises(ValueError):
                    check_registry_content.check("powershell", "module", "1.2.3", local)

    def test_registry_output_written_only_after_content_verification(self):
        output = self.root / "output"
        with patch.dict(os.environ, {"GITHUB_OUTPUT": str(output)}), patch.object(
                check_registry_content, "check", return_value=True):
            check_registry_content.main(["lua", "praxo-core", "1.2.3-1", "fixture"])
        self.assertEqual(output.read_text(), "already_published=true\n")
        output.unlink()
        with patch.dict(os.environ, {"GITHUB_OUTPUT": str(output)}), patch.object(
                check_registry_content, "check", side_effect=ValueError("mismatch")):
            with self.assertRaises(ValueError):
                check_registry_content.main(["lua", "praxo-core", "1.2.3-1", "fixture"])
        self.assertFalse(output.exists())

    def test_rust_regenerated_bytes_gate_publication(self):
        validated = self.root / "crate"
        validated.mkdir()
        (validated / "praxo-core-1.2.3.crate").write_bytes(b"validated")
        regenerated = self.root / "target/package/praxo-core-1.2.3.crate"
        regenerated.parent.mkdir(parents=True)
        (self.root / "Cargo.toml").write_text('[package]\nname = "praxo-core"\nversion = "1.2.3"\n')
        for scenario, error, message in (
                ("matching", None, None),
                ("package differs", ValueError, "regenerated crate differs"),
                ("package fails", subprocess.CalledProcessError, "returned non-zero"),
                ("package missing", FileNotFoundError, ""),
                ("publish fails", subprocess.CalledProcessError, "returned non-zero"),
                ("publish differs", ValueError, "Cargo publication regenerated different bytes")):
            calls = []
            regenerated.unlink(missing_ok=True)

            def run(command, **kwargs):
                calls.append(command)
                self.assertTrue(kwargs["check"])
                self.assertEqual(kwargs["timeout"], 600)
                if command == ["cargo", "package", "--locked"]:
                    if scenario == "package fails":
                        raise subprocess.CalledProcessError(1, command)
                    if scenario != "package missing":
                        regenerated.write_bytes(b"changed" if scenario == "package differs" else b"validated")
                else:
                    self.assertEqual(command, ["cargo", "publish", "--locked"])
                    self.assertEqual(regenerated.read_bytes(), b"validated")
                    if scenario == "publish fails":
                        raise subprocess.CalledProcessError(1, command)
                    if scenario == "publish differs":
                        regenerated.write_bytes(b"changed")

            with self.subTest(scenario=scenario), patch.object(rust_publish.subprocess, "run", side_effect=run):
                previous = Path.cwd()
                try:
                    os.chdir(self.root)
                    if error:
                        with self.assertRaisesRegex(error, message):
                            rust_publish.main([str(validated)])
                    else:
                        rust_publish.main([str(validated)])
                finally:
                    os.chdir(previous)
                expected = [["cargo", "package", "--locked"]]
                if scenario in ("matching", "publish fails", "publish differs"):
                    expected.append(["cargo", "publish", "--locked"])
                self.assertEqual(calls, expected)

    def test_docs_workflow_discovers_all_release_tests(self):
        docs = (ROOT / ".github/workflows/docs.yml").read_text()
        self.assertIn('      - "scripts/release/**"', docs)
        self.assertIn(
            "      - name: Run release script tests\n"
            "        run: python -m unittest discover -s scripts/release -t . -p \"test_*.py\" -v\n",
            docs)
        self.assertNotIn("scripts.release.test_release_checks", docs)
        self.assertNotIn("scripts.release.test_release_manifest", docs)

    def test_perl_manifest_includes_runtime_and_packaged_test_dependencies(self):
        root = ROOT / "language/perl"
        manifest = (root / "MANIFEST").read_text(encoding="utf-8").splitlines()
        self.assertEqual(len(manifest), len(set(manifest)))
        required = list((root / "lib").rglob("*.pm")) + list((root / "tests").rglob("*.pl"))
        self.assertTrue(required)
        self.assertFalse({path.relative_to(root).as_posix() for path in required} - set(manifest))

    def archive(self, files, target="package.tar.gz"):
        path = self.root / target
        with tarfile.open(path, "w:gz") as archive:
            for name, data in files.items():
                info = tarfile.TarInfo(name)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))
        return path

    def test_distribution_consumers_run_only_extracted_payload_and_propagate_failure(self):
        for sdk, descriptor, expected in (("haskell", "praxo-core.cabal", "cabal"),
                                          ("perl", "Makefile.PL", "perl")):
            package = self.archive({"sdk/" + descriptor: b"packaged descriptor", "sdk/tests/run.pl": b"test"})
            commands = []

            def run(command, **kwargs):
                commands.append(command)
                cwd = Path(kwargs["cwd"])
                self.assertEqual((cwd / descriptor).read_bytes(), b"packaged descriptor")
                self.assertNotEqual(cwd.parent, ROOT)
                self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
                self.assertTrue(kwargs["check"])

            with patch.object(archive_consumer.subprocess, "run", side_effect=run):
                archive_consumer.consume(sdk, package)
            self.assertEqual(Path(commands[0][0]).stem, expected)
            with patch.object(archive_consumer.subprocess, "run", side_effect=subprocess.CalledProcessError(1, expected)):
                with self.assertRaises(subprocess.CalledProcessError):
                    archive_consumer.consume(sdk, package)

    def test_hex_consumers_compile_packaged_sources_with_only_external_tests(self):
        source = self.root / "checkout"
        (source / "tests").mkdir(parents=True)
        (source / "tests/probe").write_bytes(b"existing tests")
        for sdk, name, compiler in (("elixir", "lib/sdk.ex", "elixirc"), ("erlang", "src/sdk.erl", "erlc")):
            contents = self.archive({name: b"packaged SDK"}, "contents.tar.gz").read_bytes()
            package = self.archive({"contents.tar.gz": contents})

            def run(command, **kwargs):
                root = Path(kwargs["cwd"])
                self.assertEqual((root / name).read_bytes(), b"packaged SDK")
                self.assertEqual((root / "tests/probe").read_bytes(), b"existing tests")
                self.assertNotIn(str(source), str(command))

            with patch.object(archive_consumer.subprocess, "run", side_effect=run) as execute:
                archive_consumer.consume(sdk, package, source)
            self.assertEqual(Path(execute.call_args_list[0].args[0][0]).stem, compiler)

    def test_workflows_connect_content_and_package_gates(self):
        for sdk in ("lua", "powershell", "powershell-bridge", "cocoapods"):
            text = (ROOT / f".github/workflows/release-{sdk}.yml").read_text()
            publish = text.split("\n  publish:\n", 1)[1]
            self.assertIn("scripts.release.check_registry_content", publish)
            self.assertNotIn("Find-Module", publish)
            self.assertNotIn("pod trunk info", publish)
            self.assertNotIn("luarocks search", publish)
        rust = (ROOT / ".github/workflows/release-rust.yml").read_text()
        self.assertIn("python ../../scripts/release/rust_publish.py crate", rust)
        self.assertIn("run: cargo package --locked\n", rust)
        java = (ROOT / ".github/workflows/release-java.yml").read_text()
        self.assertIn('PRAXO_RELEASE_JAR="dist/java/praxo-core-${version}.jar"', java)
        self.assertIn("scripts.release.test_release_correctness.JavaConsumerRegressionTests", java)
        for sdk in ("elixir", "erlang", "haskell", "perl"):
            build = (ROOT / f".github/workflows/release-{sdk}.yml").read_text().split("\n  publish:\n")[0]
            self.assertIn("scripts.release.archive_consumer " + sdk, build)
            self.assertLess(build.index("scripts.release.archive_consumer"), build.index("actions/upload-artifact@"))
        perl = (ROOT / ".github/workflows/release-perl.yml").read_text()
        self.assertIn("scripts.release.archive_consumer perl", perl)
        self.assertIn("--source language/perl", perl)


@unittest.skipUnless(os.environ.get("PRAXO_RELEASE_JAR"), "set PRAXO_RELEASE_JAR for real Java regression")
class JavaConsumerRegressionTests(unittest.TestCase):
    def test_real_jar_requires_tool_authorization_not_blanket_model_denial(self):
        jar = str(Path(os.environ["PRAXO_RELEASE_JAR"]).resolve(strict=True))
        source = (ROOT / "scripts/release/JavaArtifactConsumer.java").read_text()
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "JavaArtifactConsumer.java"
            for deny_model in (False, True):
                path.write_text(source.replace('return Decision.allow("consumer");',
                                               'return allow ? Decision.allow("consumer") : Decision.deny("consumer");')
                                if deny_model else source)
                subprocess.run([os.environ.get("JAVAC", "javac"), "--release", "21", "-cp", jar, str(path)], cwd=temp, stdin=subprocess.DEVNULL,
                               check=True, capture_output=True, timeout=120)
                result = subprocess.run([os.environ.get("JAVA", "java"), "-cp", temp + os.pathsep + jar, "JavaArtifactConsumer"],
                                        cwd=temp, stdin=subprocess.DEVNULL, capture_output=True, timeout=120)
                self.assertEqual(result.returncode == 0, not deny_model, result.stderr.decode(errors="replace"))
                if deny_model:
                    self.assertIn(b"tool authorization was not exercised", result.stderr)

    def test_real_jar_missing_governance_class_is_rejected_before_execution(self):
        jar = Path(os.environ["PRAXO_RELEASE_JAR"]).resolve(strict=True)
        from scripts.release import java_artifact_consumer

        for omitted in ("LICENSE", "com/axisvela/praxo/agent/ToolScope.class"):
            with self.subTest(omitted=omitted), tempfile.TemporaryDirectory() as temp:
                broken = Path(temp) / "broken.jar"
                with zipfile.ZipFile(jar) as original, zipfile.ZipFile(broken, "w") as archive:
                    self.assertIn(omitted, original.namelist())
                    for entry in original.infolist():
                        if entry.filename != omitted:
                            archive.writestr(entry, original.read(entry))
                with patch.object(java_artifact_consumer.subprocess, "run") as run:
                    with self.assertRaisesRegex(ValueError, "missing required files"):
                        java_artifact_consumer.main([str(broken)])
                    run.assert_not_called()

    def test_real_jar_rejects_unexpected_version(self):
        from scripts.release import java_artifact_consumer

        with self.assertRaises(subprocess.CalledProcessError):
            java_artifact_consumer.main([os.environ["PRAXO_RELEASE_JAR"], "--expected-version", "invalid-version"])


@unittest.skipUnless(os.environ.get("PRAXO_TEST_CARGO_PACKAGE"), "set PRAXO_TEST_CARGO_PACKAGE for real Cargo regression")
class CargoPackageRegressionTests(unittest.TestCase):
    def test_repeated_offline_packages_have_identical_bytes(self):
        with tempfile.TemporaryDirectory() as temp:
            hashes = []
            for _ in range(2):
                subprocess.run(["cargo", "package", "--locked", "--no-verify", "--offline", "--target-dir", temp],
                               cwd=ROOT / "language/rust", stdin=subprocess.DEVNULL, check=True, timeout=120)
                crates = list((Path(temp) / "package").glob("*.crate"))
                self.assertEqual(len(crates), 1)
                hashes.append(hashlib.sha256(crates[0].read_bytes()).digest())
            self.assertEqual(hashes[0], hashes[1])


if __name__ == "__main__":
    unittest.main()
