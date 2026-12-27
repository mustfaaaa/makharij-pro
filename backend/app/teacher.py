"""Rattil's teacher: which words a learner should practise next, and on which letter.

A lesson is made from the learner's own stored recitations, so it needs no
language model and works when Gemini is down. Words that were flagged most often
come first; a word said right to the teacher since it was last flagged is left
out. A learner with nothing to put right is given words with the letters that
Urdu speakers most often have to learn.
"""
from __future__ import annotations

import random
from collections import Counter
from datetime import datetime, timezone

from . import firestore_service, tajweed_diff, verdict_policy
from .letter_evidence import CONSONANTS

WORDS_IN_A_LESSON = 5
HISTORY = 20                    # sessions looked back over

_NOT_SURE = 0.5                 # what a word marked "listen back" counts, beside a sure one
_FOLD = {"ں": "ن", "۾": "م", "ٲ": "ء"}
_HARD = "عحقصضطظغخذث"
_STARTER_SURAHS = (1, 108, 112, 113, 114)
_SHORT_SURAHS = (1, *range(114, 77, -1))


def letter_of(expected: str, predicted: str, rule: str) -> tuple[str, str]:
    """The consonant a flagged word turned on, and what was heard for it ("" when
    that is not the point, or nothing was)."""
    wanted, heard = tajweed_diff.runs(expected or ""), tajweed_diff.runs(predicted or "")
    fold = lambda ch: _FOLD.get(ch, ch)                                         # noqa: E731
    if rule in tajweed_diff.HUMS:
        return next((fold(ch) for ch, n in wanted if fold(ch) in "نم" and n > 1), ""), ""
    before = ""
    said_for = {j: i for i, j in tajweed_diff.align(heard, wanted)[1] if j is not None}
    for j, (ch, count) in enumerate(wanted):
        ch, i = fold(ch), said_for.get(j)
        other, held = (fold(heard[i][0]), heard[i][1]) if i is not None else ("", 0)
        if ch in CONSONANTS:
            before = ch
            if rule == tajweed_diff.MAKHRAJ and other != ch:
                return ch, other if other in CONSONANTS else ""
            if rule == tajweed_diff.SHADDAH and other == ch and count > held:
                return ch, ""
        elif (rule == tajweed_diff.HARAKAT and other != ch) or (rule == tajweed_diff.MADD and held != count):
            return before, ""
    return "", ""


def _when(session: dict) -> datetime:
    return session.get("createdAt") or datetime.min.replace(tzinfo=timezone.utc)


def flagged(sessions: list[dict], put_right: dict[str, datetime]) -> list[dict]:
    """Each word flagged in `sessions` (newest first) and not put right since,
    the ones that went wrong most often first. The same word at two places in the
    Quran is one word here, and so is put right at both by saying it at one."""
    words: dict[str, dict] = {}
    sessions = sessions[:HISTORY]
    said_right: dict[str, datetime] = {}
    for session in sessions:
        for m in session.get("mistakes", []):
            at = put_right.get(key(m.get("surahNumber", session.get("surahNumber")), m.get("ayahNumber"), m.get("wordIndex")))
            if at and m.get("word"):
                said_right[m["word"]] = max(at, said_right.get(m["word"], at))
    for session in sessions:
        records = {(w.get("surahNumber", session.get("surahNumber")), w.get("ayahNumber"), w.get("wordIndex")): w
                   for w in session.get("words", [])}
        for m in firestore_service.mistakes_of(session):
            place = (m["surahNumber"], m.get("ayahNumber"), m.get("wordIndex"))
            rule = m.get("errorType") or tajweed_diff.MAKHRAJ
            if None in place or not m.get("word") or rule == tajweed_diff.SKIPPED:
                continue
            if m["word"] in said_right and said_right[m["word"]] >= _when(session):
                continue
            sure = m.get("reviewStatus", verdict_policy.CONFIRMED_ERROR) == verdict_policy.CONFIRMED_ERROR
            entry = words.get(m["word"])
            if entry is None:
                record = records.get(place, {})
                letter, said = letter_of(record.get("expected", ""), record.get("predicted", ""), rule)
                entry = words[m["word"]] = {
                    "surah": place[0], "ayah": place[1], "word_index": place[2], "word": m["word"], "rule": rule,
                    "explanation": m.get("explanation") or "", "letter": letter, "said": said, "times": 0, "weight": 0.0}
            entry["times"] += 1
            entry["weight"] += 1.0 if sure else _NOT_SURE
    return sorted(words.values(), key=lambda w: -w["weight"])           # equal ones stay newest first


