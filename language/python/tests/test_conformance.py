from __future__ import annotations

import shutil
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import praxo
from praxo.conformance import run_all
from praxo.parity import check_parity


class ConformanceTest(unittest.TestCase):
    def test_spec_vectors(self) -> None:
        failures = run_all()
        if failures:
            self.fail("\n".join(str(failure) for failure in failures))

    def test_missing_vector_group_fails(self) -> None:
        source = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "spec").mkdir(parents=True)
            shutil.copyfile(
                source / "spec" / "SPEC_VERSION",
                root / "spec" / "SPEC_VERSION",
            )
            shutil.copyfile(
                source / "spec" / "contract-versions.json",
                root / "spec" / "contract-versions.json",
            )
            catalog = json.loads((root / "spec" / "contract-versions.json").read_text(encoding="utf-8"))
            vectors = root / "spec" / catalog["versions"][praxo.SPEC_VERSION]["vectors"]
            vectors.mkdir(parents=True)
            shutil.copyfile(
                source / "spec" / "vectors" / "toolcall.json",
                vectors / "toolcall.json",
            )
            failures = run_all(root)
        details = "\n".join(str(failure) for failure in failures)
        self.assertIn(
            "agent-loop/agent-loop: missing required vector group",
            details,
        )

    def test_python_parity(self) -> None:
        failures = check_parity()
        if failures:
            self.fail("\n".join(failures))

    def test_version(self) -> None:
        self.assertEqual(praxo.__version__, "0.29.0")

    def test_spec_version_matches_contract(self) -> None:
        from praxo.conformance_contract import select_vectors

        self.assertTrue(select_vectors(
            Path(__file__).resolve().parents[3], praxo.SPEC_VERSION).is_dir())

    def test_old_contract_survives_new_active_version(self) -> None:
        source = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shutil.copytree(source / "spec" / "vectors-0.2.0", root / "spec" / "vectors")
            (root / "spec" / "SPEC_VERSION").write_text("0.3.0", encoding="utf-8")
            catalog = {"schema": 1, "versions": {
                "0.2.0": {"status": "supported", "vectors": "vectors"},
                "0.3.0": {"status": "active", "vectors": "new-vectors"},
            }}
            path = root / "spec" / "contract-versions.json"
            path.write_text(json.dumps(catalog), encoding="utf-8")
            self.assertEqual(run_all(root, "0.2.0"), [])
            fixture = root / "spec" / "vectors" / "toolcall.json"
            data = json.loads(fixture.read_text(encoding="utf-8"))
            data["specVersion"] = "0.3.0"
            fixture.write_text(json.dumps(data), encoding="utf-8")
            self.assertTrue(any("specVersion" in failure.detail for failure in run_all(root, "0.2.0")))

    def test_missing_unknown_and_proposed_contracts_fail(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.assertTrue(run_all(root))
            (root / "spec").mkdir()
            (root / "spec" / "SPEC_VERSION").write_text("0.3.0", encoding="utf-8")
            for status in (None, "proposed"):
                catalog = {"schema": 1, "versions": {
                    "0.3.0": {"status": "active", "vectors": "new-vectors"}}}
                if status:
                    catalog["versions"]["0.2.0"] = {"status": status}
                (root / "spec" / "contract-versions.json").write_text(
                    json.dumps(catalog), encoding="utf-8")
                self.assertTrue(run_all(root))

    def test_selected_contract_retains_negative_vector_checks(self) -> None:
        source = Path(__file__).resolve().parents[3] / "spec"
        mutations = {
            "unknown": lambda data: data.update(group="unknown"),
            "empty": lambda data: data.update(vectors=[]),
            "duplicate": lambda data: data["vectors"].append(data["vectors"][0]),
            "version": lambda data: data.update(specVersion="9.0.0"),
        }
        for name, mutate in mutations.items():
            with self.subTest(mutation=name), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                shutil.copytree(source / "vectors", root / "spec" / "vectors")
                for filename in ("SPEC_VERSION", "contract-versions.json"):
                    shutil.copyfile(source / filename, root / "spec" / filename)
                fixture = root / "spec" / "vectors" / "toolcall.json"
                data = json.loads(fixture.read_text(encoding="utf-8"))
                mutate(data)
                fixture.write_text(json.dumps(data), encoding="utf-8")
                self.assertTrue(run_all(root))

    def test_public_api(self) -> None:
        self.assertTrue(callable(praxo.Agent))
        self.assertTrue(callable(praxo.parse_tool_call))


if __name__ == "__main__":
    unittest.main()
