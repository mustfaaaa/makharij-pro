"""One word of an ayah, said on its own: right, not yet, or say it again.

The recitation check is made for recitation. Given a single word cut from a
Qari's ayah it did not find the word at all in six takes out of ten, because one
word is too little to tell where in the ayah it belongs. Two things are done
about that here:

* The Qari's words before and after are put around the take, so that the check
  hears an ayah with one voice changing in the middle of it.
* The Qaida's letter model (qaida_letters), which was made for words said
  alone, hears the take by itself.

A word is right when the letter model hears every sound of it, and called wrong
only when both hear something wrong. In between the take is asked for again: a
learner told that a right word is wrong stops believing the rest. How long a
sound is held only the recitation check can judge; that is given as a hint with
"say it again", and called not right when the next take has it too.

Measured with ml/eval/measure_one_word.py.
"""
from __future__ import annotations

import io
import logging
import re
from dataclasses import dataclass

import numpy as np
import soundfile as sf

from . import audio_quality, letter_evidence, qaida_letters, second_opinion, tajweed_diff
from .tajweed_reference import basmala_prefix_len
from .word_mapping import other_ways

logger = logging.getLogger(__name__)

SAMPLE_RATE = audio_quality.SAMPLE_RATE
# The Qari whose words are put around the take: the one the app plays for a word.
QARI = "alafasy"
AROUND = 8                      # at most this many of his words on each side
_GAP_SEC = 0.15
# His word is cut out of an ayah and sometimes badly, so his doubts excuse only so much.
_MOST_ALLOWED = 4.0

RIGHT, NOT_YET, UNSURE, ANOTHER = "right", "not_yet", "unsure", "another"
# What only the recitation check can say: the letter model hears which sound was
# made, not how long it was held.
HELD = frozenset({tajweed_diff.MADD, tajweed_diff.GHUNNAH, tajweed_diff.IKHFA, tajweed_diff.IDGHAM,
                  tajweed_diff.SHADDAH})


@dataclass(frozen=True)
class Judged:
    outcome: str                # RIGHT, NOT_YET, UNSURE or ANOTHER (a different word was said)
    rule: str | None = None     # what was not right, by tajweed_diff's names; with UNSURE only a hint
    sound: str = ""             # the sound that was not right, and what was heard for it
    said: str = ""
    explanation: str = ""


def said_alone(display: str, phonemes: str) -> list[str]:
    """The ways a word is rightly said with a breath on both sides of it.

    Besides other_ways: stopping on it drops its last short vowel, and an alif
    that joins it to the word before begins with a hamza."""
    ways = [phonemes, *other_ways(display, phonemes, after_pause=True, before_pause=True, joined=False)]
    ways += [re.sub("[َُِ]$", "", way) for way in ways]
    if display.startswith("\u0671"):
        ways += [f"ء{vowel}{way}" for vowel in "َِ\u064f" for way in ways]
    return list(dict.fromkeys(way for way in ways if way))


def decide(in_ayah, by_letter: qaida_letters.Verdict | None, again: bool = False) -> Judged:
    """Both answers as one. [in_ayah]: the recitation check's result for the word,
    or None; [by_letter]: the letter model's, or None without the second recogniser.
    [again]: the last take of this word was given a hint about how long it is held."""
    heard = in_ayah is not None and in_ayah.recited and in_ayah.error_type != tajweed_diff.SKIPPED
    if heard and not in_ayah.correct and in_ayah.error_type in HELD:
        if by_letter is None or by_letter.outcome == "right":
            return Judged(NOT_YET if again else UNSURE, in_ayah.error_type, explanation=in_ayah.explanation or "")
        return Judged(UNSURE)
    if by_letter is None:
        if not heard:
            return Judged(UNSURE)
        return Judged(RIGHT) if in_ayah.correct else Judged(NOT_YET, in_ayah.error_type,
                                                            explanation=in_ayah.explanation or "")
    # A wrong letter that only the recitation check hears is mostly its own trouble
    # with one word: the letter model was made for this, and is believed.
    if by_letter.outcome == "right":
        return Judged(RIGHT)
    if by_letter.outcome == "unsure":
        return Judged(RIGHT) if heard and in_ayah.correct else Judged(UNSURE, sound=by_letter.sound)
    if by_letter.outcome == "more" or (heard and in_ayah.correct):
        return Judged(UNSURE, sound=by_letter.sound)
    # Both hear something wrong. With most of its sounds gone it is another word.
    if by_letter.expected > 2 and by_letter.heard <= by_letter.expected / 2:
        return Judged(ANOTHER)
    vowel = by_letter.sound in letter_evidence.SHORT_VOWELS
    return Judged(NOT_YET, tajweed_diff.HARAKAT if vowel else tajweed_diff.MAKHRAJ, by_letter.sound, by_letter.said,
                  qaida_letters.in_words(by_letter))


