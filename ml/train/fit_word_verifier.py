"""Fit the word verifier: is this flagged word's mistake real, or misheard?

Input: ml/data/second_opinion_*.jsonl (ml/eval/second_opinion_examples.py) and
ml/data/planted_*.jsonl (ml/eval/planted_mistakes.py).
Output: backend/app/data/word_verifier.json, read by backend/app/second_opinion.py,
and ml/eval/results/word_verifier.json with the figures below.

The labels are per clip, the verdict is per word. A clip marked wrong has at
least one wrong word, nobody says which; a clip marked right has none. So the
model gives every word a probability and is trained on what those imply:

    P(clip wrong) = 1 - product over its words of (1 - P(word wrong))

Such labels alone teach it to distrust any single wrong letter: fitted without
the next part, it withdrew four in five mistakes that both recognisers plainly
heard, while its figures on the clips looked fine. So it is also shown words
that are certainly wrong (ml/eval/planted_mistakes.py: correct recitations
against a text with one letter changed). QDAT's are kept for testing.

How it is tested
----------------
* Each clip is scored by a model fitted without its reciter, and the bar a flag
  must reach is chosen on the training reciters too, from a budget for false
  accusations fixed here in advance.
* Fitted only on clips whose label can be trusted (an expert's, or three or more
  annotators agreeing); results are given on those and on all of them.
* The second recogniser was itself trained on recordings of this corpus (without
  the right/wrong labels). So the figures to believe most are QDAT's, whose 159
  learners neither it nor this fit has seen, and which experts transcribed.

    backend/.venv/Scripts/python.exe ml/train/fit_word_verifier.py
"""
from __future__ import annotations

import json
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.optimize import minimize
from sklearn.model_selection import StratifiedGroupKFold

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import letter_evidence, second_opinion, tajweed_diff  # noqa: E402

DATA = REPO / "ml" / "data"
RESULTS = REPO / "ml" / "eval" / "results" / "word_verifier.json"
L2 = 3.0
SEEDS = 12
# How much the planted mistakes weigh together, against the labelled wrong clips.
PLANTED_WEIGHT = 0.1
# Of clips recited correctly, how many may still be told they made a mistake.
FALSE_ACCUSATION_BUDGET = 0.15


class Verifier:
    def fit(self, clips, planted):
        """[planted]: features of words that are certainly wrong."""
        X = np.vstack([c["X"] for c in clips])
        self.mean, self.sd = X.mean(0), X.std(0) + 1e-6
        Z = np.c_[(X - self.mean) / self.sd, np.ones(len(X))]
        Q = np.c_[(planted - self.mean) / self.sd, np.ones(len(planted))]
        each = PLANTED_WEIGHT * len(clips) / 2 / len(planted)
        start = np.cumsum([0] + [len(c["X"]) for c in clips])[:-1]
        y = np.array([c["y"] for c in clips], float)
        weight = np.where(y == 1, len(y) / (2 * y.sum()), len(y) / (2 * (len(y) - y.sum())))

        def loss(w):
            z = Z @ w
            p = 1 / (1 + np.exp(-z))
            clean = np.add.reduceat(-np.logaddexp(0, z), start)       # log P(no wrong word)
            wrong = np.maximum(-np.expm1(clean), 1e-12)
            value = -(weight * (y * np.log(wrong) + (1 - y) * clean)).sum() + L2 / 2 * (w[:-1] ** 2).sum()
            d_clean = weight * (y * np.exp(clean) / wrong - (1 - y))  # d value / d clean
            grad = -Z.T @ (np.repeat(d_clean, np.diff(np.r_[start, len(Z)])) * p)
            grad[:-1] += L2 * w[:-1]
            q = Q @ w
            value += each * np.logaddexp(0, -q).sum()                 # each planted word is wrong
            grad -= Q.T @ (each / (1 + np.exp(q)))
            return value, grad

        first = np.zeros(Z.shape[1])
        first[-1] = -2.0
        self.w = minimize(loss, first, jac=True, method="L-BFGS-B").x
        return self

    def words(self, X):
        return 1 / (1 + np.exp(-(((X - self.mean) / self.sd) @ self.w[:-1] + self.w[-1])))

    def clip(self, c) -> float:
        """The strongest flag in question: one flag is one accusation."""
        return float(self.words(c["X"])[c["in_question"]].max()) if c["in_question"].any() else 0.0


