"""Asking for the reciters must not hold up the rest of the server."""
import asyncio
import sys
import time
from pathlib import Path

import httpx
from fastapi import FastAPI

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.routers import rattil  # noqa: E402


class SlowFirestore:
    def collection(self, _name):
        return self

    def stream(self):
        time.sleep(1.0)
        return []


def test_the_server_answers_others_while_firestore_is_slow(monkeypatch):
    monkeypatch.setattr(rattil, "get_firestore_client", SlowFirestore)
    app = FastAPI()
    app.include_router(rattil.router)

    @app.get("/health")
    async def health():
        return {}

    async def ask():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t") as client:
            reciters = asyncio.create_task(client.get("/rattil/qaris"))
            await asyncio.sleep(0.1)
            started = time.monotonic()
            await client.get("/health")
            waited = time.monotonic() - started
            return waited, (await reciters).json()

    waited, reciters = asyncio.run(ask())
    assert reciters == {"qaris": []}
    assert waited < 0.5
