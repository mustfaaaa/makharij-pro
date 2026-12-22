"""Which letters a learner said in a Qaida item, by the project's own letter model.

A recogniser trained on recitation is unsure about a letter on its own: on
speakers it had never heard, the second recogniser puts the right letter first
for about half of the single letters. It does hear the difference, though; it
was only never asked for it. So this takes what that recogniser's encoder makes
of the moment each letter is said, and asks a small model trained on single
letters (ml/qaida, qaida_letters.npz) which of the 28 it was.

An item's sounds are known, so nothing has to be guessed about where a letter
is: the sounds are laid over the take in order, any letter being allowed in a
letter's place, and the moment each begins is read off. Vowels are judged by the
recogniser alone, which is good at them.

How long a sound is held, and whether a letter is doubled, is not judged here.
"""
from __future__ import annotations

import json
import logging
import math
from collections import Counter
from dataclasses import dataclass
from itertools import groupby
from pathlib import Path

import numpy as np

from . import letter_evidence as evidence
from .second_listener import SecondListener

MODEL_PATH = Path(__file__).resolve().parent / "qaida_letters.npz"
LETTERS = evidence.CONSONANTS
PEAK = 0.6                              # a take is brought to this before it is heard

# Frames of 20 ms around the one a letter begins at: before it, on it, after it.
_WINDOWS = ((-5, -2), (-1, 1), (2, 5))
# The recogniser's own opinion counts too, but less, and never without limit.
_RECOGNISER_WEIGHT, _RECOGNISER_FLOOR = 0.3, -30.0

_LETTER = np.arange(1, len(LETTERS) + 1)
_VOWEL = np.arange(len(LETTERS) + 1, len(evidence.UNITS) + 1)
_UNIT = {c: i + 1 for i, c in enumerate(evidence.UNITS)}
_LONG = {"َ": "ا", "ِ": "ۦ", "ُ": "ۥ"}


def begins(probs: np.ndarray, units: list[int]) -> np.ndarray:
    """Frames x units: how likely each sound begins at each frame.

    Half of what a place takes is the expected sound and half any sound of its
    kind, so that a wrong letter is found where the right one should have been.
    """
    kinds = (probs[:, _LETTER].sum(1), probs[:, _VOWEL].sum(1))
    places = np.empty((len(probs), len(units) + 1))
    places[:, 0] = probs[:, 0]
    for i, unit in enumerate(units):
        places[:, i + 1] = 0.5 * probs[:, unit] + 0.5 * kinds[unit > len(LETTERS)]
    emit, reached, _, left, _ = evidence._both_ways(places, np.arange(1, len(units) + 1))
    first = reached[:-1, :-1] * emit * left[1:, 1:]
    return first / np.maximum(first.sum(0), 1e-300)


def around(inner: np.ndarray, first: np.ndarray) -> np.ndarray:
    """Units x features: the encoder's frames averaged over _WINDOWS around the
    moments each unit may begin at."""
    frames = len(inner)
    total = np.concatenate([np.zeros((1, inner.shape[1])), np.cumsum(inner, 0)])
    at = np.arange(frames)
    pooled = []
    for start, end in _WINDOWS:
        low, high = np.clip(at + start, 0, frames - 1), np.clip(at + end, 0, frames - 1) + 1
        pooled.append(first.T @ ((total[high] - total[low]) / (high - low)[:, None]))
    return np.concatenate(pooled, axis=1).astype(np.float32)


def _log_softmax(x: np.ndarray) -> np.ndarray:
    x = x - x.max(-1, keepdims=True)
    return x - np.log(np.exp(x).sum(-1, keepdims=True))


class LetterModel:
    """One hidden layer over the features of one letter; a few of them, averaged."""

    def __init__(self, path: Path = MODEL_PATH):
        with np.load(path) as saved:
            self._mean, self._scale = (saved[k].astype(np.float32) for k in ("mean", "scale"))
            self._nets = [tuple(saved[f"{k}{n}"].astype(np.float32) for k in ("in", "in_bias", "out", "out_bias"))
                          for n in range(int(saved["nets"]))]

    def scores(self, features: np.ndarray) -> np.ndarray:
        """Letters said x LETTERS: log-probabilities."""
        x = (features - self._mean) / self._scale
        return _log_softmax(np.mean([_log_softmax(np.maximum(x @ w + b, 0) @ v + c) for w, b, v, c in self._nets], 0))


@dataclass(frozen=True)
class Heard:
    """One sound of the item, and what was heard in its place."""

    sound: str          # as the item has it: a letter of LETTERS, or a short vowel
    other: str          # the likeliest other sound of its kind
    doubt: float        # how much better `other` explains the take; negative when the item's own does
    missing: float      # how much better the take is explained without it


