"""Learners a teacher corrected word by word: a set nothing was fitted to.

huggingface.co/datasets/sobolev210/quran-recitation-errors (MIT): recordings of
other people, on other surahs, whose reviewer named each wrong word and what was
wrong with it (letters, tajweed ...). Only the Hafs recordings a reviewer went
through are used; ml/data/recitation_errors holds metadata.jsonl and the clips as
chunks_recording_<id>__chunk<n>.wav without the first part of the name.

The app's whole upload path judges every clip three times: without the second
recogniser, with its check of letters only, and with that and the held sounds.

    for k in 0 1 2: python ml/eval/measure_reviewed_words.py k 3
    python ml/eval/measure_reviewed_words.py report

Few clips have a mistake, so read the counts, not only the percentages. It was
opened more than once, and what it showed led to changes (ml/eval/README.md, "The
exam"), so it is no longer a first look. Do not tune anything to it.
"""
from __future__ import annotations

import copy
import json
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import held_sounds, second_listener, second_opinion, verdict_policy  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.routers import sessions  # noqa: E402

DATA = REPO / "ml" / "data"
CLIPS = DATA / "recitation_errors"
RESULTS = REPO / "ml" / "eval" / "results" / "reviewed_words.json"
VERSIONS = ("one recogniser", "letters checked", "letters checked, sounds timed")


def letters(word: str) -> str:
    """A word as its bare letters, the same for the reviewer's spelling and the mushaf's."""
    word = re.sub("[أإآٱءئؤىاوي\u0654\u0655\u0670\u06e5\u06e6ـ]", "", word.replace("ة", "ه"))
    return re.sub("[^\u0621-\u064a]", "", word)


def reviewed():
    for line in open(CLIPS / "metadata.jsonl", encoding="utf-8"):
        r = json.loads(line)
        if r["riwayah"] == "Hafs" and r["reviewer_id"] != "not reviewed":
            name = r["file_name"].split("chunks_recording_")[1].replace("/", "__")
            yield CLIPS / name, int(r["surah"]), int(r["ayah"]), r["errors"], r["recording_id"]


def main() -> int:
    if sys.argv[1] == "report":
        return report()
    k, n = int(sys.argv[1]), int(sys.argv[2])
    service, listener = PhonemeAnalysisService(), second_listener.SecondListener()
    review, kept = second_opinion.review, {}

    def three_times(who, samples, results, only=None):
        kept[VERSIONS[0]] = copy.deepcopy(results)
        measure, held_sounds.measure = held_sounds.measure, lambda runs, words: []
        kept[VERSIONS[1]] = review(who, samples, copy.deepcopy(results), only)
        held_sounds.measure = measure
        kept[VERSIONS[2]] = review(who, samples, results, only)
        return results

    second_opinion.review = three_times
    with open(DATA / f"reviewed_{k}.jsonl", "w", encoding="utf-8") as out:
        for at, (path, surah, ayah, errors, recording) in enumerate(reviewed()):
            if at % n != k:
                continue
            kept.clear()
            try:
                sessions._analyze_with_quality(service, path.read_bytes(), surah, ayah, surah, ayah, listener)
            except ValueError as exc:
                out.write(json.dumps({"id": path.stem, "refused": str(exc)}) + "\n")
                continue
            out.write(json.dumps({
                "id": path.stem, "recording": recording, "ayah": [surah, ayah], "errors": errors,
                "flags": {v: [[r.display_word, r.error_type, verdict_policy.status_of(r), r.expected_phonemes,
                               r.predicted_phonemes] for r in rs if r.recited and not r.correct]
                          for v, rs in kept.items()}}, ensure_ascii=False) + "\n")
    return 0


def report() -> int:
    rows = [json.loads(line) for path in sorted(DATA.glob("reviewed_?.jsonl")) for line in open(path, encoding="utf-8")]
    judged = [r for r in rows if "flags" in r]
    wrong, right = [r for r in judged if r["errors"]], [r for r in judged if not r["errors"]]
    out = {"clips": len(rows), "refused": len(rows) - len(judged), "with_a_mistake": len(wrong), "without": len(right),
           "recordings": len({r["recording"] for r in judged})}
    for version in VERSIONS:
        named = [(r, word) for r in wrong for word in r["errors"] if letters(word)]
        hit = sum(any(letters(word) == letters(w) for w, *_ in r["flags"][version]) for r, word in named)
        noticed, wrongly = sum(bool(r["flags"][version]) for r in wrong), sum(bool(r["flags"][version]) for r in right)
        scored = [any(f[2] == verdict_policy.CONFIRMED_ERROR for f in r["flags"][version]) for r in judged]
        out[version] = {"wrong_clips_noticed": noticed, "the_very_word_found": f"{hit} of {len(named)}",
                        "right_clips_flagged": wrongly,
                        "score_lowered_on_wrong": sum(s for s, r in zip(scored, judged) if r["errors"]),
                        "score_lowered_on_right": sum(s for s, r in zip(scored, judged) if not r["errors"]),
                        "accuracy": round(100 * (noticed + len(right) - wrongly) / len(judged), 1)}
    RESULTS.write_text(json.dumps(out, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(out, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
