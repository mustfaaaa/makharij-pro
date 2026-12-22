"""Train and test the Qaida's letter model (backend/app/qaida_letters.npz).

    PY=backend/.venv/Scripts/python.exe
    $PY ml/qaida/letters.py features --work W --dataset D --qari Q --own O --part 0/5   (and 1/5 ... 4/5, side by side)
    $PY ml/qaida/letters.py train --work W --out backend/app/qaida_letters.npz
    $PY ml/qaida/letters.py allowance --work W
    $PY ml/qaida/letters.py speakers --work W --fold 0                                  (to 5, side by side)

D  the Hijaiyah Letter Pronunciation dataset, both zips unpacked: "Data Benar/1/1-1-1.wav", "Data Salah/..."
Q  the Qari's recordings, lesson-01.zip ... (scripts/import_qaida_recordings.py says where from)
O  the owner's clips, one per item, as they were in backend/app/static/qaida at commit 9300090
W  a folder for what is worked out on the way (about 300 MB)

Training and the server find a letter and describe it with the same functions,
begins() and around() of backend/app/qaida_letters.py. README.md has the data,
the results and what the model cannot do.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "backend"), str(ROOT / "scripts")]

import librosa  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402

from app import letter_evidence, qaida_letters, second_listener  # noqa: E402
from app.qaida_audio import QaidaAudio  # noqa: E402
from qaida_recordings import CHAR, RECORDINGS  # noqa: E402

RATE = second_listener.SAMPLE_RATE
LETTERS = qaida_letters.LETTERS
VOWELS = "َُِ"

# The dataset numbers the letters in the order of the alphabet, و ه ي at the end,
# and says each after a hamzah with a vowel: أَبْ إِبْ أُبْ.
DATASET_LETTERS = "ءبتثجحخدذرزسشصضطظعغفقكلمنوهي"
DATASET_VOWELS = {"1": "َ", "2": "ِ", "3": "ُ"}
# Folders that share recordings, by MD5. The dataset's own grup_cv joins only
# some of them. Folders with one number are kept together across right and wrong.
SHARED = ({8, 17, 18, 19}, {11, 12, 13, 15, 16}, {6, 7})
FOLDS = ([8, 17, 18, 19], [11, 12, 13, 15, 16], [1, 6, 7], [2, 3, 4], [5, 9, 10], [14, 20])

SYLLABLE_LESSONS = ("harakaat", "tanween", "madda", "leen", "jazm", "tashdeed")
# One reader says each letter with a vowel after it, and the dataset none: the
# readings are used again a little faster and higher, slower and lower.
SPEEDS = {"syllable": (1.0, 0.87, 0.93, 1.08, 1.16), "word": (1.0, 0.9, 1.1)}


def fold_of(folder: int) -> int:
    return next(i for i, folders in enumerate(FOLDS) if folder in folders)


# ── features ─────────────────────────────────────────────────────────────────

def clips(args):
    """(source, group, right, sounds, which letter to keep or None for all, how to load) of every recording."""
    for kind, right in (("Data Benar", True), ("Data Salah", False)):
        for path in sorted((args.dataset / kind).glob("*/*.wav")):
            name = re.fullmatch(r"(\d+)[a-z]*-([123])-\d.*", path.stem)
            if name:                                    # nine files have no readable name
                letter = DATASET_LETTERS[int(name[1]) - 1]
                yield "dataset", int(path.parent.name), right, "ء" + DATASET_VOWELS[name[2]] + letter, -1, (path, None, 1.0)
    cuts = json.loads((ROOT / "scripts" / "qaida_cuts.json").read_text(encoding="utf-8"))
    for item, parts in RECORDINGS.items():
        lesson = item.split("-")[0]
        if lesson == "muqattaat" or lesson == "khari":  # names said with long madds; the madda lesson's clips again
            continue
        kind = "syllable" if lesson in SYLLABLE_LESSONS and "-word-" not in item else "word"
        for clip, sounds in parts:
            for speed in SPEEDS[kind]:
                yield "qari", 0, True, sounds, None, (args.qari / f"lesson-{clip[:2]}.zip", (clip, *cuts[clip]), speed)
    for path in sorted(args.own.glob("*.mp3")):
        lesson, letter = path.stem.split("-")[:2]
        if lesson not in SYLLABLE_LESSONS or letter not in CHAR:
            continue
        if lesson == "jazm":
            sounds = "".join("ء" + v + CHAR[letter] for v in DATASET_VOWELS.values())
        elif lesson == "tashdeed":
            sounds = "".join("ء" + v + CHAR[letter] + v for v in DATASET_VOWELS.values())
        else:
            sounds = "".join(said for _, said in RECORDINGS[path.stem])
        for speed in SPEEDS["syllable"]:
            yield "own", 0, True, sounds, None, (path, None, speed)


def load(path: Path, cut, speed: float) -> np.ndarray:
    if path.suffix == ".zip":
        import io
        import zipfile
        clip, start, end = cut
        with zipfile.ZipFile(path) as pack:
            samples, rate = sf.read(io.BytesIO(pack.read(f"{clip}.mp3")), dtype="float32", always_2d=True)
        samples = samples[max(0, int((start - 0.05) * rate)):int((end + 0.12) * rate)]
    else:
        samples, rate = sf.read(path, dtype="float32", always_2d=True)
    return librosa.resample(samples.mean(1), orig_sr=rate * speed, target_sr=RATE, res_type="polyphase"
                            if speed == 1.0 else "soxr_hq")


def features(args) -> None:
    part, parts = map(int, args.part.split("/"))
    ear = second_listener.SecondListener(threads=2)
    rows, about = [], []
    for source, group, right, sounds, keep, where in list(clips(args))[part::parts]:
        samples = load(*where)
        peak = float(np.abs(samples).max()) if samples.size else 0.0
        if not 0.1 * RATE <= samples.size <= 28 * RATE or peak < 1e-3:
            continue                                    # cut to nothing, or silent
        probs, inner = ear.hear_within(samples * (qaida_letters.PEAK / peak))
        units, _ = letter_evidence.sounds([sounds])
        found = qaida_letters.around(inner, qaida_letters.begins(probs, units))
        for i in [len(units) - 1] if keep == -1 else range(len(units)):
            if units[i] <= len(LETTERS):
                rows.append(found[i].astype(np.float16))
                about.append((source, group, int(right), units[i] - 1))
    np.savez(args.work / f"features_{part}.npz", x=np.array(rows), about=np.array(about, dtype=object).astype(str))
    print(f"part {part}: {len(rows)} letters")


def read_features(work: Path):
    saved = [np.load(p) for p in sorted(work.glob("features_*.npz"))]
    x = np.concatenate([s["x"] for s in saved]).astype(np.float32)
    source, group, right, letter = np.concatenate([s["about"] for s in saved]).T
    return x, source, group.astype(int), right == "1", letter.astype(int)


# ── the model ────────────────────────────────────────────────────────────────

class Net:
    """One hidden layer over the main directions of the features, trained with Adam."""

    HIDDEN, DIRECTIONS, EPOCHS, BATCH, RATE, DECAY, DROP = 192, 256, 25, 256, 1.5e-3, 2e-4, 0.3

    def __init__(self, seed: int):
        self._random = np.random.default_rng(seed)

    def fit(self, x: np.ndarray, y: np.ndarray) -> "Net":
        rng, d = self._random, self.DIRECTIONS
        self.mean, self.scale = x.mean(0), x.std(0) + 1e-3
        z = (x - self.mean) / self.scale
        some = z[rng.permutation(len(z))[:6000]]
        values, vectors = np.linalg.eigh(some.T @ some / len(some))
        self.directions = (vectors[:, -d:] / np.sqrt(values[-d:] + 0.05)).astype(np.float32)
        z = z @ self.directions
        weights = [rng.normal(0, 1 / np.sqrt(d), (d, self.HIDDEN)).astype(np.float32), np.zeros(self.HIDDEN, np.float32),
                   np.zeros((self.HIDDEN, len(LETTERS)), np.float32), np.zeros(len(LETTERS), np.float32)]
        first, second = ([np.zeros_like(w) for w in weights] for _ in range(2))
        batches = len(z) // self.BATCH + 1
        step, steps = 0, self.EPOCHS * batches
        for _ in range(self.EPOCHS):
            for batch in np.array_split(rng.permutation(len(z)), batches):
                inp = z[batch] * (rng.random((len(batch), d)) > 0.1) / 0.9
                before = inp @ weights[0] + weights[1]
                kept = (rng.random(before.shape) > self.DROP) / (1 - self.DROP)
                hidden = np.maximum(before, 0) * kept
                error = np.exp(qaida_letters._log_softmax(hidden @ weights[2] + weights[3]))
                error[np.arange(len(batch)), y[batch]] -= 1
                error /= len(batch)
                back = (error @ weights[2].T) * kept * (before > 0)
                slopes = [inp.T @ back + self.DECAY * weights[0], back.sum(0),
                          hidden.T @ error + self.DECAY * weights[2], error.sum(0)]
                step += 1
                rate = self.RATE * (1 - step / steps) + 1e-5
                for i, slope in enumerate(slopes):
                    first[i] = 0.9 * first[i] + 0.1 * slope
                    second[i] = 0.999 * second[i] + 0.001 * slope ** 2
                    size = np.sqrt(second[i] / (1 - 0.999 ** step)) + 1e-8
                    weights[i] = (weights[i] - rate * first[i] / (1 - 0.9 ** step) / size).astype(np.float32)
        self.weights = weights
        return self


def save(nets: list[Net], out: Path) -> None:
    arrays = {"mean": nets[0].mean, "scale": nets[0].scale, "nets": np.array(len(nets))}
    for i, net in enumerate(nets):
        into, into_bias, onto, onto_bias = net.weights
        arrays |= {f"in{i}": (net.directions @ into).astype(np.float16), f"in_bias{i}": into_bias,
                   f"out{i}": onto, f"out_bias{i}": onto_bias}
    np.savez_compressed(out, **arrays)


def train(args) -> None:
    """On the dataset's right recordings, the Qari and the owner; `--without`
    leaves one of them, or one fold of the dataset's speakers, for testing."""
    x, source, group, right, letter = read_features(args.work)
    use = right & (source != args.without)
    if args.without.isdigit():
        use &= ~((source == "dataset") & np.isin(group, FOLDS[int(args.without)]))
    save([Net(seed).fit(x[use], letter[use]) for seed in range(2)], args.out)
    print(f"{args.out.name}: trained on {use.sum()} letters" + (f", without {args.without}" if args.without else ""))


