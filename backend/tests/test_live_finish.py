"""The live socket judges the whole recitation itself when the reciter stops.

The socket has decoded everything the reciter said by the time they stop, so
"finish" runs the final analysis on that stream instead of on a second copy of
the recording uploaded afterwards. What that must never do is give a different
answer from the upload: these stream real audio through the socket exactly as
the app does -- PCM16 in 200 ms frames -- and compare.

Also pinned: the cursor follows a recitation into the next surah and says so,
"stop" discards the recitation without the full re-analysis it used to run for
nobody, and a span that ends before it begins is refused.

In-process: token verification and the Firestore write are replaced, so
nothing here touches a real account.
"""
import asyncio
import io
import json
import time
import sys
from pathlib import Path

import librosa
import numpy as np
import pytest
import soundfile as sf
from fastapi import FastAPI
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import firestore_service  # noqa: E402
from app.audio_quality import UnusableAudioError  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService, SpanWords  # noqa: E402
from app.routers import live  # noqa: E402
from app.routers.sessions import record_session  # noqa: E402

RECITATIONS = Path(__file__).resolve().parent.parent / "app" / "static" / "recitations"
# Ayat the repository does not hold, once scripts/fetch_test_recitations.py has run.
FETCHED = Path(__file__).resolve().parent.parent / "reference_cache"
QARI = "abdurrahmaan_as_sudais"
SR = 16000
GAP = np.zeros(int(0.35 * SR), dtype=np.float32)


