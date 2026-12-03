"""Transcribe the labelled learner clips with HisnLabs/tajweed-v2.

Why this model
--------------
It is the only fine-tunable candidate we found whose licence lets us train it
freely (Apache-2.0 for weights, rule engine and code). The production
recogniser (Quran-Lab zipformer) needs Quran Lab's written permission before it
or its outputs can be used to train anything (NPL-1.3 access condition 3), and
TajweedFormer V4 is SDK-only. So before spending GPU time fine-tuning
tajweed-v2, we measure where it starts.

Same alphabet, same references
------------------------------
tajweed-v2 is distilled from obadx/muaalem-model-v3_2 and writes the same
`quran_transcript` phonetic script. The reference string for every clip is
therefore taken verbatim from muaalem_predictions.jsonl, so the two candidates
are scored against byte-identical references. `alphabet_check` in the output
counts any predicted symbol that never occurs in any reference, which would
mean the assumption above is wrong.

Input contract (from the model card / inference.py)
---------------------------------------------------
16 kHz mono 16-bit WAV, at most ~30 s (3000 mel frames). Each clip is resampled
to that format before decoding. Clips longer than 30 s are decoded anyway and
counted, because the model silently truncates them.

    python ml/eval/transcribe_with_hisnlabs.py
"""
from __future__ import annotations

import argparse
import inspect
import json
import sys
import tempfile
import time
from pathlib import Path

import librosa
import soundfile as sf

REPO = Path(__file__).resolve().parents[2]
EVALSET = REPO / "ml" / "data" / "quranic_audio_dataset" / "evalset"
REFERENCES = Path(__file__).resolve().parent / "results" / "muaalem_predictions.jsonl"
OUT = Path(__file__).resolve().parent / "results" / "hisnlabs_predictions.jsonl"

MODEL_REPO = "HisnLabs/tajweed-v2"
SAMPLE_RATE = 16000
MAX_SECONDS = 30.0


def load_hear(model_dir: Path):
    sys.path.insert(0, str(model_dir))
    import inference  # noqa: E402  (the model's own script)
    print("hear signature:", inspect.signature(inference.hear))
    return inference.hear


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model-dir", type=Path, default=None,
                        help="local copy of HisnLabs/tajweed-v2; downloaded if omitted")
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args()

    model_dir = args.model_dir
    if model_dir is None:
        from huggingface_hub import snapshot_download
        model_dir = Path(snapshot_download(MODEL_REPO))
    hear = load_hear(model_dir)

    refs = [json.loads(l) for l in REFERENCES.read_text(encoding="utf-8").splitlines() if l.strip()]
    if args.limit:
        refs = refs[:args.limit]
    reference_alphabet = set("".join(r["reference_phonemes"] for r in refs))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    failed, too_long, unknown_symbols = [], 0, set()
    mode = "path"
    start = time.time()
    with open(args.out, "w", encoding="utf-8") as fh, tempfile.TemporaryDirectory() as tmp:
        wav16 = Path(tmp) / "clip.wav"
        for i, ref in enumerate(refs, 1):
            src = EVALSET / "clips" / f"{ref['clip_id']}.wav"
            try:
                y, _ = librosa.load(src, sr=SAMPLE_RATE, mono=True)
                seconds = len(y) / SAMPLE_RATE
                too_long += seconds > MAX_SECONDS
                sf.write(wav16, y, SAMPLE_RATE, subtype="PCM_16")
                # inference.hear's first argument is called `audio`; the card's
                # CLI passes a path. Accept either, decided once on the first clip.
                if mode == "path":
                    try:
                        text, probs, _times = hear(str(wav16))
                    except Exception:
                        if i > 1:
                            raise
                        mode = "array"
                if mode == "array":
                    y16, _ = sf.read(wav16, dtype="float32")
                    text, probs, _times = hear(y16)
            except Exception as exc:  # recorded, never hidden
                failed.append({"clip_id": ref["clip_id"], "error": repr(exc)[:300]})
                continue
            unknown_symbols |= set(text) - reference_alphabet
            fh.write(json.dumps({
                "clip_id": ref["clip_id"],
                "reciter_id": ref.get("reciter_id"),
                "surah": ref["surah"],
                "ayah": ref["ayah"],
                "recited_correctly": ref["recited_correctly"],
                "seconds": round(seconds, 2),
                "reference_phonemes": ref["reference_phonemes"],
                "predicted_phonemes": text,
                "phoneme_confidences": [round(float(p), 4) for p in probs],
            }, ensure_ascii=False) + "\n")
            if i % 100 == 0:
                print(f"  {i}/{len(refs)}  ({time.time() - start:.0f}s)")

    report = {
        "model": MODEL_REPO,
        "clips_attempted": len(refs),
        "clips_decoded": len(refs) - len(failed),
        "clips_failed": failed,
        "clips_over_30s": too_long,
        "hear_input_mode": mode,
        "alphabet_check": {
            "unknown_symbols": sorted(unknown_symbols),
            "ok": not unknown_symbols,
        },
        "seconds_total": round(time.time() - start, 1),
    }
    report_path = args.out.with_name("hisnlabs_transcribe_report.json")
    report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps({k: v for k, v in report.items() if k != "clips_failed"}, ensure_ascii=False, indent=2))
    print(f"failed: {len(failed)}  -> {report_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
