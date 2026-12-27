"""What the app is told by the teacher and the examiner, with the models stubbed out."""
import io
import sys
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
from fastapi import FastAPI
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import one_word  # noqa: E402
from app.auth import get_current_uid  # noqa: E402
from app.routers import coach, sessions  # noqa: E402
from tests.test_examiner import Listener, Service  # noqa: E402


def wav(seconds=1.0, level=0.3):
    t = np.arange(int(16000 * seconds)) / 16000
    speech = level * np.sin(2 * np.pi * 220 * t) * (0.5 + 0.5 * np.sin(2 * np.pi * 3 * t))
    buffer = io.BytesIO()
    sf.write(buffer, speech.astype(np.float32), 16000, format="WAV")
    return {"audio": ("take.wav", buffer.getvalue(), "audio/wav")}


@pytest.fixture
def client(monkeypatch):
    kept = []
    monkeypatch.setattr(coach.firestore_service, "fetch_sessions", lambda uid, limit=None: [])
    monkeypatch.setattr(coach.firestore_service, "words_put_right", lambda uid: {})
    monkeypatch.setattr(coach.firestore_service, "put_word_right", lambda uid, key: kept.append((uid, key)))
    app = FastAPI()
    app.include_router(coach.router)
    app.dependency_overrides[get_current_uid] = lambda: "learner"
    app.state.phoneme_analysis_service = Service()
    app.state.second_listener = Listener("قُل" * 6)
    app.state.one_word = lambda surah, ayah, index, take, again: one_word.Judged(one_word.RIGHT)
    with TestClient(app) as test_client:
        test_client.kept = kept
        yield test_client


WORD = {"surah": 2, "ayah": 2, "word_index": 1}


def test_a_word_said_right_is_remembered(client):
    answer = client.post("/rattil/teacher/word", data=WORD, files=wav()).json()
    assert answer["outcome"] == "right"
    assert client.kept == [("learner", "2:2:1")]


def test_a_word_not_right_yet_says_why_and_is_not_remembered(client):
    client.app.state.one_word = lambda *_: one_word.Judged(one_word.NOT_YET, "makhraj", "ق", "ك", "ق was heard as ك.")
    answer = client.post("/rattil/teacher/word", data=WORD, files=wav()).json()
    assert answer == {"outcome": "not_yet", "message": "ق was heard as ك.", "rule": "makhraj", "sound": "ق", "said": "ك"}
    assert client.kept == []


def test_silence_is_not_a_verdict(client):
    client.app.state.one_word = lambda *_: pytest.fail("judged a silent take")
    answer = client.post("/rattil/teacher/word", data=WORD, files=wav(level=0.0)).json()
    assert answer["outcome"] == "not_heard" and answer["message"]


def test_a_take_far_longer_than_a_word_is_sent_back(client):
    assert client.post("/rattil/teacher/word", data=WORD, files=wav(13)).json()["outcome"] == "not_heard"


def test_a_place_that_does_not_exist_is_a_404(client):
    assert client.post("/rattil/teacher/word", data={**WORD, "ayah": 9}, files=wav()).status_code == 404


def test_the_examiner_asks_and_marks_every_word(client):
    question = client.get("/rattil/examiner/question", params={"surah": 2}).json()
    assert question["total"] == 1
    rest = question["question"]["rest"]
    assert rest["ayah"] == 2 and rest["first"] + len(rest["words"]) == 6
    answer = client.post("/rattil/examiner/answer", files=wav(),
                         data={"surah": 2, "ayah": 2, "first": rest["first"], "count": len(rest["words"])}).json()
    assert answer["heard"] and {w["outcome"] for w in answer["words"]} == {"said"}
    assert client.get("/rattil/examiner/question", params={"surah": 2, "asked": "2"}).json()["question"] is None


def test_words_that_are_not_there_are_a_404(client):
    data = {"surah": 2, "ayah": 2, "first": 3, "count": 9}
    assert client.post("/rattil/examiner/answer", files=wav(), data=data).status_code == 404


def test_a_lesson_for_one_letter(client, monkeypatch):
    word = {"surah": 1, "ayah": 6, "word_index": 1, "word": "ٱلصِّرَٰطَ", "letter": "ص"}
    monkeypatch.setattr(coach.teacher, "word_with", lambda service, letter, *_: word if letter == "ص" else None)
    assert client.get("/rattil/teacher/lesson", params={"letter": "ص"}).json()["words"] == [word]
    assert client.get("/rattil/teacher/lesson", params={"letter": "ظ"}).json()["words"] == []
    assert client.get("/rattil/teacher/lesson", params={"letter": "صس"}).status_code == 404


def test_both_need_an_account():
    app = FastAPI()
    app.include_router(coach.router)
    with TestClient(app) as anyone:
        assert anyone.get("/rattil/teacher/lesson").status_code == 401
        assert anyone.get("/rattil/examiner/question", params={"surah": 2}).status_code == 401


@pytest.mark.parametrize("judged, recited, correct", [
    (one_word.Judged(one_word.RIGHT), True, True),
    (one_word.Judged(one_word.NOT_YET, "madd", explanation="short"), True, False),
    (one_word.Judged(one_word.UNSURE), False, False),
    (one_word.Judged(one_word.ANOTHER), False, False),
])
def test_a_flagged_word_tried_again_from_the_result_is_judged_by_itself(judged, recited, correct):
    class Judge:
        def __call__(self, surah, ayah, index, take, again):
            assert again and (surah, ayah, index) == (2, 2, 1)
            return judged

        def word(self, *_):
            return "word"

    [result], quality, _ = sessions._judge_one_word(Judge(), wav()["audio"][1], 2, 2, 1)
    assert (result.recited, result.correct, result.display_word) == (recited, correct, "word")
    assert result.error_type == judged.rule and quality
