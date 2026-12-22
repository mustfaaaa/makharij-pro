"""What the server says to right and to wrong takes of whole Qaida items.

    PY=backend/.venv/Scripts/python.exe
    $PY ml/qaida/takes.py --work W --voice qari --part 0/5       (and the other parts, side by side)
    $PY ml/qaida/takes.py --work W --voice own --own O --part 0/3
    $PY ml/qaida/takes.py --work W --voice 3 --dataset D         (a fold of the dataset's speakers)
    $PY ml/qaida/takes.py --work W --rates

Each voice is judged by a model that never heard it: letters.py train --without
writes them (W/without_qari.npz, without_own.npz, without_3.npz).

There are few recordings of wrong readings, so most wrong takes here are right
ones judged as if something else had been asked for: a reading of س stands for
a learner who says س where the page has ص. `right` are the same recordings
judged as what they are. The last column is what a learner is told is wrong:
for `right` that is a false accusation.
"""
from __future__ import annotations

import argparse
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import letters as lt  # noqa: E402  (puts backend/ and scripts/ on the path)
import numpy as np  # noqa: E402

from app import letter_evidence, qaida_letters as ql, second_listener  # noqa: E402
from app.qaida_audio import QaidaAudio  # noqa: E402

LOOK_ALIKES = ("سصثش", "تطد", "هحء", "ذزظد", "ءع", "قكط", "دضظ", "خغح", "فث", "جش", "رل")
LONG = {"َ": "ا", "ِ": "ۦ", "ُ": "ۥ"}
APP = lt.ROOT / "backend" / "app"


def like(letter: str) -> list[str]:
    return [other for group in LOOK_ALIKES if letter in group for other in group if other != letter]


def recordings(args) -> list[tuple[str, str, object]]:
    """(item, its sounds, how to load a take of it)"""
    sounds = json.loads((APP / "qaida_sounds.json").read_text(encoding="utf-8"))
    if args.voice == "qari":
        audio = QaidaAudio()
        return [(item, said, lambda item=item: audio.samples(item)) for item, said in sounds.items()]
    if args.voice == "own":
        found = []
        for path in sorted(args.own.glob("*.mp3")):
            lesson, letter = path.stem.split("-", 1)
            if lesson == "jazm":            # read with all three vowels, before the content followed the Qari
                said = "".join("ء" + v + lt.CHAR[letter] for v in LONG)
            elif lesson == "tashdeed":
                said = "".join("ء" + v + lt.CHAR[letter] + v for v in LONG)
            elif lesson in ("harakaat", "tanween", "madda", "khari", "leen", "mufradaat", "muqattaat", "mashq1"):
                said = sounds.get(path.stem)
            else:
                continue
            if said:
                found.append((path.stem, said, lambda path=path: lt.load(path, None, 1.0)))
        return found
    args.qari = args.own = Path("none")
    found = []
    for source, group, right, said, _, where in lt.clips(args):
        if source != "dataset":
            break
        if group in lt.FOLDS[int(args.voice)]:
            found.append(("jazm-dataset" if right else "wrong", said, lambda where=where: lt.load(*where)))
    return [found[i] for i in np.random.default_rng(1).permutation(len(found))[:480]]


