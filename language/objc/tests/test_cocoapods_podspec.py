from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[3]
PODSPEC = ROOT / "language/objc/PraxoCore.podspec"
CMAKE = ROOT / "language/c/CMakeLists.txt"


class CocoaPodsSpecTests(unittest.TestCase):
    def test_version_source_and_bridge_payload(self):
        text = PODSPEC.read_text(encoding="utf-8")
        version = re.search(r's\.version\s*=\s*"([^"]+)"', text).group(1)
        self.assertEqual(version, (ROOT / "language/objc/VERSION").read_text(encoding="utf-8").strip())
        self.assertIn(':tag => "objc/v#{s.version}"', text)
        self.assertNotIn(":branch =>", text)
        self.assertIn('s.exclude_files    = "language/objc/src/PraxoPluginProcess.{h,m}"', text)

        block = CMAKE.read_text(encoding="utf-8").split("add_library(praxo_core STATIC", 1)[1].split(")", 1)[0]
        cmake_sources = re.findall(r"src/([a-z0-9_]+)\.c", block)
        pod_sources = re.search(r"c_sources\s*=\s*%w\[([^\]]+)\]", text, re.S).group(1).split()
        self.assertEqual(pod_sources, cmake_sources)

        workflow = (ROOT / ".github/workflows/release-cocoapods.yml").read_text(encoding="utf-8")
        self.assertIn("if: github.event_name == 'workflow_dispatch' && inputs.target == 'publish'", workflow)
        self.assertNotIn("if: github.event_name == 'push' ||", workflow)

        for required in (
            '"language/c/src/*.h"',
            '"language/c/src/*.inc"',
            '"language/c/include/*.h"',
            "s.private_header_files = \"language/objc/src/*Internal.h\", \"language/c/src/*.h\"",
            '"GCC_C_LANGUAGE_STANDARD" => "c11"',
            '"$(PODS_TARGET_SRCROOT)/language/c/include"',
            '"$(PODS_TARGET_SRCROOT)/language/c/src"',
        ):
            self.assertIn(required, text)


if __name__ == "__main__":
    unittest.main()
