"""Real word-level Tajweed analysis via the Quran-Lab phoneme model
(user-approved integration, see makharij_audit). Replaces the earlier
wav2vec2+DTW approach, which depended on a checkpoint that never finished
downloading -- this model gives both phoneme recognition AND per-token
timestamps from a single streaming pass, verified end-to-end against 8 real
Rattil clips (6/8 exact matches, 4.1% aggregate character error, consistent
with the model's own documented ~3.65% real-audio phoneme error rate).

Not a black box: every word-level verdict below traces back to (a) the
model's actual predicted phoneme tokens and their real timestamps, and
(b) the model's own documented expected phoneme sequence for that exact
ayah (ordered_quran_phonemes.json) -- never a fabricated or random result.

Scope note: analysis runs over an *ayah range* (a whole surah by default), not
a single ayah. A user recites continuously and stops wherever they stop, so
scoring one hardcoded ayah made every word after it look like a mistake --
the recognizer transcribed the rest of the surah correctly and the comparison
had nowhere to put it. `analyze_range` aligns the whole recitation against the
whole range and reports how far the user actually got, so words beyond that
point are reported as "not recited" rather than as errors.
"""
import io
import json
import logging
import os
import re
import threading
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

import librosa
import numpy as np
import sherpa_onnx

from . import tajweed_diff
from . import duration_verifier
from . import letter_evidence
from .tajweed_diff import align as _align
from .word_mapping import BASMALA_AYAH, WordMapper, other_ways

logger = logging.getLogger(__name__)

MODEL_DIR = Path(__file__).resolve().parent.parent / "models_cache" / "quran-lab-zipformer"
SAMPLE_RATE = 16000

# What follows the last of a recording into the recognizer (see finish_stream):
# 1.5 s of very quiet noise at about -80 dBFS rather than digital silence. The
# same samples every time -- a fixed seed, generated once -- so a recording
# always decodes to the same tokens, and the live socket and the upload agree.
#
# Digital silence (exact zeros) is a signal no microphone produces, and the
# model never heard it in training. Ending on it cost the soft closing madd a
# learner trails off on: ٱلرَّحِيمِ came out ررَحِ and was reported as a dropped
# madd.
#
# Why -80 and not louder: the padding must stay below the recording's own
# background. The median learner recording's noise floor is -56 dBFS and 40%
# sit within 5 dB of -60, and padding at that level puts a quiet held final
# vowel right on the decoder's decision boundary -- at -60 dBFS a correctly
# recited ٱلرَّحِيمِ lost its madd, and which recordings did so changed with
# the noise sample alone. At -80 (below 95% of recordings' floors), measured
# over the 773 labelled learner recordings: madd flags on correctly recited
# clips 29 -> 21, no correct word newly flagged, the same with a second noise
# sample, and no change on 865 professional recitations. See
# ml/eval/tajweed_rules/results/PADDING_STRATEGIES.md.
END_PADDING = (np.random.default_rng(0).standard_normal(int(1.5 * SAMPLE_RATE))
               * 10 ** (-80 / 20)).astype(np.float32)

# MEASURED AND REJECTED -- kept off. The same quiet noise, but *before* the
# recording, to test whether the opening ء is lost because the streaming encoder
# starts cold. Over the 773 labelled learner clips (notebook 12) 0.5 s cut false
# alarms 40.2% -> 38.0% but also cut caught mistakes 72.9% -> 67.4%: it costs
# more real detections than false ones. The opening-ء case is handled by
# tajweed_diff.ONSET_HAMZA_TOLERANT instead. The switch remains so the
# measurement can be repeated.
LEAD_PADDING_SECONDS = float(os.environ.get("MAKHARIJ_LEAD_PADDING_SECONDS", "0"))
LEAD_PADDING = (np.random.default_rng(1).standard_normal(int(LEAD_PADDING_SECONDS * SAMPLE_RATE))
                * 10 ** (-80 / 20)).astype(np.float32)

# A word counts as actually heard when at least this fraction of its expected
# phoneme characters matched, and at least this many characters matched
# outright. Below either bar the word is skipped (inside the recited span) or
# never reached (outside it). The absolute floor matters as much as the ratio:
# Arabic phoneme strings share a handful of very common characters, so a long
# unrecited word can pick up a 1-in-3 "match" purely by chance from alignment
# spill -- measured, ٱلضَّآلِّينَ scored 0.35 off a recitation that stopped two
# ayahs earlier, which was enough to claim the user had recited the whole surah.
HEARD_MATCH_RATIO = 0.5
HEARD_MATCH_MIN_CHARS = 3

# Where the recitation stopped (see _where_it_stopped). The recording is laid
# along the text from its beginning, a point for a sound that agrees and one
# off for a sound that differs, is missing or is extra, and it stopped at the
# word that leaves the most points. Text never reached can only lose points, and
# so can an Ameen or anything else said after the last word.
#
# It used to be the last word that matched 85%. A real last word often does not:
# stopping shortens its madd. Over 699 places professional Qaris stopped at, that
# last word came back as "not recited" 264 times.
#
# A last word must earn this many points over stopping before it, so that two
# sounds of something else do not count as one.
STOP_MIN_GAIN = 2
# And the first words of a new ayah, this share of what they are worth, while
# they are all there is of it: after the ayah before, an Ameen is half of أَلَآ.
NEW_AYAH_MIN_GAIN = 0.7
NEW_AYAH_CHARS = 20
# Leaving out a whole stretch, of the text or of the recording, costs this much
# and then almost nothing: ayat skipped, a phrase said twice, talking in between.
# A little less between two words, which is where people do those things. Given
# to a word, a phrase said twice made that word a mistake nearly every time.
SKIP_COST = 6
SKIP_COST_INSIDE_WORD = 7
SKIP_COST_PER_CHAR = 0.05
# A few sounds left over after the last word are part of how it was said, unless
# there was a silence this long before them.
LEFTOVER_PAUSE_SEC = 0.7

# A word said badly can cost more points than it earns, and then it was not said at
# all as far as the above goes: ٱلضَّآلِّينَ with a light "d" or "z" for its first
# letter, or said twice, was "not recited", and the live cursor stood at the word
# before (reported 2026-12-24). It was said when all its consonants are there in
# order, near ones counting half a mistake. An Ameen has one of that word's three.
#
# Two consonants (rabbi, ad-deen) are too few to look for: those have to come next,
# with no more than one sound of the word different, and be said to their last sound.
SAID_BADLY_MIN_CONSONANTS = 3
SAID_BADLY_LOOK_CHARS = 60
# What a consonant is said as when it misses its place, or heard as: the recogniser
# wrote "q" for the ض of 10 of 42 Qaris when a silence of 3 s came before it.
NEAR = {"ض": "ظدذزطق", "ظ": "ضذز", "ذ": "زدظث", "ز": "ذظسض", "ث": "سذت", "س": "صثز", "ص": "س",
        "ط": "تضد", "ت": "طد", "د": "ضتطذ", "ح": "هخع", "ه": "حء", "خ": "حغق", "غ": "خقع",
        "ع": "ءغح", "ء": "عه", "ق": "كغخ", "ك": "ق", "ل": "ر", "ر": "ل", "ن": "م", "م": "ن"}

# How many words ahead of the live cursor `live_advance` looks. Two ayahs'
# worth is far more than a reciter covers between updates, and keeping it small
# is what stops the cursor from matching identical text elsewhere in the surah.
LIVE_LOOKAHEAD_WORDS = 12
# Phonemes the live cursor will let pile up unmatched before it gives up on the
# word it is waiting for and resynchronizes onto the next word it did hear --
# roughly two words' worth, so a single mispronounced word doesn't freeze the
# highlight for the rest of the recitation.
LIVE_RESYNC_TAIL_CHARS = 20
# The same wait, but at the very opening, where the cursor has not confirmed a
# single word yet. The expected text starts at the Basmala; a reciter may begin
# at the ayah itself, or say the ta'awwudh first. With the general wait the
# highlight sat still for a measured 5 seconds at the top of Al-Mulk -- the
# whole of its first ayah. Nothing is being tracked yet, so there is no cursor
# to lose: about one word of phonemes is evidence enough for where they began,
# and the frontier bar below still has to be cleared before anything lights up.
LIVE_START_RESYNC_TAIL_CHARS = 10
# How much wider than the recognized tail the expected-text window may be.
# Just enough slack for the word currently being spoken, no more -- see
# live_advance for what a wide window does to a short tail.
LIVE_WINDOW_SLACK = 1.5
# How many sounds a run of heard words may take, as a multiple of what they have.
LIVE_MOST_SAID = 1.5
# Finding the reciter again once the cursor has lost them (see _relocate): the
# last sounds heard are looked for in the text around the cursor.
#
# How many of the last sounds: enough to be found in one place only, so more are
# used while two places fit about equally well.
LIVE_FIND_CHARS = (24, 40, 60)
LIVE_FIND_START_CHARS = 12
# How well they must fit, and how much better than anywhere else, in sounds.
LIVE_FIND_RATIO = 0.72
LIVE_FIND_MARGIN = 3
# Where they are looked for, in words. Behind the cursor because a reciter who
# repeats an ayah is not further on; ahead by as much as was said since, for one
# who left some words out, and never less than an ayah or two.
LIVE_FIND_BEHIND_WORDS = 60
LIVE_FIND_AHEAD_WORDS = 40
# The word at the *frontier* of a live advance -- the one the cursor is about
# to claim the reciter has just finished -- is judged by the same stricter bar
# the final analysis uses for the end of its span, and for the same reason.
#
# Live it matters more, not less. The frontier word is by construction still
# being spoken: audio for it is only half-arrived, so half its phonemes match,
# so the lenient interior bar (HEARD_MATCH_RATIO, 0.5) clears it and the
# highlight steps onto a word the reciter has not reached. That is what makes
# the highlight run a word -- and at an ayah boundary, a whole line -- ahead of
# the voice.
#
# Holding a word back costs nothing here: the cursor is retried a few times a
# second, so a word withheld now is claimed ~0.35s later once its audio has
# actually arrived. The unconsumed phonemes stay in the tail and are re-matched
# on the next round, so nothing is lost by waiting.
#
# This one judges a word still being spoken: at 0.85 the live cursor ran ahead
# of the voice on 0 of 850 updates, against 13
# without it (ml/eval/crossmodel/measure_live_overrun.py).
LIVE_FRONTIER_RATIO = 0.85
LIVE_FRONTIER_MIN_CHARS = 4

