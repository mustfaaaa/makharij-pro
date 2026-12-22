"""A long recitation through the live socket, exactly as the phone sends it.

Joins the ayat one Qari recites in ml/data/long/<reciter>/SSSAAA.mp3 (from
everyayah.com), with a breath between them, and streams them to /sessions/stream
as 16-bit PCM in 100 ms frames. Reports whether the cursor followed to the end,
where it stood still, and what the result says after "finish".

The sign-in check and the database write are replaced, so nobody's account is touched.

    python ml/eval/live_recitation.py <reciter|crowd> <surah> <from> <to> [pace]

pace 1 is real time (also measures how far the cursor is behind the voice); 0,
the default, is as fast as it goes. Everything here is a correct recitation, so
every flag is a false one.
"""
from __future__ import annotations

import json
import sys
import threading
import time
from pathlib import Path

import librosa
import numpy as np
from fastapi import FastAPI
from fastapi.testclient import TestClient

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import firestore_service, second_listener  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.routers import live  # noqa: E402

DATA, SR = REPO / "ml" / "data", 16000


def crowd(surah: int, ayah: int) -> np.ndarray | None:
    """An ordinary person's recitation of an ayah (ashraf-ali/quran-data, kept local)."""
    folder = DATA / "tarteel_users" / "wav"
    for path in sorted(folder.glob(f"{surah}_{ayah}_*.wav")):
        return librosa.load(path, sr=SR, mono=True)[0]
    return None


def recording(reciter: str, surah: int, first: int, last: int, gap: float = 0.6):
    """(samples, [(ayah, second it begins)])."""
    parts, begins, at = [], [], 0
    for ayah in range(first, last + 1):
        if reciter == "crowd":
            samples = crowd(surah, ayah)
            if samples is None:
                continue
        else:
            samples = librosa.load(DATA / "long" / reciter / f"{surah:03d}{ayah:03d}.mp3", sr=SR, mono=True)[0]
        begins.append((ayah, at / SR))
        parts += [samples, np.zeros(int(gap * SR), np.float32)]
        at += len(samples) + int(gap * SR)
    return np.concatenate(parts), begins


def stream(client, samples, hello: dict, pace: float = 0.0, finish: bool = True, frame: int = SR // 10):
    """Every message the server sent, each with the second of audio sent by then."""
    pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2")
    messages, sent, over = [], [0], threading.Event()
    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        ws.send_text(json.dumps({"token": "t", **hello}))
        messages.append(json.loads(ws.receive_text()))

        def listen():
            try:
                while True:
                    message = json.loads(ws.receive_text())
                    message["at"] = sent[0] / SR
                    message["clock"] = time.monotonic()
                    messages.append(message)
                    if message["type"] in ("result", "error"):
                        break
            except Exception:
                pass
            over.set()

        threading.Thread(target=listen, daemon=True).start()
        started = time.monotonic()
        for i in range(0, len(pcm), frame):
            if pace:
                time.sleep(max(0.0, started + (i + frame) / SR / pace - time.monotonic()))
            ws.send_bytes(pcm[i:i + frame].tobytes())
            sent[0] = i + frame
        stopped = time.monotonic()
        ws.send_text(json.dumps({"type": "finish" if finish else "stop"}))
        over.wait(600)
        messages[-1]["waited"] = time.monotonic() - stopped
    return messages


def app(service, listener):
    live.verify_id_token = lambda token: "test"
    firestore_service.save_session = lambda **kwargs: "test-session"
    api = FastAPI()
    api.include_router(live.router, prefix="/api/v1")
    api.state.phoneme_analysis_service, api.state.second_listener = service, listener
    return api


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    reciter, surah, first, last = sys.argv[1], *map(int, sys.argv[2:5])
    pace = float(sys.argv[5]) if len(sys.argv) > 5 else 0.0
    samples, begins = recording(reciter, surah, first, last)
    service = PhonemeAnalysisService()
    with TestClient(app(service, second_listener.load())) as client:
        messages = stream(client, samples, {"surah_number": surah, "from_ayah": first, "end_surah": 114}, pace)
    seen = [m for m in messages if m["type"] == "progress"]
    ends = messages[-1]
    out = {"reciter": reciter, "ayat": f"{surah}:{first}-{last}", "seconds": round(len(samples) / SR, 1),
           "cursor_got_to": [seen[-1]["surah"], seen[-1]["ayah"], seen[-1]["word_index"]] if seen else None,
           "moves": len(seen), "ended_with": ends["type"], "waited_for_result": round(ends.get("waited", 0), 1)}
    reached = {}
    for m in seen:
        reached.setdefault((m["surah"], m["ayah"]), m["at"])
    out["ayat_the_cursor_visited"] = f"{sum((surah, a) in reached for a, _ in begins)} of {len(begins)}"
    if pace:
        late = [reached[(surah, a)] - at for a, at in begins if (surah, a) in reached]
        out["seconds_after_the_ayah_began"] = {"median": round(float(np.median(late)), 1), "worst": round(max(late), 1)}
        gaps = [(round(b["at"] - a["at"], 1), a["ayah"], a["word_index"]) for a, b in zip(seen, seen[1:])]
        out["longest_standstills"] = sorted(gaps, reverse=True)[:4]
    if ends["type"] == "result":
        words = [w for w in ends["words"] if w["recited"]]
        out["result"] = {"reached": [ends["reached_surah"], ends["reached_ayah"], ends["reached_word_index"]],
                         "words_recited": len(words), "score": ends["accuracy_score"],
                         "flagged": [[w["ayah_number"], w["word_index"], w["word"], w["error_type"], w["review_status"]]
                                     for w in words if w["flagged"]],
                         "missed": [[w["ayah_number"], w["word_index"], w["word"]] for w in ends["words"]
                                    if not w["recited"] and w["ayah_number"] <= last and w["surah_number"] == surah]}
    else:
        out["detail"] = ends.get("detail")
    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
