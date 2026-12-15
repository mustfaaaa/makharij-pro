"""The Noorani Qaida's comparison with the Qari, and the routes around it.

What matters most here is honesty at the edges: a take is compared only with a
recording that exists, nothing heard means "nothing heard" rather than a low
score, and the same sound said more slowly still reads as the same sound.
"""
import io
import json
import shutil
import sys
from pathlib import Path

import librosa
import numpy as np
import pytest
import soundfile as sf

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

from app import letter_names  # noqa: E402
from app import voice_compare as vc  # noqa: E402
from app.qaida_audio import QaidaAudio  # noqa: E402

CLIPS = BACKEND / "app" / "static" / "recitations" / "alafasy"


def _load(name: str) -> np.ndarray:
    path = CLIPS / name
    if not path.exists():
        pytest.skip(f"reference clip {name} not in this checkout")
    y, _ = librosa.load(str(path), sr=vc.SAMPLE_RATE, mono=True)
    return y


def _wav(samples: np.ndarray) -> bytes:
    buffer = io.BytesIO()
    sf.write(buffer, samples, vc.SAMPLE_RATE, format="WAV", subtype="PCM_16")
    return buffer.getvalue()


# ── voice_compare ────────────────────────────────────────────────────────────

def test_a_recording_matches_itself():
    ayah = _load("112001.mp3")
    result = vc.compare(ayah, ayah)
    assert result.similarity > 0.99
    assert result.passed


def test_the_same_recitation_said_slower_still_matches():
    ayah = _load("112001.mp3")
    slower = librosa.effects.time_stretch(ayah, rate=0.8)
    assert vc.compare(ayah, slower).passed


def test_a_different_ayah_scores_lower_than_the_same_one_slower():
    ayah = _load("112001.mp3")
    slower = librosa.effects.time_stretch(ayah, rate=0.8)
    other = _load("113001.mp3")
    assert vc.compare(ayah, other).similarity < vc.compare(ayah, slower).similarity


def test_silence_is_not_a_take():
    ayah = _load("112001.mp3")
    with pytest.raises(vc.NoSpeechError):
        vc.compare(ayah, np.zeros(vc.SAMPLE_RATE, dtype=np.float32))


def test_similarity_falls_as_cost_rises():
    costs = [0.9, 1.1, 1.23, 1.3, 1.5]
    sims = [vc.similarity_from_cost(c) for c in costs]
    assert sims == sorted(sims, reverse=True)
    assert abs(vc.similarity_from_cost(vc.CALIBRATION["mid"]) - 0.5) < 1e-9


# ── QaidaAudio ───────────────────────────────────────────────────────────────

def test_only_audio_files_with_valid_ids_are_listed(tmp_path):
    (tmp_path / "mufradaat-baa.mp3").write_bytes(b"x")
    (tmp_path / "README.md").write_text("notes")
    (tmp_path / "Bad Name.mp3").write_bytes(b"x")
    assert QaidaAudio(tmp_path).available() == {"mufradaat-baa": "mufradaat-baa.mp3"}


def test_an_id_cannot_reach_outside_the_folder(tmp_path):
    audio = QaidaAudio(tmp_path / "qaida")
    (tmp_path / "secret.wav").write_bytes(b"x")
    assert audio.path("../secret") is None
    assert audio.samples("../secret") is None


# ── routes ───────────────────────────────────────────────────────────────────

@pytest.fixture
def client(tmp_path):
    from fastapi.testclient import TestClient

    from app.main import app

    ayah = _load("112001.mp3")
    (tmp_path / "mufradaat-baa.wav").write_bytes(_wav(ayah))
    previous = app.state.qaida_audio
    app.state.qaida_audio = QaidaAudio(tmp_path)
    try:
        yield TestClient(app), ayah
    finally:
        app.state.qaida_audio = previous


def test_audio_lists_what_exists_with_a_playable_url(client):
    http, _ = client
    body = http.get("/api/v1/qaida/audio").json()
    assert body["items"] == {"mufradaat-baa": "http://testserver/media/qaida/mufradaat-baa.wav"}
    assert body["pass_mark"] == vc.PASS_MARK
    assert body["word_qari"] == "abdurrahmaan_as_sudais"
    assert isinstance(body["word_ayahs"], list)


