"""How far one word of an ayah, said on its own, can be judged (app/one_word.py).

    cd backend
    python ../ml/eval/measure_one_word.py QARI [SECONDS] [SEED]

There is no recording of learners saying single words, so words are cut from a
Qari's ayat instead: a harder case in one way (they were never meant to stand
alone) and an easier one in another (they are said perfectly). Four questions:

    right word            the word asked for: how often is it accepted?
    look-alike letter     judged as if one letter had been another learners
                          confuse with it, the same as saying the wrong letter
    another vowel         the same with one short vowel
    another word          a different word of the ayah said instead

The Qari must not be the one whose words are put around the take
(one_word.QARI), or his own voice would be on both sides of it.
"""
import dataclasses
import io
import random
import shutil
import sys
import tempfile
import time
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, ".")
sys.stdout.reconfigure(encoding="utf-8")

import numpy as np                                                    # noqa: E402
import soundfile as sf                                                # noqa: E402

from app import one_word, qaida_letters, second_listener              # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService       # noqa: E402
from app.reference_words import CACHE_PATH, ReferenceWordAudio        # noqa: E402
from app.tajweed_reference import basmala_prefix_len                  # noqa: E402

qari, limit = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 60.0
rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 5)
assert qari != one_word.QARI, "that is the voice put around the take"

service, listener = PhonemeAnalysisService(), second_listener.load()
cache = Path(tempfile.mkdtemp()) / "timings.json"          # the repository's own file is left alone
shutil.copy(CACHE_PATH, cache)
reference = ReferenceWordAudio(service, cache_path=cache)
judge = one_word.OneWord(service, reference, listener)
LONG = {"َ": "ا", "ِ": "ۦ", "ُ": "ۥ"}


def clip(surah, ayah, index):
    wav = reference.word_wav(qari, surah, ayah, index, 1)
    return None if wav is None else sf.read(io.BytesIO(wav), dtype="float32")[0]


def asked_for(change, surah, ayah, index, take):
    """The verdict had the text asked for `change(phonemes)` instead."""
    words = service._range_words
    try:
        judge._doubted.clear()
        service._range_words = lambda s, a, b: [
            (w[0], w[1], w[2], change(w[3])) if i == index else w for i, w in enumerate(words(s, a, b))]
        # The recitation check reads the text elsewhere too, so only the letter
        # model hears the change: this asks what it alone would let through.
        return judge._by_letter(surah, ayah, index, service._range_words(surah, ayah, ayah)[index], take).outcome
    finally:
        service._range_words = words
        judge._doubted.clear()


jobs = []
for key in reference.available_ayahs(qari):
    s, a = map(int, key.split(":"))
    words = service._range_words(s, a, a)
    jobs += [(s, a, i, words) for i in range(basmala_prefix_len(s, a), len(words)) if words[i][3]]
rng.shuffle(jobs)
seen, not_right, started = defaultdict(Counter), [], time.time()
for s, a, i, words in jobs:
    if time.time() - started > limit:
        break
    first, phonemes = basmala_prefix_len(s, a), words[i][3]
    take = clip(s, a, i - first)
    if take is None:
        continue
    judged = judge(s, a, i, take)
    seen["right word"][judged.outcome] += 1
    if judged.outcome != one_word.RIGHT:
        not_right.append((s, a, i, words[i][2], *dataclasses.astuple(judged)[:4]))
    swaps = [(c, d) for c in sorted(set(phonemes)) for g in qaida_letters._CONFUSED if c in g for d in g if d != c]
    if swaps:
        c, d = rng.choice(swaps)
        seen["look-alike letter"][asked_for(lambda p: p.replace(c, d), s, a, i, take)] += 1
    vowels = [v for v in LONG if v in phonemes[:-1]]
    if vowels:
        v = rng.choice(vowels)
        w = rng.choice([x for x in LONG if x != v])
        seen["another vowel"][asked_for(lambda p: p.replace(v, w).replace(LONG[v], LONG[w]), s, a, i, take)] += 1
    others = [j for j in range(first, len(words)) if words[j][3] and words[j][3] != phonemes]
    if others:
        other = clip(s, a, rng.choice(others) - first)
        if other is not None:
            seen["another word"][judge(s, a, i, other).outcome] += 1
for kind, outcomes in seen.items():
    n = sum(outcomes.values())
    print(f"{qari}  {kind:18} {n:4}  " + "  ".join(f"{o} {100 * c / n:.0f}%" for o, c in outcomes.most_common()))
for row in not_right[:15]:
    print("   ", *row)
