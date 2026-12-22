"""Mistakes made in the sound itself, so that what was said wrong is certain.

planted_mistakes.py changes the text and keeps a correct recitation. That never
shows whether a recogniser hears what is not in the Quran, or writes down the
verse it knows. A learner reciting ten ayat wrong on purpose was told 100%.
So here the recording is changed: one sound of a correct recitation is cut
shorter, drawn out, or replaced by the same reciter's own voice saying another
sound elsewhere.

    short_must      a madd every reciter lengthens, cut to two counts
    short_next      a madd before a hamza in the next word, cut to two counts
    short_natural   a natural madd cut to a short vowel
    long_natural    a natural madd drawn out to about five counts
    haraka          a letter with another short vowel
    letter          a letter exchanged for the one it is usually confused with
    same            a letter exchanged for itself: what the cutting alone does
    short_ghunnah   a ghunnah, an ikhfa, an idgham with its hum, a doubled letter:
    short_ikhfa     each cut to the length of an ordinary letter
    short_idgham
    short_shaddah
    izhar           a noon said clearly where it must merge into the next word
    extra_ghunnah   a noon or meem that must stay clear (عَذَابٌ أَلِيمٌ), hummed: the
                    reciter's own ghunnah or ikhfa from elsewhere put in its place
    drawn_noon      ... drawn out to the length of the reciter's ghunnah

    for k in 0 1 2 3: python ml/eval/spliced_mistakes.py <qari|crowd> k 4 [voices] [kind,kind]

    untouched       the recording as it was: every flag here is a false one

Writes ml/data/spliced_<who>_<k>.jsonl: what both recognisers heard of each word,
and how strongly the second one's audio scores argue for another sound.
"""
from __future__ import annotations

import json
import random
import sys
from collections import defaultdict
from pathlib import Path

import librosa
import numpy as np

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import held_sounds, letter_evidence, second_opinion  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.second_listener import MAX_SECONDS, SAMPLE_RATE, SecondListener  # noqa: E402

DATA = REPO / "ml" / "data"
FRAME = int(held_sounds.FRAME_SEC * SAMPLE_RATE)
SHORT, LONG = "َُِ", "اۥۦ"
CONFUSIONS = ["عء", "حه", "صس", "قك", "طت", "ذز", "ضد", "غخ", "ثس", "ظذ", "ذد", "ظز"]
OTHER = defaultdict(list)
for pair in CONFUSIONS:
    OTHER[pair[0]].append(pair[1])
    OTHER[pair[1]].append(pair[0])
KINDS = ("short_must", "short_next", "short_natural", "long_natural", "haraka", "letter", "same",
         "short_ghunnah", "short_ikhfa", "short_idgham", "short_shaddah", "izhar", "extra_ghunnah", "drawn_noon")


def join(parts):
    """The pieces one after another, each faded into the next over 8 ms."""
    fade = int(0.008 * SAMPLE_RATE)
    ramp = np.linspace(0, 1, fade, dtype=np.float32)
    out = parts[0].astype(np.float32)
    for part in parts[1:]:
        if len(out) < fade or len(part) < fade:
            out = np.concatenate([out, part])
            continue
        out = np.concatenate([out[:-fade], out[-fade:] * (1 - ramp) + part[:fade] * ramp, part[fade:]])
    return out


class Clip:
    """A recitation of one ayah with the time of each of its sounds."""

    def __init__(self, listener, samples, words):
        self.samples, self.words = samples, words
        self.runs = listener.hear(samples)[1]
        self.sounds = held_sounds._expected(words)           # (symbol, counts, word, rule)
        self.at = held_sounds._align([s[0] for s in self.sounds], [r.symbol for r in self.runs])

    def clear(self, i):
        """Sound i was heard as the text has it, between two others."""
        r = self.at[i]
        return r is not None and 0 < r < len(self.runs) - 1 and self.runs[r].symbol == self.sounds[i][0]

    def edge(self, r):
        """Where run r begins: half way from the end of the one before."""
        return int((self.runs[r - 1].last + self.runs[r].first + 1) / 2 * FRAME)

    def span(self, i):
        return self.edge(self.at[i]), self.edge(self.at[i] + 1)

    def syllables(self):
        """(position of the letter, letter, vowel) for each single letter with a short vowel
        that is followed by another letter."""
        for i in range(1, len(self.sounds) - 2):
            (c, n, _, _), (v, _, _, _), (after, _, _, _) = self.sounds[i:i + 3]
            if n == 1 and v in SHORT and c not in SHORT + LONG and after not in SHORT + LONG and all(
                    self.clear(j) for j in (i, i + 1, i + 2)) and self.at[i + 1] == self.at[i] + 1:
                yield i, c, v

    def syllable(self, i):
        return self.samples[self.edge(self.at[i]):self.edge(self.at[i] + 2)]