def test_word_ayahs_are_the_recitations_on_disk(tmp_path):
    from app.reference_words import ReferenceWordAudio
    folder = tmp_path / "abdurrahmaan_as_sudais"
    folder.mkdir()
    for name in ("114001.mp3", "001007.mp3", "103003.mp3", "notes.txt", "12345.mp3"):
        (folder / name).write_bytes(b"")
    words = ReferenceWordAudio(None, recitations_dir=tmp_path, cache_path=tmp_path / "cache.json")
    assert words.available_ayahs("abdurrahmaan_as_sudais") == ["1:7", "103:3", "114:1"]
    assert words.available_ayahs("nobody") == []


def test_a_take_like_the_qari_passes(client):
    http, ayah = client
    response = http.post("/api/v1/qaida/compare", data={"item_id": "mufradaat-baa"},
                         files={"audio": ("take.wav", _wav(ayah), "audio/wav")})
    body = response.json()
    assert response.status_code == 200
    assert body["compared"] and body["passed"]
    assert body["similarity"] > 0.9


def test_silence_says_nothing_was_heard_rather_than_scoring(client):
    http, _ = client
    silence = np.zeros(vc.SAMPLE_RATE, dtype=np.float32)
    body = http.post("/api/v1/qaida/compare", data={"item_id": "mufradaat-baa"},
                     files={"audio": ("take.wav", _wav(silence), "audio/wav")}).json()
    assert body["compared"] is False
    assert body["reason"] == "no_speech"
    assert body["similarity"] is None


def test_an_item_without_a_recording_is_404_not_a_score(client):
    http, ayah = client
    response = http.post("/api/v1/qaida/compare", data={"item_id": "mufradaat-taa"},
                         files={"audio": ("take.wav", _wav(ayah), "audio/wav")})
    assert response.status_code == 404
    assert "No Qari recording" in response.json()["detail"]


def test_a_reference_must_be_named(client):
    http, ayah = client
    response = http.post("/api/v1/qaida/compare",
                         files={"audio": ("take.wav", _wav(ayah), "audio/wav")})
    assert response.status_code == 400


def test_a_take_longer_than_one_item_is_refused(client):
    http, ayah = client
    long_take = np.tile(ayah, int(np.ceil(16 * vc.SAMPLE_RATE / ayah.size)))
    body = http.post("/api/v1/qaida/compare", data={"item_id": "mufradaat-baa"},
                     files={"audio": ("take.wav", _wav(long_take), "audio/wav")}).json()
    assert body["compared"] is False
    assert body["reason"] == "too_long"


def test_a_compared_take_carries_both_real_envelopes(client):
    http, ayah = client
    body = http.post("/api/v1/qaida/compare", data={"item_id": "mufradaat-baa"},
                     files={"audio": ("take.wav", _wav(ayah), "audio/wav")}).json()
    reference, attempt = body["envelopes"]["reference"], body["envelopes"]["attempt"]
    assert len(reference) == len(attempt) == 44
    assert max(reference) == 1.0 and min(reference) >= 0.0
    assert reference == attempt  # the same recording has the same shape


# ── the Muqatta'aat, checked by the letters heard ─────────────────────────────

ALM = "ءَلِفلَااااااممممِۦۦۦۦۦۦم"
ALMR = ALM + "رَاا"


def _similarity(item: str, heard: str) -> float:
    return letter_names.check(letter_names.MUQATTAAT[f"muqattaat-{item}"], heard).similarity


def test_the_right_letters_match_whoever_says_them():
    assert _similarity("alif-laam-meem", ALM) == 1.0
    # The first alif is often heard a little differently; the letters are there.
    assert _similarity("alif-laam-meem", ALM.replace("ءَ", "خَ")) >= vc.PASS_MARK
    # A heavy letter written for another, and a "haa" written short.
    assert _similarity("taa-haa", "قَااهَ") >= vc.PASS_MARK