def judged(args) -> None:
    part, parts = map(int, args.part.split("/"))
    ear = second_listener.SecondListener(threads=2)
    model = ql.LetterModel(args.work / f"without_{args.voice}.npz")
    rng, out, listen, last = np.random.default_rng(part), [], ear.hear_within, {}

    def once(samples):                      # one take is judged as many items: listen to it once
        key = samples.tobytes()
        if key not in last:
            last.clear()
            last[key] = listen(samples)
        return last[key]
    ear.hear_within = once

    def add(kind, item, said, samples):
        take = ql.hear(ear, model, samples, said)
        out.append({"kind": kind, "item": item, "sounds": said, "letters": take.letters,
                    "heard": [(h.sound, h.other, round(h.doubt, 2), round(h.missing, 2)) for h in take.sounds]})

    every = recordings(args)
    mine = every[part::parts]
    for n, (item, said, get) in enumerate(mine):
        samples = get()
        if samples.size < 1600 or float(np.abs(samples).max()) < 1e-3:
            continue
        if item == "wrong":
            add("labelled wrong by the dataset", "jazm-dataset", said, samples)
            continue
        add("right", item, said, samples)
        letters = [i for i, c in enumerate(said) if c in ql.LETTERS]
        drill, _ = ql.drilled(item, said)
        if drill:
            alike = [c for c in like(drill) if c not in said]
            others = [c for c in ql.LETTERS if c not in said and c not in alike]
            for c in alike:
                add("a letter much like it", item, said.replace(drill, c), samples)
            for c in rng.permutation(others)[:4]:
                add("any other letter", item, said.replace(drill, c), samples)
            places = [i for i in letters if said[i] == drill]
            if len(places) > 1 and alike:
                i = places[rng.integers(len(places))]
                add("a like letter once in the drill", item,
                    said[:i] + alike[rng.integers(len(alike))] + said[i + 1:], samples)
        else:
            for i in rng.permutation(letters)[:4]:
                alike = [c for c in like(said[i]) if c not in said[max(0, i - 1):i + 2]]
                if alike:
                    add("a letter much like it", item, said[:i] + alike[rng.integers(len(alike))] + said[i + 1:], samples)
        for i in rng.permutation([i for i, c in enumerate(said) if c in LONG])[:2]:
            vowel = [v for v in LONG if v != said[i]][rng.integers(2)]
            after = said[i + 1:]
            if after and after[0] in LONG.values():
                after = LONG[vowel] + after[1:]
            add("another vowel", item, said[:i] + vowel + after, samples)
        if len(said) >= 6 and item != "jazm-dataset":
            units, _ = letter_evidence.sounds([said])
            probs, _ = once(samples * (ql.PEAK / float(np.abs(samples).max())))
            begins = ql.begins(probs, units)
            i = next((j for j, u in enumerate(units) if u <= len(ql.LETTERS) and j >= len(units) // 2), None)
            if i is not None:
                frame = float(np.arange(len(probs)) @ begins[:, i])
                add("stopped halfway", item, said, samples[:max(3200, int((frame - 6) * 320))])
        other, others_sounds, get_other = mine[(n * 7 + 3) % len(mine)]
        if other != "wrong" and others_sounds != said:
            another = get_other()
            add("another item", item, said, another)
            both = np.concatenate([samples, np.zeros(3200, np.float32), another])
            add("this item and another", item, said, both[:28 * lt.RATE])
    (args.work / f"takes_{args.voice}_{part}.json").write_text(json.dumps(out, ensure_ascii=False), encoding="utf-8")
    print(f"{args.voice} {part}: {len(out)} takes")


def rates(args) -> None:
    allowance = json.loads((APP / "qaida_allowance.json").read_text(encoding="utf-8"))
    voices = defaultdict(lambda: defaultdict(Counter))
    for path in sorted(args.work.glob("takes_*.json")):
        voice = path.stem.split("_")[1]
        for take in json.loads(path.read_text(encoding="utf-8")):
            # The allowance comes from the Qari's own takes, so his are judged without it.
            allowed = None if voice == "qari" else allowance.get(take["item"])
            verdict = ql.judge(ql.Take([ql.Heard(*h) for h in take["heard"]], take["letters"]),
                               take["item"], take["sounds"], allowed)
            voices[voice][take["kind"]][verdict.outcome] += 1
    for voice, kinds in voices.items():
        print(f"\n{voice:34s}{'takes':>7s}{'passed':>9s}{'again':>9s}{'told':>9s}")
        for kind, c in kinds.items():
            n = sum(c.values())
            print(f"  {kind:32s}{n:7d}{c['right'] / n:9.1%}{c['unsure'] / n:9.1%}"
                  f"{(n - c['right'] - c['unsure']) / n:9.1%}")


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("--work", "--dataset", "--own"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--voice", help="qari, own, or a fold 0-5 of the dataset's speakers")
    parser.add_argument("--part", default="0/1")
    parser.add_argument("--rates", action="store_true")
    args = parser.parse_args()
    rates(args) if args.rates else judged(args)


if __name__ == "__main__":
    main()
