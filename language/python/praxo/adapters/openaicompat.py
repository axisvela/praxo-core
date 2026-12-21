from __future__ import annotations

import asyncio
import json
import math
import threading
from dataclasses import dataclass, field
from typing import Any, Callable
from urllib.error import HTTPError, URLError
from urllib.request import Request as HTTPRequest

from ..errors import PraxoError
from ..model import (
    ROLE_ASSISTANT,
    Message,
    Request,
    Response,
    ToolCall,
    Usage,
)
from ._http import (
    ERROR_LIMIT as _ERROR_LIMIT,
    STREAM_LINE_LIMIT as _MAX_STREAM_LINE,
    origin_bound_opener,
    iter_bounded_lines,
    read_bounded,
)


PROVIDER_BASE_URLS = {
    "openai": "https://api.openai.com/v1",
    "deepseek": "https://api.deepseek.com/v1",
    "kimi": "https://api.moonshot.cn/v1",
    "moonshot": "https://api.moonshot.cn/v1",
    "openrouter": "https://openrouter.ai/api/v1",
    "groq": "https://api.groq.com/openai/v1",
    "together": "https://api.together.xyz/v1",
}

_MAX_STREAM_TEXT = 32 << 20
_MAX_TOOL_CALLS = 1024
_MAX_TOOL_BYTES = 8 << 20


class _Cancelled(Exception):
    pass


class _CallState:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self.cancelled = threading.Event()
        self._response: Any = None

    def attach(self, response: Any) -> None:
        with self._lock:
            if self.cancelled.is_set():
                close_now = response
            else:
                self._response = response
                close_now = None
        if close_now is not None:
            self._close(close_now)
            raise _Cancelled()

    def detach(self, response: Any) -> None:
        with self._lock:
            if self._response is response:
                self._response = None
        self._close(response)

    def cancel(self) -> None:
        self.cancelled.set()
        with self._lock:
            response = self._response
        if response is not None:
            self._close(response)

    @staticmethod
    def _close(response: Any) -> None:
        try:
            response.close()
        except Exception:
            pass


@dataclass
class OpenAIConfig:
    base_url: str
    api_key: str = ""
    model: str = ""
    timeout: float = 60.0
    headers: dict[str, str] = field(default_factory=dict)
    include_usage: bool = True

    @classmethod
    def for_provider(
        cls,
        provider: str,
        model: str,
        api_key: str = "",
        **kwargs: Any,
    ) -> OpenAIConfig:
        key = provider.strip().lower()
        base_url = PROVIDER_BASE_URLS.get(key)
        if base_url is None:
            raise ValueError(f"unknown OpenAI-compatible provider: {provider}")
        return cls(
            base_url=base_url,
            api_key=api_key,
            model=model,
            **kwargs,
        )