def starters(service, rng: random.Random, count: int = WORDS_IN_A_LESSON) -> list[dict]:
    """Words of short, well-known surahs, each for another hard letter."""
    by_letter: dict[str, list[dict]] = {}
    for surah in _STARTER_SURAHS:
        for ayah, index, word, phonemes in service._range_words(surah, 1, service.ayah_count(surah)):
            for letter in set(phonemes) & set(_HARD):
                by_letter.setdefault(letter, []).append({
                    "surah": surah, "ayah": ayah, "word_index": index, "word": word, "rule": tajweed_diff.MAKHRAJ,
                    "explanation": "", "letter": letter, "said": "", "times": 0})
    chosen: list[dict] = []
    for letter in rng.sample(sorted(by_letter), len(by_letter)):
        options = [w for w in by_letter[letter] if all(w["word"] != c["word"] for c in chosen)]
        if options and len(chosen) < count:
            chosen.append(rng.choice(options))
    return chosen


def lesson(service, sessions: list[dict], put_right: dict[str, datetime], rng: random.Random) -> dict:
    """What to practise now. `kind`: "mistakes" (the learner's own), "cleared" (they
    had some and put every one right) or "starter" (nothing was ever flagged)."""
    sessions = sessions[:HISTORY]
    # FLOW-RATTIL U2 [Backend]: Sabaq user ki apni purani ghaltiyon se banta hai: jo lafz sab se
    #   zyada dafa ghalat hua woh pehle. Gemini ki zaroorat nahi.
    #   Agla: U3, teacher_screen.dart
    left = flagged(sessions, put_right)
    if not left:
        kind = "cleared" if flagged(sessions, {}) else "starter"
        return {"kind": kind, "left": 0, "rule": None, "rule_count": 0, "words": starters(service, rng)}
    rule, count = Counter(w["rule"] for w in left).most_common(1)[0]
    words = [{k: v for k, v in w.items() if k != "weight"} for w in left[:WORDS_IN_A_LESSON]]
    return {"kind": "mistakes", "left": len(left), "rule": rule, "rule_count": count, "words": words}


def word_with(service, letter: str, sessions: list[dict], put_right: dict[str, datetime],
              rng: random.Random) -> dict | None:
    """A word to say `letter` in: the learner's own, flagged for it, or one from the
    nearest short surah that has some."""
    own = next((w for w in flagged(sessions, put_right) if w["letter"] == letter), None)
    if own:
        return {k: v for k, v in own.items() if k != "weight"}
    for surah in _SHORT_SURAHS:
        # In the middle of a word it is heard best: neither joined to the word
        # before nor dropped in stopping.
        words = {word: (ayah, index) for ayah, index, word, phonemes
                 in service._range_words(surah, 1, service.ayah_count(surah)) if letter in phonemes[1:-1]}
        if words:
            word, (ayah, index) = rng.choice(sorted(words.items()))
            return {"surah": surah, "ayah": ayah, "word_index": index, "word": word, "rule": tajweed_diff.MAKHRAJ,
                    "explanation": "", "letter": letter, "said": "", "times": 0}
    return None


def key(surah: int, ayah: int, word_index: int) -> str:
    return f"{surah}:{ayah}:{word_index}"
