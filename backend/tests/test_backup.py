"""The database copy: what goes in comes back the same, and it reaches Backblaze whole.
Neither Firestore nor Backblaze is contacted."""
import gzip
import hashlib
import sys
from datetime import datetime, timezone
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import backup  # noqa: E402


class Reference:
    def __init__(self, db, path):
        self.db, self.path = db, path

    def _under(self, prefix):
        depth = prefix.count("/") + 1
        return [Reference(self.db, n) for n in
                sorted({"/".join(p.split("/")[:depth]) for p in self.db.stored if p.startswith(prefix)})]

    def collections(self):
        return self._under(self.path + "/" if self.path else "")

    list_documents = collections

    def set(self, fields):
        self.db.stored[self.path] = fields


class Database(Reference):
    def __init__(self, stored):
        self.stored = stored
        super().__init__(self, "")

    def document(self, path):
        return Reference(self, path)

    def get_all(self, references):
        return [SimpleNamespace(reference=r, exists=r.path in self.stored, to_dict=lambda r=r: self.stored[r.path])
                for r in references]


STORED = {
    "users/a": {"name": "حماد", "since": datetime(2026, 12, 1, 5, tzinfo=timezone.utc), "raw": b"\x00\xff"},
    "users/a/sessions/1": {"words": [{"word": "قُلْ", "score": 0.5, "error": None}], "ok": True},
    "users/gone/sessions/2": {"place": backup.GeoPoint(34.1, 73.2)},       # its user was deleted
    "qaris/x": {"n": 3},
}


def test_every_document_comes_back_as_it_was(tmp_path):
    copy, empty = tmp_path / "copy.gz", Database({})
    assert backup.copy_to(copy, Database(dict(STORED))) == 4
    assert backup.put_back(copy, empty) == 4
    assert empty.stored == STORED


@pytest.mark.parametrize("stored, error", [({}, RuntimeError), ({"users/a": {"x": object()}}, TypeError)])
def test_a_copy_that_is_not_whole_is_not_left_behind(tmp_path, stored, error):
    with pytest.raises(error):
        backup.copy_to(tmp_path / "copy.gz", Database(stored))
    assert list(tmp_path.iterdir()) == []


def test_looking_at_a_copy_writes_nothing(tmp_path, monkeypatch, capsys):
    backup.copy_to(tmp_path / "copy", Database(dict(STORED)))
    monkeypatch.setattr(backup, "init_firebase", lambda: pytest.fail("the database was opened"))
    backup.main(["--restore", str(tmp_path / "copy")])
    assert "'users/sessions': 2" in capsys.readouterr().out


def test_it_is_sent_whole_and_a_refusal_is_an_error(tmp_path, monkeypatch):
    for name in ("B2_KEY_ID", "B2_KEY", "B2_BUCKET_ID"):
        monkeypatch.setenv(name, "x")
    path = tmp_path / "copy"
    path.write_bytes(gzip.compress(b"all of it"))
    sent, refuse = {}, []

    def post(url, **kwargs):
        if url.endswith("b2_get_upload_url"):
            assert url.startswith("https://api") and kwargs["json"] == {"bucketId": "x"}
            return SimpleNamespace(ok=True, json=lambda: {"uploadUrl": "https://up", "authorizationToken": "t"})
        sent.update(kwargs)
        return SimpleNamespace(ok=not refuse, status_code=403, text="cap exceeded", json=dict)

    monkeypatch.setattr(backup.requests, "get", lambda *a, **k: SimpleNamespace(ok=True, json=lambda: {
        "authorizationToken": "t", "apiInfo": {"storageApi": {"apiUrl": "https://api"}}}))
    monkeypatch.setattr(backup.requests, "post", post)
    backup.send(path, "copy.json.gz")
    assert sent["data"] == path.read_bytes()
    assert sent["headers"]["X-Bz-Content-Sha1"] == hashlib.sha1(path.read_bytes()).hexdigest()
    refuse.append(True)
    with pytest.raises(RuntimeError, match="cap exceeded"):
        backup.send(path, "copy.json.gz")


def test_without_a_key_it_says_what_is_missing(tmp_path, monkeypatch):
    monkeypatch.delenv("B2_KEY", raising=False)
    with pytest.raises(RuntimeError, match="B2_KEY"):
        backup.send(tmp_path / "x", "x")
