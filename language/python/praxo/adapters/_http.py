from __future__ import annotations

from urllib.error import URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, OpenerDirector, build_opener

from ..errors import PraxoError

RESPONSE_LIMIT = 16 << 20
ERROR_LIMIT = 64 << 10
STREAM_LIMIT = 64 << 20


def read_bounded(source, provider: str, limit: int = RESPONSE_LIMIT) -> bytes:
    data = source.read(limit + 1)
    if len(data) > limit:
        raise PraxoError(f"{provider}: response exceeds size limit")
    return data


def add_stream_bytes(total: int, amount: int, provider: str) -> int:
    if amount > STREAM_LIMIT - total:
        raise PraxoError(f"{provider}: stream exceeds size limit")
    return total + amount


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
