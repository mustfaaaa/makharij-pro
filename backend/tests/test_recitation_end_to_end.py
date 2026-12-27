"""One recitation through the whole server: the app as it is started, both AI models,
the live socket, the upload, the store, and the history read back.

Only the sign-in and the Firestore client are stand-ins, so nothing here touches a
real account. The case is the one that put a recitation in the history twice: it was
judged and stored, the answer was lost on the way, and the app sent it again.
"""
import json
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import auth, firestore_service
from app import main
from app.routers import live
from test_live_finish import _frames, _pcm16, _wav

ID = "0123456789abcdef0123456789abcdef"


class Store:
    """As much of Firestore as sessions need: documents by path."""

    def __init__(self, documents=None, path=()):
        self.documents, self.path = {} if documents is None else documents, path

    def _at(self, *more):
        return Store(self.documents, (*self.path, *more))

    def collection(self, name):
        return self._at(name)

    def document(self, name=None):
        return self._at(name or f"made-{len(self.documents)}")

    @property
    def id(self):
        return self.path[-1]

    def set(self, data):
        self.documents[self.path] = data

    def order_by(self, *a, **k):
        return self

    def select(self, fields):
        return self

    def stream(self):
        return [SimpleNamespace(id=p[-1], to_dict=lambda d=d: d)
                for p, d in self.documents.items() if p[:-1] == self.path]


@pytest.fixture(scope="module")
def server():
    with TestClient(main.app) as client:
        if main.app.state.phoneme_analysis_service is None or main.app.state.second_listener is None:
            pytest.skip("the models are not on this machine")
        yield client


@pytest.fixture
def store(server, monkeypatch):
    documents = Store()
    monkeypatch.setattr(firestore_service, "get_firestore_client", lambda: documents)
    monkeypatch.setattr(live, "verify_id_token", lambda token: "me")
    monkeypatch.setitem(main.app.dependency_overrides, auth.get_current_uid, lambda: "me")
    firestore_service.invalidate_history("me")
    return documents


def recite(server, pcm, recitation_id):
    with server.websocket_connect("/api/v1/sessions/stream") as ws:
        ws.send_text(json.dumps({"token": "t", "surah_number": 112, "recitation_id": recitation_id}))
        for frame in _frames(pcm):
            ws.send_bytes(frame)
        ws.send_text(json.dumps({"type": "finish"}))
        while (message := json.loads(ws.receive_text()))["type"] not in ("result", "error"):
            pass
    assert message["type"] == "result", message
    return message


def upload(server, pcm, recitation_id):
    answer = server.post("/api/v1/sessions/analyze_word_level", files={"audio": ("r.wav", _wav(pcm))},
                         data={"surah_number": 112, **({"recitation_id": recitation_id} if recitation_id else {})})
    assert answer.status_code == 200, answer.text
    return answer.json()


def test_a_recitation_sent_again_is_in_the_history_once(server, store):
    pcm = _pcm16([(112, 1), (112, 2)])
    heard = recite(server, pcm, ID)
    again = upload(server, pcm, ID)

    assert heard["session_id"] == again["session_id"] == ID
    assert heard["words"] == again["words"] and heard["words_recited"] > 0
    listed = server.get("/api/v1/sessions").json()["sessions"]
    assert [s["session_id"] for s in listed] == [ID]
    assert server.get("/api/v1/progress").json()["total_sessions"] == 1


@pytest.mark.parametrize("name", [None, "../../someone-else", "short"])
def test_a_recitation_without_a_usable_id_is_stored_under_a_new_one(server, store, name):
    pcm = _pcm16([(112, 1)])
    ids = {upload(server, pcm, name)["session_id"] for _ in range(2)}
    assert len(ids) == 2 and name not in ids
