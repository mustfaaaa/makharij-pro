"""Deleting an account takes all of it and nothing of anyone else's, and an answer of
Rattil's can be reported. Firestore and Firebase are stood in for."""
import sys
from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import firestore_service, reports  # noqa: E402
from app.auth import get_current_uid  # noqa: E402
from app.routers import account, assistant  # noqa: E402


class Ref:
    def __init__(self, db, path=""):
        self.db, self.path = db, path

    def collection(self, name):
        return Ref(self.db, f"{self.path}/{name}".strip("/"))

    def document(self, name="new"):
        return Ref(self.db, f"{self.path}/{name}")

    def collections(self):
        depth = self.path.count("/") + 2
        return [Ref(self.db, p) for p in sorted({"/".join(p.split("/")[:depth])
                                                for p in self.db.stored if p.startswith(self.path + "/")})]

    list_documents = collections

    def set(self, fields):
        self.db.stored[self.path] = fields

    def delete(self):
        self.db.stored.pop(self.path, None)


class Database(Ref):
    def __init__(self):
        super().__init__(self)
        self.stored = {"users/me": {}, "users/me2": {}, "users/me2/sessions/1": {}, "qaris/x": {},
                       "users/me/practice/teacher": {}, "users/me/reports/1": {},
                       "users/me/lost/parent/deep/1": {},                 # its parent has no fields
                       **{f"users/me/sessions/{i}": {} for i in range(950)}}
        self.sizes = []

    def batch(self):
        db, waiting = self, []

        class Batch:
            delete = staticmethod(waiting.append)

            @staticmethod
            def commit():
                db.sizes.append(len(waiting))
                for reference in waiting:
                    reference.delete()
        return Batch


@pytest.fixture
def db(monkeypatch):
    db = Database()
    monkeypatch.setattr(firestore_service, "get_firestore_client", lambda: db)
    monkeypatch.setattr(reports, "get_firestore_client", lambda: db)
    return db


@pytest.fixture
def client(db, monkeypatch):
    db.signed_out = []
    monkeypatch.setattr(account, "delete_sign_in", db.signed_out.append)
    app = FastAPI()
    app.include_router(account.router)
    app.include_router(assistant.router)
    app.dependency_overrides[get_current_uid] = lambda: "me"
    return TestClient(app)


def test_all_of_the_account_goes_and_nobody_elses(client, db):
    firestore_service._history_cache["me"] = (0, [{}])
    assert client.delete("/account").json()["deleted"] is True
    assert set(db.stored) == {"users/me2", "users/me2/sessions/1", "qaris/x"}
    assert max(db.sizes) <= 500
    assert db.signed_out == ["me"]
    assert "me" not in firestore_service._history_cache
    assert client.delete("/account").status_code == 200, "asking again is not an error"


def test_the_sign_in_stays_when_the_rest_could_not_be_deleted(client, db, monkeypatch):
    monkeypatch.setattr(db, "batch", lambda: 1 / 0)
    assert client.delete("/account").status_code == 503
    assert db.signed_out == []


def test_nobody_is_deleted_without_a_sign_in(client, db):
    client.app.dependency_overrides.clear()
    assert client.delete("/account").status_code == 401
    assert "users/me" in db.stored


def test_an_answer_is_reported_under_the_account(client, db):
    body = {"question": "What is Madd?", "answer": "A letter.", "reason": "wrong"}
    assert client.post("/rattil/report", json=body).json() == {"reported": True}
    kept = db.stored["users/me/reports/new"]
    assert (kept["question"], kept["answer"], kept["reason"]) == tuple(body.values())
    assert client.post("/rattil/report", json={**body, "reason": "rude"}).status_code == 422
