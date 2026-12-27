from __future__ import annotations

from pathlib import Path
import tempfile
import unittest

from scripts.checks.check_skill_trust_surface import check, ROOT


class SkillTrustSurfaceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        go_files = {
            "language/go/pkg/agent/skill_trust.go":
                "SkillApproval SkillTrust SkillDigest praxo.skill-data/v1",
            "language/go/pkg/agent/agent.go":
                "approvedSkill untrustedSkillMessage LegacyPromoteUnapproved",
            "language/go/pkg/agent/options.go": "SkillTrust",
            "language/go/pkg/agent/snapshot.go": "cloneSkillTrust",
            "language/go/pkg/toolcall/toolcall.go": "<skill.install>",
        }
        for relative, content in go_files.items():
            self.write(relative, content)
        for relative in (
            "language/python/praxo/toolcall.py",
            "language/typescript/src/toolcall.ts",
            "language/java/src/main/java/com/axisvela/praxo/toolcall/ToolCalls.java",
            "language/rust/src/toolcall.rs",
            "language/c/src/toolcall.c",
        ):
            self.write(relative, "skill\\.install")
        self.write("language/python/praxo/agent.py", "class Agent: pass\n")

    def write(self, relative: str, content: str) -> None:
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def test_repository_surface_passes(self):
        check(ROOT)

    def test_rejects_provider_skill_marker_outside_go(self):
        self.write("language/python/praxo/agent.py", "class SkillTrust: pass\n")
        with self.assertRaisesRegex(ValueError, "provider Skill marker outside Go"):
            check(self.root)

    def test_rejects_skill_install_outside_allowed_parsers(self):
        self.write("language/python/praxo/agent.py", "value = '<skill.install>'\n")
        with self.assertRaisesRegex(ValueError, "skill.install syntax outside allowed"):
            check(self.root)

    def test_requires_go_trust_markers(self):
        self.write("language/go/pkg/agent/skill_trust.go", "SkillTrust")
        with self.assertRaisesRegex(ValueError, "missing SkillDigest"):
            check(self.root)


if __name__ == "__main__":
    unittest.main()