class OpenAICompatibleModel:
    def __init__(self, config: OpenAIConfig) -> None:
        self.config = config
        self._opener = origin_bound_opener(config.base_url)

    async def generate(self, request: Request) -> Response:
        payload = self._payload(request, stream=False)
        data = await self._run_blocking(
            lambda state: self._post(payload, state)
        )
        return self._parse_response(data)

    async def generate_stream(
        self, request: Request, on_delta: Callable[[str], Any]
    ) -> Response:
        payload = self._payload(request, stream=True)
        return await self._run_blocking(
            lambda state: self._post_stream(payload, on_delta, state)
        )

    async def _run_blocking(self, work: Callable[[_CallState], Any]) -> Any:
        loop = asyncio.get_running_loop()
        state = _CallState()
        future: asyncio.Future[Any] = loop.create_future()

        def set_result(value: Any) -> None:
            if not future.done():
                future.set_result(value)

        def set_exception(error: BaseException) -> None:
            if not future.done():
                future.set_exception(error)

        def worker() -> None:
            try:
                result = work(state)
            except BaseException as exc:
                if state.cancelled.is_set():
                    return
                try:
                    loop.call_soon_threadsafe(set_exception, exc)
                except RuntimeError:
                    return
            else:
                if state.cancelled.is_set():
                    return
                try:
                    loop.call_soon_threadsafe(set_result, result)
                except RuntimeError:
                    return

        thread = threading.Thread(
            target=worker,
            name="praxo-openaicompat-http",
            daemon=True,
        )
        thread.start()
        try:
            return await future
        except asyncio.CancelledError:
            state.cancel()
            raise

    def _payload(self, request: Request, stream: bool) -> dict[str, Any]:
        messages = [_openai_message(message) for message in request.messages]
        payload: dict[str, Any] = {
            "model": request.model or self.config.model,
            "messages": messages,
            "stream": stream,
        }
        if stream and self.config.include_usage:
            payload["stream_options"] = {"include_usage": True}
        if request.tools:
            tools = []
            for spec in request.tools:
                function: dict[str, Any] = {
                    "name": spec.name,
                    "description": spec.description,
                }
                if spec.parameters is not None:
                    function["parameters"] = spec.parameters
                tools.append({"type": "function", "function": function})
            payload["tools"] = tools
        if request.tool_choice is not None:
            payload["tool_choice"] = request.tool_choice
        if request.response_format is not None:
            payload["response_format"] = {
                "type": "json_schema",
                "json_schema": {
                    "name": request.response_format.name or "output",
                    "schema": request.response_format.schema or {},
                },
            }
        if request.temperature:
            payload["temperature"] = request.temperature
        return payload

    def _post(self, payload: dict[str, Any], state: _CallState) -> dict[str, Any]:
        data = json.dumps(payload).encode("utf-8")
        request = HTTPRequest(
            self._endpoint(),
            data=data,
            headers=self._headers(),
            method="POST",
        )
        response: Any = None
        try:
            response = self._opener.open(request, timeout=self.config.timeout)
            state.attach(response)
            if state.cancelled.is_set():
                raise _Cancelled()
            body = read_bounded(response, "openaicompat").decode("utf-8")
            if state.cancelled.is_set():
                raise _Cancelled()
            return json.loads(body)
        except _Cancelled:
            raise
        except HTTPError as exc:
            body = read_bounded(exc, "openaicompat", _ERROR_LIMIT).decode(
                "utf-8", errors="replace"
            )
            raise PraxoError(
                f"openaicompat: HTTP {exc.code}: {body[:512]}"
            ) from exc
        except URLError as exc:
            if isinstance(exc.reason, TimeoutError):
                raise PraxoError("openaicompat: request timed out") from exc
            raise PraxoError(f"openaicompat: {exc.reason}") from exc
        except TimeoutError as exc:
            raise PraxoError("openaicompat: request timed out") from exc
        finally:
            if response is not None:
                state.detach(response)

    def _post_stream(
        self,
        payload: dict[str, Any],
        on_delta: Callable[[str], Any],
        state: _CallState,
    ) -> Response:
        data = json.dumps(payload).encode("utf-8")
        request = HTTPRequest(
            self._endpoint(),
            data=data,
            headers=self._headers(),
            method="POST",
        )
        content: list[str] = []
        calls: dict[int, dict[str, Any]] = {}
        usage = Usage(measured=False)
        finish_reason: str | None = None
        done = False
        content_size = 0
        tool_bytes = 0
        response: Any = None
        try:
            response = self._opener.open(request, timeout=self.config.timeout)
            state.attach(response)
            for raw_line in iter_bounded_lines(
                response, "openaicompat", line_limit=_MAX_STREAM_LINE
            ):
                if state.cancelled.is_set():
                    raise _Cancelled()
                line = raw_line.decode("utf-8").strip()
                if not line.startswith("data:"):
                    continue
                chunk = line[5:].strip()
                if chunk == "[DONE]":
                    done = True
                    break
                if not chunk:
                    continue
                event = json.loads(chunk)
                if event.get("usage") is not None:
                    parsed_usage = _parse_usage(event["usage"])
                    if parsed_usage.measured:
                        usage = parsed_usage
                for choice in event.get("choices", []):
                    finish_reason = choice.get("finish_reason") or finish_reason
                    delta = choice.get("delta") or {}
                    text = delta.get("content")
                    if text:
                        content_size += len(text)
                        if content_size > _MAX_STREAM_TEXT:
                            raise PraxoError("openaicompat: stream text exceeds limit")
                        content.append(text)
                        if state.cancelled.is_set():
                            raise _Cancelled()
                        on_delta(text)
                    for call in delta.get("tool_calls") or []:
                        index = call.get("index", 0)
                        if index not in calls and len(calls) >= _MAX_TOOL_CALLS:
                            raise PraxoError("openaicompat: stream exceeds tool call limit")
                        slot = calls.setdefault(
                            index,
                            {"id": "", "name": "", "arguments": ""},
                        )
                        if call.get("id"):
                            tool_bytes += len(str(call["id"]))
                            slot["id"] = call["id"]
                        function = call.get("function") or {}
                        if function.get("name"):
                            value = str(function["name"])
                            tool_bytes += len(value)
                            slot["name"] += value
                        if function.get("arguments"):
                            value = str(function["arguments"])
                            tool_bytes += len(value)
                            slot["arguments"] += value
                        if tool_bytes > _MAX_TOOL_BYTES:
                            raise PraxoError("openaicompat: stream metadata exceeds limit")
        except _Cancelled:
            raise
        except HTTPError as exc:
            body = read_bounded(exc, "openaicompat", _ERROR_LIMIT).decode(
                "utf-8", errors="replace"
            )
            raise PraxoError(
                f"openaicompat: HTTP {exc.code}: {body[:512]}"
            ) from exc
        except URLError as exc:
            if isinstance(exc.reason, TimeoutError):
                raise PraxoError("openaicompat: request timed out") from exc
            raise PraxoError(f"openaicompat: {exc.reason}") from exc
        except TimeoutError as exc:
            raise PraxoError("openaicompat: request timed out") from exc
        except (OSError, ValueError) as exc:
            if state.cancelled.is_set():
                raise _Cancelled() from exc
            raise
        finally:
            if response is not None:
                state.detach(response)
        if state.cancelled.is_set():
            raise _Cancelled()
        if not done and finish_reason is None:
            raise PraxoError("openaicompat: stream ended before completion")
        tool_calls = [_build_call(index, value) for index, value in sorted(calls.items())]
        return Response(
            message=Message(
                role=ROLE_ASSISTANT,
                content="".join(content),
                tool_calls=tool_calls,
            ),
            usage=usage,
            finish_reason=finish_reason,
        )

    def _endpoint(self) -> str:
        return self.config.base_url.rstrip("/") + "/chat/completions"

    def _headers(self) -> dict[str, str]:
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        if self.config.api_key:
            headers["Authorization"] = f"Bearer {self.config.api_key}"
        headers.update(self.config.headers)
        return headers

    def _parse_response(self, data: dict[str, Any]) -> Response:
        choices = data.get("choices") or []
        if not choices:
            raise PraxoError("openaicompat: response has no choices")
        choice = choices[0]
        message = choice.get("message") or {}
        calls = [
            _build_call(index, call)
            for index, call in enumerate(message.get("tool_calls") or [])
        ]
        return Response(
            message=Message(
                role=ROLE_ASSISTANT,
                content=message.get("content") or "",
                tool_calls=calls,
            ),
            usage=_parse_usage(data.get("usage")),
            finish_reason=choice.get("finish_reason"),
        )