def test_a_letter_left_out_added_or_swapped_is_not_a_match():
    assert _similarity("alif-laam-meem-raa", ALM) < vc.PASS_MARK
    assert _similarity("alif-laam-meem", ALMR) < vc.PASS_MARK
    assert _similarity("alif-laam-raa", ALMR) < vc.PASS_MARK
    assert _similarity("alif-laam-raa", ALM) < vc.PASS_MARK
    assert _similarity("taa-seen", "يَااسِۦۦۦۦۦۦن") < vc.PASS_MARK
    assert _similarity("saad", "قَااااااف") < vc.PASS_MARK
    assert _similarity("noon", "") == 0.0


class _Recogniser:
    def __init__(self, heard):
        self.heard = heard

    def decode_samples(self, samples):
        return list(self.heard), []


@pytest.fixture
def muqattaat(tmp_path):
    from fastapi.testclient import TestClient

    from app.main import app

    clip = QaidaAudio().samples("muqattaat-alif-laam-meem")
    if clip is None:
        pytest.skip("the Muqatta'aat recordings are not in this checkout")
    missing = object()
    previous = getattr(app.state, "phoneme_analysis_service", missing)

    def compare(recogniser):
        app.state.phoneme_analysis_service = recogniser
        return TestClient(app).post("/api/v1/qaida/compare", data={"item_id": "muqattaat-alif-laam-meem"},
                                    files={"audio": ("take.wav", _wav(clip), "audio/wav")}).json()
    try:
        yield compare
    finally:
        if previous is missing:
            del app.state.phoneme_analysis_service
        else:
            app.state.phoneme_analysis_service = previous


def test_the_letters_heard_decide_not_the_sound(muqattaat):
    # The very same recording: only what the recogniser hears differs.
    right = muqattaat(_Recogniser(ALM))
    assert right["passed"] and right["letters"] == {"heard": 3, "expected": 3}
    wrong = muqattaat(_Recogniser("صَاااااادڇ"))
    assert not wrong["passed"] and wrong["similarity"] < wrong["pass_mark"]
    assert len(wrong["envelopes"]["attempt"]) == 44


def test_without_the_recogniser_they_are_compared_by_sound(muqattaat):
    body = muqattaat(None)
    assert body["passed"] and body["letters"] is None


# ── the Quran words the Tajweed lessons use ──────────────────────────────────

def test_every_quran_word_item_has_a_clip(tmp_path):
    """An item the app scores but the server cannot cut locks the next lesson."""
    from app.reference_words import RECITATIONS_DIR, ReferenceWordAudio

    content = json.loads((BACKEND.parent / "frontend/assets/qaida/qaida.json").read_text(encoding="utf-8"))
    cache = tmp_path / "timings.json"
    shutil.copy(BACKEND / "models_cache" / "reference_word_timings.json", cache)
    words = ReferenceWordAudio(None, recitations_dir=RECITATIONS_DIR, cache_path=cache)
    qari = "abdurrahmaan_as_sudais"
    checked = 0
    for stage in content["stages"]:
        for lesson in stage["lessons"]:
            for item in lesson["items"]:
                place = item.get("quran")
                if item.get("audio") != "word" or not words.has(qari, place["surah"], place["ayah"]):
                    continue
                assert words.word_wav(qari, place["surah"], place["ayah"], place["word"], place["count"]), item["id"]
                checked += 1
    assert checked > 0


# ── cutting a lesson's take into items ───────────────────────────────────────

def _take(items, inner=0.25, between=2.0, sr=vc.SAMPLE_RATE):
    """Synthetic take: each item is a list of syllable lengths (s), voiced as noise bursts."""
    rng = np.random.default_rng(3)
    quiet = lambda s: rng.normal(0, 0.0005, int(s * sr)).astype(np.float32)
    parts = [quiet(0.8)]
    for k, syllables in enumerate(items):
        for j, length in enumerate(syllables):
            parts.append((rng.normal(0, 0.2, int(length * sr))).astype(np.float32))
            if j < len(syllables) - 1:
                parts.append(quiet(inner))
        parts.append(quiet(between if k < len(items) - 1 else 0.8))
    return np.concatenate(parts)


