"""The whole upload path, with and without the second recogniser.

Calls what the /sessions endpoints call (quality gate, enhanced second decode,
second opinion with its timing of held sounds):

* qdat: 159 learners, against experts' transcripts. (The limits of held_sounds are the
  shortest holds of QDAT's *right* recitations and the Qaris'; its wrong ones set nothing.)
* joined: RetaSy learners' correct ayat of Al-Fatihah in one recording, to check
  that a passage cut out of a longer recording is judged like one sent alone.
  (Its weights saw these clips one at a time; this is about the cutting.)

    for k in 0 1 2 3: python ml/eval/measure_second_opinion.py k 4
    python ml/eval/measure_second_opinion.py report
"""
from __future__ import annotations

import copy
import io
import json
import random
import sys
import time
from pathlib import Path

import numpy as np
import pyarrow.parquet as pq
import soundfile as sf

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
sys.path.insert(0, str(REPO / "ml" / "train"))
sys.path.insert(0, str(REPO / "backend"))
from app import letter_evidence, second_listener, second_opinion, tajweed_diff, verdict_policy  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.routers import sessions  # noqa: E402
from fit_word_verifier import QDAT_WORDS  # noqa: E402
from second_opinion_examples import DATA, QDAT, qdat, retasy  # noqa: E402

SR = 16000


def wav(samples) -> bytes:
    buffer = io.BytesIO()
    sf.write(buffer, samples, SR, format="WAV", subtype="PCM_16")
    return buffer.getvalue()


def recordings():
    for meta, load, _ in qdat():
        yield meta, load, (5, 109, 5, 109)
    by_ayah = {}          # ayah -> correct recordings of it
    for meta, load, (surah, ayah) in retasy():
        if meta["sure"] and not meta["wrong"] and surah == 1:
            by_ayah.setdefault(ayah, []).append(load)
    rng = random.Random(0)
    for i in range(48):
        parts = []
        for ayah in range(2, 8):
            parts += [rng.choice(by_ayah[ayah])(), np.zeros(SR // 3, np.float32)]
        yield {"set": "joined", "id": i}, lambda parts=parts: np.concatenate(parts), (1, 2, 1, 7)


def main() -> int:
    if sys.argv[1] == "report":
        return report()
    k, n = int(sys.argv[1]), int(sys.argv[2])
    service, listener = PhonemeAnalysisService(), second_listener.SecondListener()
    review, before, spent = second_opinion.review, [], []

    def timed(who, samples, results, only=None):
        before[:] = [[copy.copy(r) for r in results]]
        start = time.perf_counter()
        out = review(who, samples, results, only)
        spent[:] = [time.perf_counter() - start]
        return out

    second_opinion.review = timed
    row = lambda r: [r.ayah_number, r.word_index, r.error_type, r.expected_phonemes, r.predicted_phonemes]  # noqa: E731
    with open(DATA / f"path_{k}.jsonl", "w", encoding="utf-8") as out:
        for at, (meta, load, span) in enumerate(recordings()):
            if at % n != k:
                continue
            samples = load()
            start = time.perf_counter()
            try:
                results, quality, _ = sessions._analyze_with_quality(
                    service, wav(samples), span[0], span[1], span[2], span[3], listener)
            except ValueError as exc:
                out.write(json.dumps({**meta, "refused": str(exc)}) + "\n")
                continue
            flags = lambda rs: [row(r) for r in rs if r.recited and not r.correct]  # noqa: E731
            out.write(json.dumps({**meta, "sec": len(samples) / SR, "quality": quality["status"],
                                  "total": time.perf_counter() - start, "review": spent[0],
                                  "before": flags(before[0]), "after": flags(results),
                                  "lowers_score": flags(r for r in results if verdict_policy.status_of(r)
                                                        == verdict_policy.CONFIRMED_ERROR)}, ensure_ascii=False) + "\n")
    return 0


def report() -> int:
    rows = [json.loads(line) for p in sorted(DATA.glob("path_?.jsonl")) for line in open(p, encoding="utf-8")]
    out = {}
    same = lambda a, b: letter_evidence.sounds([a])[0] == letter_evidence.sounds([b])[0]  # noqa: E731
    # What experts wrote down separately: the counts of the two hums (0 = not held) and
    # of the madd before the next word's hamza, which tajweed_diff leaves alone.
    lengths = pq.read_table(QDAT, columns=["id", "noon_moshaddadah_len", "noon_mokhfah_len", "separate_madd"]).to_pylist()
    hums = {r["id"]: {14: r["noon_moshaddadah_len"], 15: r["noon_mokhfah_len"]} for r in lengths}
    ahead = {r["id"]: r["separate_madd"] for r in lengths}
    learners, wrongly = 0, {"before": 0, "after": 0, "lowers_score": 0}
    noticed = {name: {"mistakes": 0, **dict.fromkeys(wrongly, 0)} for name in ("ghunnah", "ikhfa", "madd_ahead")}
    for r in rows:
        if r["set"] != "qdat" or "refused" in r or len(r["truth"].split()) != len(QDAT_WORDS):
            continue
        learners += 1
        expert = dict(zip(QDAT_WORDS, r["truth"].split()))
        for name, at in (("ghunnah", 14), ("ikhfa", 15)):
            if hums[r["id"]][at] == 0:
                noticed[name]["mistakes"] += 1
                for when in wrongly:
                    noticed[name][when] += any(i == at and rule in tajweed_diff.HUMS for _, i, rule, *_ in r[when])
        if ahead[r["id"]] < 4:
            noticed["madd_ahead"]["mistakes"] += 1
            for when in wrongly:
                noticed["madd_ahead"][when] += any(i == 12 and rule == "madd" for _, i, rule, *_ in r[when])
        for when in wrongly:
            wrongly[when] += any(
                i in expert and same(expert[i], expected)
                and not (rule in tajweed_diff.HUMS and hums[r["id"]].get(i) == 0)
                and not (rule == "madd" and i == 12 and ahead[r["id"]] < 4)
                and rule not in {f.error_type for f in tajweed_diff.classify("", expected, expert[i])}
                for _, i, rule, expected, _ in r[when])
    out["qdat"] = {"learners": learners, "refused": sum("refused" in r for r in rows if r["set"] == "qdat"),
                   "wrongly_flagged": wrongly, "noticed": noticed}
    joined = [r for r in rows if r["set"] == "joined" and "refused" not in r]
    out["joined"] = {"recordings": len(joined), "ayat": 6 * len(joined), **{
        f"ayat_flagged_{when}": sum(len({f[0] for f in r[when]}) for r in joined) for when in wrongly}}
    done = [r for r in rows if "refused" not in r]
    out["seconds"] = {name: {"audio": round(float(np.mean([r["sec"] for r in part])), 1),
                             "whole_path": round(float(np.mean([r["total"] for r in part])), 2),
                             "second_opinion": round(float(np.mean([r["review"] for r in part])), 2)}
                      for name in ("qdat", "joined") for part in [[r for r in done if r["set"] == name]]}
    print(json.dumps(out, indent=1))
    (REPO / "ml" / "eval" / "results" / "second_opinion_path.json").write_text(
        json.dumps(out, indent=1) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