# What is said before reciting begins, and is not part of the text: "I seek refuge
# in Allah", and the Basmala where the text has none. Either was said when no more
# than this share of it was heard differently. In 220 recordings of a first ayah,
# those that open with the Basmala are within 0.2 of it and the others beyond 0.5.
ISTIADHA = "ءَعُۥۥذُبِللَااهِمِنَششَيطَاانِررَجِۦۦۦۦم"
FORMULA_MOST_WRONG = 0.4

# Alignment is O(len(predicted) x len(expected)) in pure Python. A recitation
# is always a prefix of the requested range, so the expected side is trimmed to
# what the audio could plausibly have covered before the DP runs; anything past
# that is reported as not recited without being aligned at all.
#
# The floor exists only to give a short/garbled recognition (background noise
# eating most of the emitted characters) enough room to still find the words
# it did say -- it must NOT be large enough to admit whole extra ayahs, because
# the re-align loop below only ever *shrinks* this window, never grows it back.
# Measured failure at the old floor of 200: a 3-second, 30-character Bismillah
# recognition got an initial window spanning into ayah 3 -- and because Al-
# Fatihah's ayah 3 ("الرحمن الرحيم") is phonetically identical to the tail of
# ayah 1's Basmala, that distant text scored as a genuine match and never got
# trimmed back out, reporting ayah 2 as confidently mispronounced/skipped
# despite never having been recited at all. 60 chars is roughly one extra
# ayah's worth of slack -- enough for recognizer noise, not enough to reach a
# repeated phrase several ayahs away.
EXPECTED_LENGTH_SLACK = 1.8
EXPECTED_LENGTH_FLOOR = 30
MAX_DP_CELLS = 12_000_000

# ── Long recitations, and recitations that run on into the next surah ────────
#
# One alignment over the whole recording stops working past a few minutes.
# MAX_DP_CELLS caps the expected side at 12M / (recognised characters), and a
# reciter produces 7-8 phoneme characters a second (measured on the bundled
# Qari clips), so past ~2,600 characters the expected text the aligner may see
# is shorter than what was recited. Measured: 18 minutes of Sudais from 2:57 to
# 2:110 came back as 166 of 1,196 words recited, "reached" 2:62, with the rest
# of the audio piled onto the last word it did see.
#
# So a recording longer than SINGLE_PASS_MAX_CHARS is aligned a window at a
# time, each window the same steps as before on a bounded stretch of audio.
# Only words whose audio ends SETTLE_MARGIN_CHARS before the window does are
# settled in it; the rest are aligned again, with what follows them, in the
# next window. Recordings up to SINGLE_PASS_MAX_CHARS (about five minutes)
# take exactly the one pass they always did, so everything measured on them
# still holds.
SINGLE_PASS_MAX_CHARS = 2400
WINDOW_CHARS = 1600
SETTLE_MARGIN_CHARS = 160

# At a surah boundary the next surah is analysed as a segment of its own, from
# its ayah 1, so the optional Basmala check above decides whether the reciter
# said it -- the same check a recitation beginning at that surah gets. While
# the first surah is aligned, the text that follows it is aligned too (at
# least this many words, and as far as the budget reaches), and never scored:
# without somewhere to go, the next surah's audio would pile onto the last
# word of this one (the failure the final cut in _score exists for).
GUARD_WORDS = 12
# Fewer recognised characters than this after a surah's last word is the tail
# of that word or noise, not the start of the next surah.
CONTINUE_MIN_CHARS = 8


def _consonants(sounds) -> list[tuple[str, int, int]]:
    """(consonant, where it begins, where it ends) in [sounds]; a doubled one is one."""
    found: list[tuple[str, int, int]] = []
    for i, ch in enumerate(sounds):
        ch = letter_evidence.folded(ch)
        if ch not in letter_evidence.CONSONANTS:
            continue
        if found and found[-1][2] == i and found[-1][0] == ch:
            found[-1] = (ch, found[-1][1], i + 1)
        else:
            found.append((ch, i, i + 1))
    return found


def said_badly(heard: list[str], word: str, before: str, still_reciting: bool = False) -> tuple[int, int] | None:
    """Where in [heard] the [word] was said, however badly; None if it was not.
    See SAID_BADLY_MIN_CONSONANTS. [before]: the text recited up to that word, for
    a phrase of it said again is not the next word. [still_reciting]: a word with a
    consonant too few may be one that is not finished ("yu'minu", of "yu'minoon")."""
    wanted = [c for c, _, _ in _consonants(word)]
    said = _consonants(heard[:SAID_BADLY_LOOK_CHARS])
    if "و" not in wanted:                                   # "dwaalleen"
        said = [s for k, s in enumerate(said) if s[0] != "و" or not k or said[k - 1][2] != s[1]]
    n = len(wanted)
    short = n < SAID_BADLY_MIN_CONSONANTS
    if n < 2 or len(said) < n - 1:
        return None
    if short:
        said = said[:n]
    # cost[i][j]: [wanted][:i] against what ends at [said][:j], begun anywhere.
    cost = [[0.0] * (len(said) + 1)]
    begun = [list(range(len(said) + 1))]
    for i, want in enumerate(wanted, 1):
        cost.append([float(i)])
        begun.append([0])
        for j, (got, _, _) in enumerate(said, 1):
            same = 0.0 if got == want else 0.5 if got in NEAR.get(want, "") else 1.0
            cost[i].append(0.0)
            begun[i].append(0)
            cost[i][j], begun[i][j] = min(
                (cost[i - 1][j - 1] + same, begun[i - 1][j - 1]),
                (cost[i - 1][j] + 1, begun[i - 1][j]),
                (cost[i][j - 1] + 1, begun[i][j - 1]))
    # Its last consonant has to be there: until then it is still being said.
    ends = [j for j in range(1, len(said) + 1)
            if said[j - 1][0] == wanted[-1] or said[j - 1][0] in NEAR.get(wanted[-1], "")]
    if not ends:
        return None
    # Said twice, the second time is the one meant.
    at = min(ends, key=lambda j: (cost[n][j], -j))
    if cost[n][at] > (0.5 if n <= SAID_BADLY_MIN_CONSONANTS else n / 4):
        return None
    if still_reciting and at - begun[n][at] < n:
        return None
    start, end = said[begun[n][at]][1], said[at - 1][2]
    while end < len(heard) and letter_evidence.folded(heard[end]) not in letter_evidence.CONSONANTS:
        end += 1
    # How long anything was held is no part of which word it was.
    stretch, word, before = (re.sub(r"(.)\1+", r"\1", "".join(s)) for s in (heard[start:end], word, before))
    wrong = tajweed_diff.align(stretch, word)[0]
    if short and (wrong > 1 or stretch[-1] != word[-1] and word[-1] not in letter_evidence.CONSONANTS):
        return None
    if word[-1] in letter_evidence.LONG_VOWELS and stretch[-1] in letter_evidence.CONSONANTS:
        return None                                          # "falam", and "falamma" not finished
    # As near to what was recited before: the word may be there too (ayah 3 of
    # Al-Fatiha is the end of its first), but exactly that is a phrase said again.
    again = _cost_of_ending_at(list(stretch), np.array([ord(c) for c in before])).min() if before else len(word)
    if again < wrong or again == 0:
        return None
    return start, end


