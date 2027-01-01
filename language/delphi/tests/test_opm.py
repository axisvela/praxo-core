from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from build_opm import DESCRIPTOR, package_version, validate_package


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="praxo-opm-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "PRAXO-CORE"
        self.root.mkdir()
        self.src = self.root / "src"
        self.src.mkdir()
        for source in (ROOT / "src").rglob("praxo*.pas"):
            destination = self.src / source.relative_to(ROOT / "src")
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, destination)
        for source in (ROOT / "VERSION", ROOT / DESCRIPTOR):
            shutil.copy2(source, self.root / source.name)
        self.tree = ET.parse(self.root / DESCRIPTOR)
        self.files = self.tree.getroot().find("Package/Files")

    def save(self):
        self.tree.write(self.root / DESCRIPTOR, encoding="utf-8")

    def test_current_inventory(self):
        names = validate_package(self.root)
        self.assertEqual(set(names), {
            f"src/{source.relative_to(self.src).as_posix()}" for source in self.src.rglob("praxo*.pas")
        })
        self.assertIn("src/praxo_process_io.pas", names)

    def test_package_name_matches_descriptor(self):
        self.tree.getroot().find("Package/Name").set("Value", "wrong")
        self.save()
        with self.assertRaisesRegex(ValueError, "package name/filename"):
            validate_package(self.root)

    def test_package_name_cannot_shadow_unit(self):
        unit = self.files[1].find("UnitName")
        unit.set("Value", "praxo_runtime")
        self.save()
        with self.assertRaisesRegex(ValueError, "collides"):
            validate_package(self.root)

    def test_source_search_path_required(self):
        paths = self.tree.getroot().find("Package/CompilerOptions/SearchPaths")
        for value in ("", "lib", "$(PkgOutDir)"):
            with self.subTest(value=value):
                paths.find("OtherUnitFiles").set("Value", value)
                self.save()
                with self.assertRaisesRegex(ValueError, "source search path"):
                    validate_package(self.root)

    def test_missing_search_paths(self):
        options = self.tree.getroot().find("Package/CompilerOptions")
        options.remove(options.find("SearchPaths"))
        self.save()
        with self.assertRaisesRegex(ValueError, "source search path"):
            validate_package(self.root)

    @unittest.skipUnless(shutil.which(os.environ.get("FPC", "fpc")), "FPC required")
    def test_missing_lazbuild_fails_explicitly(self):
        result = subprocess.run(
            [sys.executable, str(ROOT / "tests" / "packaged_consumer.py"),
             "--mode", "lazarus", "--lazbuild", str(self.root / "missing-lazbuild")],
            capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Lazarus lazbuild not found", result.stderr)

    def test_release_api_keeps_previous_declarations(self):
        previous = (ROOT / "api" / "0.15.0.txt").read_text(encoding="utf-8").splitlines()
        current = (ROOT / "api" / "0.21.0.txt").read_text(encoding="utf-8").splitlines()
        self.assertEqual(current[0], "# PRAXO-CORE Delphi/Free Pascal Core API 0.21.0")
        self.assertTrue(set(previous[1:]).issubset(set(current[1:])))

    def test_removed_declaration(self):
        self.files.remove(self.files[-1])
        self.files.set("Count", str(len(self.files)))
        self.save()
        with self.assertRaisesRegex(ValueError, "unit inventory"):
            validate_package(self.root)

    def test_removed_source(self):
        (self.src / "praxo_candidate.pas").unlink()
        with self.assertRaisesRegex(ValueError, "unit inventory"):
            validate_package(self.root)

    def test_extra_source(self):
        (self.src / "praxo_extra.pas").write_text("unit praxo_extra;", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "unit inventory"):
            validate_package(self.root)

    def test_file_count(self):
        self.files.set("Count", "13")
        self.save()
        with self.assertRaisesRegex(ValueError, "file count"):
            validate_package(self.root)

    def test_numbering(self):
        self.files[-1].tag = f"Item{len(self.files) + 1}"
        self.save()
        with self.assertRaisesRegex(ValueError, "numbering"):
            validate_package(self.root)

    def test_duplicate_unit(self):
        self.files[-1].find("Filename").set("Value", "src/praxo.pas")
        self.save()
        with self.assertRaisesRegex(ValueError, "unit inventory"):
            validate_package(self.root)

    def test_unit_name(self):
        self.files[-1].find("UnitName").set("Value", "wrong")
        self.save()
        with self.assertRaisesRegex(ValueError, "unit name"):
            validate_package(self.root)

    def test_dependency_order(self):
        first, second = self.files[0], self.files[1]
        first.tag, second.tag = second.tag, first.tag
        self.files[0], self.files[1] = second, first
        self.save()
        with self.assertRaisesRegex(ValueError, "dependency order"):
            validate_package(self.root)

    def test_version_file(self):
        (self.root / "VERSION").write_text("0.11.0\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "source/VERSION"):
            validate_package(self.root)

    def test_source_version(self):
        source = self.src / "praxo.pas"
        source.write_text(re.sub(
            r"PraxoSdkVersion\s*=\s*'[^']+'", "PraxoSdkVersion = '0.12.0'",
            source.read_text(encoding="utf-8"), count=1), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "source/VERSION"):
            validate_package(self.root)

    def test_descriptor_version(self):
        self.tree.getroot().find("Package/Version").set("Minor", "11")
        self.save()
        with self.assertRaisesRegex(ValueError, "source/lpk"):
            validate_package(self.root)

    def test_json_version(self):
        with self.assertRaisesRegex(ValueError, "JSON version"):
            validate_package(self.root, {"PackageFiles0": [
                {"Name": DESCRIPTOR, "VersionAsString": "0.12.0.0"}]})

    def test_descriptor_patch_version(self):
        self.tree.getroot().find("Package/Version").set("Release", "1")
        self.save()
        with self.assertRaisesRegex(ValueError, "source/lpk"):
            validate_package(self.root)

    def test_json_file_count(self):
        with self.assertRaisesRegex(ValueError, "JSON package file inventory"):
            validate_package(self.root, {"PackageFiles0": []})

    @unittest.skipUnless(shutil.which(os.environ.get("FPC", "fpc")), "FPC required")
    def test_existing_artifact_full_validation(self):
        artifact = Path(self.temp.name) / "PRAXO-CORE.zip"
        with zipfile.ZipFile(artifact, "w") as archive:
            for source in self.root.rglob("*"):
                if source.is_file():
                    archive.write(source, f"PRAXO-CORE/{source.relative_to(self.root).as_posix()}")
        content = artifact.read_bytes()
        metadata = {
            "PackageData0": {"RepositoryFileName": artifact.name,
                             "RepositoryFileSize": len(content),
                             "RepositoryFileHash": hashlib.md5(content).hexdigest()},
            "PackageFiles0": [{"Name": DESCRIPTOR, "VersionAsString": f"{package_version(self.root)}.0"}],
        }
        for failure in (None, "JSON version", "ZIP name/size/hash"):
            with self.subTest(failure=failure):
                if failure == "JSON version":
                    metadata["PackageFiles0"][0]["VersionAsString"] = "0.12.0.0"
                elif failure == "ZIP name/size/hash":
                    metadata["PackageFiles0"][0]["VersionAsString"] = f"{package_version(self.root)}.0"
                    metadata["PackageData0"]["RepositoryFileSize"] += 1
                artifact.with_suffix(".json").write_text(json.dumps(metadata), encoding="utf-8")
                result = subprocess.run(
                    [sys.executable, str(ROOT / "tests" / "packaged_consumer.py"),
                     "--artifact", str(artifact)], capture_output=True, text=True,
                    stdin=subprocess.DEVNULL, timeout=120,
                )
                self.assertIn("raw: allow passed\ndeny passed", result.stdout)
                self.assertIn("declared: allow passed\ndeny passed", result.stdout)
                self.assertIn("package: allow passed\ndeny passed", result.stdout)
                self.assertNotIn("version=", result.stdout)
                if failure is None:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("JSON integrity passed", result.stdout)
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(failure, result.stderr)

    @unittest.skipUnless(shutil.which(os.environ.get("FPC", "fpc")), "FPC required")
    def test_artifact_declared_consumer_rejects_removed_unit(self):
        candidate = next(
            item for item in self.files
            if item.find("UnitName").get("Value") == "praxo_candidate"
        )
        self.files.remove(candidate)
        for index, item in enumerate(self.files, 1):
            item.tag = f"Item{index}"
        self.files.set("Count", str(len(self.files)))
        self.save()
        artifact = Path(self.temp.name) / "broken.zip"
        with zipfile.ZipFile(artifact, "w") as archive:
            for source in self.root.rglob("*"):
                if source.is_file():
                    archive.write(source, f"PRAXO-CORE/{source.relative_to(self.root).as_posix()}")
        result = subprocess.run(
            [sys.executable, str(ROOT / "tests" / "packaged_consumer.py"),
             "--artifact", str(artifact), "--mode", "declared"],
            capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Can't find unit praxo_candidate", result.stdout)
        self.assertNotIn("version=", result.stdout)


if __name__ == "__main__":
    unittest.main()