def _letters(probs, inner, units, places, model) -> dict[int, tuple[str, float]]:
    scores = model.scores(around(inner, begins(probs, units))[places])
    at, other = [], []
    for i in places:
        neighbours = {units[i - 1] if i else 0, units[i + 1] if i + 1 < len(units) else 0}
        options = [c for c in _LETTER if c not in neighbours or c == units[i]]
        at += [i] * len(options)
        other += options
    _, _, changed = evidence.if_changed(probs, units, at, other)
    said = np.full((len(units), len(LETTERS) + 1), -np.inf)
    said[at, other] = changed
    said = np.maximum(_log_softmax(said[places][:, 1:]), _RECOGNISER_FLOOR)
    scores = scores + _RECOGNISER_WEIGHT * said
    out = {}
    for row, i in zip(scores, places):
        own = row[units[i] - 1]
        row = row.copy()
        row[units[i] - 1] = -np.inf
        best = int(np.argmax(row))
        out[i] = (LETTERS[best], float(row[best] - own))
    return out


def _vowel(probs, units, i, base) -> tuple[str, float]:
    """The likeliest other vowel at i, however long either is held."""
    after = i + 2 if i + 1 < len(units) and evidence.UNITS[units[i + 1] - 1] == _LONG[evidence.UNITS[units[i] - 1]] else i + 1
    best = {}
    for vowel, long in _LONG.items():
        forms = ([_UNIT[vowel]], [_UNIT[vowel], _UNIT[long]])
        best[vowel] = max(evidence.log_likelihood(probs, units[:i] + form + units[after:]) for form in forms)
    own = evidence.UNITS[units[i] - 1]
    other = max((v for v in best if v != own), key=best.get)
    return other, best[other] - max(best[own], base)


@dataclass(frozen=True)
class Take:
    sounds: list[Heard]
    letters: int        # how many letters the recogniser heard in all, the item's or not


def hear(listener: SecondListener, model: LetterModel, samples: np.ndarray, sounds: str) -> Take:
    """What a take says in the place of each of the item's `sounds`."""
    units, _ = evidence.sounds([sounds])
    samples = samples * (PEAK / max(float(np.abs(samples).max()), 1e-6))
    probs, inner = listener.hear_within(samples)
    base, left_out, _ = evidence.if_changed(probs, units, [], [])
    letters = _letters(probs, inner, units, [i for i, u in enumerate(units) if u <= len(LETTERS)], model)
    out = []
    for i, unit in enumerate(units):
        sound = evidence.UNITS[unit - 1]
        if i in letters:
            other, doubt = letters[i]
        elif sound in _LONG:
            other, doubt = _vowel(probs, units, i, base)
        else:                                   # the rest of a long vowel, judged with its beginning
            continue
        out.append(Heard(sound, other, doubt, float(left_out[i] - base)))
    written = [k for k, _ in groupby(u for u in probs.argmax(1) if u)]
    return Take(out, int(sum(u <= len(LETTERS) for u in written)))


# ── the verdict on a whole item ──────────────────────────────────────────────
#
# Three answers, not two. Under the first limit a sound is taken as said right,
# over the second as another one, and between them the take is asked for again:
# telling a learner that a right letter was wrong is the worst this can do. The
# limits were set on two voices kept out of training, and measured on others
# (ml/qaida/README.md).

_SAME_LETTER = (3.0, 6.0)     # the letter a drill repeats, averaged over the drill
_ONE_LETTER = (4.5, 9.0)      # a letter said once
_ONE_OF_THE_SAME = 9.0        # one of a drill's three, when the others were right: asked for again
_ONE_VOWEL = (5.0, 12.0)
# A short zer or pesh before a jazm ("إِبْ") is heard as a zabar in up to one
# right take in ten, and surely so: there it is never called wrong.
_ZABAR_BEFORE_JAZM = (12.0, math.inf)
_NOT_THERE = (9.0, 14.0)      # how much better the take is explained without the sound
_UNLIKELY_SWAP = 4.0          # more is asked for a swap nobody makes, such as qaaf for ain
_MORE_LETTERS, _MORE_RATIO = 3, 1.9     # letters beyond the item's, and as a share of them

# Letters learners do say for each other.
_CONFUSED = ("سصثش", "تطد", "هحءع", "ذزظد", "قكط", "دضظ", "خغحق", "فث", "جشزي", "رل", "نمل", "وب")

# The lessons whose items say one letter with each vowel, and the letter that
# only carries it there: the noon of a tanween, the hamzah before a jazm.
_DRILLS = {"harakaat": "", "tanween": "ن", "madda": "", "khari": "", "leen": "", "jazm": "ء", "tashdeed": "ء"}


@dataclass(frozen=True)
class Verdict:
    """right: every sound was heard. wrong: `said` was heard in the place of
    `sound`. missing: `sound` was not said. more: other letters were said too.
    unsure: `sound` could not be told."""

    outcome: str
    heard: int                 # sounds of the item that were heard
    expected: int
    sound: str = ""
    said: str = ""


_VOWEL_NAMES = {"َ": "zabar", "ِ": "zer", "ُ": "pesh"}


