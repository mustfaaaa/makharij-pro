"""Have a second recogniser listen to every word before the learner is told.

The first recogniser errs both ways. It mishears correct words, and it writes the
verse it knows where something else was said: a learner who read ten ayat with
madds and vowels wrong on purpose was given 100%. So every word is heard again
by a recogniser built differently (second_listener), and three things are asked:

* Which letters were said? A word the first one flags for its letters is weighed
  by a small logistic model: how strongly the second one's audio scores argue for
  a different sound, against what the first one heard. The flag is withdrawn if the
  mistake is not backed. The model was fitted on learners' clips labelled right or
  wrong (ml/train/fit_word_verifier.py, which uses the features defined here).
* Was another vowel said, or a letter it is easily confused with, that the first
  one did not notice? Only where the audio argues strongly for it, the second one
  wrote it down too, and the sounds on both sides were heard as written, which a
  mishearing seldom leaves intact.
* Was each madd, ghunnah, ikhfa, idgham and shaddah held long enough, and was no
  ghunnah made where there is none (عَذَابٌ أَلِيمٌ)? Measured (held_sounds), not read. That model knows nothing of lengths, so it has no say
  here: it used to withdraw every flag for a madd or shaddah that was cut short.

What only the second one noticed is shown for review and lowers no score; what both
noticed counts. Anything that cannot be checked stays as it was.
"""
from __future__ import annotations

import json
import logging
import math
from functools import lru_cache
from dataclasses import dataclass
from itertools import groupby
from pathlib import Path

import numpy as np

from . import held_sounds, letter_evidence, tajweed_diff
from .second_listener import MAX_SECONDS, SAMPLE_RATE
from .verdict_policy import CONFIRMED_ERROR, NEEDS_REVIEW

logger = logging.getLogger(__name__)

WEIGHTS_PATH = Path(__file__).resolve().parent / "data" / "word_verifier.json"
# Which sounds the second recogniser may report by itself, and the evidence it takes
# (letter_evidence, in nats). On 3,903 correctly recited words of 40 Qaris this
# reports none, and on 2,126 words of Al-Baqarah one; ml/eval/README.md has the
# learners' and what it catches. Other letters (ط as ت, ص as س, د as ت) it mishears
# too often on correct learners.
VOWEL_BAR, LETTER_BAR, NEIGHBOUR_MOST = 8.0, 6.0, 2.0
TOLD_APART = frozenset(pair for a, b in ("ءع", "هح", "كق") for pair in ((a, b), (b, a)))
_LENGTHS = tajweed_diff.HUMS | {tajweed_diff.MADD, tajweed_diff.SHADDAH}
_LETTERS = ["", *letter_evidence.UNITS]
# A passage cut from a longer recording begins and ends in the quietest moment
# within this long of its first and last word. A word's time is that of its first
# *recognised* sound: a fixed 0.3 s before it cut off the very letters that had
# been missed, and so confirmed they were missing.
REACH_SEC = 1.5

FEATURES = [
    "main_letters",          # letters the main recogniser heard differently
    "main_vowels",           # vowels it heard differently
    "main_flag",             # it flagged the word
    "main_length_flag",      # ... for a length or a doubling
    "main_extra",            # sounds it heard that the text does not have
    "letter_evidence",       # strongest evidence, from the second one, for another letter
    "vowel_evidence",        # ... for another vowel
    "second_extra",
    "second_differs",        # sounds the second one heard differently
    "evidence_where_main_differs",
    "backed",                # sounds the main one heard differently, with evidence for it
    "same_sound",            # ... where the second one's best alternative is that very sound
    "same_sound_backed",
]


def _align(heard: list[int], expected: list[int]) -> tuple[list[int], list[int]]:
    """For each expected unit: the unit heard there (0 = none), and how many
    extra units were heard right after it."""
    kind = letter_evidence._KIND.tolist()
    n, k = len(heard), len(expected)
    cost = [[float(j) for j in range(k + 1)]] + [[float(i)] + [0.0] * k for i in range(1, n + 1)]

    def swap(a, b):
        return 0.0 if a == b else 1.0 if (kind[a] == 1) == (kind[b] == 1) else 1.8

    for i in range(1, n + 1):
        above, row = cost[i - 1], cost[i]
        for j in range(1, k + 1):
            row[j] = min(above[j] + 1, row[j - 1] + 1, above[j - 1] + swap(heard[i - 1], expected[j - 1]))
    there, extra = [0] * k, [0] * k
    i, j = n, k
    while i or j:
        if i and j and abs(cost[i][j] - cost[i - 1][j - 1] - swap(heard[i - 1], expected[j - 1])) < 1e-9:
            there[j - 1] = heard[i - 1]
            i, j = i - 1, j - 1
        elif i and abs(cost[i][j] - cost[i - 1][j] - 1) < 1e-9:
            extra[max(j - 1, 0)] += 1
            i -= 1
        else:
            j -= 1
    return there, extra


