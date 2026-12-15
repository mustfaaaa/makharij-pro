"""Checks the Muqatta'aat by the letters heard, not by how the voice sounds.

``voice_compare`` measures how alike two recordings sound. On the disjoined
letters that says little about which letters were said: they are long, nearly
all "aa" and "ee", and a second voice reading the wrong ones still scored above
the pass mark most of the time. The recitation recogniser knows these openings
from the Quran and writes down the letters it hears whoever is speaking, so for
these items it is asked instead.

What is checked is that every letter is there, in order, and no other. How long
a madd is held is not judged here.

The same approach is *not* used for the single letters of the first lesson: the
recogniser was trained on recitation, and on a letter's name by itself it is
right too rarely to pass or fail a learner.
"""
from __future__ import annotations

import re
from dataclasses import dataclass

# Each letter's name as it sounds, in the form ``plain`` gives.
_NAMES = {
    "alif": "ءاليف", "laam": "لام", "meem": "ميم", "raa": "را", "saad": "صاد",
    "kaaf": "كاف", "haa": "ها", "yaa": "يا", "ain": "عاين", "taa": "طا",
    "seen": "سين", "hhaa": "حا", "qaaf": "قاف", "noon": "نون",
}

# Each item's letters. The surah and ayah are where the Quran opens with them.
MUQATTAAT: dict[str, tuple[str, ...]] = {
    "muqattaat-alif-laam-meem": ("alif", "laam", "meem"),
    "muqattaat-alif-laam-meem-saad": ("alif", "laam", "meem", "saad"),
    "muqattaat-alif-laam-raa": ("alif", "laam", "raa"),
    "muqattaat-alif-laam-meem-raa": ("alif", "laam", "meem", "raa"),
    "muqattaat-kaaf-haa-yaa-ain-saad": ("kaaf", "haa", "yaa", "ain", "saad"),
    "muqattaat-taa-haa": ("taa", "haa"),
    "muqattaat-taa-seen-meem": ("taa", "seen", "meem"),
    "muqattaat-taa-seen": ("taa", "seen"),
    "muqattaat-yaa-seen": ("yaa", "seen"),
    "muqattaat-saad": ("saad",),
    "muqattaat-haa-meem": ("hhaa", "meem"),
    "muqattaat-ain-seen-qaaf": ("ain", "seen", "qaaf"),
    "muqattaat-qaaf": ("qaaf",),
    "muqattaat-noon": ("noon",),
}

# The recogniser often writes one heavy letter for another in a letter's name
# (Taa heard as Qaaf or Daad), from a Qari too. Such a swap counts half.
_HEAVY = frozenset("طظصضقخغ")

# A letter counts as heard when more than this share of its name was.
_HEARD = 0.5

# About this many sounds that do not belong make an extra letter.
_SOUNDS_PER_LETTER = 3


@dataclass(frozen=True)
class LetterCheck:
    similarity: float  # 0..1
    heard: int  # letters of the item that were heard
    expected: int  # letters in the item
    extra: int  # letters heard that are not in the item


def plain(phonemes: str) -> str:
    """The recogniser's phonemes as bare sounds, without their lengths.

    A short vowel and its long one are the same sound here: at the end of a
    take the recogniser may write a held "haa" with only a fatha.
    """
    text = phonemes
    for mark, sound in (("ۥ", "و"), ("ۦ", "ي"), ("ں", "ن"), ("ٲ", "ا"),
                        ("\u064e", "ا"), ("\u064f", "و"), ("\u0650", "ي")):
        text = text.replace(mark, sound)
    text = re.sub("[^ء-غف-ي]", "", text)
    return re.sub(r"(.)\1+", r"\1", text)


def _expected(letters: tuple[str, ...]) -> list[tuple[str, int]]:
    """The item's sounds in order, each with the letter it belongs to."""
    sounds: list[tuple[str, int]] = []
    for index, letter in enumerate(letters):
        name = _NAMES[letter]
        # Seen's noon is merged into the Meem after it.
        if letter == "seen" and letters[index + 1:index + 2] == ("meem",):
            name = name[:-1]
        for sound in name:
            if not sounds or sounds[-1][0] != sound:
                sounds.append((sound, index))
    return sounds


def _swap_cost(a: str, b: str) -> float:
    if a == b:
        return 0.0
    return 0.5 if a in _HEAVY and b in _HEAVY else 1.0


def check(letters: tuple[str, ...], phonemes: str) -> LetterCheck:
    """How well what was heard matches the item's letters.

    The share of sounds that match, times the share of letters that were heard
    and belong there -- so a letter left out, swapped or added keeps the result
    well below a match however long the rest of the item is.
    """
    want, got = _expected(letters), plain(phonemes)
    rows, cols = len(want) + 1, len(got) + 1
    cost = [[float(i + j) if not i or not j else 0.0 for j in range(cols)] for i in range(rows)]
    for i in range(1, rows):
        for j in range(1, cols):
            cost[i][j] = min(cost[i - 1][j - 1] + _swap_cost(want[i - 1][0], got[j - 1]),
                             cost[i - 1][j] + 1, cost[i][j - 1] + 1)

    matched = [0.0] * len(letters)
    added = 0
    i, j = rows - 1, cols - 1
    while i or j:
        if i and j and cost[i][j] == cost[i - 1][j - 1] + _swap_cost(want[i - 1][0], got[j - 1]):
            matched[want[i - 1][1]] += 1 - _swap_cost(want[i - 1][0], got[j - 1])
            i, j = i - 1, j - 1
        elif i and cost[i][j] == cost[i - 1][j] + 1:
            i -= 1
        else:
            added += 1
            j -= 1

    size = [sum(1 for _, owner in want if owner == index) for index in range(len(letters))]
    heard = sum(1 for m, n in zip(matched, size) if m / n > _HEARD)
    extra = round(added / _SOUNDS_PER_LETTER)
    sounds = 1 - cost[-1][-1] / max(len(want), len(got), 1)
    similarity = max(0.0, sounds) * heard / (len(letters) + extra)
    return LetterCheck(similarity=similarity, heard=heard, expected=len(letters), extra=extra)