def load():
    clips, qdat = [], []
    for path in sorted(DATA.glob("second_opinion_?.jsonl")):
        for r in map(json.loads, open(path, encoding="utf-8")):
            words = [w for w in r["words"] or [] if w["features"]]
            flagged = [w["recited"] and not w["correct"] for w in words]
            left_alone = [w["type"] in tajweed_diff.HUMS for w in words]
            r.update(
                X=np.array([w["features"] for w in words]) if words else np.zeros((1, len(second_opinion.FEATURES))),
                kept_words=words, before=any(flagged),
                in_question=np.array([f and not n for f, n in zip(flagged, left_alone)] or [False]),
                stands=any(f and n for f, n in zip(flagged, left_alone)))
            if r["set"] == "retasy":
                r["y"] = r["wrong"]
                clips.append(r)
            else:
                qdat.append(r)
    return clips, qdat


def load_planted(clips):
    """(features, reciters) of RetaSy's planted mistakes, and QDAT's features."""
    reciter = {c["id"]: c["reciter"] for c in clips}
    rows = [r for path in sorted(DATA.glob("planted_?.jsonl"))
            for r in map(json.loads, open(path, encoding="utf-8")) if r["flagged"]]
    ours = [r for r in rows if r["set"] == "retasy"]
    return (np.array([r["features"] for r in ours]), np.array([reciter[r["id"]] for r in ours]),
            np.array([r["features"] for r in rows if r["set"] == "qdat"]))


def choose_bar(scores, stands, y, budget=FALSE_ACCUSATION_BUDGET) -> float:
    """Lowest bar that keeps false accusations, of any kind, within the budget."""
    right = y == 0
    for bar in np.unique(np.r_[scores[right], 1.0]):
        if ((scores[right] > bar) | stands[right]).mean() <= budget:
            return float(min(bar + 1e-6, 1.0))
    return 1.0


def rates(flag, y):
    fa, caught = 100 * flag[y == 0].mean(), 100 * flag[y == 1].mean()
    return {"false_accusations": float(fa), "caught": float(caught), "balanced": float((100 - fa + caught) / 2),
            "accuracy": float(100 * (flag == (y == 1)).mean())}


def out_of_reciter_scores(clips, planted, index, y, group, seed, folds):
    scores = np.zeros(len(index))
    for a, b in StratifiedGroupKFold(folds, shuffle=True, random_state=seed).split(index, y[index], group[index]):
        model = Verifier().fit([clips[i] for i in index[a]], planted[0][np.isin(planted[1], group[index[a]])])
        scores[b] = [model.clip(clips[i]) for i in index[b]]
    return scores


def one_seed(seed):
    clips, _ = load()
    y, group, sure, stands = arrays(clips)
    planted = load_planted(clips)
    flags, kept = np.zeros(len(y), bool), np.zeros(len(planted[0]), bool)
    for tr, te in StratifiedGroupKFold(5, shuffle=True, random_state=seed).split(y, y, group):
        tr = tr[sure[tr]]
        bar = choose_bar(out_of_reciter_scores(clips, planted, tr, y, group, 0, 4), stands[tr], y[tr])
        model = Verifier().fit([clips[i] for i in tr], planted[0][np.isin(planted[1], group[tr])])
        flags[te] = np.array([model.clip(clips[i]) >= bar for i in te]) | stands[te]
        unseen = np.isin(planted[1], group[te])
        kept[unseen] = model.words(planted[0][unseen]) >= bar
    return flags, float(100 * kept.mean())


def arrays(clips):
    return (np.array([c["y"] for c in clips]), np.array([c["reciter"] for c in clips]),
            np.array([c["sure"] for c in clips]), np.array([c["stands"] for c in clips]))


