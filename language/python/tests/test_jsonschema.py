from __future__ import annotations

import unittest
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.jsonschema import Schema


class JsonSchemaTest(unittest.TestCase):
    def test_integer_rejects_fractions(self) -> None:
        schema = Schema(type="integer")
        self.assertEqual(schema.validate(2), [])
        self.assertEqual(len(schema.validate(2.5)), 1)

    def test_length_counts_unicode_code_points(self) -> None:
        schema = Schema(type="string", min_length=2, max_length=2)
        self.assertEqual(schema.validate("你好"), [])
        self.assertEqual(len(schema.validate("你")), 1)

    def test_enum_without_type_enforces_membership(self) -> None:
        schema = Schema.from_dict({"enum": ["a", "b"]})
        self.assertEqual(schema.validate("a"), [])
        self.assertEqual(len(schema.validate("c")), 1)
        self.assertEqual(len(schema.validate(1)), 1)

    def test_enum_handles_null_and_composite_values(self) -> None:
        allowed = Schema.from_dict({"enum": [None, {"x": 1}, [True, 2]]})
        self.assertEqual(allowed.validate(None), [])
        self.assertEqual(allowed.validate({"x": 1}), [])
        self.assertEqual(allowed.validate([True, 2]), [])
        self.assertEqual(len(allowed.validate({"x": True})), 1)
        self.assertEqual(len(allowed.validate([1, 2])), 1)
        typed = Schema.from_dict({"type": "string", "enum": ["a", None]})
        self.assertEqual(len(typed.validate(None)), 1)

    def test_enum_distinguishes_booleans_from_numbers(self) -> None:
        schema = Schema.from_dict({"enum": [1]})
        self.assertEqual(schema.validate(1), [])
        self.assertEqual(schema.validate(1.0), [])
        self.assertEqual(len(schema.validate(True)), 1)
        number = Schema.from_dict({"type": "number", "enum": [1]})
        self.assertEqual(len(number.validate(True)), 1)

    def test_malformed_schema_shapes_are_rejected(self) -> None:
        invalid = [
            "[]",
            '{"type":42}',
            '{"required":true}',
            '{"properties":[]}',
            '{"items":false}',
            '{"minimum":"x"}',
            '{"minLength":1.5}',
            '{"properties":{"absent":{"type":42}}}',
        ]
        from praxo.jsonschema import from_json

        for raw in invalid:
            with self.subTest(raw=raw):
                with self.assertRaises(ValueError):
                    from_json(raw)

    def test_pattern_character_classes_are_ascii(self) -> None:
        word = Schema.from_dict({"type": "string", "pattern": r"^\w+$"})
        self.assertEqual(word.validate("abc_1"), [])
        self.assertEqual(len(word.validate("café")), 1)
        digit = Schema.from_dict({"type": "string", "pattern": r"^\d+$"})
        self.assertEqual(digit.validate("123"), [])
        self.assertEqual(len(digit.validate("١٢٣")), 1)
        literal = Schema.from_dict({"type": "string", "pattern": r"^é$"})
        self.assertEqual(literal.validate("é"), [])
        self.assertEqual(len(literal.validate("e")), 1)
        nonword = Schema.from_dict({"type": "string", "pattern": r"^\W+$"})
        self.assertEqual(nonword.validate("é你"), [])
        self.assertEqual(len(nonword.validate("a")), 1)
        boundary = Schema.from_dict({"type": "string", "pattern": r"^\bfoo\b$"})
        self.assertEqual(boundary.validate("foo"), [])
        self.assertEqual(len(boundary.validate("éfoo")), 1)

    def test_pattern_anchors_match_whole_text(self) -> None:
        schema = Schema.from_dict({"type": "string", "pattern": r"^a$"})
        self.assertEqual(schema.validate("a"), [])
        self.assertEqual(len(schema.validate("a\n")), 1)
        self.assertEqual(len(schema.validate("ba")), 1)
        suffix = Schema.from_dict({"type": "string", "pattern": r"a$"})
        self.assertEqual(suffix.validate("ba"), [])
        self.assertEqual(len(suffix.validate("a\n")), 1)
        prefix = Schema.from_dict({"type": "string", "pattern": r"^a"})
        self.assertEqual(prefix.validate("ab"), [])
        self.assertEqual(len(prefix.validate("ba")), 1)

    def test_pattern_accepts_unambiguous_real_world_patterns(self) -> None:
        cases = [
            (r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$", "com.example.echo.v1"),
            (r"^[0-9]+\.[0-9]+\.[0-9]+$", "1.2.3"),
            (r"^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"),
            (r"^[a-z0-9][a-z0-9.-]*$", "example.com"),
            (r"^https?://", "https://example.com"),
            (r"^(foo|bar)+$", "foobar"),
            (r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$", "a.b+tag@example.com"),
            (r"^\d{4}-\d{2}-\d{2}$", "2026-12-18"),
            (r"^(ab+c)+$", "abbcabc"),
            (r"^[a-z]+([0-9]+)?$", "abc123"),
        ]
        for pattern, value in cases:
            with self.subTest(pattern=pattern):
                schema = Schema.from_dict({"type": "string", "pattern": pattern})
                self.assertEqual(schema.validate(value), [])

    def test_pattern_rejects_pathological_backtracking_structures(self) -> None:
        for pattern in (
            r"(a+)+$",
            r"(a*)*",
            r"(a|a)+$",
            r"(a|aa)+$",
            r"(a?)+",
            r"(\w+|\d+)+$",
            r"a+a+a+a+b",
            r"(a{2,3})+",
            "(" * 40 + "a" + ")" * 40,
        ):
            with self.subTest(pattern=pattern):
                schema = Schema.from_dict({"type": "string", "pattern": pattern})
                errors = schema.validate("aaaa")
                self.assertEqual(len(errors), 1)
                self.assertIn("invalid pattern", errors[0].message)

    def test_pattern_rejects_unsupported_syntax(self) -> None:
        for pattern in (
            r"a(?=b)",
            r"(?<=a)b",
            r"(a)\1",
            r"a*+",
            r"(?i)a",
            r"\p{L}",
            r"(?P<name>a)",
        ):
            schema = Schema.from_dict(
                {"type": "string", "pattern": pattern}
            )
            errors = schema.validate("abc")
            self.assertEqual(len(errors), 1, pattern)
            self.assertIn("invalid pattern", errors[0].message)


if __name__ == "__main__":
    unittest.main()
