"""One JSON line for each request: what was asked, the answer, and how long it took.

Never who asked, or from where. `deploy/latency.py` reads these lines and says how
slow the slowest requests are. The address is only counted, for the flood limit.
"""
import json
import logging
import sys
import time

from starlette.responses import JSONResponse

from . import limits

_lines = logging.getLogger("makharij.requests")
_lines.setLevel(logging.INFO)
_lines.propagate = False
if not _lines.handlers:
    _handler = logging.StreamHandler(sys.stderr)
    _handler.setFormatter(logging.Formatter("%(message)s"))
    _lines.addHandler(_handler)


def say(event: str, **fields) -> None:
    _lines.info(json.dumps({"at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "event": event, **fields}))


def _path(scope) -> str:
    """The endpoint's pattern, so that ids are not written down and its requests count together."""
    route = scope.get("route")
    if route is not None:
        return route.path
    return "/media" if scope["path"].startswith("/media/") else "other"


class RequestLog:
    """Plain ASGI, so that the live socket's audio does not pass through anything more."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        # /health is asked every few seconds by the app and by Docker.
        if scope["type"] != "http" or scope["path"] == "/health":
            return await self.app(scope, receive, send)
        began = time.perf_counter()
        status = 500

        async def noted(message):
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
            await send(message)

        address = scope["client"][0] if scope.get("client") else ""
        try:
            if seconds := limits.BY_ADDRESS.wait(address):
                refusal = JSONResponse({"detail": limits.TOO_MANY}, status_code=429,
                                       headers={"Retry-After": str(seconds)})
                await refusal(scope, receive, noted)
            else:
                await self.app(scope, receive, noted)
        finally:
            say("request", method=scope["method"], path=_path(scope), status=status,
                ms=round((time.perf_counter() - began) * 1000, 1))
