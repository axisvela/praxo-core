from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.errors import PolicyError
from praxo.event import Event
from praxo.middleware import (
    PIIBlockPolicy,
    PIIRedactedSink,
    PIIRedactor,
    default_pii_rules,
    pii_middleware,
)
from praxo.middleware.base import ModelCall
from praxo.model import ContentBlock, Message, Request


class RecordingSink:
    def __init__(self):
        self.events = []

    async def emit(self, event):
        self.events.append(event)


class PIIOptionalTest(unittest.IsolatedAsyncioTestCase):
    def request(self):
        return Request(
            messages=[
                Message(
                    role="user",
                    content="mail a@b.com",
                    content_blocks=[
                        ContentBlock(
                            type="image",
                            text="mail a@b.com",
                            image_url="https://example.com/a.png?sig=secret",
                            data="base64data",
                        )
                    ],
                )
            ]
        )

    async def test_block_policy_drop_keeps_other_field(self) -> None:
        call = ModelCall(
            run_id="r",
            session_id="s",
            request=self.request(),
        )
        original = call.request.messages[0].content_blocks[0].image_url
        middleware = pii_middleware(
            PIIRedactor(default_pii_rules()),
            PIIBlockPolicy(image_url="drop", data="keep"),
        )
        await middleware.before_model(call)
        block = call.request.messages[0].content_blocks[0]
        self.assertIsNone(block.image_url)
        self.assertEqual(block.data, "base64data")
        self.assertEqual(block.text, "mail [REDACTED:email]")
        self.assertEqual(original, "https://example.com/a.png?sig=secret")

    async def test_block_policy_rejects_data(self) -> None:
        call = ModelCall(
            run_id="r",
            session_id="s",
            request=self.request(),
        )
        middleware = pii_middleware(
            PIIRedactor(default_pii_rules()),
            PIIBlockPolicy(data="reject"),
        )
        with self.assertRaises(PolicyError):
            await middleware.before_model(call)
        self.assertEqual(
            call.request.messages[0].content_blocks[0].data, "base64data"
        )

    async def test_invalid_block_policy_rejected(self) -> None:
        with self.assertRaises(PolicyError):
            pii_middleware(
                PIIRedactor(default_pii_rules()),
                PIIBlockPolicy(image_url="unknown"),
            )

    async def test_redacted_sink_does_not_mutate_original(self) -> None:
        raw = RecordingSink()
        sink = PIIRedactedSink(
            raw, PIIRedactor(default_pii_rules())
        )
        event = Event(
            type="tool",
            session_id="s",
            run_id="r",
            data={
                "email": "a@b.com",
                "nested": {"note": "ssn 123-45-6789"},
            },
        )
        await sink.emit(event)
        self.assertEqual(event.data["email"], "a@b.com")
        delivered = raw.events[0]
        self.assertEqual(delivered.data["email"], "[REDACTED:email]")
        self.assertEqual(
            delivered.data["nested"]["note"], "ssn [REDACTED:ssn]"
        )
        self.assertEqual(delivered.type, "tool")
        self.assertEqual(delivered.session_id, "s")
        self.assertEqual(delivered.run_id, "r")
        self.assertIsNot(delivered, event)

    async def test_redacted_sink_rejects_bounded_event_data(self) -> None:
        deep: object = {"email": "a@b.com"}
        for _ in range(34):
            deep = {"nested": deep}
        cases = [
            deep,
            {"items": ["x"] * 4096},
            {"value": "x" * ((1 << 20) + 1)},
        ]
        for data in cases:
            raw = RecordingSink()
            sink = PIIRedactedSink(raw, PIIRedactor(default_pii_rules()))
            event = Event(type="tool", session_id="s", run_id="r", data=data)
            with self.assertRaises(PolicyError):
                await sink.emit(event)
            self.assertEqual(raw.events, [])


if __name__ == "__main__":
    unittest.main()