class OneWord:
    def __init__(self, service, reference, listener, model: qaida_letters.LetterModel | None = None):
        self._service, self._reference, self._listener = service, reference, listener
        self._model = model or (qaida_letters.LetterModel() if listener is not None else None)
        self._doubted: dict[tuple, list[tuple[float, float]] | None] = {}

    def __call__(self, surah: int, ayah: int, index: int, take: np.ndarray, again: bool = False) -> Judged:
        """[index] counts the words the app shows, so a surah's first ayah begins
        with the Basmala's. [take]: 16 kHz mono, already found fit to be heard."""
        words = self._service._range_words(surah, ayah, ayah)
        if not 0 <= index < len(words) or not words[index][3]:
            raise ValueError(f"No word {index} in surah {surah} ayah {ayah}")
        # FLOW-RATTIL U4 [AI]: Ek lafz do tareeqon se suna jata hai: Qari ke lafzon ke beech rakh kar,
        #   aur apne harfon wale model se. Dono mana karein tab hi ghalat, warna dobara bolne ko.
        take = take * (qaida_letters.PEAK / max(float(np.abs(take).max()), 1e-6))
        return decide(self._in_ayah(surah, ayah, index, len(words), take),
                      self._by_letter(surah, ayah, index, words[index], take), again)

    def word(self, surah: int, ayah: int, index: int) -> str:
        return self._service._range_words(surah, ayah, ayah)[index][2]

    # ── the two ways of hearing it ──────────────────────────────────────────

    def _qari(self, surah: int, ayah: int, first: int, count: int) -> np.ndarray | None:
        if count < 1 or self._reference is None or not self._reference.fetch(QARI, surah, ayah):
            return None
        wav = self._reference.word_wav(QARI, surah, ayah, first, count)
        return None if wav is None else sf.read(io.BytesIO(wav), dtype="float32")[0]

    def _in_ayah(self, surah, ayah, index, total, take):
        first = basmala_prefix_len(surah, ayah)
        parts = [take]
        if index >= first:                      # the Qari's recordings have no Basmala before an ayah
            before = min(index - first, AROUND)
            after = min(total - index - 1, AROUND)
            gap = np.zeros(int(_GAP_SEC * SAMPLE_RATE), np.float32)
            ahead = self._qari(surah, ayah, index - first - before, before)
            behind = self._qari(surah, ayah, index - first + 1, after)
            parts = ([ahead, gap] if ahead is not None else []) + [take] + ([gap, behind] if behind is not None else [])
        samples = np.concatenate(parts)
        try:
            results = self._service.analyze_span(audio_quality.wav_bytes(samples), surah, ayah, surah, ayah)
            second_opinion.review(self._listener, samples, results)
        except Exception:                       # the letter model can still answer
            logger.exception("A word said alone could not be heard in its ayah")
            return None
        return next((r for r in results if r.ayah_number == ayah and r.word_index == index), None)

    def _by_letter(self, surah, ayah, index, word, take) -> qaida_letters.Verdict | None:
        if self._listener is None:
            return None
        ways = said_alone(word[2], word[3])
        probs, _ = self._listener.hear_within(take)
        way = max(ways, key=lambda w: letter_evidence.log_likelihood(probs, letter_evidence.sounds([w])[0]))
        heard = qaida_letters.hear(self._listener, self._model, take, way)
        return qaida_letters.judge(heard, "word", way, self._doubted_in_the_qaris(surah, ayah, index, way))

    def _doubted_in_the_qaris(self, surah, ayah, index, way) -> list[tuple[float, float]] | None:
        """How much the letter model doubts each sound in the Qari's own saying of
        the word: a learner is not held to what cannot be heard in his."""
        key = (surah, ayah, index, way)
        if key not in self._doubted:
            clip = self._qari(surah, ayah, index - basmala_prefix_len(surah, ayah), 1) \
                if index >= basmala_prefix_len(surah, ayah) else None
            self._doubted[key] = None if clip is None else [
                (min(max(h.doubt, 0.0), _MOST_ALLOWED), min(max(h.missing, 0.0), _MOST_ALLOWED))
                for h in qaida_letters.hear(self._listener, self._model, clip, way).sounds]
        return self._doubted[key]


def load(service, reference, listener) -> OneWord | None:
    """The judge, or None on a server without the recitation check."""
    if service is None:
        return None
    try:
        return OneWord(service, reference, listener)
    except Exception as exc:                    # a missing file must not stop the server
        logger.warning("Single words are not checked on this server: %s", exc)
        return None
