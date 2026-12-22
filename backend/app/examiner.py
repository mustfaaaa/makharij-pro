"""Rattil's examiner: the Qari begins, the learner goes on from memory.

What is asked here is only which words were said. How they were said is the
recitation check's business, and that check is no use for this: begun in the
middle of an ayah it lost one word in three of a Qari's own reading, and a word
left out it mostly called mispronounced.

So the sounds the second recogniser writes down are laid beside the sounds the
words should have, and each word is counted by how much of it is there. A word
that is neither clearly there nor clearly missing is said to be unclear.

Measured with ml/eval/measure_examiner.py.
"""
from __future__ import annotations

import random
from dataclasses import dataclass
from itertools import groupby

import numpy as np

from . import letter_evidence, qaida_letters, tajweed_diff
from .second_listener import MAX_SECONDS
from .tajweed_reference import basmala_prefix_len

SAID, MISSED, UNCLEAR = "said", "missed", "unclear"
_THERE, _GONE = 0.6, 0.4        # the share of a word's sounds that were heard

LONGEST_CUE = 8
LONGEST_REST = 12
MAX_TAKE_SEC = MAX_SECONDS


@dataclass(frozen=True)
class Part:
    """A run of an ayah's words. [first] counts them without the Basmala."""

    ayah: int
    first: int
    words: tuple[str, ...]


@dataclass(frozen=True)
class Question:
    surah: int
    cue: Part
    rest: Part


def ayah_words(service, surah: int, ayah: int) -> list[tuple[str, str]]:
    words = service._range_words(surah, ayah, ayah)
    return [(w[2], w[3]) for w in words[basmala_prefix_len(surah, ayah):]]


def questions(service, surah: int) -> list[Question]:
    """Every question a surah can be asked: half an ayah for the other half, or,
    where the ayah is too short to be cut, the whole of it for the next one."""
    out = []
    count = service.ayah_count(surah)
    for ayah in range(1, count + 1):
        words = [w for w, _ in ayah_words(service, surah, ayah)]
        half = min(len(words) // 2, LONGEST_CUE)
        if len(words) >= 4 and len(words) - half <= LONGEST_REST:
            out.append(Question(surah, Part(ayah, 0, tuple(words[:half])), Part(ayah, half, tuple(words[half:]))))
        elif len(words) < 4 and ayah < count:
            after = [w for w, _ in ayah_words(service, surah, ayah + 1)]
            if len(after) <= LONGEST_REST:
                out.append(Question(surah, Part(ayah, 0, tuple(words)), Part(ayah + 1, 0, tuple(after))))
    return out


def ask(service, surah: int, asked: set[int], rng: random.Random) -> Question | None:
    """A question whose answer begins in an ayah not yet asked for, or None."""
    # FLOW-RATTIL M2 [Backend]: Ayah ka pehla hissa Qari ke liye, baqi user ke liye. Jo ayah pooch
    #   li gayi woh dobara nahi.
    #   Agla: M3, examiner_screen.dart
    left = [q for q in questions(service, surah) if q.rest.ayah not in asked]
    return rng.choice(left) if left else None


def heard(listener, phonemes: list[str], take: np.ndarray) -> list[str]:
    """SAID, MISSED or UNCLEAR for each word, given how each should sound. A word
    with no sound of its own (a pause mark) is SAID."""
    # FLOW-RATTIL M4 [AI]: Har lafz ki kitni awazein sunai deen: kaafi hon to bola gaya, bohat kam
    #   hon to chhoot gaya, warna saaf nahi.
    take = take * (qaida_letters.PEAK / max(float(np.abs(take).max()), 1e-6))
    probs = listener.listen(take)
    written = [k for k, _ in groupby(probs.argmax(1)) if k]
    units, owners = letter_evidence.sounds(phonemes)
    total = np.bincount(owners, minlength=len(phonemes))
    found = np.zeros(len(phonemes))
    for i, j in tajweed_diff.align(written, units)[1]:
        if i is not None and j is not None and written[i] == units[j]:
            found[owners[j]] += 1
    whole = letter_evidence.log_likelihood(probs, units)
    out = []
    for w, n in enumerate(total):
        share = found[w] / n if n else 1.0
        if share >= _THERE:
            out.append(SAID)
            continue
        without = [u for u, o in zip(units, owners) if o != w]
        easier = not without or letter_evidence.log_likelihood(probs, without) >= whole
        out.append(MISSED if easier and share < _GONE else UNCLEAR)
    return out
