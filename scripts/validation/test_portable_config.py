import json
import unittest
from pathlib import Path

from scripts.validation.portable_config import (
    ConfigParseError,
    load_document,
    validate,
    validate_file,
)


ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/portable-config"
EXAMPLE = PROPOSAL / "example.catalog-read.json"


def _example() -> dict:
    return json.loads(EXAMPLE.read_text(encoding="utf-8"))


class PortableConfigValidationTests(unittest.TestCase):
    def test_example_is_valid(self):
        self.assertEqual(validate(_example()), [])

    def test_negative_fixtures_are_rejected_by_schema(self):
        for path in sorted((PROPOSAL / "invalid").glob("*.json")):
            with self.subTest(fixture=path.name):
                diagnostics = validate_file(path)
                self.assertTrue(diagnostics, path.name)
                self.assertIn("schema", {item.stage for item in diagnostics})

    def test_duplicate_json_keys_are_rejected(self):
        with self.assertRaises(ConfigParseError) as raised:
            load_document_bytes(
                b'{"apiVersion":"praxo.config/v1","apiVersion":"praxo.config/v1"}'
            )
        self.assertEqual(raised.exception.code, "CONFIG_JSON_DUPLICATE_KEY")

    def test_named_scope_requires_declared_tool(self):
        document = _example()
        document["agent"]["governance"]["toolScope"]["names"] = ["missing.tool"]
        codes = {item.code for item in validate(document)}
        self.assertIn("CONFIG_SCOPE_UNKNOWN_TOOL", codes)

    def test_duplicate_tool_declarations_are_rejected(self):
        document = _example()
        document["agent"]["tools"].append(
            {"name": "catalog.lookup", "binding": "tool.other.v1"}
        )
        codes = {item.code for item in validate(document)}
        self.assertIn("CONFIG_DUPLICATE_TOOL", codes)

    def test_no_policy_mode_requires_host_opt_in(self):
        document = _example()
        document["agent"]["governance"]["policy"] = {"mode": "none"}
        self.assertIn(
            "CONFIG_POLICY_NOT_PERMITTED",
            {item.code for item in validate(document)},
        )
        self.assertEqual(
            validate(document, host_allow_no_policy=True),
            [],
        )

    def test_none_scope_with_declared_tools_is_schema_valid(self):
        document = _example()
        document["agent"]["governance"]["toolScope"] = {"mode": "none"}
        self.assertEqual(validate(document), [])

    def test_missing_scope_is_rejected(self):
        document = _example()
        del document["agent"]["governance"]["toolScope"]
        self.assertTrue(validate(document))

    def test_diagnostics_do_not_echo_values(self):
        document = _example()
        document["agent"]["model"]["credentials"] = {"apiKey": "sk-should-not-appear"}
        rendered = json.dumps([item.as_dict() for item in validate(document)])
        self.assertNotIn("sk-should-not-appear", rendered)


def load_document_bytes(data: bytes) -> dict:
    import tempfile

    with tempfile.NamedTemporaryFile("wb", suffix=".json", delete=False) as handle:
        handle.write(data)
        path = handle.name
    try:
        return load_document(path)
    finally:
        Path(path).unlink(missing_ok=True)


if __name__ == "__main__":
    unittest.main()
