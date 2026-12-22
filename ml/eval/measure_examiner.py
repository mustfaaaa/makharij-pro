"""How well the examiner tells which words were said (app/examiner.py).

    cd backend
    python ../ml/eval/measure_examiner.py QARI [SECONDS] [SEED]

A Qari's own ayat stand in for a learner reciting from memory. For each question
the examiner could ask he is heard going on with

    everything            every word should be "said"
    a word left out       cut out of the middle; it should be "missed"
    stopping early        only the first word; the others should be "missed"
    another ayah          as many words of a different ayah; all "missed"
"""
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

from app import examiner, second_listener                             # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService       # noqa: E402
from app.reference_words import CACHE_PATH, ReferenceWordAudio        # noqa: E402

qari, limit = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 45.0
rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 3)
service, listener = PhonemeAnalysisService(), second_listener.load()
cache = Path(tempfile.mkdtemp()) / "timings.json"          # the repository's own file is left alone
shutil.copy(CACHE_PATH, cache)
reference = ReferenceWordAudio(service, cache_path=cache)


def says(surah, ayah, first, count):
    wav = reference.word_wav(qari, surah, ayah, first, count) if count else None
    return None if wav is None else sf.read(io.BytesIO(wav), dtype="float32")[0]


have = {tuple(map(int, k.split(":"))) for k in reference.available_ayahs(qari)}
asked = [q for s in sorted({s for s, _ in have}) for q in examiner.questions(service, s) if (s, q.rest.ayah) in have]
rng.shuffle(asked)
seen, wrongly, started = defaultdict(Counter), [], time.time()
for n, q in enumerate(asked):
    if time.time() - started > limit:
        break
    s, a, first, count = q.surah, q.rest.ayah, q.rest.first, len(q.rest.words)
    words = examiner.ayah_words(service, s, a)[first:]
    phonemes = [p for _, p in words]
    sounding = [i for i, p in enumerate(phonemes) if p]
    whole = says(s, a, first, count)
    if whole is None or len(whole) > examiner.MAX_TAKE_SEC * 16000:
        continue
    for i, outcome in enumerate(examiner.heard(listener, phonemes, whole)):
        if i in sounding:
            seen["everything"][outcome] += 1
            if outcome != examiner.SAID:
                wrongly.append((s, a, words[i][0], outcome))
    if len(sounding) >= 3:
        gone = rng.choice(sounding[:-1])
        parts = [says(s, a, first, gone)] if gone else []
        parts.append(says(s, a, first + gone + 1, count - gone - 1))
        if all(p is not None for p in parts):
            outcomes = examiner.heard(listener, phonemes, np.concatenate(parts))
            seen["a word left out"][outcomes[gone]] += 1
            seen["  the words around it"].update(outcomes[i] for i in sounding if i != gone)
    if len(sounding) >= 2:
        one = says(s, a, first, 1)
        if one is not None:
            seen["stopping early"].update(o for i, o in enumerate(examiner.heard(listener, phonemes, one))
                                          if i in sounding[1:])
    other = asked[(n + 7) % len(asked)]
    take = says(other.surah, other.rest.ayah, other.rest.first, len(other.rest.words))
    if take is not None and other.rest.ayah != a:
        seen["another ayah"].update(o for i, o in enumerate(examiner.heard(listener, phonemes, take)) if i in sounding)
for kind, outcomes in seen.items():
    total = sum(outcomes.values())
    print(f"{qari}  {kind:22} {total:4}  " + "  ".join(f"{o} {100 * c / total:.0f}%" for o, c in outcomes.most_common()))
for row in wrongly[:12]:
    print("   ", *row)
