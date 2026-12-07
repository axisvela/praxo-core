import inspect
import json
from dataclasses import dataclass
from typing import Any, Callable

from praxo.model import (
    ROLE_ASSISTANT,
    Message,
    Request,
    Response,
    ToolCall,
    ToolSpec,
    Usage,
)
from praxo.tool import Registry


def to_chat_payload(request: Request) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "messages": [
            {
                "role": message.role,
                "content": message.content,
                "tool_calls": [
                    {"id": call.id, "name": call.name, "arguments": call.arguments}
                    for call in message.tool_calls
                ],
                "tool_call_id": message.tool_id,
            }
            for message in request.messages
        ],
        "tools": [
            {
                "name": spec.name,
                "description": spec.description,
                "parameters": spec.parameters or {},
            }
            for spec in request.tools
        ],
    }
    if request.tool_choice is not None:
        payload["tool_choice"] = request.tool_choice
    if request.response_format is not None:
        payload["response_format"] = request.response_format.to_wire()
    return payload


def _field(value: Any, name: str, default: Any = None) -> Any:
    if isinstance(value, dict):
        return value.get(name, default)
    return getattr(value, name, default)


def _text(content: Any) -> str:
    if content is None:
        return ""
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for block in content:
            if isinstance(block, str):
                parts.append(block)
            elif isinstance(block, dict):
                parts.append(str(block.get("text", "")))
            else:
                parts.append(str(getattr(block, "text", "")))
        return "".join(parts)
    return str(content)


def _arguments(raw: Any) -> dict[str, Any]:
    if raw is None:
        return {}
    if isinstance(raw, dict):
        return raw
    if isinstance(raw, str):
        try:
            parsed = json.loads(raw)
        except json.JSONDecodeError:
            return {}
        return parsed if isinstance(parsed, dict) else {}
    return {}


def from_chat_response(data: Any) -> Response:
    message = _field(data, "message", data)
    calls = []
    for index, raw in enumerate(_field(message, "tool_calls", []) or []):
        calls.append(
            ToolCall(
                id=str(_field(raw, "id", f"call-{index}") or f"call-{index}"),
                name=str(_field(raw, "name", "") or ""),
                arguments=_arguments(_field(raw, "arguments", _field(raw, "args"))),
            )
        )
    usage = _field(data, "usage", None)
    return Response(
        message=Message(
            role=ROLE_ASSISTANT,
            content=_text(_field(message, "content", "")),
            tool_calls=calls,
        ),
        usage=Usage(
            input_tokens=int(_field(usage, "input_tokens", 0) or 0),
            output_tokens=int(_field(usage, "output_tokens", 0) or 0),
        ),
        finish_reason=_field(data, "finish_reason", None),
    )


@dataclass
class LangChainChatAdapter:
    chat: Callable[[dict[str, Any]], Any]

    async def generate(self, request: Request) -> Response:
        result = self.chat(to_chat_payload(request))
        if inspect.isawaitable(result):
            result = await result
        return from_chat_response(result)


def tools_for_chat(registry: Registry | None) -> list[dict[str, Any]]:
    if registry is None:
        return []
    return [
        {
            "name": spec.name,
            "description": spec.description,
            "parameters": spec.parameters or {},
        }
        for spec in registry.specs()
    ]


def tool_specs(registry: Registry | None) -> list[ToolSpec]:
    return [] if registry is None else registry.specs()
