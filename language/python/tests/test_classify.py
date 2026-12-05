from __future__ import annotations

import asyncio
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import classify_error
from praxo.errors import (
    ApprovalDeniedError,
    MaxStepsError,
    NotActiveError,
    PolicyDeniedError,
    PolicyError,
    ToolNotFoundError,
)


class ClassifyTest(unittest.TestCase):
    def test_known_sentinels(self):
        cases = [
            (MaxStepsError("steps"), "AGENT_MAX_STEPS"),
            (ApprovalDeniedError("denied"), "AGENT_APPROVAL_DENIED"),
            (PolicyDeniedError("denied"), "AGENT_POLICY_DENIED"),
            (PolicyError("policy"), "POLICY_ERROR"),
            (ToolNotFoundError("missing"), "TOOL_NOT_FOUND"),
            (NotActiveError("inactive"), "PLUGIN_NOT_ACTIVE"),
        ]
        for error, code in cases:
            with self.subTest(code=code):
                self.assertEqual(classify_error(error, "run.execute").code, code)

    def test_cancellation_is_conditional(self):
        accepted = classify_error(asyncio.CancelledError(), "tool.invoke")
        self.assertEqual((accepted.code, accepted.operation), ("AGENT_CANCELLED", "tool.invoke"))
        unowned = classify_error(asyncio.CancelledError(), "policy.authorize")
        self.assertEqual(unowned.code, "AGENT_POLICY_FAILED")
        self.assertEqual(unowned.operation, "policy.authorize")

    def test_boundary_fallback(self):
        cases = {
            "policy.authorize": "AGENT_POLICY_FAILED",
            "tool.resolve": "TOOL_NOT_FOUND",
            "tool.validate": "TOOL_ARGUMENTS_INVALID",
            "tool.invoke": "TOOL_INVOCATION_FAILED",
            "model.generate": "AGENT_MODEL_FAILED",
            "model.stream": "AGENT_MODEL_FAILED",
            "middleware.invoke": "MIDDLEWARE_FAILED",
            "hook.invoke": "HOOK_FAILED",
            "sink.emit": "SINK_DELIVERY_FAILED",
            "stream.deliver": "STREAM_DELIVERY_FAILED",
            "run.cleanup": "EXECUTION_CLEANUP_FAILED",
            "unknown": "EXECUTION_INTERNAL",
        }
        for operation, code in cases.items():
            with self.subTest(operation=operation):
                self.assertEqual(classify_error(ValueError("boom"), operation).code, code)


if __name__ == "__main__":
    unittest.main()
