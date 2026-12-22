"""Mistakes that are certain: learners' correct recitations judged against a text
with one letter changed to its usual confusion (ع/ء, ص/س, ق/ك ...).

Annotators' labels say a clip is wrong, not where or whether it can be heard. A
changed text leaves no doubt: that letter was not said. Such mistakes are
cleaner than a learner's own, so this checks that a clear mistake is never
argued away, not how many real ones are found.

Clips: RetaSy's trustworthy correct ones, and QDAT's. One change per clip, drawn
with a fixed seed. Both recognisers run; the main one's tokens are kept so that a
later run is quick.

    for k in 0 1 2 3: python ml/eval/planted_mistakes.py k 4

Writes ml/data/planted_<k>.jsonl: the planted word, and every word's features.
"""
from __future__ import annotations

import json
import random
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
sys.path.insert(0, str(REPO / "backend"))
from app import second_opinion  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.second_listener import MAX_SECONDS, SAMPLE_RATE, SecondListener  # noqa: E402
from second_opinion_examples import DATA, MainResults, qdat, retasy  # noqa: E402

CONFUSIONS = ["عء", "حه", "صس", "قك", "طت", "ذز", "ضد", "غخ", "ثس", "ظذ"]
SWAP = {}
for a, b in CONFUSIONS:
    SWAP.setdefault(a, []).append(b)
    SWAP.setdefault(b, []).append(a)


def plant(words, rng):
    """(position, letter said, letter the text now has) for one of the words
    recited and called correct, never the opening hamza (the app forgives it)."""
    places = [(i, said) for i, w in enumerate(words) if w.recited and w.correct
              for said in sorted(set(w.expected_phonemes)) if said in SWAP
              and not (said == "ء" and w.expected_phonemes.startswith("ء"))]
    if not places:
        return None
    i, said = rng.choice(places)
    return i, said, rng.choice(SWAP[said])


def main() -> int:
    k, n = int(sys.argv[1]), int(sys.argv[2])
    service, listener, main_results = PhonemeAnalysisService(), SecondListener(), MainResults(f"{k}_of_{n}")
    cache_path = DATA / f"planted_tokens_{k}_of_{n}.json"
    cache = json.loads(cache_path.read_text(encoding="utf-8")) if cache_path.is_file() else {}
    real = service._mapper.words
    chosen = [c for c in retasy() if c[0]["sure"] and not c[0]["wrong"]] + list(qdat())
    with open(DATA / f"planted_{k}.jsonl", "w", encoding="utf-8") as out:
        for meta, load, where in chosen[k::n]:
            samples = load()
            words = [w for w in main_results.of(meta, samples, where) if w.expected_phonemes]
            if meta["set"] == "qdat":                 # they begin at the tenth word of the ayah
                words = [w for w in words if w.word_index >= 9]
            planted = plant(words, random.Random(meta["id"]))
            if planted is None:
                continue
            i, said, text = planted
            surah, ayah, index = words[i].surah_number, words[i].ayah_number, words[i].word_index
            if meta["id"] not in cache:
                tokens, times = service.decode_samples(samples)
                cache[meta["id"]] = [list(tokens), [float(t) for t in times]]
            service._mapper.words = lambda s, a: tuple(
                (d, p.replace(said, text) if (s, a, at) == (surah, ayah, index) else p)
                for at, (d, p) in enumerate(real(s, a)))
            service._range_words.cache_clear()
            judged = [w for w in service.analyze_decoded_span(*cache[meta["id"]], surah, ayah, surah, ayah)
                      if w.expected_phonemes]
            heard = [j for j, w in enumerate(judged) if w.recited]
            if not heard:
                continue
            judged = judged[heard[0]:heard[-1] + 1]
            values = second_opinion.features(judged, listener.listen(samples[:int(MAX_SECONDS * SAMPLE_RATE)]))
            word = next((j for j, w in enumerate(judged) if w.word_index == index), None)
            if word is None or word not in values:
                continue
            out.write(json.dumps({
                "set": meta["set"], "id": meta["id"], "said": said, "text": text,
                "flagged": judged[word].recited and not judged[word].correct, "type": judged[word].error_type,
                "features": values[word]}, ensure_ascii=False) + "\n")
    cache_path.write_text(json.dumps(cache, ensure_ascii=False), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