def test_a_take_is_cut_at_the_long_pauses_not_inside_items():
    from app.qaida_audio import split_take
    items = [[0.3, 0.3, 0.3], [0.4], [0.25, 0.3, 0.35], [0.5, 0.2]]
    ranges = split_take(_take(items), len(items))
    assert len(ranges) == 4
    lengths = [(b - a) / vc.SAMPLE_RATE for a, b in ranges]
    # The three-syllable items keep all three syllables.
    assert lengths[0] > 1.0 and lengths[2] > 1.0 and lengths[1] < 0.9


def test_a_take_with_too_few_pauses_is_refused():
    from app.qaida_audio import SplitError, split_take
    with pytest.raises(SplitError):
        split_take(_take([[0.3], [0.3], [0.3]]), 5)


def test_pauses_that_cannot_be_told_apart_are_refused():
    from app.qaida_audio import SplitError, split_take
    take = _take([[0.3, 0.3, 0.3], [0.3, 0.3, 0.3]], inner=0.6, between=0.7)
    with pytest.raises(SplitError):
        split_take(take, 2)


def test_the_soft_end_of_an_item_stays_in_its_clip():
    from app.qaida_audio import split_take
    sr = vc.SAMPLE_RATE
    rng = np.random.default_rng(5)
    quiet = lambda s: rng.normal(0, 0.0005, int(s * sr)).astype(np.float32)
    loud = lambda s: rng.normal(0, 0.2, int(s * sr)).astype(np.float32)
    soft = lambda s: rng.normal(0, 0.02, int(s * sr)).astype(np.float32)  # 20 dB down: a released letter
    take = np.concatenate([quiet(0.8), loud(0.3), soft(0.3), quiet(2.0), loud(0.4), quiet(0.8)])
    (a, b), _ = split_take(take, 2)
    soft_end = int((0.8 + 0.3 + 0.3) * sr)
    assert b >= soft_end


def test_a_faint_click_does_not_split_a_pause():
    from app.qaida_audio import split_take
    sr = vc.SAMPLE_RATE
    rng = np.random.default_rng(7)
    quiet = lambda s: rng.normal(0, 0.0005, int(s * sr)).astype(np.float32)
    loud = lambda s: rng.normal(0, 0.2, int(s * sr)).astype(np.float32)
    click = lambda s: rng.normal(0, 0.004, int(s * sr)).astype(np.float32)  # 34 dB down: a tap on the phone
    # A tap before the first item and another in the middle of the pause after it.
    take = np.concatenate([quiet(0.3), click(0.1), quiet(0.5), loud(0.4), quiet(1.0), click(0.08), quiet(1.0),
                           loud(0.3), quiet(0.25), loud(0.3), quiet(0.8)])
    ranges = split_take(take, 2)
    assert len(ranges) == 2
    first_start = ranges[0][0] / sr
    assert first_start > 0.6  # the tap before the item is not part of it


def test_items_whose_inner_pause_is_long_are_cut_by_counting_their_parts():
    from app.qaida_audio import SplitError, split_take
    sr = vc.SAMPLE_RATE
    rng = np.random.default_rng(9)
    quiet = lambda s: rng.normal(0, 0.0005, int(s * sr)).astype(np.float32)
    name = lambda: rng.normal(0, 0.2, int(0.4 * sr)).astype(np.float32)
    # Three two-name items ("Jeem, Zaay"); inside the last one the reciter paused
    # 1.3 s, longer than the 1.2 s after the others.
    take = np.concatenate([quiet(0.8), name(), quiet(0.3), name(), quiet(1.2),
                           name(), quiet(0.3), name(), quiet(1.2),
                           name(), quiet(1.3), name(), quiet(0.8)])
    with pytest.raises(SplitError):
        split_take(take, 3)
    ranges = split_take(take, 3, parts=[2, 2, 2])
    lengths = [(b - a) / sr for a, b in ranges]
    assert len(ranges) == 3 and lengths[2] > 2.0  # the last item keeps both of its names


def test_counting_parts_never_cuts_at_a_breath():
    from app.qaida_audio import SplitError, split_take
    take = _take([[0.3, 0.3], [0.3, 0.3]], inner=0.6, between=0.65)
    with pytest.raises(SplitError):
        split_take(take, 2, parts=[2, 2])  # 0.65 s is too short to be the pause after an item
