"""The one line written for each request."""
import json
import sys
from pathlib import Path

from fastapi import FastAPI
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import request_log  # noqa: E402


def test_a_line_says_what_was_asked_and_not_by_whom(monkeypatch):
    app = FastAPI()
    app.add_middleware(request_log.RequestLog)

    @app.post("/takes/{take_id}")
    def take(take_id: str):
        return {}

    @app.get("/broken")
    def broken():
        raise RuntimeError

    @app.get("/health")
    def health():
        return {}

    lines = []
    monkeypatch.setattr(request_log._lines, "info", lambda line: lines.append(json.loads(line)))
    with TestClient(app, raise_server_exceptions=False) as client:
        client.post("/takes/secret-id?token=secret")
        client.get("/broken")
        client.get("/nothing-here")
        client.get("/health")
    assert [(x["path"], x["status"]) for x in lines] == [("/takes/{take_id}", 200), ("/broken", 500), ("other", 404)]
    assert set(lines[0]) == {"at", "event", "method", "path", "status", "ms"}
    assert lines[0]["ms"] > 0 and "secret" not in json.dumps(lines)
