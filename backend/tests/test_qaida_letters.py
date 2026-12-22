"""The Qaida's check by the letters said (app/qaida_letters.py) and its route.

The rule everything here guards: a learner who said it right is never told it
was wrong, so a sound that cannot be told is asked for again, not scored.
"""
import io
import json
import sys
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

from app import letter_evidence, qaida_letters as ql, second_listener  # noqa: E402
from app import voice_compare as vc  # noqa: E402
from app.qaida_audio import QaidaAudio  # noqa: E402

APP = BACKEND / "app"
SOUNDS = json.loads((APP / "qaida_sounds.json").read_text(encoding="utf-8"))
ALLOWANCE = json.loads((APP / "qaida_allowance.json").read_text(encoding="utf-8"))
SAAD = "صَصِصُ"


def _take(sounds: str, letters: int | None = None, **doubts) -> ql.Take:
    """A take in which every sound was heard well, but for `at3=(other, doubt, missing)`."""
    heard = []
    for i, sound in enumerate(sounds):
        other, doubt, missing = doubts.get(f"at{i}", ("س" if sound in ql.LETTERS else "ِ", -10.0, -10.0))
        heard.append(ql.Heard(sound, other, doubt, missing))
    return ql.Take(heard, sum(s in ql.LETTERS for s in sounds) if letters is None else letters)


# ── the verdict ──────────────────────────────────────────────────────────────

def test_a_take_heard_well_is_right():
    assert ql.judge(_take(SAAD), "harakaat-saad", SAAD) == ql.Verdict("right", 6, 6)


def test_a_drills_letter_said_as_another_is_wrong_and_named():
    take = _take(SAAD, at0=("س", 9.0, 0), at2=("س", 8.0, 0), at4=("س", 7.0, 0))
    assert ql.judge(take, "harakaat-saad", SAAD) == ql.Verdict("wrong", 3, 6, "ص", "س")


def test_one_doubtful_letter_of_three_is_asked_for_again_not_called_wrong():
    verdict = ql.judge(_take(SAAD, at4=("س", 20.0, 0)), "harakaat-saad", SAAD)
    assert (verdict.outcome, verdict.sound) == ("unsure", "ص")


def test_a_swap_nobody_makes_needs_more_than_a_likely_one():
    likely, unlikely = (_take("صَاد", at0=(said, 10.0, 0)) for said in "سم")
    assert ql.judge(likely, "mufradaat-saad", "صَاد").outcome == "wrong"
    assert ql.judge(unlikely, "mufradaat-saad", "صَاد").outcome == "unsure"


def test_a_zabar_heard_before_a_jazm_is_never_called_wrong():
    sure = ("َ", 60.0, 0)
    assert ql.judge(_take("ءِب", at1=sure), "jazm-baa", "ءِب").outcome == "unsure"
    assert ql.judge(_take("بَبِبُ", at3=sure), "harakaat-baa", "بَبِبُ").outcome == "wrong"


def test_the_hamzah_that_only_carries_a_jazm_is_not_judged():
    take = _take("ءَبءِبءُب", at0=("ع", 30.0, 0), at3=("ه", 30.0, 0), at6=("ع", 30.0, 30.0))
    assert ql.judge(take, "jazm-baa", "ءَبءِبءُب").outcome == "right"


def test_a_sound_left_out_and_more_said_are_told_apart():
    assert ql.judge(_take(SAAD, at4=("س", 0, 30.0)), "harakaat-saad", SAAD).outcome == "missing"
    assert ql.judge(_take(SAAD, letters=9), "harakaat-saad", SAAD).outcome == "more"
    assert ql.judge(_take(SAAD, letters=5), "harakaat-saad", SAAD).outcome == "right"


def test_what_cannot_be_heard_in_the_qaris_own_take_is_not_held_against_a_learner():
    take = _take("صَاد", at3=("ب", 11.0, 0))
    assert ql.judge(take, "mufradaat-saad", "صَاد").outcome != "right"
    assert ql.judge(take, "mufradaat-saad", "صَاد", [(0, 0), (0, 0), (0, 0), (8.0, 0)]).outcome == "right"


def test_the_allowance_belongs_to_the_items_as_they_are_now():
    for item, allowed in ALLOWANCE.items():
        # Two of a letter running together, as in "laam meem", are one sound.
        units, _ = letter_evidence.sounds([SOUNDS[item]])
        assert len(allowed) == sum(letter_evidence.UNITS[u - 1] not in "اۦۥ" for u in units), item


