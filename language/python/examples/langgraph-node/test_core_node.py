import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from core_node import FixtureModel, build_graph, review_node, run_core


class LangGraphNodeTests(unittest.TestCase):
    def test_graph_runs_core_then_host_review(self):
        result = build_graph().invoke({"prompt": "resolve ticket-100"})
        self.assertEqual(result["review"], "approved")
        self.assertEqual(result["effects"], 0)
        self.assertTrue(result["proposal"])
        self.assertEqual(result["trace"], ["draft_resolution"])

    def test_core_policy_denies_forbidden_tool(self):
        effects: list[str] = []
        with self.assertRaises(Exception):
            run_core("execute remediation", model=FixtureModel("hostile"), effect_log=effects)
        self.assertEqual(effects, [])

    def test_host_review_requires_a_core_draft(self):
        with self.assertRaises(Exception):
            review_node({})


if __name__ == "__main__":
    unittest.main()