def features(words: list, sounds: np.ndarray, found: list | None = None) -> dict[int, list[float]]:
    """FEATURES for each word of a passage, by its position in [words].

    [words]: the passage's results from the main recogniser, in order.
    [sounds]: what the second recogniser heard in the passage's audio.
    [found]: letter_evidence.evidence of the two, if already worked out.
    """
    units, owners = letter_evidence.sounds([w.expected_phonemes for w in words])
    if len(units) < 2:
        return {}
    expected, owner = np.array(units), np.array(owners)
    kind = letter_evidence._KIND[expected]
    heard, _ = letter_evidence.sounds(["".join(w.predicted_phonemes for w in words)])
    main, main_extra = (np.array(a) for a in _align(heard, units))
    differs = main != expected
    if units[0] == letter_evidence.sounds(["ء"])[0][0]:
        differs[0] &= main[0] != 0                   # an opening hamza may go unheard
    if kind[-1] == 3:
        differs[-1] = False                          # stopping drops the last short vowel
    second_heard = [int(u) for u, _ in groupby(b for b in sounds.argmax(1) if b)]
    second, second_extra = (np.array(a) for a in _align(second_heard, units))
    found = found or letter_evidence.evidence(sounds, units)
    evidence = np.array([e for e, _ in found])
    alternative = np.array([a for _, a in found])
    letters = kind == 1

    def strongest(mask) -> float:
        return float(np.clip(evidence[mask].max(), -4, 12)) if mask.any() else -4.0

    def count(mask, most) -> float:
        return min(float(most), float(mask.sum()))

    out = {}
    for index in sorted(set(owners)):
        here, word = owner == index, words[index]
        flagged = word.recited and not word.correct
        off = here & differs
        same = off & (alternative == main)
        out[index] = [
            count(off & letters, 3), count(off & ~letters, 3), float(flagged),
            float(flagged and word.error_type in _LENGTHS),
            min(3.0, float(main_extra[here].sum())),
            strongest(here & letters), strongest(here & ~letters),
            min(3.0, float(second_extra[here].sum())), count(here & (second != expected), 4),
            strongest(off), count(off & (evidence > 0), 3),
            count(same, 2), count(same & (evidence > 0), 2),
        ]
    return out


@lru_cache(maxsize=1)
def _verifier() -> dict:
    model = json.loads(WEIGHTS_PATH.read_text(encoding="utf-8"))
    if model["features"] != FEATURES:
        raise ValueError("word_verifier.json was fitted for other features; run ml/train/fit_word_verifier.py")
    return model


def probability(values: list[float], model: dict | None = None) -> float:
    """How likely a word with these features holds a real letter mistake."""
    model = model or _verifier()
    z = model["bias"] + sum(w * (v - m) / s for w, v, m, s in
                            zip(model["weights"], values, model["mean"], model["scale"]))
    return 1.0 / (1.0 + math.exp(-max(-30.0, min(30.0, z))))


def _quietest(samples: np.ndarray, start: float, end: float) -> float:
    """The time of the quietest 60 ms between two moments."""
    size, step = int(0.06 * SAMPLE_RATE), int(0.02 * SAMPLE_RATE)
    first, last = int(start * SAMPLE_RATE), int(end * SAMPLE_RATE)
    piece = np.asarray(samples[first:last], dtype=np.float64)
    if len(piece) < 2 * size:
        return (start + end) / 2
    energy = np.cumsum(np.r_[0.0, piece ** 2])
    at = np.arange(0, len(piece) - size, step)
    return (first + int(at[np.argmin(energy[at + size] - energy[at])]) + size / 2) / SAMPLE_RATE


