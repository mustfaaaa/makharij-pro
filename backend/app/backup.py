"""A copy of the whole Firestore database, kept somewhere else.

    python -m app.backup                     copies it to Backblaze B2 (needs the B2_ values in .env)
    python -m app.backup --to folder         writes the copy to a folder instead
    python -m app.backup --restore file      says what a copy holds
    python -m app.backup --restore file --write   puts it back

One gzip file of JSON lines, a document on each. Recordings are never stored, so there
are none in it. It holds every reciter's name, e-mail and history: the bucket must be private.

Each document read counts towards Firestore's 50,000 free reads a day, so this is for a
small database once a day. deploy/setup-server.sh has it run every night.
"""
import argparse
import base64
import gzip
import hashlib
import json
import os
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote

import requests
from google.cloud.firestore import DocumentReference, GeoPoint

from . import config  # noqa: F401 -- reads backend/.env
from .firebase_admin_setup import get_firestore_client, init_firebase

B2_LOGIN = "https://api.backblazeb2.com/b2api/v3/b2_authorize_account"
TIMEOUT_SEC = 60
AT_ONCE = 16
# What JSON has no form for is written as {MARK: kind, "value": ...}.
MARK = "__firestore__"


def to_json(value):
    if isinstance(value, dict):
        return {k: to_json(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [to_json(v) for v in value]
    if isinstance(value, datetime):
        return {MARK: "time", "value": value.isoformat()}
    if isinstance(value, bytes):
        return {MARK: "bytes", "value": base64.b64encode(value).decode()}
    if isinstance(value, GeoPoint):
        return {MARK: "place", "value": [value.latitude, value.longitude]}
    if isinstance(value, DocumentReference):
        return {MARK: "document", "value": value.path}
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    raise TypeError(f"no way to write a {type(value).__name__}")     # better no copy than a wrong one


def from_json(value, db):
    if isinstance(value, list):
        return [from_json(v, db) for v in value]
    if not isinstance(value, dict):
        return value
    if MARK not in value:
        return {k: from_json(v, db) for k, v in value.items()}
    kind, inner = value[MARK], value["value"]
    return {"time": lambda: datetime.fromisoformat(inner), "bytes": lambda: base64.b64decode(inner),
            "place": lambda: GeoPoint(*inner), "document": lambda: db.document(inner)}[kind]()


def documents(db):
    """(path, fields) of every document, whatever it is nested in. A level at a time,
    several questions at once: one after another they took minutes from Pakistan."""
    with ThreadPoolExecutor(AT_ONCE) as pool:
        collections = list(db.collections())
        while collections:
            # list_documents also names those that are gone but still have documents under them.
            references = [r for found in pool.map(lambda c: list(c.list_documents()), collections) for r in found]
            for start in range(0, len(references), 100):
                for document in db.get_all(references[start:start + 100]):
                    if document.exists:
                        yield document.reference.path, document.to_dict()
            collections = [c for found in pool.map(lambda r: list(r.collections()), references) for c in found]


def copy_to(path: Path, db) -> int:
    """Under another name until it is whole, so that a copy cut short is never taken for one."""
    count = 0
    unfinished = path.with_name(path.name + ".part")
    try:
        with gzip.open(unfinished, "wt", encoding="utf-8") as out:
            for where, fields in documents(db):
                out.write(json.dumps({"path": where, "fields": to_json(fields)}, ensure_ascii=False) + "\n")
                count += 1
        if not count:
            raise RuntimeError("The database gave no documents: nothing was copied.")
        unfinished.replace(path)
    finally:
        unfinished.unlink(missing_ok=True)
    return count


def read(path: Path):
    with gzip.open(path, "rt", encoding="utf-8") as lines:
        for line in lines:
            yield json.loads(line)


def put_back(path: Path, db) -> int:
    """Writes every document of the copy over what is there. What was made since stays."""
    count = 0
    for entry in read(path):
        db.document(entry["path"]).set(from_json(entry["fields"], db))
        count += 1
    return count


def send(path: Path, name: str) -> None:
    """Uploads to the one bucket the key is for. The key needs writeFiles only: whoever
    gets into the server can then neither read nor delete the copies."""
    key_id, key = os.environ.get("B2_KEY_ID", ""), os.environ.get("B2_KEY", "")
    bucket = os.environ.get("B2_BUCKET_ID", "")
    if not (key_id and key and bucket):
        raise RuntimeError("Set B2_KEY_ID, B2_KEY and B2_BUCKET_ID in backend/.env (see .env.example).")

    def answer(response):
        if not response.ok:
            raise RuntimeError(f"Backblaze refused: {response.status_code} {response.text[:300]}")
        return response.json()

    account = answer(requests.get(B2_LOGIN, auth=(key_id, key), timeout=TIMEOUT_SEC))
    place = answer(requests.post(account["apiInfo"]["storageApi"]["apiUrl"] + "/b2api/v3/b2_get_upload_url",
                                 headers={"Authorization": account["authorizationToken"]},
                                 json={"bucketId": bucket}, timeout=TIMEOUT_SEC))
    body = path.read_bytes()
    answer(requests.post(place["uploadUrl"], data=body, timeout=TIMEOUT_SEC, headers={
        "Authorization": place["authorizationToken"], "X-Bz-File-Name": quote(name),
        "Content-Type": "application/gzip", "X-Bz-Content-Sha1": hashlib.sha1(body).hexdigest()}))


def main(arguments=None) -> None:
    parser = argparse.ArgumentParser(prog="python -m app.backup")
    parser.add_argument("--to", type=Path)
    parser.add_argument("--restore", type=Path)
    parser.add_argument("--write", action="store_true")
    chosen = parser.parse_args(arguments)

    if chosen.restore and not chosen.write:
        kinds: dict[str, int] = {}
        for entry in read(chosen.restore):
            kind = "/".join(entry["path"].split("/")[::2])
            kinds[kind] = kinds.get(kind, 0) + 1
        print(kinds, "-- nothing was written; add --write to put it back")
        return

    init_firebase()
    db = get_firestore_client()
    if chosen.restore:
        print(f"{put_back(chosen.restore, db)} documents put back")
        return

    name = f"firestore-{datetime.now(timezone.utc):%Y-%m-%d-%H%M}.json.gz"
    if chosen.to:
        chosen.to.mkdir(parents=True, exist_ok=True)
        print(f"{copy_to(chosen.to / name, db)} documents in {chosen.to / name}")
        return
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / name
        count = copy_to(path, db)
        send(path, name)
        print(f"{count} documents, {path.stat().st_size // 1024} KB, sent as {name}")


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as exc:
        sys.exit(f"Backup failed: {exc}")
