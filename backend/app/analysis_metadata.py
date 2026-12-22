"""Version identifiers for every persisted recitation analysis.

The acoustic model id alone is not enough to reproduce a verdict: audio
quality policy, enhancement, alignment and Tajweed post-processing can change
while the ONNX file stays byte-for-byte identical.  Keep one explicit pipeline
version beside the model id so old and new sessions are never mixed silently
in evaluation or a future verifier training set.
"""

PHONEME_MODEL_ID = "quran-lab-zipformer-p-arabic-v3.1"
# v3: flags are checked by a second recogniser (second_opinion.py) and withdrawn
# when it does not back them. v4: the same recogniser times every ghunnah, ikhfa
# and obligatory madd (held_sounds.py). /health says whether this server has one.
# v5: sounds go to the word they were said in, the result ends at the last word
# recited, and a word beside a breath is judged as it is said there.
# v6: every word is heard again. Natural madds, madds before the next word's hamza,
# idgham and shaddah are timed as well; a wrong zabar, zer or pesh, and ع/ء, ح/ه and
# ق/ك exchanged, are reported; ikhfa, idgham and harakat have names of their own.
# v7: a ghunnah made where there is none (عَذَابٌ أَلِيمٌ, izhar) is a mistake too.
ANALYSIS_VERSION = "every-rule-2026.12.22-v7"
# v2: the noise in a long recitation is its quietest 3 seconds, not a fifth of it.
AUDIO_QUALITY_VERSION = "energy-quality-v2"
ENHANCEMENT_VERSION = "highpass-spectral-floor-v1"
