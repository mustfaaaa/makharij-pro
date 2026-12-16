"""Production zipformer vs muaalem vs HisnLabs tajweed-v2, on the same clips.

Extends compare_recognisers.py (whose scoring functions it reuses unchanged)
to a third model. Same rules as before:

* phoneme error rate against the canonical text;
* only clips all three models decoded;
* only clips where all three reference strings are byte-identical (the app
  prepends the basmala to ayah 1; the candidates' phonetiser does not);
* the headline is correct clips, because on a correct clip every misheard
  phoneme is a chance to accuse the learner of a mistake they did not make.

Also reports the 71 held-out correct clips from learner_split.json separately:
that is the subset any later fine-tuning run will be judged on, so its baseline
must exist before training starts.

    python ml/eval/compare_recognisers_3way.py
"""
from __future__ import annotations

import csv
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare_recognisers import EVALSET, current_model_decode, per, summarise  # noqa: E402

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"
SPLIT = HERE.parent / "train" / "splits" / "learner_split.json"
OUT = RESULTS / "recogniser_comparison_3way.json"


def load_jsonl(path: Path) -> dict[str, dict]:
    return {r["clip_id"]: r for r in
            (json.loads(l) for l in path.read_text(encoding="utf-8").splitlines() if l.strip())}


def main() -> int:
    with open(EVALSET / "manifest.csv", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    labels = {r["clip_id"]: int(r["recited_correctly"]) for r in rows}

    models = {
        "current": ("quran-lab zipformer v3.1 int8 (in production)", current_model_decode(rows, None)),
        "muaalem": ("obadx/muaalem-model-v3_2", load_jsonl(RESULTS / "muaalem_predictions.jsonl")),
        "hisnlabs": ("HisnLabs/tajweed-v2 (int8 onnx)", load_jsonl(RESULTS / "hisnlabs_predictions.jsonl")),
    }

    shared = set.intersection(*(set(preds) for _, preds in models.values()))
    comparable = {c for c in shared
                  if len({preds[c]["reference_phonemes"] for _, preds in models.values()}) == 1}

    held_out = set(json.loads(SPLIT.read_text(encoding="utf-8"))["held_out"])

    summary = {
        "what": "phoneme error rate against the canonical text; same clips, identical "
                "reference string, same rule (reuses compare_recognisers.py)",
        "clips_shared": len(shared),
        "clips_compared": len(comparable),
        "clips_excluded_reference_mismatch": len(shared - comparable),
        "models": {},
        "held_out_correct_clips": {},
    }
    for key, (name, preds) in models.items():
        # FLOW-ML 03 [ML]: 3 AI models ka muqabla: kaun phonemes mein sab se kam ghalti karta hai
        #   (PER).
        #   Nateeja: Quran-Lab Zipformer sab se behtar, wahi app mein hai.
        #   Agla: 04, cache_encoder_features.py
        pers = {c: per(preds[c]["predicted_phonemes"], preds[c]["reference_phonemes"])
                for c in comparable}
        pers = {c: v for c, v in pers.items() if v is not None}
        summary["models"][key] = summarise(name, pers, labels)
        ho = {c: v for c, v in pers.items() if c in held_out}
        summary["held_out_correct_clips"][key] = summarise(name, ho, labels)["on_correct_clips"]

    cur = summary["models"]["current"]["on_correct_clips"]["median_per"]
    his = summary["models"]["hisnlabs"]["on_correct_clips"]["median_per"]
    summary["verdict"] = (
        "tajweed-v2 already mishears correct learner recitation LESS than production"
        if his < cur else
        f"tajweed-v2 starts behind production on correct learner recitation "
        f"(median PER {his} vs {cur}); fine-tuning must close this gap before any switch"
    )

    OUT.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")

    print("=" * 72)
    print(f"clips compared: {len(comparable)}   (reference mismatch excluded: "
          f"{len(shared - comparable)})")
    print(f"{'':44}{'median PER':>12}{'clean <10%':>12}")
    for key, block in summary["models"].items():
        c = block["on_correct_clips"]
        print(f"{block['model'][:42] + ', correct':44}{str(c['median_per']):>12}"
              f"{str(c['pct_under_10pct_per']) + '%':>12}")
    print("\nheld-out reciters, correct clips (the fine-tuning test set):")
    for key, c in summary["held_out_correct_clips"].items():
        print(f"  {key:10} n={c['clips']:<4} median PER {c['median_per']}")
    print(f"\nVERDICT: {summary['verdict']}\nwritten to {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
