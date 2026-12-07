import inspect
from typing import Any

from langchain_core.messages import (
    AIMessage,
    HumanMessage,
    SystemMessage,
    ToolMessage,
)

from praxo.model import (
    ROLE_SYSTEM,
    ROLE_USER,
    Message,
    Request,
    Response,
    ToolCall,
    Usage,
)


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


def _tool_calls(message: Message) -> list[dict[str, Any]]:
    return [
        {"name": call.name, "args": call.arguments, "id": call.id}
        for call in message.tool_calls
    ]


def to_langchain_messages(request: Request) -> list[Any]:
    messages = []
    for message in request.messages:
        if message.role == ROLE_SYSTEM:
            messages.append(SystemMessage(content=message.content))
        elif message.role == ROLE_USER:
            messages.append(HumanMessage(content=message.content))
        elif message.role == "assistant":
            messages.append(AIMessage(content=message.content, tool_calls=_tool_calls(message)))
        elif message.role == "tool":
            messages.append(ToolMessage(content=message.content, tool_call_id=message.tool_id or ""))
        else:
            raise ValueError(f"unsupported message role for LangChain: {message.role}")
    return messages


def to_langchain_tools(specs: list[Any]) -> list[dict[str, Any]]:
    return [
        {
            "name": spec.name,
            "description": spec.description,
            "parameters": spec.parameters or {"type": "object", "properties": {}},
        }
        for spec in specs
    ]


def from_ai_message(message: AIMessage) -> Response:
    calls = [
        ToolCall(
            id=str(call.get("id", "")),
            name=str(call.get("name", "")),
            arguments=call.get("args") or {},
        )
        for call in message.tool_calls
    ]
    usage = message.usage_metadata or {}
    return Response(
        message=Message(role="assistant", content=_text(message.content), tool_calls=calls),
        usage=Usage(
            input_tokens=int(usage.get("input_tokens", 0) or 0),
            output_tokens=int(usage.get("output_tokens", 0) or 0),
        ),
        finish_reason=getattr(message, "response_metadata", {}).get("finish_reason"),
    )


class LangChainModel:
    def __init__(self, model: Any) -> None:
        self.model = model

    async def generate(self, request: Request) -> Response:
        runnable = self.model
        if request.tools:
            runnable = self.model.bind_tools(
                to_langchain_tools(request.tools),
                tool_choice=request.tool_choice,
            )
        result = runnable.ainvoke(to_langchain_messages(request))
        if inspect.isawaitable(result):
            result = await result
        return from_ai_message(result)
