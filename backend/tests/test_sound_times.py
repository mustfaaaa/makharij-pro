"""The times the makhraj drawing moves by: every sound once, in order, where it is heard."""
import sys
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import letter_evidence, sound_times  # noqa: E402
from app.routers import qaida, rattil  # noqa: E402
from app.second_listener import EDGE_FRAMES  # noqa: E402

FRAME = 320


class Listener:
    """Hears each sound for the frames it is given: "ق" 3, blank 2, ..."""
    def __init__(self, *spans):
        rows = [0] * EDGE_FRAMES
        for sound, frames in spans:
            rows += [letter_evidence.sounds([sound])[0][0] if sound else 0] * frames
        rows += [0] * EDGE_FRAMES
        self.probs = np.full((len(rows), len(letter_evidence.UNITS) + 1), 0.001)
        self.probs[np.arange(len(rows)), rows] = 0.95
        self.asked = 0

    def listen(self, _samples):
        self.asked += 1
        return self.probs


def clip(*loudness):
    """A clip whose frames have these loudnesses: (level, frames), ..."""
    return np.concatenate([np.full(n * FRAME, level, dtype=np.float32) for level, n in loudness])


def test_each_letter_has_its_beginning_its_vowel_and_its_end():
    heard = Listener(("", 5), ("ق", 3), ("ُ", 4), ("", 2), ("ل", 6))
    found = sound_times.sounds(heard, clip((0.3, 20)), ["قُ", "ل"])
    assert found == [
        {"word": 0, "letter": "ق", "at": 0.1, "vowel_at": 0.16, "end": 0.28},
        {"word": 1, "letter": "ل", "at": 0.28, "vowel_at": None, "end": 0.4}]


def test_a_long_vowel_is_one_with_its_letter_and_a_letter_repeated_is_said_twice():
    heard = Listener(("ل", 2), ("َ", 2), ("ا", 10), ("ل", 2), ("ُ", 4))
    found = sound_times.sounds(heard, clip((0.3, 20)), ["لَاا", "لُ"])
    assert [(s["at"], s["vowel_at"], s["end"]) for s in found] == [(0.0, 0.04, 0.28), (0.28, 0.32, 0.4)]


def test_a_sound_ends_where_the_voice_does_and_not_at_the_next_sound():
    heard = Listener(("ب", 2), ("َ", 5), ("", 23), ("ب", 2), ("ِ", 8))
    found = sound_times.sounds(heard, clip((0.3, 7), (0.0, 23), (0.3, 10)), ["بَبِ"])
    assert [(s["at"], s["end"]) for s in found] == [(0.0, 0.14), (0.6, 0.8)]


def test_a_sound_heard_as_another_still_has_a_place():
    heard = Listener(("ق", 3), ("َ", 4), ("س", 4), ("ِ", 4))
    assert [s["letter"] for s in sound_times.sounds(heard, clip((0.3, 15)), ["قَصِ"])] == ["ق", "ص"]


def test_no_room_or_nothing_to_say_gives_no_times():
    assert sound_times.sounds(Listener(("ق", 1)), clip((0.3, 1)), ["قُلقُل"]) == []
    assert sound_times.sounds(Listener(("ق", 5)), clip((0.3, 5)), ["", ""]) == []


# ── the routes ───────────────────────────────────────────────────────────────

class Service:
    """Surah 2 has two ayat: 1 is the Basmala and three words, 2 twenty with a pause mark after nine."""
    def ayah_count(self, surah):
        return 2

    def _range_words(self, surah, from_ayah, to_ayah):
        if from_ayah == 1:
            return [(1, i, f"b{i}", "بِس") for i in range(4)] * (surah != 1) + [(1, i, f"1.{i}", "قُ") for i in range(3)]
        return [(2, i, f"2.{i}", "" if i == 9 else "قُ") for i in range(20)]


@pytest.fixture
def http():
    app = FastAPI()
    app.include_router(rattil.router)
    app.include_router(qaida.router)
    asked = []
    wav = __import__("io").BytesIO()
    __import__("soundfile").write(wav, clip((0.3, 200)), 16000, format="WAV")

    def word_wav(*place):
        asked.append(place)
        return wav.getvalue()

    app.state.phoneme_analysis_service = Service()
    app.state.reference_words = SimpleNamespace(fetch=lambda *_: True, word_wav=word_wav)
    app.state.sound_times = sound_times.SoundTimes(Listener(*[("ق", 4), ("ُ", 4)] * 20))
    app.state.qaida_check = SimpleNamespace(knows=lambda item: item == "harakaat-qaaf", sounds=lambda item: "قَقِقُ")
    app.state.qaida_audio = SimpleNamespace(samples=lambda item: clip((0.3, 200)))
    client = TestClient(app)
    client.asked = asked
    return client


def test_an_ayah_is_given_in_parts_that_end_at_a_pause(http):
    first = http.get("/rattil/sounds?surah=2&ayah=2&qari_id=alafasy").json()
    assert (first["first"], len(first["words"]), first["next"], first["ayah_count"]) == (0, 10, 10, 2)
    second = http.get("/rattil/sounds?surah=2&ayah=2&qari_id=alafasy&word_index=10").json()
    assert (second["words"][0], len(second["words"]), second["next"]) == ("2.10", 10, None)
    assert http.asked == [("alafasy", 2, 2, 0, 10), ("alafasy", 2, 2, 10, 10)]


def test_one_word_is_timed_once_and_counted_as_the_app_shows_it(http):
    path = "/rattil/sounds?surah=2&ayah=1&word_index=5&word_count=1&index_base=display"
    assert http.get(path).json()["words"] == http.get(path).json()["words"] == ["1.1"]
    assert len(http.asked) == 1 and http.app.state.sound_times._listener.asked == 1
    basmala = http.get("/rattil/sounds?surah=2&ayah=1&word_index=1&word_count=1&index_base=display").json()
    assert (basmala["surah"], basmala["ayah"], basmala["first"]) == (1, 1, 1)


def test_a_place_that_is_not_there_is_not_found(http):
    assert http.get("/rattil/sounds?surah=2&ayah=3").status_code == 404
    assert http.get("/rattil/sounds?surah=2&ayah=2&word_index=20").status_code == 404
    assert http.get("/rattil/sounds?surah=2&ayah=2&word_count=13").status_code == 400
    http.app.state.sound_times = None
    assert http.get("/rattil/sounds?surah=2&ayah=2").status_code == 503


def test_an_item_of_the_qaida_is_timed_too_and_an_unknown_one_is_empty(http):
    assert [s["letter"] for s in http.get("/qaida/sounds?item_id=harakaat-qaaf").json()["sounds"]] == ["ق"] * 3
    assert http.get("/qaida/sounds?item_id=other").json() == {"sounds": []}
