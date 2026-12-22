"""How near sound_times comes to the moments a recording itself shows.

A held breath bursting into a vowel is the one place where loudness alone says when
a sound begins: after ت د ط ق ك the vowel starts where the loudness jumps. The jump
is looked for within 0.2 s of the time given, so an error larger than that is not
seen here; those are counted by how many such places show no jump at all.

    cd backend
    python ../ml/eval/measure_sound_times.py yasser_ad_dussary [clips]
"""
import sys
from pathlib import Path

import librosa
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "backend"))

from app import second_listener, sound_times                                    # noqa: E402
from app.examiner import ayah_words                                             # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService                 # noqa: E402
from app.reference_words import RECITATIONS_DIR                                 # noqa: E402

JUMP = 1.2                      # in natural logarithms of the loudness, over 30 ms


def main(qari: str, clips: int = 40) -> None:
    service, listener = PhonemeAnalysisService(), second_listener.load()
    late, places = [], 0
    for path in sorted((RECITATIONS_DIR / qari).glob("*.mp3"))[:clips]:
        y, _ = librosa.load(str(path), sr=16000, mono=True)
        words = [p for _, p in ayah_words(service, int(path.stem[:3]), int(path.stem[3:]))]
        loud = np.log(librosa.feature.rms(y=y, frame_length=320, hop_length=80)[0] + 1e-4)
        for sound in sound_times.sounds(listener, y, words):
            if sound["letter"] not in "تدطقك" or sound["vowel_at"] is None:
                continue
            places += 1
            start, end = int(max(0.0, sound["vowel_at"] - 0.2) * 200), int((sound["vowel_at"] + 0.2) * 200)
            rise = loud[start + 6:end] - loud[start:end - 6]
            if len(rise) and rise.max() > JUMP:
                late.append(sound["vowel_at"] - (start + 3 + int(rise.argmax())) / 200)
    low, middle, high = np.percentile(late, [10, 50, 90])
    print(f"{qari}: {places} vowels after a stop, {len(late)} with a clear jump in loudness")
    print(f"  the time given is {middle:+.2f} s from the jump; 8 in 10 between {low:+.2f} and {high:+.2f} s")
    print(f"  more than 0.05 s away: {100 * np.mean(np.abs(late) > 0.05):.0f}%")


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 40)