def _cost_of_ending_at(query: list[str], text: np.ndarray) -> np.ndarray:
    """For each position in [text] (character codes), the fewest edits between
    [query] and some stretch of the text that ends there."""
    steps = np.arange(text.size + 1)
    row = np.zeros(text.size + 1, dtype=np.int64)
    for n, char in enumerate(query, 1):
        above = row
        row = above + 1
        row[1:] = np.minimum(row[1:], above[:-1] + (text != ord(char)))
        row[0] = n
        row = np.minimum.accumulate(row - steps) + steps
    return row


class _Path:
    """The sounds heard laid along the text of [words] from its beginning, for
    the most points (see STOP_MIN_GAIN). In whole numbers: a point is _POINT."""

    _POINT = round(1 / SKIP_COST_PER_CHAR)

    def __init__(self, heard: list[str], words: list[tuple[int, int, str, str]]):
        self.heard = heard
        self.codes = np.array([ord(c) for w in words for c in w[3]])
        self.ends = np.cumsum([len(w[3]) for w in words])
        size, point = self.codes.size + 1, self._POINT
        never = -10 ** 8
        steps = np.arange(size, dtype=np.int32)
        between = np.zeros(size, dtype=bool)
        between[0] = between[self.ends] = True
        inside = np.where(between, 0, point * (SKIP_COST_INSIDE_WORD - SKIP_COST)).astype(np.int32)
        # Leaving sound out happens at one place in the text, leaving text out at two.
        self.skip_sound = point * SKIP_COST + inside
        self.leave, self.land = point * SKIP_COST + inside, inside

        def along(row):
            """Let text go unheard: a sound at a time, or a whole stretch."""
            row = np.maximum.accumulate(row + point * steps) - point * steps
            return np.maximum(row, np.maximum.accumulate(row + steps - self.leave) - steps - self.land)

        self.points = np.empty((len(heard) + 1, size), dtype=np.int32)
        self.skipping = np.empty_like(self.points)        # inside a stretch of extra sound
        row = np.full(size, never, dtype=np.int32)
        row[0] = 0
        self.points[0] = row = along(row)
        self.skipping[0] = skipping = np.full(size, never, dtype=np.int32)
        for i, char in enumerate(heard, 1):
            skipping = np.maximum(skipping, row - self.skip_sound) - 1
            new = np.maximum(row - point, skipping)
            new[1:] = np.maximum(new[1:], row[:-1] + np.where(self.codes == ord(char), point, -point))
            row = along(new).astype(np.int32)
            self.points[i], self.skipping[i] = row, skipping

    def at_word_ends(self) -> np.ndarray:
        """[i, w]: points of the first i sounds against the text through word w."""
        return self.points[:, self.ends] / self._POINT

    def blocks(self, i: int, j: int) -> list[tuple[int, int, int, int]]:
        """The stretches (first sound, end, first text character, end) that belong
        together on the way to (i, j). Whatever lies between them was left out."""
        points, skipping, point = self.points, self.skipping, self._POINT
        out = []
        i1, j1 = i, j
        while i or j:
            here = points[i, j]
            if i and j and here == points[i - 1, j - 1] + (point if self.codes[j - 1] == ord(self.heard[i - 1])
                                                           else -point):
                i, j = i - 1, j - 1
            elif i and here == points[i - 1, j] - point:
                i -= 1
            elif j and here == points[i, j - 1] - point:
                j -= 1
            else:
                out.append((i, i1, j, j1))
                if i and here == skipping[i, j]:
                    while skipping[i, j] != points[i - 1, j] - self.skip_sound[j] - 1:
                        i -= 1
                    i -= 1
                else:
                    text = np.arange(j)
                    from_ = points[i, :j] - self.leave[:j] - (j - text) - self.land[j]
                    j = int(np.flatnonzero(from_ == here)[-1])
                i1, j1 = i, j
        out.append((0, i1, 0, j1))
        out.reverse()
        # One letter held on and on is not talking: it is still the word's.
        for k in range(1, len(out)):
            (i0, i1, j0, j1), start = out[k - 1], out[k][0]
            if 0 < i1 < start and set(self.heard[i1:start]) == {self.heard[i1 - 1]}:
                out[k - 1] = (i0, start, j0, j1)
        return out


@dataclass
class WordPhonemeResult:
    ayah_number: int
    word_index: int          # index of this word within its own ayah
    display_word: str
    predicted_phonemes: str
    expected_phonemes: str
    start_sec: float
    end_sec: float
    correct: bool
    recited: bool            # False == the user never got this far (or started later)
    edit_distance: int
    confidence: float
    error_type: str | None
    explanation: str | None
    # Last, and defaulted, so results built positionally elsewhere still work.
    # A recitation can run from one surah into the next, so an ayah number
    # alone no longer says where a word is.
    surah_number: int = 0
    # Set by verdict_policy when audio quality requires a second opinion.
    # None means the ordinary policy applies (not recited -> unjudged,
    # correct -> correct, generic makhraj -> review, named rule -> confirmed).
    review_status: str | None = None
    duration_evidence: dict | None = None
    evidence_count: int = 0
    # On the last word recited, when something was said after it -- the ayah after
    # the one asked for, an Ameen: when that begins, so that nobody listens to it
    # as part of this word.
    followed_at_sec: float | None = None


@dataclass
class _Scored:
    """What one alignment pass over part of a recitation concluded."""
    results: list[WordPhonemeResult]
    # How many of the words handed in are decided -- all of them, unless the
    # pass was asked to settle only what lies well before its window's end.
    settled: int
    # How many of the window's recognised characters those words account for.
    consumed: int


class SpanWords:
    """The words a recitation is expected to follow, from where it begins,
    across surah boundaries, read a surah at a time as the cursor needs them.

    Index i is the i-th word of the recitation -- what the live cursor's
    global index counts. Building the rest of the Quran up front for a
    recitation that may stop after three ayahs would be waste, so each surah's
    words are only fetched when the cursor comes within reach of them.
    """

    def __init__(self, service: "PhonemeAnalysisService", start_surah: int, start_ayah: int,
                 end_surah: int, end_ayah: int | None):
        self._service = service
        self._end = (end_surah, end_ayah)
        self._next: tuple[int, int] | None = (start_surah, start_ayah)
        # (index of the segment's first word, surah, the segment's words)
        self._segments: list[tuple[int, int, list]] = []
        self._count = 0

    def _extend(self) -> bool:
        if self._next is None:
            return False
        surah, ayah = self._next
        end_surah, end_ayah = self._end
        last = end_ayah if surah == end_surah and end_ayah is not None else self._service.ayah_count(surah)
        words = self._service._range_words(surah, ayah, last)
        self._segments.append((self._count, surah, words))
        self._count += len(words)
        self._next = (surah + 1, 1) if surah < end_surah and surah < 114 else None
        return True

    def _reach(self, index: int) -> bool:
        while index >= self._count:
            if not self._extend():
                return False
        return True

    def window(self, start: int, size: int) -> list[tuple[int, tuple]]:
        """Up to [size] words from index [start], each as (surah, word)."""
        out: list[tuple[int, tuple]] = []
        index = start
        while len(out) < size and self._reach(index):
            for first, surah, words in self._segments:
                if first <= index < first + len(words):
                    take = words[index - first:index - first + size - len(out)]
                    out.extend((surah, w) for w in take)
                    index += len(take)
                    break
        return out

    def starts_segment(self, index: int) -> bool:
        """Whether word [index] opens a surah -- the recitation's first word, or
        the first of a surah it has run on into."""
        self._reach(index)
        return any(first == index for first, _surah, _words in self._segments)

    def first_segment_length(self) -> int:
        self._reach(0)
        return len(self._segments[0][2]) if self._segments else 0