def shortened(clip, i, seconds):
    """The recording with the middle of sound i cut out, [seconds] of it left."""
    start, end = clip.span(i)
    keep = int(seconds * SAMPLE_RATE)
    if end - start < keep * 1.35:
        return None
    return join([clip.samples[:start + keep // 2], clip.samples[end - keep // 2:]])


def drawn_out(clip, i, seconds):
    start, end = clip.span(i)
    third = (end - start) // 3
    middle = clip.samples[start + third:end - third]
    rate = len(middle) / max(1, int(seconds * SAMPLE_RATE) - 2 * third)
    if len(middle) < 1024 or rate > 0.7:
        return None
    longer = librosa.effects.time_stretch(middle.astype(np.float32), rate=rate, n_fft=512)
    return join([clip.samples[:start + third], longer, clip.samples[end - third:]])


def with_clear_noon(clip, i, noon, seconds):
    """Sound i no longer merged with the noon before it: the noon said, then an ordinary letter."""
    start, end = clip.span(i)
    keep = min(end - start, int(seconds * SAMPLE_RATE))
    return join([clip.samples[:start], noon, clip.samples[end - keep:]])


def with_hum(clip, i, hum):
    """Sound i, a clear noon or meem, with [hum] in its place."""
    start, end = clip.span(i)
    was = clip.samples[start:end]
    level = np.sqrt((np.mean(was ** 2) + 1e-9) / (np.mean(hum ** 2) + 1e-9))
    return join([clip.samples[:start], hum * float(np.clip(level, 0.3, 3)), clip.samples[end:]])


def exchanged(clip, i, donor):
    before, after = clip.samples[:clip.edge(clip.at[i])], clip.samples[clip.edge(clip.at[i] + 2):]
    was = clip.syllable(i)
    level = np.sqrt((np.mean(was ** 2) + 1e-9) / (np.mean(donor ** 2) + 1e-9))
    return join([before, donor * float(np.clip(level, 0.3, 3)), after])


def mistakes(clips, rng, each, kinds=KINDS):
    """(kind, clip, word, what was done, samples) for one voice's clips."""
    donors = defaultdict(list)
    naturals, shorts, letters, noons = [], [], [], []
    hums = defaultdict(list)
    for clip in clips:
        for i, c, v in clip.syllables():
            donors[c, v].append((clip, i))
            a, b = clip.span(i + 1)
            shorts.append((b - a) / SAMPLE_RATE)
        naturals += [(b - a) / SAMPLE_RATE for i, s in enumerate(clip.sounds)
                     if s[0] in LONG and s[1] == 2 and clip.clear(i) for a, b in [clip.span(i)]]
        for i, (symbol, counts, _, _) in enumerate(clip.sounds):
            if counts == 1 and symbol not in SHORT + LONG and clip.clear(i):
                a, b = clip.span(i)
                letters.append((b - a) / SAMPLE_RATE)
                if symbol == "ن":
                    noons.append(clip.samples[a:b])
            elif counts >= 3 and symbol in "نمں۾" and clip.clear(i):
                a, b = clip.span(i)
                hums["ن" if symbol in "نں" else "م"].append(clip.samples[a:b])
    if len(naturals) < 3 or len(shorts) < 3:
        return
    natural, short, letter = (float(np.median(x)) for x in (naturals, shorts, letters))
    held = {letter: float(np.median([len(h) for h in found])) / SAMPLE_RATE for letter, found in hums.items()}
    places = defaultdict(list)
    for clip in clips:
        for i, (symbol, counts, word, rule) in enumerate(clip.sounds):
            if not clip.clear(i):
                continue
            if rule == "clear" and hums[symbol] and clip.clear(i + 1) and clip.at[i + 1] == clip.at[i] + 1:
                places["extra_ghunnah"].append((clip, i, None))
                places["drawn_noon"].append((clip, i, None))
            if rule == "madd":
                places["short_must"].append((clip, i, None))
            elif symbol in LONG and rule == "ahead":
                places["short_next"].append((clip, i, None))
            elif symbol in LONG and counts == 2 and i + 2 < len(clip.sounds):
                places["short_natural"].append((clip, i, None))
                places["long_natural"].append((clip, i, None))
            elif symbol in "نم" and counts >= 3:
                places["short_ghunnah"].append((clip, i, None))
            elif symbol in "ں۾" and counts >= 3:
                places["short_ikhfa"].append((clip, i, None))
            elif symbol in "يو" and counts >= 3:
                places["short_idgham"].append((clip, i, None))
            elif symbol not in SHORT + LONG and counts == 2:
                places["short_shaddah"].append((clip, i, None))
            if noons and word and clip.sounds[i - 1][2] < word and held_sounds.takes_in_noon(clip.words, word):
                places["izhar"].append((clip, i, None))
        for i, c, v in clip.syllables():
            word = clip.sounds[i][2]
            if clip.sounds[i + 1][2] != word:
                continue
            for w in SHORT:
                if w != v and donors[c, w]:
                    places["haraka"].append((clip, i, (c, w)))
            for d in OTHER[c]:
                if donors[d, v]:
                    places["letter"].append((clip, i, (d, v)))
            if len(donors[c, v]) > 1:
                places["same"].append((clip, i, (c, v)))
    for kind in kinds:
        rng.shuffle(places[kind])
        made = 0
        for clip, i, into in places[kind]:
            if made >= each:
                break
            symbol = clip.sounds[i][0]
            if kind in ("short_must", "short_next"):
                samples, done = shortened(clip, i, natural), f"{symbol} 2"
            elif kind == "short_natural":
                samples, done = shortened(clip, i, max(0.03, short * 0.3)), f"{symbol} 0"
            elif kind.startswith("short_"):
                samples, done = shortened(clip, i, letter), f"{symbol} 1"
            elif kind == "extra_ghunnah":
                samples, done = with_hum(clip, i, rng.choice(hums[symbol])), f"{symbol} 3 {clip.sounds[i + 1][0]}"
            elif kind == "drawn_noon":
                samples, done = drawn_out(clip, i, held[symbol]), f"{symbol} 3 {clip.sounds[i + 1][0]}"
            elif kind == "izhar":
                samples, done = with_clear_noon(clip, i, rng.choice(noons), letter), f"ن {symbol}"
            elif kind == "long_natural":
                samples, done = drawn_out(clip, i, natural * 2.5), f"{symbol} 5"
            else:
                options = [(o, j) for o, j in donors[into] if (o, j) != (clip, i)]
                if not options:
                    continue
                o, j = rng.choice(options)
                samples, done = exchanged(clip, i, o.syllable(j)), f"{symbol}{clip.sounds[i + 1][0]}>{''.join(into)}"
            if samples is None:
                continue
            made += 1
            yield kind, clip, clip.sounds[i][2], done, samples


def voices(who):
    """(voice, [(surah, ayah, file)]) whose ayat can lend each other sounds."""
    if who == "qari":
        for folder in sorted((DATA / "qari").iterdir()):
            files = sorted(folder.glob("*.mp3")) if folder.is_dir() else []
            if len(files) >= 5:
                yield folder.name, [(int(f.stem[:3]), int(f.stem[3:6]), f) for f in files]
    else:                                                     # a different voice in every file
        for f in sorted((DATA / "tarteel_users" / "wav").glob("*.wav")):
            surah, ayah = f.stem.split("_")[:2]
            yield f.stem, [(int(surah), int(ayah), f)]


def judged(service, listener, samples, surah, ayah):
    """What the app says of each word, before and after the second recogniser, and why."""
    tokens, times = service.decode_samples(samples)
    results = [w for w in service.analyze_decoded_span(tokens, times, surah, ayah, surah, ayah) if w.expected_phonemes]
    first = [None if w.correct or not w.recited else w.error_type for w in results]
    sounds, runs = listener.hear(samples[:int(MAX_SECONDS * SAMPLE_RATE)])
    units, owners = letter_evidence.sounds([w.expected_phonemes for w in results])
    letters = ["", *letter_evidence.UNITS]
    evidence = [[owner, letters[unit], letters[other], round(value, 2)] for owner, unit, (value, other) in
                zip(owners, units, letter_evidence.evidence(sounds, units))]
    second_opinion.review(listener, samples, results)
    return {"place": [surah, ayah], "words": [
        [w.word_index, w.display_word, w.expected_phonemes, w.predicted_phonemes, w.recited, flag,
         None if w.correct or not w.recited else w.error_type, w.review_status] for w, flag in zip(results, first)],
        "evidence": evidence, "runs": [[r.symbol, r.counts, r.first, r.last] for r in runs]}


def main() -> int:
    who, k, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    limit, each = (47, 4) if who == "qari" else (int(sys.argv[4]) if len(sys.argv) > 4 else 600, 1)
    kinds = tuple(sys.argv[5].split(",")) if len(sys.argv) > 5 else KINDS
    service, listener = PhonemeAnalysisService(), SecondListener()
    everyone = list(voices(who))
    random.Random(7).shuffle(everyone)
    name = who if kinds == KINDS else f"{who}_{kinds[0]}"
    with open(DATA / f"spliced_{name}_{k}.jsonl", "w", encoding="utf-8") as out:
        for name, files in everyone[:limit][k::n]:
            rng = random.Random(name)
            rng.shuffle(files)
            clips = []
            for surah, ayah, path in files[:14]:
                words = [(w[0], w[1]) for w in service._mapper.words(surah, ayah) if w[1]]
                samples = librosa.load(path, sr=SAMPLE_RATE, mono=True)[0]
                if not words or not 2 < len(samples) / SAMPLE_RATE < 24 or (ayah == 1 and surah != 1):
                    continue
                clip = Clip(listener, samples, words)
                right = sum(clip.clear(i) for i in range(len(clip.sounds)))
                if right < 0.85 * (len(clip.sounds) - 2):     # not this ayah, or badly recorded
                    continue
                clip.place = (surah, ayah)
                clips.append(clip)
            cases = [("untouched", clip, None, "", clip.samples) for clip in clips[:3] if "same" in kinds]
            for kind, clip, word, done, samples in cases + list(mistakes(clips, rng, each, kinds)):
                row = {"who": name, "kind": kind, "word": word, "done": done}
                out.write(json.dumps({**row, **judged(service, listener, samples, *clip.place)}, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