def allowance(args) -> None:
    """How much a model that never heard the Qari doubts his own recordings."""
    args.without, args.out = "qari", args.work / "without_qari.npz"
    if not args.out.exists():
        train(args)
    model, ear, audio = qaida_letters.LetterModel(args.out), second_listener.SecondListener(threads=4), QaidaAudio()
    sounds = json.loads((ROOT / "backend/app/qaida_sounds.json").read_text(encoding="utf-8"))
    lines = []
    for item in sorted(sounds):
        take = qaida_letters.hear(ear, model, audio.samples(item), sounds[item])
        limits = [[round(max(0.0, h.doubt), 1), round(max(0.0, h.missing), 1)] for h in take.sounds]
        if max(map(max, limits)) > 0.5:
            lines.append(f'"{item}": {json.dumps(limits)}')
    out = ROOT / "backend/app/qaida_allowance.json"
    out.write_text("{\n" + ",\n".join(lines) + "\n}\n", encoding="utf-8", newline="\n")
    print(f"{out.name}: {len(lines)} of {len(sounds)} items")


# ── how good it is on speakers it never heard ────────────────────────────────

def speakers(args) -> None:
    x, source, group, right, letter = read_features(args.work)
    test = (source == "dataset") & np.isin(group, FOLDS[args.fold])
    use = right & ~test
    save([Net(seed).fit(x[use], letter[use]) for seed in range(2)], args.work / f"without_{args.fold}.npz")
    model = qaida_letters.LetterModel(args.work / f"without_{args.fold}.npz")
    scores, y, ok = model.scores(x[test]), letter[test], right[test]
    np.savez(args.work / f"speakers_{args.fold}.npz", scores=scores, y=y, right=ok)
    print(f"fold {args.fold}: right letter first {100 * (scores[ok].argmax(1) == y[ok]).mean():.1f}% of {ok.sum()}")


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("features", "train", "allowance", "speakers"))
    for name in ("--work", "--dataset", "--qari", "--own", "--out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--part", default="0/1")
    parser.add_argument("--without", default="", help="qari, own, or a fold 0-5 of the dataset's speakers")
    parser.add_argument("--fold", type=int)
    args = parser.parse_args()
    args.work.mkdir(parents=True, exist_ok=True)
    globals()[args.step](args)


if __name__ == "__main__":
    main()