class PhonemeAnalysisService:
    def __init__(self, model_dir: Path = MODEL_DIR):
        self.recognizer = sherpa_onnx.OnlineRecognizer.from_zipformer2_ctc(
            tokens=str(model_dir / "tokens.txt"),
            model=str(model_dir / "zipformer_p_arabic_v3.1.int8.onnx"),
            num_threads=2,
            sample_rate=SAMPLE_RATE,
            feature_dim=80,
            decoding_method="greedy_search",
            provider="cpu",
        )
        # One recitation analysed at a time. The recognizer is a single shared
        # object, and [analyze_range] is now called from two places that do not
        # wait for each other: a POST from the results screen, and the live
        # socket's per-word check, which runs beside its cursor rather than
        # holding it up. Serialising here keeps that invariant in one place
        # instead of in each caller. The live *cursor* decodes its own stream
        # and is deliberately outside this -- it must never wait on an analysis.
        self._analysis_lock = threading.Lock()

        with open(model_dir / "ordered_quran_phonemes.json", encoding="utf-8") as f:
            self._phoneme_table = json.load(f)

        # Translates the model's phonetic units into the words the app actually
        # displays -- they only coincide for 34% of ayahs. See word_mapping.py.
        self._mapper = WordMapper(self._phoneme_table)

        # surah -> highest ayah number present, so a caller can ask for "the
        # whole surah" without a second metadata source that could drift.
        self._ayah_counts: dict[int, int] = {}
        for key in self._phoneme_table:
            s, a = key.split(":")
            s, a = int(s), int(a)
            if a > self._ayah_counts.get(s, 0):
                self._ayah_counts[s] = a

    def ayah_count(self, surah: int) -> int:
        return self._ayah_counts.get(surah, 0)

    def expected_words(self, surah: int, ayah: int) -> list[str] | None:
        """Expected phonemes per *displayed* word (not per phonetic unit)."""
        words = self._mapper.words(surah, ayah)
        return [phonemes for _display, phonemes in words] if words else None

    def _decode(self, audio_bytes: bytes) -> tuple[list[str], list[float]]:
        y, _ = librosa.load(io.BytesIO(audio_bytes), sr=SAMPLE_RATE, mono=True)
        return self.decode_samples(y)

    def decode_samples(self, samples: np.ndarray) -> tuple[list[str], list[float]]:
        """The phonemes heard in a 16 kHz mono recording, and when each began."""
        stream = self.recognizer.create_stream()
        if LEAD_PADDING.size:
            stream.accept_waveform(SAMPLE_RATE, LEAD_PADDING)
        stream.accept_waveform(SAMPLE_RATE, samples.astype(np.float32))
        tokens, times = self.finish_stream(stream)
        if LEAD_PADDING.size:
            times = [max(0.0, t - LEAD_PADDING_SECONDS) for t in times]
        return tokens, times

    def finish_stream(self, stream) -> tuple[list[str], list[float]]:
        """Finish a stream that has been given all of a recording -- in one go
        above, or chunk by chunk by the live socket -- and return its tokens
        and their timestamps. The same either way (see analyze_decoded_span)."""
        # Tail padding: the streaming recognizer needs silence after the last
        # real audio before it will emit the final tokens. 0.5s was not enough
        # -- it clipped the closing letters of whatever word the user stopped
        # on, which then got reported as a dropped madd on the last word of
        # every recitation. 1.5s costs nothing and stops that. It is quiet
        # noise, not zeros -- see END_PADDING.
        stream.accept_waveform(SAMPLE_RATE, END_PADDING)
        stream.input_finished()
        while self.recognizer.is_ready(stream):
            self.recognizer.decode_stream(stream)
        return self.recognizer.tokens(stream), self.recognizer.timestamps(stream)

    @lru_cache(maxsize=16)
    def _range_words(self, surah: int, from_ayah: int, to_ayah: int):
        """Flatten an ayah range into a list of (ayah, index_in_ayah, display, expected).

        Cached: the live streaming endpoint re-derives a surah's word list on
        every audio chunk, and rebuilding Al-Baqarah's ~6,000 entries several
        times a second is pure waste -- the table it reads is immutable.
        """
        out = []
        for ayah in range(from_ayah, to_ayah + 1):
            for i, (display, expected) in enumerate(self._mapper.words(surah, ayah)):
                out.append((ayah, i, display, expected))
        return out

    def live_advance(self, pred_tail: list[str], surah: int, from_word: int, from_ayah: int = 1):
        """Incrementally move a live recitation cursor forward, for highlighting
        words while the user is still reciting.

        Deliberately not the same code path as [analyze_range]: this runs many
        times per recitation on an incomplete transcript and answers only
        "which word are we on now". The authoritative per-word verdicts still
        come from [analyze_range] once the full recording is uploaded -- a
        half-decoded word must never be shown to the user as a mistake.

        It is also deliberately *incremental*. Re-searching the whole surah on
        every update let a partial transcript match identical text far ahead:
        Al-Fatihah's ayah 3 is literally the tail of its ayah 1, and the live
        cursor measurably jumped to ayah 4 and stuck there while the reciter
        was still on ayah 2. Recitation moves forward through the text, so only
        a small window starting at the current cursor is ever considered, which
        removes that failure by construction (and makes each update cheap
        enough to run several times a second on a 286-ayah surah).

        [pred_tail] is the phoneme characters recognized since the cursor last
        moved. Returns (ayah, word_index_in_ayah, global_word_index,
        chars_consumed) or None if nothing new was confidently matched.
        """
        step = self.live_advance_span(pred_tail, SpanWords(self, surah, from_ayah, surah, None), from_word)
        return None if step is None else step[1:]

    @staticmethod
    def _formula(heard: list[str], formula: str) -> tuple[float, int]:
        """(share of [formula] heard differently, sounds it took) at the start of [heard]."""
        costs = np.asarray(tajweed_diff.distances(formula, heard[:2 * len(formula)])[-1])
        length = int(costs.argmin())
        return float(costs[length]) / len(formula), length

    def _said_before_reciting(self, heard: list[str], words, *, finished: bool) -> int | None:
        """How many of the first sounds [heard] come before the recitation of [words].

        Many people open with "I seek refuge in Allah", in the middle of a surah
        with the Basmala too. Taken for the recitation, the first moved the
        cursor to Al-Falaq ("Say: I seek refuge") and the second to the next
        surah's Basmala, and there it stayed. None, unless [finished]: one of
        them may be going on right now.
        """
        basmala = "".join(w[1] for w in self._mapper.words(*BASMALA_AYAH))
        text = "".join(w[3] for w in words[:LIVE_LOOKAHEAD_WORDS])
        texts = [text, text[len(basmala):]] if text.startswith(basmala) else [text]

        def nearer_the_text(sounds, wrong: float) -> bool:
            return any(min(tajweed_diff.distances(sounds, t[:2 * len(sounds)])[-1]) <= wrong * len(sounds)
                       for t in texts if t)

        said = 0
        for formula in [ISTIADHA] + [basmala] * (len(texts) == 1):
            rest = heard[said:said + 2 * len(formula)]
            if not rest:
                break
            wrong, length = self._formula(rest, formula)
            if wrong <= FORMULA_MOST_WRONG and not nearer_the_text(rest[:length], wrong):
                said += length
            elif not finished and len(rest) < len(formula):
                so_far = min(row[-1] for row in tajweed_diff.distances(formula, rest)) / len(rest)
                if so_far <= FORMULA_MOST_WRONG and not nearer_the_text(rest, so_far):
                    return None
        return said

    def live_advance_span(self, pred_tail: list[str], span: SpanWords, from_word: int):
        """[live_advance] over a recitation that may run on into later surahs.

        Returns (surah, ayah, word_index_in_ayah, global_word_index,
        chars_consumed), or None. The cursor treats the first word of every
        surah it reaches the way it treats the first word of the recitation:
        that surah opens with a Basmala the reciter may or may not say, and
        waiting out the usual stall on it would freeze the highlight at every
        surah boundary.
        """
        if not pred_tail:
            return None
        ahead = span.window(from_word, LIVE_LOOKAHEAD_WORDS)
        if not ahead:
            return None

        if from_word == 0:
            before = self._said_before_reciting(pred_tail, [w for _surah, w in ahead], finished=False)
            if before is None:
                return None                      # still saying it, perhaps
            if before:
                step = self.live_advance_span(pred_tail[before:], span, from_word)
                return step and (*step[:-1], step[-1] + before)

        opening = span.starts_segment(from_word)
        wait = LIVE_START_RESYNC_TAIL_CHARS if opening else LIVE_RESYNC_TAIL_CHARS

        # Size the window by how much audio the tail actually represents, not
        # by a fixed word count. Aligning a 5-character tail against 12 words of
        # expected text let Levenshtein scatter those characters across the
        # whole window -- the trailing "مِ" of بِسْمِ matched an "م" two ayahs
        # later because that cost fewer edits than leaving it unmatched, so the
        # cursor consumed too few characters and the leftovers then matched
        # Al-Fatihah's repeated لِلَّهِ / ٱلرَّحِيمِ further on. Keeping the
        # expected side just wider than the tail removes the room to do that.
        budget = max(int(len(pred_tail) * LIVE_WINDOW_SLACK), 1)
        window, surahs, used = [], [], 0
        for surah, w in ahead:
            if window and used >= budget:
                break
            window.append(w)
            surahs.append(surah)
            used += len(w[3])

        # Advance only over the *contiguous* run of heard words starting at the
        # cursor. Taking the furthest heard word in the window instead let the
        # cursor teleport: Al-Fatihah's ٱلرَّحِيمِ appears in both ayah 1 and
        # ayah 3, so a tail matching "the rahim word" jumped several ayahs
        # ahead and then ran off the end of the surah.
        advanced = 0
        pred_by_word: list[list[int]] = []
        # Far more sounds than the words in reach have means the reciter is no
        # longer there; aligning them all to those words finds nothing but time.
        if len(pred_tail) <= 2 * LIVE_FIND_CHARS[-1]:
            # Only up to the place in the text that these sounds reach. Aligned
            # with more, the end of an ayah was shared out among like letters in
            # the next one, and its last word lit up only once that had begun.
            text = "".join(w[3] for w in window)
            reach = int(np.argmin(tajweed_diff.distances(pred_tail, text)[-1]))
            ends = np.cumsum([len(w[3]) for w in window])
            window = window[:max(1, int(np.searchsorted(ends, reach)) + 1)]
            pred_by_word, matched_counts, _errors = self._attribute(pred_tail, window)
            heard = self._heard_flags(matched_counts, window)
            while advanced < len(window) and heard[advanced]:
                advanced += 1

            # Trim the frontier back to the last word that is strongly matched,
            # not merely heard. Interior words of the run keep the lenient bar --
            # there a weak match means the reciter said the word poorly, and the
            # cursor should still move past it. See LIVE_FRONTIER_RATIO.
            while advanced > 0 and not self._strongly_heard(
                    window[advanced - 1][3], matched_counts[advanced - 1],
                    "".join(pred_tail[i] for i in pred_by_word[advanced - 1])):
                advanced -= 1

            # Those words must also account for what was said. Enough sounds have
            # a few words' letters in them somewhere, in the right order: an ayah
            # said a second time used to carry the cursor into the next one. So
            # more than half of what they take up has to be theirs.
            said = max((i for w in pred_by_word[:advanced] for i in w), default=-1) + 1
            if not opening and (said > LIVE_MOST_SAID * sum(len(w[3]) for w in window[:advanced]) + wait
                                or said > 2 * sum(matched_counts[:advanced])):
                advanced = 0

        if advanced == 0:
            # Nothing in the run is confirmed yet. Usually the word is still
            # being decoded: consume nothing, and its phonemes are matched again
            # next round. But past [wait] the word at the cursor was said in a
            # way the recogniser did not follow, or was never said at all.
            #
            # This used to be decided by whether the *first* word was heard, and
            # a waqf mark -- written as a word, silent, so always "heard" -- in
            # front of a misheard word meant it was never decided at all: the
            # highlight stood there for the rest of the recitation. 2:2 has two.
            basmala = [w[1] for w in self._mapper.words(*BASMALA_AYAH)]
            if opening and [w[3] for _surah, w in ahead[:len(basmala)]] == basmala:
                # Many begin at the ayah itself.
                step = self.live_advance_span(pred_tail, span, from_word + len(basmala))
                if step is not None:
                    return step
            if not opening:
                said = self._said_badly_live(pred_tail, span, from_word, ahead)
                if said is not None:
                    return said
            if len(pred_tail) < wait:
                return None
            return self._relocate(pred_tail, span, from_word, opening)

        last = advanced - 1
        # Consume every tail character attributed to any confirmed word, not
        # just the final one: a character the alignment parked on an earlier
        # word would otherwise stay in the tail and be re-matched next round.
        assigned = [i for w in pred_by_word[:advanced] for i in w]
        consumed = max(assigned) + 1 if assigned else 0
        ayah, word_index, _display, _expected = window[last]
        return surahs[last], ayah, word_index, from_word + last, consumed

    @staticmethod
    def _strongly_heard(expected: str, matched: int, said: str = "") -> bool:
        """The stricter bar for the word the cursor stops on. A waqf mark is
        silent, so it is no evidence that the reciter has reached it.

        How long a madd was held is not the question here: two counts at the end
        of an ayah are as right as six, and the word is over once its last
        letter is heard.
        """
        if not expected:
            return False
        if matched >= min(LIVE_FRONTIER_MIN_CHARS, len(expected)) and matched / len(expected) >= LIVE_FRONTIER_RATIO:
            return True
        if said[-1:] != expected[-1] or expected[-1] in tajweed_diff.ELONGATION_CHARS:
            return False
        said, expected = (re.sub(r"(.)\1+", r"\1\1", s) for s in (said, expected))
        return len(expected) >= LIVE_FRONTIER_MIN_CHARS and (
            1 - tajweed_diff.align(said, expected)[0] / len(expected) >= LIVE_FRONTIER_RATIO)

    @staticmethod
    def _said_badly_live(pred_tail: list[str], span: SpanWords, from_word: int, ahead):
        """[live_advance_span]'s answer when the word at the cursor, or the one after
        a word too short to tell by, was said badly."""
        first = max(0, from_word - LIVE_FIND_BEHIND_WORDS)
        before = "".join(w[3] for _surah, w in span.window(first, from_word - first)) if from_word > first else ""
        for i, (surah, (ayah, word_index, _display, expected)) in enumerate(ahead[:2]):
            found = said_badly(pred_tail, expected, before, still_reciting=True)
            if found:
                return surah, ayah, word_index, from_word + i, found[1]
            before += expected
        return None

    def _relocate(self, pred_tail: list[str], span: SpanWords, from_word: int, opening: bool):
        """Where a reciter the cursor has lost is now: [live_advance_span]'s
        answer, or None while that is not clear.

        The last sounds heard are laid along the text around the cursor and the
        place they fit best is taken, if they fit well there and clearly worse
        anywhere else. What was said before them does not matter: a word the
        recogniser misheard, a phrase said twice, an Ameen, someone talking.
        If they fit best behind the cursor the reciter is repeating, and it waits.
        """
        first = max(0, from_word - LIVE_FIND_BEHIND_WORDS)
        ahead = LIVE_FIND_AHEAD_WORDS + min(len(pred_tail) // 4, 3 * LIVE_FIND_AHEAD_WORDS)
        words = span.window(first, from_word - first + ahead)
        text = np.array([ord(c) for _surah, w in words for c in w[3]])
        ends = np.cumsum([len(w[3]) for _surah, w in words])       # where each word ends in it
        if not text.size:
            return None
        expected_at = int(ends[from_word - first - 1]) if from_word > first else 0

        for size in ((LIVE_FIND_START_CHARS,) if opening else ()) + LIVE_FIND_CHARS:
            query = pred_tail[-size:]
            cost = _cost_of_ending_at(query, text)
            at = int(np.argmin(cost))
            # The words that come next win a near tie: "ala innahum humu" is said
            # in 2:12 and again in 2:13.
            next_up = cost[expected_at + 1:expected_at + len(query) + 1]
            if next_up.size and next_up.min() - cost[at] < LIVE_FIND_MARGIN and (
                    1 - next_up.min() / len(query) >= LIVE_FIND_RATIO):
                at = expected_at + 1 + int(np.argmin(next_up))
                break
            elsewhere = cost.copy()
            elsewhere[max(0, at - len(query) // 2):at + len(query) // 2 + 1] = len(query)
            if (1 - cost[at] / len(query) >= LIVE_FIND_RATIO
                    and elsewhere.min() - cost[at] >= LIVE_FIND_MARGIN):
                break
            if size >= len(pred_tail):
                return None
        else:
            return None

        # The last word in that stretch that was said to its end.
        low = int(np.searchsorted(ends, max(0, at - len(query)), side="right"))
        high = int(np.searchsorted(ends, at, side="left")) + 1
        stretch = [w for _surah, w in words[low:high]]
        if not stretch:
            return None
        # From the beginning of its first word, which may be before the query's.
        said = pred_tail[-(at - (int(ends[low - 1]) if low else 0) + LIVE_FIND_MARGIN):]
        pred_by_word, matched, _errors = self._attribute(said, stretch)
        reached = len(stretch)
        while reached and not self._strongly_heard(stretch[reached - 1][3], matched[reached - 1]):
            reached -= 1
        index = first + low + reached - 1
        if not reached or index < from_word:
            return None
        surah, (ayah, word_index, _display, _expected) = words[index - first]
        consumed = len(pred_tail) - len(said) + max(pred_by_word[reached - 1]) + 1
        return surah, ayah, word_index, index, consumed

    @staticmethod
    def _heard_flags(word_matched, considered) -> list[bool]:
        """Per word: did enough of its expected phonemes actually match?
        See HEARD_MATCH_RATIO / HEARD_MATCH_MIN_CHARS for why both bars exist."""
        # A word with no phonemes at all is a waqf mark -- written as its own
        # token but silent. There is nothing to hear, so it must never block
        # the cursor or be reported as skipped.
        return [
            not considered[i][3]
            or (
                word_matched[i] >= min(HEARD_MATCH_MIN_CHARS, len(considered[i][3]))
                and word_matched[i] / max(len(considered[i][3]), 1) >= HEARD_MATCH_RATIO
            )
            for i in range(len(considered))
        ]

    @staticmethod
    def _attribute(pred_chars: list[str], considered: list[tuple[int, int, str, str]], blocks=None):
        """Align the predicted character stream against `considered` and hand every
        aligned pair to the word it belongs to. With [blocks] (see _Path.blocks),
        only the sounds in them, each with the text of its own block.

        Returns (predicted char indices per word, matched count per word,
        mismatched count per word).
        """
        expected_str = "".join(w[3] for w in considered)
        word_end_offsets = []
        cursor = 0
        for w in considered:
            cursor += len(w[3])
            word_end_offsets.append(cursor)

        pairs: list[tuple[int | None, int | None]] = []
        reached = 0
        for i0, i1, j0, j1 in blocks or [(0, len(pred_chars), 0, len(expected_str))]:
            pairs += [(None, ei) for ei in range(reached, j0)]           # text left out
            pairs += [(None if pi is None else pi + i0, None if ei is None else ei + j0)
                      for pi, ei in _align(pred_chars[i0:i1], expected_str[j0:j1])[1]]
            reached = j1

        n_words = len(considered)
        word_pred_chars: list[list[int]] = [[] for _ in range(n_words)]
        word_matched = [0] * n_words
        word_errors = [0] * n_words
        wi = 0
        seen_expected = False
        # Walk the alignment path in order, assigning every pair to "the word we
        # are currently inside", advancing only when an expected character (ei)
        # crosses into the next word's range.
        for pi, ei in pairs:
            if ei is not None:
                seen_expected = True
                while wi < len(word_end_offsets) - 1 and ei >= word_end_offsets[wi]:
                    wi += 1
            elif not seen_expected:
                # Extra audio *before* the first expected character -- the
                # ta'awwudh or basmala a reciter says before the surah itself,
                # or a throat-clear. Attributing it to word 0 used to flag the
                # very first word of every such recitation.
                continue
            if pi is not None:
                word_pred_chars[wi].append(pi)
            if pi is not None and ei is not None and pred_chars[pi] == expected_str[ei]:
                word_matched[wi] += 1
            else:
                word_errors[wi] += 1
        return word_pred_chars, word_matched, word_errors

    @staticmethod
    def _where_it_stopped(pred_chars, times, considered, nothing_follows: bool):
        """(last word recited, where its sounds end, _Path.blocks up to there):
        see STOP_MIN_GAIN.

        [times]: when each of [pred_chars] was heard.
        [nothing_follows]: [considered] ends where the text asked for does. A
        reciter who got to that word badly has still got to it, and a few sounds
        too many are a mistake in it: there is no next word they could be of.
        """
        path = _Path(pred_chars, considered)
        points = path.at_word_ends()
        best = points.max(axis=0)
        last = int(np.argmax(best))
        last = int(np.argmax(best > best[last] - STOP_MIN_GAIN))
        begun = last
        while begun and considered[begun - 1][0] == considered[last][0]:
            begun -= 1
        if begun:
            before = int(path.ends[begun - 1])
            worth, gain = path.ends[last] - before, best[last] - best[begun - 1]
            since = pred_chars[int(np.flatnonzero(points[:, begun - 1] == best[begun - 1])[-1]):]
            # Said again rather than gone on: 2:30 a second time has "lil-malaikati"
            # and "qala" in it, and so has 2:31.
            again = len(since) - 2 * int(_cost_of_ending_at(since, path.codes[:before]).min())
            if again > gain or (worth < NEW_AYAH_CHARS and gain < NEW_AYAH_MIN_GAIN * worth):
                last = begun - 1
        final = len(considered) - 1
        if nothing_follows and best[final] >= best[last]:
            last = final

        end = int(np.flatnonzero(points[:, last] == best[last])[-1])
        blocks = path.blocks(end, int(path.ends[last]))
        total = len(pred_chars)
        # A madd or a held letter that went on past its length is still the word's.
        while 0 < end < total and pred_chars[end] == pred_chars[end - 1]:
            end += 1
        if nothing_follows and last == final and 0 < end < total and total - end < CONTINUE_MIN_CHARS and (
                times[end] - times[end - 1] < LEFTOVER_PAUSE_SEC):
            end = total
        blocks[-1] = (blocks[-1][0], end, *blocks[-1][2:])

        # The words after it that were said, but badly.
        while end < total:
            found = None
            for ahead in (1, 2):         # "wala" is too short to tell by itself
                if last + ahead > final:
                    break
                text_end = int(path.ends[last + ahead])
                text_start = int(path.ends[last + ahead - 1])
                found = said_badly(pred_chars[end:], considered[last + ahead][3],
                                   "".join(w[3] for w in considered[:last + ahead]))
                if found:
                    break
            if not found:
                break
            if ahead == 2 and found[0]:
                blocks.append((end, end + found[0], int(path.ends[last]), text_start))
            blocks.append((end + found[0], end + found[1], text_start, text_end))
            last, end = last + ahead, end + found[1]
        return last, end, blocks

    def analyze_range(
        self, audio_bytes: bytes, surah: int, from_ayah: int = 1, to_ayah: int | None = None
    ) -> list[WordPhonemeResult]:
        """Align a continuous recitation against ayahs [from_ayah, to_ayah] of `surah`.

        Words the user never reached come back with `recited=False` and no
        error -- they are not mistakes, they are simply where the recording
        stopped.

        Callers may be on different threads; see [_analysis_lock].
        """
        with self._analysis_lock:
            return self._analyze_range(audio_bytes, surah, from_ayah, to_ayah)

    def _analyze_range(
        self, audio_bytes: bytes, surah: int, from_ayah: int, to_ayah: int | None
    ) -> list[WordPhonemeResult]:
        if to_ayah is None:
            to_ayah = self.ayah_count(surah)
        if to_ayah < from_ayah or self.ayah_count(surah) == 0:
            raise ValueError(f"No phoneme reference for surah {surah} ayahs {from_ayah}-{to_ayah}")
        to_ayah = min(to_ayah, self.ayah_count(surah))

        words = self._range_words(surah, from_ayah, to_ayah)
        if not words:
            raise ValueError(f"No phoneme reference for surah {surah} ayahs {from_ayah}-{to_ayah}")

        pred_tokens, pred_times = self._decode(audio_bytes)
        pred_chars, pred_char_token_idx = self._flatten(pred_tokens)
        prefix_len = self._mapper.basmala_prefix_len(surah, from_ayah) if from_ayah == 1 else 0
        return self._score(pred_chars, pred_char_token_idx, pred_times, surah, words,
                           prefix_len=prefix_len).results

    @staticmethod
    def _flatten(pred_tokens) -> tuple[list[str], list[int]]:
        pred_chars: list[str] = []
        pred_char_token_idx: list[int] = []
        for tok_i, tok in enumerate(pred_tokens):
            # Tokens like "للَ" or "ۦۦۦۦ" are several characters; remember which
            # token each character came from so timestamps stay attributable.
            for ch in tok:
                pred_chars.append(ch)
                pred_char_token_idx.append(tok_i)
        return pred_chars, pred_char_token_idx

    @staticmethod
    def _mend_boundaries(chars, times, taken: list[list[int]], words) -> None:
        """Move sounds at a word boundary that plainly belong to the other side.

        A sound just before a breath belongs to the word before the breath: the
        haa of a taa marbuta stopped on, which the next word does not begin with.

        A doubled letter heard across a boundary goes to the word it opens.
        "عَظِيمٌ وَمِنَ" in one breath has a long w in the middle. Cut in two, half of
        it was an extra letter at the end of the first word.
        """
        sounding = [i for i, t in enumerate(taken) if t]
        for a, b in zip(sounding, sounding[1:]):
            letter = chars[taken[b][0]]
            if (len(taken[b]) > 1 and words[b][3][:1] != letter
                    and times[taken[b][1]] - times[taken[b][0]] >= LEFTOVER_PAUSE_SEC
                    > times[taken[b][0]] - times[taken[a][-1]]):
                taken[a].append(taken[b].pop(0))
                continue
            if words[b][3][:1] != letter or words[a][3][-1:] == letter:
                continue
            while len(taken[a]) > 1 and chars[taken[a][-1]] == letter and taken[a][-1] == taken[b][0] - 1:
                taken[b].insert(0, taken[a].pop())

    @staticmethod
    def _as_breathed(chars, times, taken: list[list[int]], words, last_heard: int) -> dict:
        """{word: (phonemes, distance)} for the words that are nearer to how they
        are said beside a breath (or, at an ayah's end, without one) than to how
        the text has them. See word_mapping.other_ways."""
        sounding = [i for i, t in enumerate(taken) if t and words[i][3]]
        paused = {a: times[taken[b][0]] - times[taken[a][-1]] >= LEFTOVER_PAUSE_SEC
                  for a, b in zip(sounding, sounding[1:])}
        nearer = {}
        for n, i in enumerate(sounding):
            ayah, _index, display, expected = words[i]
            ends_ayah = all(w[0] != ayah or not w[3] for w in words[i + 1:]) and i != last_heard
            stops = i == last_heard or paused.get(i, True)
            forms = other_ways(display, expected, after_pause=n > 0 and paused[sounding[n - 1]],
                               before_pause=stops and not ends_ayah, joined=ends_ayah and not stops)
            if not forms:
                continue
            said = [chars[p] for p in taken[i]]
            best = min(forms, key=lambda form: tajweed_diff.align(said, list(form))[0])
            distance = tajweed_diff.align(said, list(best))[0]
            if distance < tajweed_diff.align(said, list(expected))[0]:
                nearer[i] = best, distance
        return nearer

    def _score(
        self,
        pred_chars: list[str],
        pred_char_token_idx: list[int],
        pred_times,
        surah: int,
        words: list[tuple[int, int, str, str]],
        *,
        prefix_len: int = 0,
        guard: tuple = (),
        settle_before: int | None = None,
    ) -> _Scored:
        """Align recognised characters against [words] of [surah] and judge each
        word -- the one alignment everything here is built on.

        With only [prefix_len] given this is exactly what analyze_range has
        always done: the recording is taken to start at words[0] and to stop
        somewhere in [words], and every word comes back judged.

        [prefix_len]: how many leading words are the optional Basmala.
        [guard]: words that follow [words] in the recitation (the next surah).
        They are aligned against, so audio past the last of [words] has
        somewhere to go, and are never scored.
        [settle_before]: the recording continues past this window. Only words
        whose audio ends before this character index are settled and returned;
        the rest are left for the next window, which will see what follows
        them.
        """
        pred_str = "".join(pred_chars)

        if not pred_str:
            # Nothing recognized at all (silence, or an unusable recording).
            return _Scored([self._unrecited(w, surah) for w in words], settled=len(words), consumed=0)

        # Trim the expected side to what this much audio could plausibly cover,
        # then hard-cap the DP size. Both cuts only ever move words into the
        # "not recited" bucket, which is where they belong anyway -- except the
        # floor must never cut *inside* the requested starting ayah itself: for
        # a short surah with a long Basmala (e.g. Al-'Asr), the Basmala's own
        # ~30 characters can consume the whole EXPECTED_LENGTH_FLOOR, trimming
        # `considered` to exactly the Basmala and discarding the real first
        # word before it is ever compared. Measured: a perfect, exact-match
        # recitation of Al-'Asr's actual ayah 1 ("وَلعَصر") came back as 0%
        # recited because of this. Guaranteeing the floor covers at least the
        # whole starting ayah costs nothing -- the re-align loop below still
        # shrinks back to wherever the recording actually stopped.
        first_ayah_chars = sum(len(w[3]) for w in words if w[0] == words[0][0])
        budget = max(EXPECTED_LENGTH_FLOOR, int(len(pred_str) * EXPECTED_LENGTH_SLACK), first_ayah_chars)
        budget = min(budget, max(1, MAX_DP_CELLS // max(1, len(pred_str))))
        considered: list[tuple[int, int, str, str]] = []
        used = 0
        for w in words:
            if considered and used >= budget:
                break
            considered.append(w)
            used += len(w[3])

        # The Basmala the asset prints above ayah 1 is optional in practice:
        # some reciters say it, reference recordings of a surah usually don't.
        # Expecting it unconditionally dragged the whole alignment four words
        # out of step for a recitation that opened straight into the surah --
        # measured on Al-'Asr, where it flagged all 9 correctly-recited words.
        # So probe for it first, and drop it from the comparison when it simply
        # isn't there; those words come back as "not recited", not as mistakes.
        skipped_prefix: list[tuple[int, int, str, str]] = []
        if 0 < prefix_len < len(considered):
            prefix = considered[:prefix_len]
            before = self._said_before_reciting(pred_chars, words, finished=True)
            opening = pred_chars[before:]
            wrong, _length = self._formula(opening, "".join(w[3] for w in prefix))
            # "Wal-'asr", then "ar-rahman ar-rahim": nearer to the ayah's beginning.
            without, _length = self._formula(opening, "".join(w[3] for w in considered[prefix_len:])[:12])
            if wrong > FORMULA_MOST_WRONG or without <= wrong:
                skipped_prefix = prefix
                considered = considered[prefix_len:]

        # How many entries of `considered` are this call's own words; any after
        # them are the guard, aligned against and never scored. The guard only
        # joins once every one of `words` is in reach -- until then the words
        # themselves are "what follows" -- and then it continues the expected
        # text under the same budget, as far as this much audio could reach.
        #
        # A fixed few words were not enough. Twelve words of Aal-E-Imran
        # against two minutes of it let the aligner anchor them on a later
        # repetition of the same phrase (3:2's "la ilaha illa huwa" recurs at
        # 3:6), and the audio of 3:1-2 fell onto the last word of Al-Baqarah.
        own = len(considered)
        if guard and len(skipped_prefix) + own == len(words):
            for i, g in enumerate(guard):
                if i >= GUARD_WORDS and used >= budget:
                    break
                considered.append(g)
                used += len(g[3])

        # Find where the reciter stopped, and align only up to there. Aligned
        # against text that was never recited, the closing letters of the last
        # word are scattered over identical letters in it; aligned with sound
        # that is not of these words, the last of them is given all of it, and
        # reads as twice its length.
        nothing_follows = not guard and len(skipped_prefix) + len(considered) == len(words)
        last_heard, cutoff, blocks = self._where_it_stopped(
            pred_chars, [pred_times[t] for t in pred_char_token_idx], considered, nothing_follows)
        considered = considered[:last_heard + 1]
        # FLOW-RECITE 14 [AI]: Kaun si awaz kis lafz ki hai: suni hui awaz ko likhe hue lafzon
        #   se jorna.
        #   Agla: 15, phoneme_analysis_service.py
        word_pred_chars, word_matched, word_errors = self._attribute(pred_chars[:cutoff], considered, blocks)
        first_heard = None
        if any(h and w[3] for h, w in zip(self._heard_flags(word_matched, considered), considered)):
            # From the first word any of the recording was spent on, however badly
            # it matched: a badly recited opening is a mistake, not a missing one.
            first_heard = next(i for i, chars in enumerate(word_pred_chars) if chars)

        # Where `considered` actually sits inside `words`. When the reciter did
        # not say the optional Basmala it was dropped from the front, so
        # `considered` starts `len(skipped_prefix)` words in -- and indexing
        # `words` by its length alone then pointed that many words too early,
        # re-emitting the closing words of the ayah a second time as "never
        # recited" underneath the correct verdicts they had already been given.
        #
        # It is why the first ayah of a surah was the worst-scoring ayah in the
        # book: every one of the forty worst ayahs across the whole Quran was an
        # ayah 1, which is exactly where an unspoken Basmala can be dropped.
        own = min(own, len(considered))
        beyond = words[len(skipped_prefix) + own:]

        char_times = [pred_times[t] for t in pred_char_token_idx]
        self._mend_boundaries(pred_chars, char_times, word_pred_chars, considered)
        ways = self._as_breathed(pred_chars, char_times, word_pred_chars, considered, last_heard)

        results: list[WordPhonemeResult] = []
        for i, (ayah, idx_in_ayah, display, expected_word) in enumerate(considered[:own]):
            in_span = first_heard is not None and first_heard <= i <= last_heard
            if not in_span:
                results.append(self._unrecited(considered[i], surah))
                continue

            pred_idxs = word_pred_chars[i]

            # Inside the span, but the aligner consumed no audio here at all.
            #
            # The span deliberately keeps weakly-matched interior words,
            # because there a poor match means the reciter said the word
            # wrong. Zero is different in kind, not in degree: no audio was
            # spent on this word, so there is no recitation of it to judge.
            # Reporting it as recited-and-skipped tells the user they got a
            # word wrong that they never actually reached -- Al-Fatihah ayah 3
            # after stopping at "al-'aalameen" is exactly this case, and both
            # of its words score a flat 0.
            if expected_word and not pred_idxs:
                results.append(self._unrecited(considered[i], surah))
                continue
            predicted_word = "".join(pred_chars[p] for p in pred_idxs)

            if pred_idxs:
                tok_idxs = sorted({pred_char_token_idx[p] for p in pred_idxs})
                start_sec = pred_times[tok_idxs[0]]
                end_sec = pred_times[tok_idxs[-1]]
            else:
                start_sec = end_sec = 0.0

            if i in ways:
                expected_word, word_errors[i] = ways[i]

            # FLOW-RECITE 15 [AI]: Har lafz ke liye: jo hona chahiye tha aur jo suna gaya, dono ka
            #   farq mangna.
            #   Agla: 16, tajweed_diff.py
            findings = tajweed_diff.classify(
                display,
                expected_word,
                predicted_word,
                include_duration_candidates=True,
                opens_recitation=(i == first_heard),
            )
            duration_evidence = None
            if any(f.needs_duration_confirmation for f in findings):
                # Borderline Madd/Ghunnah count differences are useful only
                # when acoustic time independently agrees. This recovers real
                # moderate shortening without turning the recogniser's known
                # run-count jitter into a rule accusation.
                gated = []
                for finding in findings:
                    if not finding.needs_duration_confirmation:
                        gated.append(finding)
                        continue
                    evidence = duration_verifier.build(
                        finding.error_type,
                        expected_word,
                        predicted_word,
                        [pred_char_token_idx[p] for p in pred_idxs],
                        list(pred_times),
                    )
                    if duration_verifier.confirms(evidence):
                        gated.append(finding)
                        duration_evidence = evidence
                findings = gated

            verdict = tajweed_diff.summarize(display, findings)
            confidence = max(0.0, 1.0 - word_errors[i] / max(len(expected_word), 1))
            if duration_evidence is None:
                duration_evidence = duration_verifier.build(
                    verdict.error_type if verdict else None,
                    expected_word,
                    predicted_word,
                    [pred_char_token_idx[p] for p in pred_idxs],
                    list(pred_times),
                )

            results.append(WordPhonemeResult(
                ayah_number=ayah,
                word_index=idx_in_ayah,
                display_word=display,
                predicted_phonemes=predicted_word,
                expected_phonemes=expected_word,
                start_sec=round(start_sec, 3),
                end_sec=round(end_sec, 3),
                correct=verdict is None,
                recited=True,
                edit_distance=word_errors[i],
                confidence=round(confidence, 3),
                error_type=verdict.error_type if verdict else None,
                explanation=verdict.explanation if verdict else None,
                surah_number=surah,
                duration_evidence=duration_evidence,
                evidence_count=len(findings),
            ))

        opening = [self._unrecited(w, surah) for w in skipped_prefix]
        if settle_before is not None:
            # The recording goes on past this window, so its last stretch was
            # aligned without the audio that follows it. Settle only the words
            # whose audio ends well before the window does; the next window
            # aligns the rest again with what comes after them.
            last = -1
            for i in range(own):
                if word_pred_chars[i]:
                    if max(word_pred_chars[i]) >= settle_before:
                        break
                    last = i
            if last < 0:
                return _Scored([], settled=0, consumed=0)
            return _Scored(opening + results[:last + 1],
                           settled=len(skipped_prefix) + last + 1,
                           consumed=max(word_pred_chars[last]) + 1)

        used_chars = [max(word_pred_chars[i]) for i in range(own) if word_pred_chars[i]]
        if results and results[-1].recited:
            follows = [p for chars in word_pred_chars[own:] for p in chars] + list(range(cutoff, len(pred_chars)))[:1]
            if follows:
                results[-1].followed_at_sec = round(pred_times[pred_char_token_idx[min(follows)]], 3)
        results.extend(self._unrecited(w, surah) for w in beyond)
        return _Scored(opening + results, settled=len(words),
                       consumed=max(used_chars) + 1 if used_chars else 0)

    @staticmethod
    def _unrecited(word: tuple[int, int, str, str], surah: int = 0) -> WordPhonemeResult:
        ayah, idx_in_ayah, display, expected_word = word
        return WordPhonemeResult(
            ayah_number=ayah,
            word_index=idx_in_ayah,
            display_word=display,
            predicted_phonemes="",
            expected_phonemes=expected_word,
            start_sec=0.0,
            end_sec=0.0,
            correct=False,
            recited=False,
            edit_distance=0,
            confidence=0.0,
            error_type=None,
            explanation=None,
            surah_number=surah,
        )

    # ── Recitations that may be long, or run on into the next surah ────────────

    def analyze_span(
        self,
        audio_bytes: bytes,
        start_surah: int,
        start_ayah: int = 1,
        end_surah: int | None = None,
        end_ayah: int | None = None,
        on_progress=None,
    ) -> list[WordPhonemeResult]:
        """Align a recitation that begins at ayah [start_ayah] of [start_surah]
        and runs on -- through the end of that surah and into the next ones, as
        far as (end_surah, end_ayah) allows and the recording actually goes.

        [end_surah] defaults to [start_surah], and [end_ayah] to the last ayah of
        [end_surah]: (start_surah, from, None, to) asks for exactly what
        analyze_range(audio, start_surah, from, to) does, and a recording short
        enough for one pass gets exactly its answer.

        Each result carries its `surah_number`. Words past where the recording
        stopped come back unrecited through the end of the surah it stopped in;
        surahs it never reached are not listed at all.

        [on_progress] is called with the fraction of the recording aligned so
        far, from the analysing thread.
        """
        with self._analysis_lock:
            span = self._check_span(start_surah, start_ayah, end_surah, end_ayah)
            pred_tokens, pred_times = self._decode(audio_bytes)
            return self._analyze_span(pred_tokens, pred_times, *span, on_progress)

    def analyze_decoded_span(
        self,
        pred_tokens,
        pred_times,
        start_surah: int,
        start_ayah: int = 1,
        end_surah: int | None = None,
        end_ayah: int | None = None,
        on_progress=None,
    ) -> list[WordPhonemeResult]:
        """[analyze_span] on a recording the recogniser has already decoded --
        the live socket's own stream, finished. Decoding it again would give the
        same tokens and timestamps (measured: fed in 200 ms chunks or all at
        once, identical on Al-Fatihah, Al-Mulk 1-6 and Al-Baqarah 280-286), so
        the recording need not be uploaded or decoded a second time."""
        with self._analysis_lock:
            span = self._check_span(start_surah, start_ayah, end_surah, end_ayah)
            return self._analyze_span(list(pred_tokens), list(pred_times), *span, on_progress)

    def _check_span(self, start_surah, start_ayah, end_surah, end_ayah):
        if end_surah is None:
            end_surah = start_surah
        start_count = self.ayah_count(start_surah)
        end_count = self.ayah_count(end_surah)
        if not start_count or not end_count or not 1 <= start_ayah <= start_count:
            raise ValueError(f"No phoneme reference for {start_surah}:{start_ayah} to {end_surah}:{end_ayah}")
        if end_ayah is not None:
            end_ayah = min(end_ayah, end_count)
        if (end_surah, end_ayah if end_ayah is not None else end_count) < (start_surah, start_ayah):
            raise ValueError(f"A recitation cannot end ({end_surah}:{end_ayah}) before it begins "
                             f"({start_surah}:{start_ayah})")
        return start_surah, start_ayah, end_surah, end_ayah

    def _guard_after(self, surah: int, end_surah: int, end_ayah: int | None) -> tuple:
        """The text after [surah], when the recitation's span goes on past it:
        the next surah's Basmala and opening, and the surahs after it when
        those are short -- as much as the longest single pass could align
        against. _score takes what its budget allows."""
        limit = int(SINGLE_PASS_MAX_CHARS * EXPECTED_LENGTH_SLACK)
        out: list = []
        chars = 0
        s = surah + 1
        while chars < limit and s <= min(end_surah, 114):
            last = end_ayah if s == end_surah and end_ayah is not None else self.ayah_count(s)
            for a in range(1, last + 1):
                for w in self._range_words(s, a, a):
                    out.append(w)
                    chars += len(w[3])
                if chars >= limit:
                    break
            s += 1
        return tuple(out)

    def _analyze_span(self, pred_tokens, pred_times, start_surah, start_ayah, end_surah, end_ayah,
                      on_progress=None) -> list[WordPhonemeResult]:
        pred_chars, pred_char_token_idx = self._flatten(pred_tokens)
        total = len(pred_chars)
        results: list[WordPhonemeResult] = []
        p = 0
        surah, ayah = start_surah, start_ayah

        def report():
            if on_progress is not None:
                on_progress(min(p / total, 1.0) if total else 1.0)

        while True:
            last = end_ayah if surah == end_surah and end_ayah is not None else self.ayah_count(surah)
            words = self._range_words(surah, ayah, last)
            guard = self._guard_after(surah, end_surah, end_ayah) if surah < end_surah else ()
            # A surah's Basmala is optional wherever the recitation meets it:
            # at the start, or run into from the surah before.
            prefix_len = self._mapper.basmala_prefix_len(surah, ayah) if ayah == 1 else 0

            segment: list[WordPhonemeResult] = []
            w = 0
            stopped_here = False
            while w < len(words):
                if total - p <= SINGLE_PASS_MAX_CHARS:
                    # The rest of the recording fits one pass: align it all,
                    # stop point and all, exactly as a short recording is.
                    scored = self._score(
                        pred_chars[p:], pred_char_token_idx[p:], pred_times, surah, words[w:],
                        prefix_len=prefix_len if w == 0 else 0, guard=guard)
                    segment += scored.results
                    p += scored.consumed
                    stopped_here = True
                    break
                end = p + WINDOW_CHARS
                scored = self._score(
                    pred_chars[p:end], pred_char_token_idx[p:end], pred_times, surah, words[w:],
                    prefix_len=prefix_len if w == 0 else 0, guard=guard,
                    settle_before=WINDOW_CHARS - SETTLE_MARGIN_CHARS)
                if scored.settled:
                    segment += scored.results
                    p += scored.consumed
                    w += scored.settled
                else:
                    # Nothing in this stretch could be placed against the text
                    # -- it is not recitation of it. Move past it rather than
                    # align the same audio again.
                    logger.info("No words placed in %d characters at %s:%s; skipping them",
                                WINDOW_CHARS - SETTLE_MARGIN_CHARS, surah, words[w][0])
                    p += WINDOW_CHARS - SETTLE_MARGIN_CHARS
                report()

            if results and not any(r.recited for r in segment):
                # A surah the recording never actually got into: leave it out
                # rather than list every word of it as not recited.
                break
            results += segment
            if not guard:
                break
            if stopped_here and (not segment or not segment[-1].recited or total - p < CONTINUE_MIN_CHARS):
                # The reciter stopped inside this surah, or at its very end.
                break
            surah, ayah = surah + 1, 1

        p = total
        report()
        return results

    def analyze(self, audio_bytes: bytes, surah: int, ayah: int) -> list[WordPhonemeResult]:
        """Single-ayah convenience wrapper over [analyze_range]."""
        return self.analyze_range(audio_bytes, surah, ayah, ayah)
