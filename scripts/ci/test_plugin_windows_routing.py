import unittest

from scripts.ci.test_ci_changes import selected_jobs


class PluginWindowsRoutingTests(unittest.TestCase):
    def test_scoped_inputs(self):
        workflow = "ci-plugin-windows.yml"
        cases = [
            (["docs/security/index.md"], set()),
            (["language/v/README.md"], set()),
            (["language/v/praxo/plugin_process_io_windows.c.v"], {"v-plugin"}),
            (["language/ocaml/src/praxo_plugin_io_stubs.c"], {"ocaml-plugin"}),
            (["scripts/languages/ocaml/build_ocaml_package.py"], {"ocaml-plugin"}),
            (["language/v/application/release-preflight/preflight.v"], set()),
            (["spec/vectors/plugin.json"], {"v-plugin", "ocaml-plugin"}),
        ]
        for files, expected in cases:
            with self.subTest(files=files):
                self.assertEqual(selected_jobs(files, workflow), expected)


if __name__ == "__main__":
    unittest.main()