def on_qdat(qdat, model, bar):
    """Flags against experts' phonetic transcripts, on learners nothing here has
    seen. Each count is [before, after]. A flag is right if the expert heard
    different sounds there, or the same length mistake."""
    same = lambda a, b: letter_evidence.sounds([a])[0] == letter_evidence.sounds([b])[0]  # noqa: E731
    out = {"learners": 0, "learners_wrongly_flagged": [0, 0]}
    for c in qdat:
        truth = c["truth"].split()
        if len(truth) != len(QDAT_WORDS):            # one stumbled and began a word twice
            continue
        out["learners"] += 1
        expert, wrongly = dict(zip(QDAT_WORDS, truth)), [False, False]
        for w, p in zip(c["kept_words"], model.words(c["X"])):
            if w["index"] not in expert or not w["recited"] or w["correct"]:
                continue
            heard = expert[w["index"]]
            right = not same(heard, w["expected"]) or w["type"] in {
                f.error_type for f in tajweed_diff.classify("", w["expected"], heard)}
            stands = w["type"] in tajweed_diff.HUMS or p >= bar
            count = out.setdefault(f"{w['type']}_{'right' if right else 'wrong'}", [0, 0])
            count[0] += 1
            count[1] += bool(stands)
            if not right:
                wrongly = [True, wrongly[1] or bool(stands)]
        out["learners_wrongly_flagged"][0] += wrongly[0]
        out["learners_wrongly_flagged"][1] += wrongly[1]
    return out


# Positions in 5:109 of the words QDAT's learners recite (pause signs count).
QDAT_WORDS = [9, 10, 11, 12, 14, 15, 16, 17]


def main() -> int:
    clips, qdat = load()
    y, group, sure, stands = arrays(clips)
    planted = load_planted(clips)
    before = np.array([c["before"] for c in clips])
    with ProcessPoolExecutor(6) as pool:
        runs, planted_kept = zip(*pool.map(one_seed, range(SEEDS)))
    report = {"clips": len(clips), "trustworthy": int(sure.sum()), "budget": FALSE_ACCUSATION_BUDGET}
    for name, part in (("trustworthy", sure), ("all", np.ones(len(y), bool))):
        after = [rates(f[part], y[part]) for f in runs]
        report[name] = {"before": {k: round(v, 1) for k, v in rates(before[part], y[part]).items()},
                        "after": {k: round(float(np.mean([a[k] for a in after])), 1) for k in after[0]},
                        "after_spread": {k: round(float(np.std([a[k] for a in after])), 1) for k in after[0]}}

    index = np.flatnonzero(sure)
    bars = [choose_bar(
        out_of_reciter_scores(clips, planted, index, y, group, s, 5), stands[index], y[index]) for s in range(SEEDS)]
    model, bar = Verifier().fit([clips[i] for i in index], planted[0]), float(np.median(bars))
    report["certain_mistakes_kept"] = {
        "retasy_unseen_reciters": round(float(np.mean(planted_kept)), 1),
        "qdat": round(float(100 * (model.words(planted[2]) >= bar).mean()), 1),
        "clips": [len(planted[0]), len(planted[2])]}
    report["qdat_before_after"] = on_qdat(qdat, model, bar)
    second_opinion.WEIGHTS_PATH.write_text(json.dumps({
        "about": "Fitted by ml/train/fit_word_verifier.py; figures in ml/eval/results/word_verifier.json",
        "features": second_opinion.FEATURES, "mean": [round(float(v), 6) for v in model.mean],
        "scale": [round(float(v), 6) for v in model.sd], "weights": [round(float(v), 6) for v in model.w[:-1]],
        "bias": round(float(model.w[-1]), 6), "bar": round(bar, 6)}, indent=1) + "\n", encoding="utf-8")
    RESULTS.write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=1))
    print("bar", round(bar, 3), "range", round(min(bars), 3), round(max(bars), 3))
    for n, w in zip(second_opinion.FEATURES, model.w):
        print(f"{n:28} {w:+.2f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
