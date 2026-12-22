"""When each sound of a Qari's clip is said: for the makhraj drawing to move with in the
Qaida, and to light each word of an ayah as he comes to it.

Which sounds there are is known from the text, and a Qari says them, so nothing is
judged here: the frames of the second recogniser are laid along the known sounds,
each beginning where that explains the recording best (Viterbi). For every consonant:

    word        which of the clip's words it begins in
    letter      as the recognisers write it; a hidden noon is a plain one
    at          when it begins, in seconds of the clip
    vowel_at    when its vowel begins, or None
    end         when the next sound begins, or the voice falls silent

ml/eval/measure_sound_times.py holds these times against the recordings' loudness.
"""
from __future__ import annotations

import io
from collections import OrderedDict

import numpy as np
import soundfile as sf

from . import letter_evidence
from .held_sounds import FRAME_SEC
from .second_listener import EDGE_FRAMES, MAX_SECONDS, SAMPLE_RATE

_FRAME = int(FRAME_SEC * SAMPLE_RATE)
_KEEP = 256                     # clips remembered
_QUIET = 0.04                   # of the clip's loudest frame
_PAUSE = 8                      # frames of quiet that end a sound


def begin(probs: np.ndarray, units: list[int]) -> list[int]:
    """The frame each unit begins at, or none when there is no room for them. A
    unit may be heard again after a blank, so a held sound lasts until the next."""
    frames, n = len(probs), len(units)
    if not n or frames < n:
        return []
    said = np.log(probs[:, units])
    held = np.log(np.concatenate([probs[:, :1], probs[:, units] + probs[:, :1]], axis=1))
    best = np.full(n + 1, -np.inf)
    best[0] = 0.0
    moved = np.zeros((frames, n + 1), dtype=bool)
    for t in range(frames):
        stay, move = best + held[t], np.concatenate([[-np.inf], best[:-1] + said[t]])
        moved[t] = move > stay
        best = np.maximum(stay, move)
    starts, k = [0] * n, n
    for t in range(frames - 1, -1, -1):
        if k and moved[t, k]:
            k -= 1
            starts[k] = t
    return starts


def _voice_ends(samples: np.ndarray, start: int, end: int, floor: float) -> int:
    """`end`, or the frame the voice falls silent at when it does so well before."""
    clip = samples[start * _FRAME:end * _FRAME]
    clip = clip[:len(clip) // _FRAME * _FRAME].reshape(-1, _FRAME)
    loud = np.flatnonzero(np.sqrt((clip ** 2).mean(1)) > floor) if len(clip) else []
    last = start + int(loud[-1]) + 1 if len(loud) else end
    return last if end - last >= _PAUSE else end


def sounds(listener, samples: np.ndarray, words: list[str]) -> list[dict]:
    """The sounds of `words`, given as the phonemes of each, in a 16 kHz clip."""
    units, owners = letter_evidence.sounds(words)
    if not units or len(samples) > MAX_SECONDS * SAMPLE_RATE:
        return []
    last = -(-len(samples) // _FRAME)
    starts = begin(listener.listen(samples)[EDGE_FRAMES:EDGE_FRAMES + last], units)
    if not starts:
        return []
    floor = _QUIET * float(np.sqrt(np.convolve(samples ** 2, np.ones(_FRAME) / _FRAME, "valid").max()))
    out: list[dict] = []
    for i, (unit, start) in enumerate(zip(units, starts)):
        letter = letter_evidence.UNITS[unit - 1]
        at = round(start * FRAME_SEC, 2)
        end = _voice_ends(samples, start, starts[i + 1] if i + 1 < len(starts) else last, floor)
        if letter in letter_evidence.CONSONANTS:
            out.append({"word": owners[i], "letter": letter, "at": at, "vowel_at": None})
        elif not out:
            continue
        elif out[-1]["vowel_at"] is None:
            out[-1]["vowel_at"] = at
        out[-1]["end"] = round(end * FRAME_SEC, 2)
    return out


class SoundTimes:
    """`sounds`, remembered for each clip that was asked for."""

    def __init__(self, listener):
        self._listener = listener
        self._kept: OrderedDict[tuple, list[dict]] = OrderedDict()

    def __call__(self, key: tuple, samples, words: list[str]) -> list[dict]:
        """`samples` gives the clip, or None; it is only called for a new `key`."""
        if key not in self._kept:
            clip = samples()
            if clip is None:
                return []
            self._kept[key] = sounds(self._listener, clip, words)
            if len(self._kept) > _KEEP:
                self._kept.popitem(last=False)
        return self._kept[key]


def from_wav(wav: bytes | None) -> np.ndarray | None:
    return None if wav is None else sf.read(io.BytesIO(wav), dtype="float32")[0]