def test_one_sound_changed_is_scored_as_if_worked_out_whole():
    rng = np.random.default_rng(3)
    probs = rng.dirichlet(np.full(len(letter_evidence.UNITS) + 1, 0.3), size=40)
    units = [3, 30, 7, 31, 3]
    base, left_out, replaced = letter_evidence.if_changed(probs, units, [0, 2, 4], [9, 5, 12])
    whole = letter_evidence.log_likelihood
    assert base == pytest.approx(whole(probs, units))
    assert left_out[1] == pytest.approx(whole(probs, [3, 7, 31, 3]))
    for k, changed in enumerate(([9, 30, 7, 31, 3], [3, 30, 5, 31, 3], [3, 30, 7, 31, 12])):
        assert replaced[k] == pytest.approx(whole(probs, changed))


# ── on real recordings ───────────────────────────────────────────────────────

@pytest.fixture(scope="module")
def check():
    found = ql.load(second_listener.load())
    if found is None:
        pytest.skip("the second recogniser is not installed here")
    return found


def test_the_qari_is_not_told_he_is_wrong(check):
    audio = QaidaAudio()
    outcomes = {item: check(item, audio.samples(item)).outcome for item in sorted(SOUNDS)[::11]}
    assert not {i: o for i, o in outcomes.items() if o not in ("right", "unsure")}
    assert sum(o == "right" for o in outcomes.values()) >= 0.9 * len(outcomes)


@pytest.mark.parametrize("asked, said, sound, heard", [
    ("harakaat-seen", "harakaat-saad", "س", "ص"), ("harakaat-saad", "harakaat-seen", "ص", "س"),
    ("harakaat-hhaa", "harakaat-haa", "ح", "ه"),
    ("mufradaat-qaaf", "mufradaat-kaaf", "ق", "ك")])
def test_a_letter_said_for_its_look_alike_is_found(check, asked, said, sound, heard):
    verdict = check(asked, QaidaAudio().samples(said))
    assert (verdict.outcome, verdict.sound, verdict.said) == ("wrong", sound, heard)


def test_a_swap_that_is_harder_to_hear_still_does_not_pass(check):
    assert check("harakaat-ttaa", QaidaAudio().samples("harakaat-taa")).outcome != "right"


def test_the_encoder_is_read_without_changing_what_is_heard(check):
    ear, samples = check._listener, QaidaAudio().samples("mufradaat-meem")
    probs, inner = ear.hear_within(samples)
    assert len(probs) == len(inner) and inner.shape[1] == 1024
    assert np.allclose(probs.sum(1), 1, atol=1e-3)


# ── the route ────────────────────────────────────────────────────────────────

class _Check:
    def __init__(self, verdict):
        self.verdict = verdict

    def knows(self, item):
        return True

    def __call__(self, item, samples):
        return self.verdict


@pytest.fixture
def answer():
    from fastapi.testclient import TestClient

    from app.main import app

    missing = object()
    before = {k: getattr(app.state, k, missing) for k in ("qaida_check", "phoneme_analysis_service")}

    def compare(verdict, item="harakaat-saad"):
        app.state.qaida_check = _Check(verdict)
        app.state.phoneme_analysis_service = None
        wav = io.BytesIO()
        sf.write(wav, QaidaAudio().samples(item), vc.SAMPLE_RATE, format="WAV", subtype="PCM_16")
        return TestClient(app).post("/api/v1/qaida/compare", data={"item_id": item},
                                    files={"audio": ("take.wav", wav.getvalue(), "audio/wav")}).json()
    yield compare
    for name, value in before.items():
        delattr(app.state, name) if value is missing else setattr(app.state, name, value)


def test_a_right_take_passes(answer):
    body = answer(ql.Verdict("right", 6, 6))
    assert body["passed"] and body["similarity"] == 1.0 and body["mistake"] is None
    assert body["letters"] == {"heard": 6, "expected": 6, "of": "sounds"}


@pytest.mark.parametrize("verdict, message", [
    (ql.Verdict("wrong", 3, 6, "ص", "س"), "ص was heard as س."),
    (ql.Verdict("wrong", 12, 13, "َ", "ِ"), "The zabar was heard as a zer."),
    (ql.Verdict("missing", 12, 13, "ن"), "ن was not heard.")])
def test_a_wrong_take_names_the_mistake_and_never_passes(answer, verdict, message):
    body = answer(verdict)
    assert body["compared"] and body["message"] == message
    # An app from before this reads only the share, and opens lessons by it.
    assert not body["passed"] and body["similarity"] < body["pass_mark"]


@pytest.mark.parametrize("verdict, reason", [
    (ql.Verdict("unsure", 5, 6, "ص"), "unsure"), (ql.Verdict("more", 6, 6), "more")])
def test_what_cannot_be_told_is_not_scored(answer, verdict, reason):
    body = answer(verdict)
    assert not body["compared"] and body["reason"] == reason and body["message"]