def passages(results: list, samples: np.ndarray) -> list[tuple[list, float, float]]:
    """The stretches to hear again: (words, from second, to second).

    One per ayah. An ayah longer than the second recogniser can take is cut into
    as many words as fit, then as many of the rest, and so on; the last of them
    may begin with words of the one before.
    """
    duration = len(samples) / SAMPLE_RATE
    recited = [r for r in results if r.recited and r.expected_phonemes]
    out = []

    def edges(words):
        """Where to cut [words], recited first and last, out of the recording."""
        first, last = recited.index(words[0]), recited.index(words[-1])
        start = end = None
        if first:
            begins = words[0].start_sec
            start = _quietest(samples, max(recited[first - 1].end_sec, begins - REACH_SEC), begins)
        if last + 1 < len(recited):
            ends = words[-1].end_sec
            end = _quietest(samples, ends, min(recited[last + 1].start_sec, ends + REACH_SEC))
        elif words[-1].followed_at_sec is not None:
            ends = words[-1].end_sec                 # the reciter read on past the passage
            end = _quietest(samples, ends, min(words[-1].followed_at_sec, ends + REACH_SEC))
        return 0.0 if start is None else start, duration if end is None else end

    for key, group in groupby(results, key=lambda r: (r.surah_number, r.ayah_number)):
        words = [w for w in group if w.expected_phonemes]
        heard = [i for i, w in enumerate(words) if w.recited]
        if not heard:
            continue
        words = words[heard[0]:heard[-1] + 1]
        start, end = edges(words)
        if end - start <= MAX_SECONDS:
            out.append((words, start, end))
            continue
        left = [i for i, w in enumerate(words) if w.recited]
        while left:
            lo = hi = left[0]

            def span(a, b):
                return edges([w for w in words[a:b + 1] if w.recited])

            for before, after in ((0, 1), (1, 0)):   # widen while it fits: on first, then back
                while lo - before >= 0 and hi + after < len(words):
                    s, e = span(lo - before, hi + after)
                    if e - s > MAX_SECONDS or hi - lo >= 24:
                        break
                    lo, hi = lo - before, hi + after
            s, e = span(lo, hi)
            out.append((words[lo:hi + 1], s, e))
            left = [i for i in left if i > hi]
    return out


def _withdraw(result) -> None:
    result.correct = True
    result.error_type = None
    result.explanation = None
    result.review_status = None
    result.evidence_count = 0
    result.duration_evidence = None


def review(listener, samples: np.ndarray, results: list, only: set | None = None) -> list:
    """Withdraw the flags in [results] that the second recogniser does not back, and
    report the mistakes that only it noticed.

    [samples]: the 16 kHz mono recording [results] came from, float or 16-bit.
    [only]: (surah, ayah, word index) of the words that matter, when not all do.
    """
    if listener is None:
        return results
    wanted = results if only is None else [
        r for r in results if (r.surah_number, r.ayah_number, r.word_index) in only]
    ayahs = {(r.surah_number, r.ayah_number) for r in wanted if r.recited and r.expected_phonemes}
    if not ayahs:
        return results
    judged: set[int] = set()
    try:
        for words, start, end in passages(results, samples):
            if (words[0].surah_number, words[0].ayah_number) not in ayahs:
                continue
            clip = samples[int(start * SAMPLE_RATE):int(end * SAMPLE_RATE)][:int(MAX_SECONDS * SAMPLE_RATE)]
            if len(clip) < SAMPLE_RATE // 4:
                continue
            if clip.dtype == np.int16:
                clip = clip.astype(np.float32) / 32768.0
            _review_passage(listener, clip, words, judged)
    except Exception:
        # The first verdict stands; an extra check must never lose a result.
        logger.exception("Second opinion failed")
    return results


@dataclass
class Fault:
    """A mistake the second recogniser noticed in a word."""
    error_type: str
    explanation: str
    both: bool                       # the first one heard it as well
    record: dict | None = None       # the measurement, for a length


