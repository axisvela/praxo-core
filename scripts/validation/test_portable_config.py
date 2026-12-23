import json
import tempfile
import unittest
from pathlib import Path

from jsonschema import Draft202012Validator

from scripts.validation.portable_config import (
    ConfigParseError,
    load_document,
    validate,
    validate_file,
)


ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/portable-config"
EXAMPLE = PROPOSAL / "example.catalog-read.json"
MANIFEST = PROPOSAL / "fixtures/manifest.json"


def _manifest() -> dict:
    return json.loads(MANIFEST.read_text(encoding="utf-8"))


def _codes(diagnostics) -> set[tuple[str, str]]:
    return {(item.stage, item.code) for item in diagnostics}


class PortableConfigValidationTests(unittest.TestCase):
    def test_example_is_valid(self):
        document = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        self.assertEqual(validate(document), [])

    def test_manifest_matches_its_schema(self):
        schema = json.loads(
            (PROPOSAL / "fixtures/manifest.schema.json").read_text(encoding="utf-8")
        )
        Draft202012Validator.check_schema(schema)
        validator = Draft202012Validator(schema)
        errors = sorted(validator.iter_errors(_manifest()), key=lambda item: list(item.path))
        self.assertEqual(errors, [])

    def test_manifest_cases_match_reference_validator(self):
        cases = _manifest()["cases"]
        self.assertTrue(cases)
        for case in cases:
            with self.subTest(file=case["file"], valid=case["valid"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    host_allow_no_policy=case.get("hostAllowNoPolicy", False),
                )
                self.assertEqual(not diagnostics, case["valid"], diagnostics)
                for expected in case.get("expect", []):
                    self.assertIn(
                        (expected["stage"], expected["code"]), _codes(diagnostics)
                    )

    def test_manifest_covers_every_fixture_file(self):
        referenced = {case["file"] for case in _manifest()["cases"]}
        mcp_manifest = json.loads(
            (PROPOSAL / "fixtures/mcp-manifest.json").read_text(encoding="utf-8")
        )
        mcp_referenced = {case["file"] for case in mcp_manifest["cases"]}
        files = {p.relative_to(PROPOSAL).as_posix()
                 for folder in ("parse", "valid", "invalid", "semantics")
                 for p in (PROPOSAL / folder).glob("*.json")}
        files.add(EXAMPLE.relative_to(PROPOSAL).as_posix())
        self.assertEqual(files, referenced | mcp_referenced)
        self.assertFalse(referenced & mcp_referenced)

    def test_mcp_manifest_cases_match_reference_validator(self):
        manifest = json.loads(
            (PROPOSAL / "fixtures/mcp-manifest.json").read_text(encoding="utf-8")
        )
        referenced = {case["file"] for case in manifest["cases"]}
        for case in manifest["cases"]:
            with self.subTest(file=case["file"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    host_allow_no_policy=case.get("hostAllowNoPolicy", False),
                )
                self.assertEqual(not diagnostics, case["valid"], diagnostics)
                for expected in case.get("expect", []):
                    self.assertIn(
                        (expected["stage"], expected["code"]), _codes(diagnostics)
                    )
        self.assertIn(
            "valid/with-mcp-servers.json", referenced
        )
        for name in (
            "semantics/duplicate-mcp-server.json",
            "semantics/mcp-binding-looks-like-url.json",
            "invalid/mcp-transport-stdio.json",
            "invalid/mcp-unknown-capability.json",
            "invalid/mcp-inline-command.json",
        ):
            self.assertIn(name, referenced)

    def test_strict_numeric_profile(self):
        manifest = json.loads(
            (PROPOSAL / "strict-numeric/manifest.json").read_text(encoding="utf-8")
        )
        self.assertTrue(manifest["cases"])
        for case in manifest["cases"]:
            with self.subTest(file=case["file"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    host_allow_no_policy=case.get("allowNoPolicy", False),
                )
                codes = _codes(diagnostics)
                for expected in case["expect"]:
                    self.assertIn((expected["stage"], expected["code"]), codes)

    def test_duplicate_json_keys_are_rejected(self):
        with self.assertRaises(ConfigParseError) as raised:
            _load_strict(
                b'{"apiVersion":"praxo.config/v1","apiVersion":"praxo.config/v1"}'
            )
        self.assertEqual(raised.exception.code, "CONFIG_JSON_DUPLICATE_KEY")

    def test_oversized_file_is_rejected_before_allocation(self):
        with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as handle:
            handle.write(b" " * ((1 << 20) + 1))
            path = Path(handle.name)
        try:
            with self.assertRaises(ConfigParseError) as raised:
                load_document(path)
        finally:
            path.unlink(missing_ok=True)
        self.assertEqual(raised.exception.code, "CONFIG_JSON_TOO_LARGE")

    def test_missing_scope_is_rejected(self):
        document = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        del document["agent"]["governance"]["toolScope"]
        self.assertTrue(validate(document))

    def test_nested_nonfinite_numbers_are_rejected(self):
        for number in ("1e999", "-1e999", "NaN", "Infinity", "-Infinity"):
            with self.subTest(number=number):
                with self.assertRaises(ConfigParseError) as raised:
                    _load_strict(('{"extensions":[{"config":{"nested":[{"value":' + number + '}]}}]}').encode())
                self.assertEqual(raised.exception.code, "CONFIG_JSON_INVALID")
        self.assertEqual(_load_strict(b'{"value":1e100}')["value"], 1e100)

    def test_diagnostics_do_not_echo_values(self):
        document = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        document["agent"]["model"]["credentials"] = {"apiKey": "sk-should-not-appear"}
        rendered = json.dumps([item.as_dict() for item in validate(document)])
        self.assertNotIn("sk-should-not-appear", rendered)


def _load_strict(data: bytes) -> dict:
    with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as handle:
        handle.write(data)
        path = Path(handle.name)
    try:
        return load_document(path)
    finally:
        path.unlink(missing_ok=True)


if __name__ == "__main__":
    unittest.main()
