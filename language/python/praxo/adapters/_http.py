from __future__ import annotations

from collections.abc import Iterator
from urllib.error import URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, OpenerDirector, build_opener

from ..errors import PraxoError

RESPONSE_LIMIT = 16 << 20
ERROR_LIMIT = 64 << 10
STREAM_LIMIT = 64 << 20
STREAM_LINE_LIMIT = 8 << 20
_READ_CHUNK = 64 << 10


def read_bounded(source, provider: str, limit: int = RESPONSE_LIMIT) -> bytes:
    data = source.read(limit + 1)
    if len(data) > limit:
        raise PraxoError(f"{provider}: response exceeds size limit")
    return data


def add_stream_bytes(total: int, amount: int, provider: str) -> int:
    if amount > STREAM_LIMIT - total:
        raise PraxoError(f"{provider}: stream exceeds size limit")
    return total + amount


def iter_bounded_lines(
    source,
    provider: str,
    *,
    line_limit: int = STREAM_LINE_LIMIT,
    stream_limit: int = STREAM_LIMIT,
) -> Iterator[bytes]:
    if line_limit < 1 or stream_limit < 1:
        raise ValueError("stream limits must be positive")
    buffer = bytearray()
    total = 0
    while True:
        remaining_stream = stream_limit + 1 - total
        remaining_line = line_limit + 1 - len(buffer)
        if remaining_stream <= 0 or remaining_line <= 0:
            if remaining_stream <= 0:
                raise PraxoError(f"{provider}: stream exceeds size limit")
            raise PraxoError(f"{provider}: stream line exceeds limit")
        chunk = source.read(min(_READ_CHUNK, remaining_stream, remaining_line))
        if not chunk:
            break
        total += len(chunk)
        if total > stream_limit:
            raise PraxoError(f"{provider}: stream exceeds size limit")
        buffer.extend(chunk)
        start = 0
        while True:
            newline = buffer.find(b"\n", start)
            if newline < 0:
                break
            end = newline + 1
            if end - start > line_limit:
                raise PraxoError(f"{provider}: stream line exceeds limit")
            yield bytes(buffer[start:end])
            start = end
        if start:
            del buffer[:start]
        if len(buffer) > line_limit:
            raise PraxoError(f"{provider}: stream line exceeds limit")
    if len(buffer) > line_limit:
        raise PraxoError(f"{provider}: stream line exceeds limit")
    if buffer:
        yield bytes(buffer)


def origin_of(url: str) -> tuple[str, str, int]:
    parts = urlsplit(url)
    scheme = (parts.scheme or "").lower()
    host = (parts.hostname or "").lower()
    port = parts.port
    if port is None:
        if scheme == "https":
            port = 443
        elif scheme == "http":
            port = 80
        else:
            port = 0
    return scheme, host, port


class _OriginBoundRedirectHandler(HTTPRedirectHandler):
    def __init__(self, origin: tuple[str, str, int]) -> None:
        super().__init__()
        self._origin = origin

    def redirect_request(
        self,
        req,
        fp,
        code,
        msg,
        headers,
        newurl,
    ):
        if origin_of(newurl) != self._origin:
            try:
                fp.close()
            except Exception:
                pass
            raise URLError(
                f"cross-origin redirect rejected: {newurl}"
            )
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def origin_bound_opener(base_url: str) -> OpenerDirector:
    """Return an opener that refuses redirects leaving base_url's origin.

    urllib follows redirects by default and carries request headers (including
    provider credentials) and body across hops. A redirect to another scheme,
    host, or port could forward the API key and prompt body to an endpoint the
    caller did not configure, so cross-origin and HTTPS-to-HTTP redirects fail
    closed before the target is contacted.
    """
    return build_opener(_OriginBoundRedirectHandler(origin_of(base_url)))