def _pcm16(ayahs) -> bytes:
    parts = []
    for surah, ayah in ayahs:
        name = f"{surah:03d}{ayah:03d}.mp3"
        path = RECITATIONS / QARI / name
        if not path.is_file():
            path = FETCHED / QARI / name
        if not path.is_file():
            pytest.skip(f"no recording of {surah}:{ayah}; run scripts/fetch_test_recitations.py")
        parts += [librosa.load(str(path), sr=SR, mono=True)[0], GAP]
    samples = np.concatenate(parts[:-1])
    return (np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes()


def _wav(pcm: bytes) -> bytes:
    buffer = io.BytesIO()
    sf.write(buffer, np.frombuffer(pcm, dtype="<i2"), SR, format="WAV", subtype="PCM_16")
    return buffer.getvalue()


def _frames(pcm: bytes):
    step = (SR // 5) * 2     # 200 ms of 16-bit samples
    for i in range(0, len(pcm), step):
        yield pcm[i:i + step]


@pytest.fixture(scope="module")
def service():
    return PhonemeAnalysisService()


@pytest.fixture
def socket(service, monkeypatch):
    app = FastAPI()
    app.include_router(live.router, prefix="/api/v1")
    app.state.phoneme_analysis_service = service
    monkeypatch.setattr(live, "verify_id_token", lambda token: "uid-1")
    saved = []

    def fake_save(**kwargs):
        saved.append(kwargs)
        return f"session-{len(saved)}"

    monkeypatch.setattr(firestore_service, "save_session", fake_save)
    with TestClient(app) as client:
        yield client, saved


def _hello(ws, **span):
    ws.send_text(json.dumps({"token": "t", **span}))
    ready = json.loads(ws.receive_text())
    assert ready["type"] == "ready"
    return ready


def test_it_says_what_it_has_received_and_that_it_is_still_judging(service, socket, monkeypatch):
    """The app tells slow Wi-Fi from a dead connection by this."""
    client, _ = socket
    monkeypatch.setattr(live, "RECEIPT_WHILE_JUDGING_SEC", 0.2)
    real = service.analyze_decoded_span

    def slowly(*args, **kwargs):
        time.sleep(1.0)
        return real(*args, **kwargs)

    monkeypatch.setattr(service, "analyze_decoded_span", slowly)
    pcm = _pcm16([(112, 1), (112, 2)])
    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        assert _hello(ws, surah_number=112)["receipts"] is True
        for frame in _frames(pcm):
            ws.send_bytes(frame)
        ws.send_text(json.dumps({"type": "finish"}))
        messages = []
        while not messages or messages[-1]["type"] not in ("result", "error"):
            messages.append(json.loads(ws.receive_text()))
    assert messages[-1]["type"] == "result"
    received = [m["bytes"] for m in messages if m["type"] == "received"]
    assert received[:2] == [64000, 128000] and received == sorted(received)
    assert received[-1] == len(pcm) and received.count(len(pcm)) >= 4        # at once, and while judging


def test_finish_judges_the_recitation_as_the_upload_would(service, socket):
    client, saved = socket
    pcm = _pcm16([(2, 286), (3, 1), (3, 2)])

    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        ready = _hello(ws, surah_number=2, from_ayah=286, end_surah=3)
        assert ready["finish"] is True
        for frame in _frames(pcm):
            ws.send_bytes(frame)
        ws.send_text(json.dumps({"type": "finish"}))
        messages = []
        while True:
            message = json.loads(ws.receive_text())
            messages.append(message)
            if message["type"] in ("result", "error"):
                break

    result = messages[-1]
    assert result["type"] == "result", result
    assert len(saved) == 1 and saved[0]["uid"] == "uid-1" and saved[0]["end_surah"] == 3

    # The cursor followed the reciter across the boundary, and said which surah.
    positions = [(m["surah"], m["ayah"]) for m in messages if m["type"] == "progress"]
    assert positions and positions[-1][0] == 3 and positions == sorted(positions)
    fractions = [m["fraction"] for m in messages if m["type"] == "analysis_progress"]
    assert fractions and fractions == sorted(fractions) and fractions[-1] == 1.0

    # Exactly what analysing the uploaded recording gives.
    uploaded = record_session("uid-1", service.analyze_span(_wav(pcm), 2, 286, 3, None),
                              surah_number=2, from_ayah=286, qari_id=QARI)
    for field in ("words", "reached_surah", "reached_ayah", "reached_word_index",
                  "end_surah", "to_ayah", "words_recited", "words_correct", "total_words"):
        assert result[field] == uploaded[field], field
    assert result["reached_surah"] == 3


def test_stop_discards_the_recitation(socket):
    client, saved = socket
    pcm = _pcm16([(112, 1), (112, 2)])

    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        _hello(ws, surah_number=112, from_ayah=1)
        for frame in _frames(pcm):
            ws.send_bytes(frame)
        ws.send_text(json.dumps({"type": "stop"}))
        after_stop = []
        with pytest.raises(WebSocketDisconnect):
            while True:
                after_stop.append(json.loads(ws.receive_text()))

    assert not any(m["type"] in ("result", "analysis_progress") for m in after_stop)
    assert saved == []


def test_a_span_that_ends_before_it_begins_is_refused(socket):
    client, _saved = socket
    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        ws.send_text(json.dumps({"token": "t", "surah_number": 3, "from_ayah": 5, "end_surah": 2}))
        message = json.loads(ws.receive_text())
        assert message["type"] == "error"


def test_flags_the_second_recogniser_does_not_back_never_reach_the_learner(service, socket, monkeypatch):
    """Live marks, the final result and the upload all ask it, about the right audio."""
    from app import letter_evidence
    from app.routers.sessions import _analyze_with_quality

    client, _saved = socket
    real = service._mapper.words
    # A text the Qari did not say: every recitation of 112:2 is now "wrong".
    monkeypatch.setattr(service._mapper, "words", lambda s, a: tuple(
        (d, p.replace("ص", "س") if (s, a) == (112, 2) else p) for d, p in real(s, a)))
    service._range_words.cache_clear()
    text = "".join(p for _, p in service._mapper.words(112, 2))
    heard = []

    class Listener:                                   # hears exactly that text
        def hear(self, clip):
            heard.append(len(clip) / SR)
            frames = []
            for unit in letter_evidence.sounds([text])[0]:
                for column in (unit, 0):
                    row = np.full(len(letter_evidence.UNITS) + 1, 1e-3)
                    row[column] = 0.96
                    frames.append(row)
            return np.array(frames), []

    pcm = _pcm16([(112, 1), (112, 2), (112, 3), (112, 4)])

    def recite():
        with client.websocket_connect("/api/v1/sessions/stream") as ws:
            _hello(ws, surah_number=112, from_ayah=1)
            for frame in _frames(pcm):
                ws.send_bytes(frame)
            ws.send_text(json.dumps({"type": "finish"}))
            messages = []
            while not messages or messages[-1]["type"] not in ("result", "error"):
                messages.append(json.loads(ws.receive_text()))
        return messages

    def live_marks(listener):
        """The marks shown while reciting 112:2, checked over the audio so far."""
        audio = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768.0
        payloads = asyncio.run(live._settled_word_verdicts(
            service, (audio, 0), SpanWords(service, 112, 1, 112, None), (112, 1), (112, 3),
            8, 9, {(112, 1): 0}, listener))      # after the Basmala and ayah 1
        return {w["word_index"]: w["correct"] for m in payloads if m["ayah"] == 2 for w in m["words"]}

    flagged = lambda words: [(w["ayah_number"], w["word_index"]) for w in words if w["flagged"]]  # noqa: E731
    try:
        assert flagged(recite()[-1]["words"]) == [(2, 1)]          # no second recogniser: it stands
        assert live_marks(None)[1] is False
        assert live_marks(Listener())[1] is True
        client.app.state.second_listener = Listener()
        messages = recite()
        uploaded, _, _ = _analyze_with_quality(service, _wav(pcm), 112, 1, 112, None, Listener())
    finally:
        monkeypatch.undo()
        service._range_words.cache_clear()
    assert flagged(messages[-1]["words"]) == []
    assert not any(r.recited and not r.correct for r in uploaded)
    whole = len(pcm) / 2 / SR
    assert heard and all(0.5 < seconds < whole / 2 for seconds in heard)   # one ayah, not the recording


def _live_marks(service, ayat, began, reported):
    """The marks shown for the first of [ayat] of surah 112, by word, once all are recited."""
    audio = np.frombuffer(_pcm16([(112, a) for a in ayat]), dtype="<i2").astype(np.float32) / 32768.0
    span = SpanWords(service, 112, began, 112, None)
    wanted = [i for i, (_, w) in enumerate(span.window(0, 20)) if w[0] == ayat[0]]
    payloads = asyncio.run(live._settled_word_verdicts(
        service, (audio, 0), span, (112, began), (112, ayat[-1]), wanted[0], wanted[-1], reported))
    return {w["word_index"]: w["correct"] for m in payloads if m["ayah"] == ayat[0] for w in m["words"]}


def test_the_first_word_of_a_recitation_is_heard_from_its_beginning(service):
    """The cursor reports an ayah when its first word has been said. Checked from there,
    وَقَالَ at the start of 25:4 lost its beginning, and was marked though it was right."""
    assert _live_marks(service, (2, 3), began=2, reported={(112, 2): int(1.4 * SR)}) == {0: True, 1: True}


def test_a_live_check_that_begins_inside_a_word_does_not_report_it(service, monkeypatch):
    monkeypatch.setattr(live, "LIVE_CONTEXT_AYAHS", 0)          # so it opens on the ayah it is asked about
    marks = _live_marks(service, (2, 3), began=1, reported={(112, 1): 0, (112, 2): int(1.0 * SR)})
    assert marks == {1: True}


class _Agrees:
    """A second recogniser with nothing to add, that counts what it is asked to hear."""

    def __init__(self):
        self.seconds = []

    def hear(self, clip):
        self.seconds.append(len(clip) / SR)
        return np.zeros((0, 1)), []


def _finish(client, pcm, **span):
    with client.websocket_connect("/api/v1/sessions/stream") as ws:
        _hello(ws, **span)
        for frame in _frames(pcm):
            ws.send_bytes(frame)
        ws.send_text(json.dumps({"type": "finish"}))
        while True:
            message = json.loads(ws.receive_text())
            if message["type"] in ("result", "error"):
                return message


def test_finished_ayat_are_heard_while_the_reciter_goes_on(socket, monkeypatch):
    """So that stopping after 30 ayat does not begin a minute of listening."""
    client, _saved = socket
    pcm = _pcm16([(112, a) for a in range(1, 5)] + [(113, a) for a in range(1, 6)] + [(114, a) for a in range(1, 7)])
    during, after = [], []
    review = live.second_opinion.review

    def watched(listener, samples, results, only=None):
        if isinstance(listener, live.Remembering):
            before = len(agrees.seconds)
            out = review(listener, samples, results, only)
            (after if only is None else during).append(len(agrees.seconds) - before)
            return out
        return results                                 # the live marks are not what is counted

    monkeypatch.setattr(live.second_opinion, "review", watched)
    client.app.state.second_listener = agrees = _Agrees()
    result = _finish(client, pcm, surah_number=112, from_ayah=1, end_surah=114)
    assert result["type"] == "result" and result["reached_surah"] == 114
    assert sum(during) > 0 and len(after) == 1
    assert len(agrees.seconds) == sum(during) + after[0] == 4 + 5 + 6      # every ayah, once


def test_an_unclear_recording_is_judged_without_uploading_it(socket, monkeypatch):
    """The server has all of it already. It used to refuse, and the phone then
    sent the whole recording again to be decoded from the start, twice."""
    client, saved = socket
    monkeypatch.setattr(live, "StreamingQualityTracker", lambda rate: type("Unclear", (), {
        "add": lambda self, samples: None,
        "report": lambda self: type("Report", (), {
            "usable": True, "needs_second_pass": True, "to_dict": lambda self: {"status": "degraded"}})()})())
    client.app.state.second_listener = _Agrees()
    result = _finish(client, _pcm16([(112, a) for a in range(1, 5)]), surah_number=112, from_ayah=1)
    assert result["type"] == "result", result
    assert result["enhancement"]["used"] is True and saved[0]["audio_quality"] == {"status": "degraded"}


def test_a_recording_without_the_passage_is_not_stored(service, socket):
    """Noise used to be stored as a recitation of 0%, and shown as one without a mistake."""
    rng = np.random.default_rng(1)
    noise = (rng.normal(0, 0.05, 4 * SR).clip(-1, 1) * 32767).astype("<i2").tobytes()
    with pytest.raises(UnusableAudioError):
        record_session("uid-1", [r for r in service.analyze_span(_wav(noise), 112, 1, 112, None) if not r.recited],
                       surah_number=112, from_ayah=1, qari_id=QARI)
