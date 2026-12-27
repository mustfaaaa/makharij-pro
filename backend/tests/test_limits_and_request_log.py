"""The request limits, and the one line written for each request."""
import json

import pytest
from fastapi import Depends, FastAPI, WebSocketDisconnect
from fastapi.testclient import TestClient

from app import auth, limits, request_log
from app.routers import live


def test_a_limit_counts_each_key_and_ends_with_its_window():
    now = [100.0]
    limit = limits.Limit(2, 60, clock=lambda: now[0])
    assert [limit.wait("a"), limit.wait("a"), limit.wait("b")] == [0, 0, 0]
    now[0] += 20.5
    assert limit.wait("a") == 40
    now[0] += 39.5
    assert limit.wait("a") == 0


def test_finished_windows_do_not_pile_up():
    now = [0.0]
    limit = limits.Limit(1, 60, clock=lambda: now[0])
    limit.MANY_KEYS = 10
    for i in range(10):
        limit.wait(str(i))
    now[0] = 61
    limit.wait("new")
    assert list(limit._windows) == ["new"]


@pytest.fixture
def client(monkeypatch):
    app = FastAPI()
    app.add_middleware(request_log.RequestLog)
    app.dependency_overrides[auth.get_current_uid] = lambda: "me"

    @app.post("/takes/{take_id}", dependencies=[Depends(limits.recording_allowed)])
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
    with TestClient(app, raise_server_exceptions=False) as c:
        c.lines = lines
        yield c


def test_too_many_recordings_are_refused_with_when_to_come_back(client):
    answers = [client.post(f"/takes/{i}") for i in range(limits.RECORDINGS.most + 1)]
    assert {a.status_code for a in answers[:-1]} == {200}
    assert answers[-1].status_code == 429 and answers[-1].json()["detail"] == limits.TOO_MANY
    assert 1 <= int(answers[-1].headers["Retry-After"]) <= 60


def test_a_flood_from_one_address_is_refused_before_anything_else(client, monkeypatch):
    monkeypatch.setattr(limits.BY_ADDRESS, "most", 3)
    assert [client.post("/takes/1").status_code for _ in range(4)] == [200, 200, 200, 429]
    assert client.get("/health").status_code == 200            # how the app finds its server


def test_a_line_says_what_was_asked_and_not_by_whom(client):
    client.post("/takes/secret-id?token=secret")
    client.get("/broken")
    client.get("/nothing-here")
    client.get("/health")
    assert [(x["path"], x["status"]) for x in client.lines] == [
        ("/takes/{take_id}", 200), ("/broken", 500), ("other", 404)]
    assert set(client.lines[0]) == {"at", "event", "method", "path", "status", "ms"}
    assert client.lines[0]["ms"] > 0 and "secret" not in json.dumps(client.lines)


def test_the_live_socket_refuses_an_account_that_opens_it_without_end(monkeypatch):
    app = FastAPI()
    app.include_router(live.router)
    app.state.phoneme_analysis_service = object()
    monkeypatch.setattr(live, "verify_id_token", lambda token: "me")
    monkeypatch.setattr(limits.LIVE, "most", 0)
    with TestClient(app) as c, c.websocket_connect("/sessions/stream") as ws:
        ws.send_text(json.dumps({"token": "t", "surah_number": 1}))
        assert json.loads(ws.receive_text()) == {"type": "error", "detail": limits.TOO_MANY}
        with pytest.raises(WebSocketDisconnect):
            ws.receive_text()
