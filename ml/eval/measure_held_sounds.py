"""How long must each held sound be held? And how well does that catch mistakes?

Input: ml/data/held_*.jsonl (ml/eval/held_sound_timings.py). Output:
ml/eval/results/held_sounds.json: for every rule of AT_LEAST in
backend/app/held_sounds.py the limit the recordings suggest ("at_least"), the one
in the app, and how many right and wrong holds are shorter than the one in the app.

A hold is measured in lengths of the reciter's own ordinary letters. The limit is
the length that MOST_WRONG of the holds known to be right fall short of, taken
separately over
* QDAT's learners, 161 people reciting part of 5:109, where experts passed them;
* professional Qaris, on some fifty other ayat;
whichever is lower. A madd before the next word's hamza may be recited with two
counts, so there the Qaris do not set it. Only that madd, a ghunnah and an ikhfa
have experts' judgements; for the other rules there are the Qaris here, and the
sounds cut short by ml/eval/spliced_mistakes.py. No wrong recitation is used to set it, so all of QDAT's are a
fair test; for the right ones, each group of people is judged by a limit set
without them.

A small model over several measurements was tried first. It caught no more, and
called a madd of 0.8 s short because of how the recogniser had written it.

    backend/.venv/Scripts/python.exe ml/eval/measure_held_sounds.py
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
import pyarrow.parquet as pq
from sklearn.model_selection import GroupKFold

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import held_sounds  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402

DATA = REPO / "ml" / "data"
RESULTS = REPO / "ml" / "eval" / "results" / "held_sounds.json"
MOST_WRONG = 0.005
# QDAT's learners recite the ayah from its tenth word on. Word -> (rule, expert's
# column in obadx/qdat, and in the re-check of 159 recordings, obadx/qdat_bench).
# Many reciters shorten its madd (lana inna-ka) by choice, so the app only asks the
# learner to listen again; its experts asked for the long one.
QDAT_FROM, QDAT_TO = 9, 18
QDAT_RULES = {14: ("ghunnah", "the_tight_noon", lambda r: r["noon_moshaddadah_len"] >= 1),
              15: ("ikhfa", "concealment", lambda r: r["noon_mokhfah_len"] >= 1),
              12: ("ahead", "separate_tide", lambda r: r["separate_madd"] >= 4)}


def recordings(name):
    for path in sorted(DATA.glob(f"held_{name}_*.jsonl")):
        for line in open(path, encoding="utf-8"):
            r = json.loads(line)
            r["runs"] = [held_sounds.Run(*x) for x in r["runs"]]
            yield r


def rows():
    """name -> rule -> list of dict(length, wrong, who, recheck, label)."""
    mapper = PhonemeAnalysisService()._mapper
    out = defaultdict(lambda: defaultdict(list))
    recheck = {r["id"]: r for r in pq.read_table(
        DATA / "qdat_bench" / "data.parquet",
        columns=["id", "noon_moshaddadah_len", "noon_mokhfah_len", "separate_madd"]).to_pylist()}
    said = [(i, w) for i, w in enumerate(mapper.words(5, 109)) if QDAT_FROM <= i < QDAT_TO and w[1]]
    expected = [w for _, w in said]
    for r in recordings("qdat"):
        for held in held_sounds.measure(r["runs"], expected):
            rule, column, good = QDAT_RULES.get(said[held.word][0], (None, None, None))
            if rule == held.rule and r[column] is not None:
                out["qdat"][rule].append(dict(
                    length=held.letters, wrong=r[column] == 0, who=r["who"],
                    recheck=not good(recheck[r["id"]]) if r["id"] in recheck else None))
    for name in ("qari", "retasy", "crowd"):
        for r in recordings(name):
            words = [w for w in mapper.words(r["surah"], r["ayah"]) if w[1]]
            for held in held_sounds.measure(r["runs"], words):
                out[name][held.rule].append(dict(length=held.letters, wrong=False, who=r["who"], label=r.get("label")))
    return out


def limit(*groups) -> float:
    return float(min(np.quantile(group, MOST_WRONG) for group in groups))


def percent(short) -> float:
    return round(float(100 * np.mean(short)), 1)


def main() -> int:
    data, report = rows(), {}
    length = lambda rs: np.array([r["length"] for r in rs])                        # noqa: E731
    for rule, in_the_app in held_sounds.AT_LEAST.items():
        learners, qaris = data["qdat"][rule], data["qari"][rule]
        right = [r for r in learners if not r["wrong"]]
        wrong = [r for r in learners if r["wrong"]]
        setting = {"learners": right, "qaris": qaris if rule != "ahead" else []}
        setting = {name: group for name, group in setting.items() if group}
        entry = {"at_least": round(limit(*map(length, setting.values())), 2) if setting else None,
                 "in_the_app": in_the_app,
                 "holds": {"learners_wrong": len(wrong), "learners_right": len(right), "qaris": len(qaris)},
                 "qaris_shorter": percent(length(qaris) < in_the_app) if qaris else None}
        if learners:
            stopped = {}
            for name, group in setting.items():             # each person judged by a limit set without them
                others = [length(g) for n, g in setting.items() if n != name]
                short = np.zeros(len(group), bool)
                for a, b in GroupKFold(8).split(group, groups=[r["who"] for r in group]):
                    short[b] = length([group[i] for i in b]) < limit(length([group[i] for i in a]), *others)
                stopped[name] = percent(short)
            checked = [r for r in learners if r["recheck"] is not None]
            entry |= {
                "caught": percent(length(wrong) < in_the_app),
                "right_learners_shorter": percent(length(right) < in_the_app),
                "stopped_by_a_limit_set_without_them": stopped,
                "rechecked_by_experts": {
                    "caught": f"{sum(r['recheck'] and r['length'] < in_the_app for r in checked)} of {sum(r['recheck'] for r in checked)}",
                    "right_stopped": f"{sum(not r['recheck'] and r['length'] < in_the_app for r in checked)} of {sum(not r['recheck'] for r in checked)}"}}
        for name in ("retasy", "crowd"):
            groups = {}
            for r in data[name][rule]:
                groups.setdefault(str(r["label"]), []).append(r["length"] < in_the_app)
            entry[name] = {label: f"{sum(short)} of {len(short)}" for label, short in sorted(groups.items())}
        report[rule] = entry
    RESULTS.write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
