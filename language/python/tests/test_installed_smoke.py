import asyncio
from pathlib import Path
import types
import unittest


SOURCE = Path(__file__).with_name("installed_smoke.py")


class InstalledSmokeTests(unittest.TestCase):
    def load(self, content=None):
        module = types.ModuleType("installed_probe")
        exec(compile(content or SOURCE.read_text(encoding="utf-8"), str(SOURCE), "exec"), module.__dict__)
        return module

    def test_governed_configuration_and_tool_effect_checks(self):
        module = self.load()
        asyncio.run(module.check_governance())
        asyncio.run(module.check_allow_deny())

    def test_blanket_model_denial_cannot_stand_in_for_tool_denial(self):
        original = SOURCE.read_text(encoding="utf-8")
        marker = 'return Decision(action.kind != "tool.invoke", "tool denied")'
        self.assertEqual(original.count(marker), 1)
        module = self.load(original.replace(marker, 'return Decision(False, "tool denied")'))
        with self.assertRaisesRegex(AssertionError, "tool authorization was not exercised"):
            asyncio.run(module.check_allow_deny())

    def test_malformed_decisions_are_checked_on_installed_surface(self):
        asyncio.run(self.load().check_malformed_decisions())

    def test_cancellation_is_checked_on_installed_surface(self):
        asyncio.run(self.load().check_cancellation_waits_for_exit())

    def test_legacy_configuration_cannot_pass_missing_policy_checks(self):
        module = self.load()
        options = module.AgentOptions
        module.AgentOptions = lambda *args, **kwargs: options(*args, **kwargs, legacy=True)
        with self.assertRaisesRegex(AssertionError, "missing governance configuration was accepted"):
            asyncio.run(module.check_governance())


if __name__ == "__main__":
    unittest.main()