def _openai_message(message: Message) -> dict[str, Any]:
    out: dict[str, Any] = {"role": message.role}
    content = _openai_content(message)
    if content is not None:
        out["content"] = content
    if message.tool_calls:
        calls = []
        for call in message.tool_calls:
            calls.append(
                {
                    "id": call.id,
                    "type": "function",
                    "function": {
                        "name": call.name,
                        "arguments": json.dumps(call.arguments),
                    },
                }
            )
        out["tool_calls"] = calls
    if message.tool_id is not None:
        out["tool_call_id"] = message.tool_id
    return out


def _openai_content(message: Message) -> Any:
    if not message.content_blocks:
        return message.content or None
    parts: list[dict[str, Any]] = []
    if message.content:
        parts.append({"type": "text", "text": message.content})
    for block in message.content_blocks:
        if block.type == "text":
            if not block.text:
                raise PraxoError("openaicompat: text content block is empty")
            parts.append({"type": "text", "text": block.text})
        elif block.type == "image_url":
            if not block.image_url:
                raise PraxoError("openaicompat: image_url content block is empty")
            parts.append(
                {"type": "image_url", "image_url": {"url": block.image_url}}
            )
        else:
            raise PraxoError(
                f"openaicompat: unsupported content block type {block.type!r}"
            )
    if not parts:
        return None
    if len(parts) == 1 and parts[0]["type"] == "text":
        return parts[0]["text"]
    return parts


def _build_call(index: int, raw: dict[str, Any]) -> ToolCall:
    function = raw.get("function")
    if function is None:
        function = {
            "name": raw.get("name", ""),
            "arguments": raw.get("arguments", "{}"),
        }
    arguments = function.get("arguments") or "{}"
    try:
        parsed = json.loads(arguments)
    except (ValueError, TypeError):
        parsed = {"content": arguments}
    if not isinstance(parsed, dict):
        parsed = {"content": parsed}
    return ToolCall(
        id=raw.get("id") or f"call-{index}",
        name=function.get("name", ""),
        arguments=parsed,
    )


def _token_count(raw: Any) -> int | None:
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        return None
    if not math.isfinite(raw):
        return None
    value = int(raw)
    return value if value >= 0 and value == raw else None


def _parse_usage(raw: Any) -> Usage:
    if not isinstance(raw, dict):
        return Usage(measured=False)
    input_tokens = _token_count(raw.get("prompt_tokens"))
    output_tokens = _token_count(raw.get("completion_tokens"))
    if input_tokens is None or output_tokens is None:
        return Usage(measured=False)
    details = raw.get("prompt_tokens_details")
    cached_tokens = _token_count(
        details.get("cached_tokens") if isinstance(details, dict) else None
    )
    return Usage(
        input_tokens=input_tokens,
        output_tokens=output_tokens,
        cached_tokens=cached_tokens or 0,
        measured=True,
    )