def named(sound: str, article: str) -> str:
    """A sound as the learner knows it: a letter, or "the zabar"."""
    return f"{article} {_VOWEL_NAMES[sound]}" if sound in _VOWEL_NAMES else sound


def in_words(verdict: Verdict) -> str:
    """What was heard instead, in a sentence for the learner."""
    sound = named(verdict.sound, "the")
    if verdict.outcome == "missing":
        return f"{sound[0].upper()}{sound[1:]} was not heard."
    return f"{sound[0].upper()}{sound[1:]} was heard as {named(verdict.said, 'a')}."


def drilled(item: str, sounds: str) -> tuple[str, str]:
    """The letter an item of a drill lesson repeats and the one that carries it;
    both "" for a name or a word."""
    lesson = item.split("-")[0]
    if lesson not in _DRILLS or "-word-" in item:
        return "", ""
    letters = [c for c in sounds if c in LETTERS]
    carrier = _DRILLS[lesson]
    own = [c for c in letters if c != carrier]
    return Counter(own or letters).most_common(1)[0][0], carrier if own else ""


def judge(take: Take, item: str, sounds: str, allowance: list[tuple[float, float]] | None = None) -> Verdict:
    """The verdict on what `hear` found in a take of `item`.

    `allowance` is how much each sound was doubted, and how much missed, in the
    Qari's own recording of the item: a learner is not held to what cannot be
    heard in his.
    """
    repeated, carrier = drilled(item, sounds)
    if allowance is None or len(allowance) != len(take.sounds):
        allowance = [(0.0, 0.0)] * len(take.sounds)
    doubts = [h.doubt - a for h, (a, _) in zip(take.sounds, allowance)]
    drill = [d for h, d in zip(take.sounds, doubts) if h.sound == repeated]
    average = float(np.mean(drill)) if len(drill) > 1 else None

    found: list[tuple[bool, float, str, Heard]] = []       # sure, how much, outcome, sound
    for h, doubt, (_, missed) in zip(take.sounds, doubts, allowance):
        gone = h.missing - missed
        if gone > _NOT_THERE[0] and h.sound != "ء":
            found.append((gone > _NOT_THERE[1], gone, "missing", h))
            continue
        if h.sound == carrier:
            continue
        if h.sound not in LETTERS:
            limits = _ZABAR_BEFORE_JAZM if carrier == "ء" and h.other == "َ" else _ONE_VOWEL
        elif h.sound == repeated and average is not None:
            if average <= _SAME_LETTER[0]:
                if doubt > _ONE_OF_THE_SAME:
                    found.append((False, doubt, "wrong", h))
                continue
            doubt, limits = average, _SAME_LETTER
        else:
            limits = _ONE_LETTER
        if doubt > limits[0]:
            likely = h.sound not in LETTERS or any(h.sound in group and h.other in group for group in _CONFUSED)
            found.append((doubt > limits[1] + (0.0 if likely else _UNLIKELY_SWAP), doubt, "wrong", h))

    expected = len(take.sounds)
    heard = expected - len(found)
    letters = sum(h.sound in LETTERS for h in take.sounds)
    more = take.letters - letters >= _MORE_LETTERS and (take.letters + 1) / (letters + 1) >= _MORE_RATIO
    if more and not any(sure for sure, *_ in found):
        return Verdict("more", heard, expected)
    if not found:
        return Verdict("right", heard, expected)
    sure, _, outcome, h = max(found, key=lambda f: f[:2])
    if not sure:
        return Verdict("unsure", heard, expected, h.sound)
    return Verdict(outcome, heard, expected, h.sound, h.other if outcome == "wrong" else "")


# ── the check the route uses ─────────────────────────────────────────────────

class QaidaCheck:
    """The letter model with every item's sounds."""

    def __init__(self, listener: SecondListener, folder: Path = MODEL_PATH.parent):
        self._listener = listener
        self._model = LetterModel(folder / MODEL_PATH.name)
        self._sounds: dict[str, str] = json.loads((folder / "qaida_sounds.json").read_text(encoding="utf-8"))
        self._allowance = json.loads((folder / "qaida_allowance.json").read_text(encoding="utf-8"))

    def knows(self, item: str) -> bool:
        return item in self._sounds

    def sounds(self, item: str) -> str:
        """What the item is said with, as the recognisers write it."""
        return self._sounds[item]

    def __call__(self, item: str, samples: np.ndarray) -> Verdict:
        sounds = self._sounds[item]
        return judge(hear(self._listener, self._model, samples, sounds), item, sounds, self._allowance.get(item))


def load(listener: SecondListener | None) -> QaidaCheck | None:
    """The check, or None on a server without the second recogniser: takes are
    then compared with the Qari's recording by sound, as before."""
    if listener is None:
        return None
    try:
        return QaidaCheck(listener)
    except Exception as exc:                      # a missing file must not stop the server
        logging.getLogger(__name__).warning("The Qaida is not checked by letters on this server: %s", exc)
        return None
