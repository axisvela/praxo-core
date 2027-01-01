import unittest

from scripts.languages.ocaml import build_ocaml_package as package
from scripts.languages.ocaml.ocaml_package_contract05 import SPEC05_TEST_MODULES


class OcamlContract05PackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        _, cls.files = package.payload()

    def test_correlation_sources_and_public_interface_are_packaged(self):
        for module in package.CORRELATION_MODULES:
            with self.subTest(module=module):
                name = f"src/{module}.ml"
                self.assertEqual(self.files[name],
                                 package.portable((package.ROOT / "language/ocaml" / name).read_bytes()))
                self.assertIn(module, self.files["src/dune"].decode())
        self.assertIn("src/praxo_correlation.mli", self.files)

    def test_optional_otlp_adapter_is_not_imported_by_core_library(self):
        for suffix in (".ml", ".mli"):
            self.assertIn("src/adapters/praxo_otlp" + suffix, self.files)
        self.assertIn(b"(public_name praxo-core.otlp)", self.files["src/adapters/dune"])
        self.assertNotIn(b"praxo_otlp", self.files["src/dune"])
        private = self.files["src/dune"].decode().split("(private_modules ", 1)[1].split(")", 1)[0].split()
        self.assertNotIn("praxo_types", private)
        self.assertNotIn("praxo_observation", private)

    def test_packaged_tests_execute_current_contract_and_lifecycle(self):
        for module in SPEC05_TEST_MODULES + ["praxo_lifecycle"]:
            self.assertIn(f"tests/{module}.ml", self.files)
        for name in ("profile", "correlation", "propagation", "mapping", "cor"):
            self.assertIn(f"tests/spec/contract-0.5.0/{name}.json", self.files)
        tests = self.files["tests/dune"]
        self.assertIn(b"(name praxo_spec05_correlation)", tests)
        self.assertIn(b"(setenv PRAXO_SPEC_ROOT spec", tests)
        self.assertIn(b"(libraries praxo-core praxo-core.otlp unix)", tests)
        self.assertEqual(tests.count(b"-I src/.praxo_core.objs/byte"), 2)


if __name__ == "__main__":
    unittest.main()