def _other_sounds(words: list, units: list[int], owners: list[int], found: list, runs: list) -> dict[int, list[Fault]]:
    """The vowels and letters said as another, by position in [words]."""
    main, _ = _align(letter_evidence.sounds(["".join(w.predicted_phonemes for w in words)])[0], units)
    wrote, _ = _align(letter_evidence.sounds(["".join(r.symbol for r in runs)])[0], units)
    # A vowel whose noon merges into a following ي or و is said through the nose, and
    # sounds like another: غِشَٰوَةٌ وَلَهُمْ came out with a zabar for five Qaris of eight.
    nasal = {i for i, w in enumerate(words) if len(w.expected_phonemes) > 2 and w.expected_phonemes[:3] in ("ييي", "ووو")}
    out: dict[int, list[Fault]] = {}
    for i in range(1, len(units) - 1):           # a clip's first and last sound may be cut
        value, other = found[i]
        if letter_evidence._KIND[units[i]] == 2 and not other and value > VOWEL_BAR and main[i] == wrote[i] == 0:
            word = words[owners[i]].display_word         # neither heard the madd at all
            out.setdefault(owners[i], []).append(Fault(
                tajweed_diff.MADD, f"“{word}” has a madd on “{_LETTERS[units[i]]}”. It came through as a short "
                f"vowel — listen back and compare.", True))
            continue
        if not other or wrote[i] != other or max(found[i - 1][0], found[i + 1][0]) >= NEIGHBOUR_MOST:
            continue
        meant, said, word = _LETTERS[units[i]], _LETTERS[other], words[owners[i]].display_word
        vowel = meant in letter_evidence.SHORT_VOWELS
        if vowel and owners[i + 1] != owners[i] and owners[i + 1] in nasal:
            continue
        if vowel and value > VOWEL_BAR:
            letter = _LETTERS[units[i - 1]]
            fault = Fault(tajweed_diff.HARAKAT, f"In “{word}”, the vowel on “{letter}” sounded like "
                          f"{_VOWEL_NAMES[said]} instead of {_VOWEL_NAMES[meant]} — listen back and compare.",
                          main[i] != units[i])
        elif (meant, said) in TOLD_APART and value > LETTER_BAR:
            fault = Fault(tajweed_diff.MAKHRAJ, f"In “{word}”, “{meant}” sounded closer to “{said}” — listen "
                          f"back and check its articulation point (makhraj).", main[i] != units[i])
        else:
            continue
        out.setdefault(owners[i], []).append(fault)
    return out


_VOWEL_NAMES = {"َ": "fatha (zabar)", "ِ": "kasra (zer)", "ُ": "damma (pesh)"}


def _review_passage(listener, clip: np.ndarray, words: list, judged: set[int]) -> None:
    """[judged]: ids of the words already judged in an overlapping passage; added to."""
    sounds, runs = listener.hear(clip)
    measured: dict[int, list] = {}
    for held in held_sounds.measure(runs, [(w.display_word, w.expected_phonemes) for w in words],
                                    held_sounds.low_levels(clip)):
        measured.setdefault(held.word, []).append(held)
    units, owners = letter_evidence.sounds([w.expected_phonemes for w in words])
    found = letter_evidence.evidence(sounds, units) if len(units) > 1 else []
    others = _other_sounds(words, units, owners, found, runs)
    values = features(words, sounds, found)
    for i, word in enumerate(words):
        if word.recited and id(word) not in judged:
            judged.add(id(word))
            _judge(word, measured.get(i, []), others.get(i, []), values.get(i))


def _judge(word, held: list, others: list[Fault], values: list[float] | None) -> None:
    """[held]: every sound of the word that must be held and was timed. [others]: sounds
    said as another. [values]: the word's FEATURES."""
    flag = None if word.correct else word.error_type
    hum_added = flag == tajweed_diff.GHUNNAH and tajweed_diff.hums_too_much(
        word.expected_phonemes, word.predicted_phonemes)         # flagged for a ghunnah that is not there
    faults = list(others)
    for sound in held:
        first_agrees = hum_added if sound.rule == "clear" else not hum_added and (
            flag == sound.error_type or (flag in tajweed_diff.HUMS and sound.error_type in tajweed_diff.HUMS))
        what = held_sounds.fault(sound, first_agrees)
        if what:
            faults.append(Fault(sound.error_type, held_sounds.explain(word.display_word, sound, what),
                                first_agrees and sound.rule != "ahead",      # two counts are recited there too
                                held_sounds.record(sound, what)))
    if flag:
        kinds = tajweed_diff.HUMS if flag in tajweed_diff.HUMS else {flag}
        if any(f.both and f.error_type in kinds for f in faults):
            return                                      # both noticed it: the first one's words will do
        timed = flag in _LENGTHS and any(h.error_type in kinds and (h.rule == "clear") == hum_added for h in held)
        unbacked = flag not in tajweed_diff.HUMS and values and probability(values) < _verifier()["bar"]
        if not timed and not unbacked:
            return                                      # it stands
        _withdraw(word)                                 # held after all, or only the first one's mishearing
    if not faults:
        return
    faults.sort(key=lambda f: (not f.both, tajweed_diff.SEVERITY_ORDER.index(f.error_type)))
    worst = faults[0]
    said = list(dict.fromkeys(f.explanation for f in faults))[:tajweed_diff.MAX_REPORTED_FINDINGS]
    word.correct = False
    word.error_type, word.explanation = worst.error_type, " ".join(said)
    word.evidence_count = len(faults)
    word.duration_evidence = worst.record
    word.review_status = CONFIRMED_ERROR if worst.both else NEEDS_REVIEW
