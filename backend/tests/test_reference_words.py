"""The Qari's word beside the learner's, for any ayah of the Quran.

"Hear the Qari" vanished when it was pressed on Al-Baqarah: only fifteen short
surahs had recordings. Others are now fetched when asked for. No test here uses
the internet: a small server stands in for the recordings' source.
"""
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from types import SimpleNamespace

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app import reference_words
from app.quran_metadata import SURAH_AYAH_COUNTS
from app.reference_words import RECITATIONS_DIR, ReferenceWordAudio
from app.routers import rattil

MP3 = (RECITATIONS_DIR / "alafasy" / "001002.mp3").read_bytes()


class Service:
    """Al-Baqarah 2:2 begins ذَٰلِكَ ٱلْكِتَٰبُ لَا رَيْبَ ۛ: its fifth "word" is a pause mark."""

    def __init__(self):
        self.analysed = 0

    def ayah_count(self, surah):
        return {2: 286}.get(surah, SURAH_AYAH_COUNTS.get(surah, 0))

    def analyze_range(self, audio, surah, first, last):
        self.analysed += 1
        # The fourth word is merged into the one after the pause mark.
        shown, silent, untimed = 7, {4}, {3, 4}
        if first == 1 and surah != 1:           # the Basmala is shown, and not said
            shown, silent, untimed = 8, set(), {0, 1, 2, 3}
        return [SimpleNamespace(display_word=str(i), recited=i not in untimed, start_sec=i * 0.5,
                                end_sec=i * 0.5 + 0.4, expected_phonemes="" if i in silent else "بَ")
                for i in range(shown)]


@pytest.fixture
def source(monkeypatch):
    asked = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            asked.append(self.path)
            found = self.path != "/Alafasy_64kbps/002003.mp3"
            self.send_response(200)          # some hosts answer a missing file with a page
            self.end_headers()
            self.wfile.write(MP3 if found else b"<html>not here</html>")

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(reference_words, "SOURCE",
                        f"http://127.0.0.1:{server.server_port}/{{folder}}/{{surah:03d}}{{ayah:03d}}.mp3")
    yield asked
    server.shutdown()


@pytest.fixture
def words(tmp_path):
    return ReferenceWordAudio(Service(), cache_path=tmp_path / "held.json", fetched_dir=tmp_path / "fetched")


@pytest.fixture
def http(words):
    app = FastAPI()
    app.include_router(rattil.router, prefix="/api/v1")
    app.state.reference_words = words
    return TestClient(app)


def _ask(http, surah, ayah, word=0, qari="alafasy"):
    return http.get(f"/api/v1/rattil/word?surah={surah}&ayah={ayah}&word_index={word}&qari_id={qari}")


def test_an_ayah_not_held_is_fetched_once_and_kept(http, source, words, tmp_path):
    for word in (2, 1, 2):
        response = _ask(http, 2, 4, word)
        assert response.status_code == 200 and response.content[:4] == b"RIFF"
    assert source == ["/Alafasy_64kbps/002004.mp3"]
    again = ReferenceWordAudio(words._service, cache_path=tmp_path / "held.json", fetched_dir=tmp_path / "fetched")
    assert again.word_wav("alafasy", 2, 4, 2) and words._service.analysed == 1
    assert not (tmp_path / "held.json").exists()             # the tracked file is left alone


def test_an_ayah_the_repository_holds_is_not_fetched(http, source):
    assert _ask(http, 112, 1).status_code == 200
    assert source == []


def test_a_pause_mark_does_not_shift_the_words_after_it(words, source):
    words.fetch("alafasy", 2, 2)
    assert [t["start_sec"] for t in words.timings("alafasy", 2, 2)] == [0, 0.5, 1.0, 0, 0, 2.5, 3.0]
    assert words.word_wav("alafasy", 2, 2, 4) is None and words.word_wav("alafasy", 2, 2, 5)


def test_a_word_merged_into_the_next_is_heard_with_it(words, source):
    words.fetch("alafasy", 2, 2)
    timings = words.timings("alafasy", 2, 2)
    assert words._with_the_next(timings, 3) == (1.4, 2.9)
    assert words.word_wav("alafasy", 2, 2, 3)
    assert words._with_the_next(timings[:4], 3) == (1.0, 1.4)       # nothing after it


def test_the_words_the_app_shows_and_the_qaidas_count_the_first_ayah_differently(http, source):
    """Al-Ikhlas opens with the Basmala on screen; its recording opens with "qul"."""
    def clip(surah, word, base=""):
        response = http.get(f"/api/v1/rattil/word?surah={surah}&ayah=1&word_index={word}"
                            f"&qari_id=alafasy{base}")
        assert response.status_code == 200
        return response.content

    shown = "&index_base=display"
    assert clip(112, 4, shown) == clip(112, 0) != clip(112, 1)
    assert clip(112, 2, shown) == clip(1, 2)              # the Basmala, from Al-Fatihah
    assert clip(1, 2, shown) == clip(1, 2)                # where it is an ayah of its own


@pytest.mark.parametrize("surah, ayah, qari", [
    (2, 3, "alafasy"),                 # the source has no such file
    (2, 287, "alafasy"),               # there is no such ayah
    (115, 1, "alafasy"),
    (2, 4, "../../secrets"),           # never becomes a path or an address
])
def test_what_cannot_be_had_is_said_plainly(http, source, tmp_path, surah, ayah, qari):
    assert _ask(http, surah, ayah, qari=qari).status_code == 404
    assert not list(tmp_path.rglob("*.mp3")) and not list(tmp_path.rglob("*.part"))


def test_without_internet_it_can_be_tried_again(http, monkeypatch, words):
    monkeypatch.setattr(reference_words, "SOURCE", "http://127.0.0.1:9/{folder}/{surah}{ayah}.mp3")
    assert _ask(http, 2, 5).status_code == 404
    path = words.clip_path("alafasy", 2, 5)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(MP3)
    assert _ask(http, 2, 5).status_code == 200


def test_a_whole_ayah_the_server_lacks_is_fetched_to_be_played(source, words, monkeypatch):
    """Surahs 2 to 100 are not in the repository: their links led nowhere."""
    from app.main import app
    monkeypatch.setattr(app.state, "reference_words", words, raising=False)
    client = TestClient(app)                                    # without its start: no model, no Firebase
    held = client.get("/media/recitations/alafasy/112001.mp3")
    fetched = client.get("/media/recitations/alafasy/002004.mp3", headers={"Range": "bytes=0-9"})
    assert held.status_code == 200 and held.headers["content-type"] == "audio/mpeg"
    assert fetched.status_code == 206 and len(fetched.content) == 10
    assert source == ["/Alafasy_64kbps/002004.mp3"]
    for nothing in ("alafasy/002999", "alafasy/1", "nobody/001001"):
        assert client.get(f"/media/recitations/{nothing}.mp3").status_code == 404
