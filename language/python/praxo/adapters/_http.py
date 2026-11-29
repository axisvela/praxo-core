from __future__ import annotations

from urllib.error import URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, OpenerDirector, build_opener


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
