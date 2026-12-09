"""Builds frontend/assets/qaida/qaida.json, the Noorani Qaida's lessons.

Five stages in the order of the book, a Mashq (practice) lesson after each:

  1 Basics               Huroof Mufradaat · Murakkabaat · Muqatta'aat · Mashq
  2 Harakaat             Zabar, zer, pesh · Tanween · Khari harakaat · Mashq
  3 Madd and Leen        Huroof-e-madda · Huroof-e-leen · Mashq
  4 Sukoon and Tashdeed  Jazm · Tashdeed · Tashdeed with sukoon · Mashq
  5 Tajweed rules        Izhar · Ikhfa · Idgham · Iqlab · Meem sakin · Qalqalah · Ghunnah · Madd · Mashq

Two kinds of item:

* Drill items (a letter, a syllable, a joined form) are written here. Their
  Qari audio is a recording added by hand to backend/app/static/qaida/<id>.*.
* Quran items name a word (or a run of words) by surah, ayah and word index.
  The app writes them from the bundled Quran text, never from this file, and
  plays the Qari from the reference recitations (/rattil/word), which hold the
  15 surahs 1 and 101-114. The word index is the one /rattil/word takes: the
  words actually recited, so without the Basmala the text prefixes to ayah 1
  and without standalone pause marks.

Run from the repository root:
    backend/.venv/Scripts/python.exe -I scripts/build_qaida_content.py [timings.json]

With a word-timings cache (backend/models_cache/reference_word_timings.json,
or a fuller one), every Quran item is checked against the Qari's own word list
and the build fails on a mismatch.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "frontend" / "assets" / "qaida" / "qaida.json"
SCRIPTS = ROOT / "frontend" / "assets" / "quran" / "quran_scripts.json"
AUDIO_SURAHS = {1, *range(101, 115)}
NO_BASMALA_PREFIX = {1, 9}

# id, letter, English name, Arabic name, makhraj id (backend MAKHRAJ_LABELS, plus jawf), transliteration stem
LETTERS = [
    ("alif", "ا", "Alif", "أَلِف", "jawf", ""),
    ("baa", "ب", "Baa", "بَاء", "ash_shafatain", "b"),
    ("taa", "ت", "Taa", "تَاء", "taraf_al_lisan_tdt", "t"),
    ("thaa", "ث", "Thaa", "ثَاء", "taraf_al_lisan_thdhz", "th"),
    ("jeem", "ج", "Jeem", "جِيم", "wasat_al_lisan", "j"),
    ("hhaa", "ح", "Haa", "حَاء", "wasat_al_halq", "h"),
    ("khaa", "خ", "Khaa", "خَاء", "adnal_halq", "kh"),
    ("daal", "د", "Daal", "دَال", "taraf_al_lisan_tdt", "d"),
    ("dhaal", "ذ", "Dhaal", "ذَال", "taraf_al_lisan_thdhz", "dh"),
    ("raa", "ر", "Raa", "رَاء", "taraf_al_lisan_reh", "r"),
    ("zaay", "ز", "Zaay", "زَاي", "taraf_al_lisan_szs", "z"),
    ("seen", "س", "Seen", "سِين", "taraf_al_lisan_szs", "s"),
    ("sheen", "ش", "Sheen", "شِين", "wasat_al_lisan", "sh"),
    ("saad", "ص", "Saad", "صَاد", "taraf_al_lisan_szs", "s"),
    ("daad", "ض", "Daad", "ضَاد", "janib_al_lisan", "d"),
    ("ttaa", "ط", "Taa", "طَاء", "taraf_al_lisan_tdt", "t"),
    ("zzaa", "ظ", "Zaa", "ظَاء", "taraf_al_lisan_thdhz", "z"),
    ("ain", "ع", "Ain", "عَيْن", "wasat_al_halq", "'"),
    ("ghain", "غ", "Ghain", "غَيْن", "adnal_halq", "gh"),
    ("faa", "ف", "Faa", "فَاء", "batn_ush_shafah", "f"),
    ("qaaf", "ق", "Qaaf", "قَاف", "aqsal_lisan_qaf", "q"),
    ("kaaf", "ك", "Kaaf", "كَاف", "aqsal_lisan_kaf", "k"),
    ("laam", "ل", "Laam", "لَام", "taraf_al_lisan_lam", "l"),
    ("meem", "م", "Meem", "مِيم", "ash_shafatain", "m"),
    ("noon", "ن", "Noon", "نُون", "taraf_al_lisan_noon", "n"),
    ("waw", "و", "Waw", "وَاو", "ash_shafatain", "w"),
    ("haa", "ه", "Haa", "هَاء", "aqsal_halq", "h"),
    ("hamzah", "ء", "Hamzah", "هَمْزَة", "aqsal_halq", ""),
    ("yaa", "ي", "Yaa", "يَاء", "wasat_al_lisan", "y"),
]
BY_ID = {row[0]: row for row in LETTERS}
FATHA, KASRA, DAMMA = "َ", "ِ", "ُ"
FATHATAN, KASRATAN, DAMMATAN = "ً", "ٍ", "ٌ"
SUKOON, SHADDA = "ْ", "ّ"
KHARI_ZABAR, KHARI_ZER, ULTA_PESH = "ٰ", "ٖ", "ٗ"

# Letters that carry harakaat in the drills: every letter but hamzah, and alif
# carries them as a hamzah seat (أَ إِ أُ), as the Qaida writes it.
VOWELLED = [row for row in LETTERS if row[0] != "hamzah"]


def seat(letter_id: str, vowel: str) -> str:
    if letter_id == "alif":
        return ("إ" if vowel in (KASRA, KASRATAN, KHARI_ZER) else "أ") + vowel
    return BY_ID[letter_id][1] + vowel


def stem(letter_id: str) -> str:
    return BY_ID[letter_id][5]


def drill(item_id, text, reading, makhraj=None, rule=None, **extra):
    item = {"id": item_id, "text": text, "reading": reading}
    if makhraj:
        item["makhraj"] = makhraj if isinstance(makhraj, list) else [makhraj]
    if rule:
        item["rule"] = rule
    item.update(extra)
    return item


def quran(item_id, surah, ayah, word, count=1, reading=None, rule=None, makhraj=None, note=None, audio=None):
    item = {"id": item_id, "quran": {"surah": surah, "ayah": ayah, "word": word, "count": count}}
    item["audio"] = audio or ("word" if surah in AUDIO_SURAHS else "qaida")
    if reading:
        item["reading"] = reading
    if rule:
        item["rule"] = rule
    if makhraj:
        item["makhraj"] = makhraj if isinstance(makhraj, list) else [makhraj]
    if note:
        item["note"] = note
    return item


def lesson(lesson_id, number, title, subtitle, intro, say, items, mashq=False):
    return {"id": lesson_id, "number": number, "mashq": mashq, "title": title, "subtitle": subtitle,
            "intro": intro, "say": say, "items": items}


# ── Stage 1 · Basics ─────────────────────────────────────────────────────────

mufradaat = [drill(f"mufradaat-{i}", l, n, m, nameAr=ar) for i, l, n, ar, m, _ in LETTERS]

JOINED_PAIRS = [("la", "لا", "Laam alif", "laam")] + [
    (f"{i}a", BY_ID[i][1] + "ا", f"{BY_ID[i][2]} alif", i)
    for i in ["baa", "taa", "thaa", "jeem", "hhaa", "khaa", "seen", "sheen", "saad", "daad", "ttaa", "zzaa",
              "ain", "ghain", "faa", "qaaf", "kaaf", "meem", "noon", "haa", "yaa"]
]
JOINED_RUNS = [
    ("baa", "taa", "thaa"), ("jeem", "hhaa", "khaa"), ("seen", "sheen", "saad"), ("daad", "ttaa", "zzaa"),
    ("ain", "ghain", "faa"), ("qaaf", "kaaf", "laam"), ("meem", "noon", "haa"),
]
murakkabaat = [drill(f"murakkabaat-{i}", t, r, BY_ID[first][4]) for i, t, r, first in JOINED_PAIRS] + [
    drill("murakkabaat-" + "-".join(run), "".join(BY_ID[x][1] for x in run), " ".join(BY_ID[x][2] for x in run),
          BY_ID[run[0]][4])
    for run in JOINED_RUNS
]

MUQATTAAT = [  # id, surah, ayah, reading, makhraj of the first letter
    ("alif-laam-meem", 2, 1, "Alif Laam Meem", "jawf"),
    ("alif-laam-meem-saad", 7, 1, "Alif Laam Meem Saad", "jawf"),
    ("alif-laam-raa", 10, 1, "Alif Laam Raa", "jawf"),
    ("alif-laam-meem-raa", 13, 1, "Alif Laam Meem Raa", "jawf"),
    ("kaaf-haa-yaa-ain-saad", 19, 1, "Kaaf Haa Yaa Ain Saad", "aqsal_lisan_kaf"),
    ("taa-haa", 20, 1, "Taa Haa", "taraf_al_lisan_tdt"),
    ("taa-seen-meem", 26, 1, "Taa Seen Meem", "taraf_al_lisan_tdt"),
    ("taa-seen", 27, 1, "Taa Seen", "taraf_al_lisan_tdt"),
    ("yaa-seen", 36, 1, "Yaa Seen", "wasat_al_lisan"),
    ("saad", 38, 1, "Saad", "taraf_al_lisan_szs"),
    ("haa-meem", 40, 1, "Haa Meem", "wasat_al_halq"),
    ("ain-seen-qaaf", 42, 2, "Ain Seen Qaaf", "wasat_al_halq"),
    ("qaaf", 50, 1, "Qaaf", "aqsal_lisan_qaf"),
    ("noon", 68, 1, "Noon", "taraf_al_lisan_noon"),
]
muqattaat = [quran(f"muqattaat-{i}", s, a, 0, reading=r, makhraj=m) for i, s, a, r, m in MUQATTAAT]

ALIKE = [  # letters that sound alike, said one after the other
    ("seen", "saad"), ("taa", "ttaa"), ("dhaal", "zaay", "zzaa"), ("hhaa", "haa"), ("hamzah", "ain"),
    ("kaaf", "qaaf"), ("daal", "daad"), ("thaa", "seen"), ("khaa", "ghain"), ("jeem", "zaay"),
]
mashq1 = [drill("mashq1-" + "-".join(group), "  ".join(BY_ID[x][1] for x in group),
                ", ".join(BY_ID[x][2] for x in group), [BY_ID[x][4] for x in group]) for group in ALIKE]

# ── Stage 2 · Harakaat ───────────────────────────────────────────────────────


def three(letter_id, marks, endings):
    s = stem(letter_id)
    return "  ".join(seat(letter_id, m) for m in marks), " ".join(s + e for e in endings)


harakaat = []
tanween = []
khari = []
for i, l, n, ar, m, _ in VOWELLED:
    text, reading = three(i, (FATHA, KASRA, DAMMA), ("a", "i", "u"))
    harakaat.append(drill(f"harakaat-{i}", text, reading, m))
    text, reading = three(i, (FATHATAN, KASRATAN, DAMMATAN), ("an", "in", "un"))
    tanween.append(drill(f"tanween-{i}", text, reading, m))
    text, reading = three(i, (KHARI_ZABAR, KHARI_ZER, ULTA_PESH), ("aa", "ee", "oo"))
    khari.append(drill(f"khari-{i}", text, reading, m))

HARAKAAT_WORDS = [
    ("khalaqa", "خَلَقَ", "adnal_halq"), ("kataba", "كَتَبَ", "aqsal_lisan_kaf"), ("dhahaba", "ذَهَبَ", "taraf_al_lisan_thdhz"),
    ("jaala", "جَعَلَ", "wasat_al_lisan"), ("nasara", "نَصَرَ", "taraf_al_lisan_noon"), ("fataha", "فَتَحَ", "batn_ush_shafah"),
    ("alima", "عَلِمَ", "wasat_al_halq"), ("hasiba", "حَسِبَ", "wasat_al_halq"), ("kutiba", "كُتِبَ", "aqsal_lisan_kaf"),
    ("rusulun", "رُسُلٌ", "taraf_al_lisan_reh"), ("kutubun", "كُتُبٌ", "aqsal_lisan_kaf"), ("ahadun", "أَحَدٌ", "aqsal_halq"),
]
READ = {"jaala": "ja'ala", "alima": "'alima"}
mashq2 = [drill(f"mashq2-{i}", t, READ.get(i, i), m) for i, t, m in HARAKAAT_WORDS]

# ── Stage 3 · Madd and Leen ──────────────────────────────────────────────────

madda = []
for i, l, n, ar, m, _ in VOWELLED:
    if i == "alif":
        text, reading = "آ  إِي  أُو", "aa ee oo"
    else:
        s = stem(i)
        text = "  ".join([l + FATHA + "ا", l + KASRA + "ي", l + DAMMA + "و"])
        reading = f"{s}aa {s}ee {s}oo"
    madda.append(drill(f"madda-{i}", text, reading, rule="madd", counts=2))

leen = []
for i, l, n, ar, m, _ in VOWELLED:
    s = stem(i)
    first = seat(i, FATHA) if i == "alif" else l + FATHA
    text = "  ".join([first + "و" + SUKOON, first + "ي" + SUKOON])
    leen.append(drill(f"leen-{i}", text, f"{s}aw {s}ay", m))

mashq3 = [
    quran("mashq3-maliki", 1, 4, 0, reading="maaliki", rule="madd", note="Natural madd: two counts."),
    quran("mashq3-nastain", 1, 5, 3, reading="nasta'eenu", rule="madd"),
    quran("mashq3-alamin", 1, 2, 3, reading="al-'aalameen", rule="madd"),
    quran("mashq3-sudur", 114, 5, 3, reading="sudoori", rule="madd"),
    quran("mashq3-quraysh", 106, 1, 1, reading="quraysh", makhraj="wasat_al_lisan", note="Leen: the yaa after a fatha, said softly."),
    quran("mashq3-bayt", 106, 3, 3, reading="al-bayt", makhraj="wasat_al_lisan"),
    quran("mashq3-khawf", 106, 4, 6, reading="khawf", makhraj="ash_shafatain"),
]

# ── Stage 4 · Sukoon and Tashdeed ────────────────────────────────────────────

SAKIN = [row for row in LETTERS if row[0] not in ("alif", "hamzah")]
jazm = []
tashdeed = []
for i, l, n, ar, m, _ in SAKIN:
    s = stem(i)
    jazm.append(drill(f"jazm-{i}", "  ".join(v + l + SUKOON for v in ("أَ", "إِ", "أُ")),
                      f"a{s} i{s} u{s}", m))
    rule = "ghunnah" if i in ("noon", "meem") else None
    tashdeed.append(drill(f"tashdeed-{i}",
                          "  ".join(v + l + SHADDA + h for v, h in (("أَ", FATHA), ("إِ", KASRA), ("أُ", DAMMA))),
                          f"a{s}{s}a i{s}{s}i u{s}{s}u", None if rule else m, rule))

tashdeed_sukoon = [
    quran("tashsuk-tabbat", 111, 1, 0, reading="tabbat"),
    quran("tashsuk-inna-atayna", 108, 1, 0, 2, reading="innaa a'taynaaka"),
    quran("tashsuk-qul-auzu", 113, 1, 0, 3, reading="qul a'oodhu birabbi"),
    quran("tashsuk-min-sharri", 113, 2, 0, 2, reading="min sharri"),
    quran("tashsuk-fasalli", 108, 2, 0, 3, reading="fasalli lirabbika wanhar"),
]
mashq4 = [
    quran("mashq4-qul", 112, 1, 0, reading="qul"),
    quran("mashq4-alhamdu", 1, 2, 0, reading="al-hamdu"),
    quran("mashq4-thumma", 102, 4, 0, reading="thumma", rule="ghunnah"),
    quran("mashq4-kalla", 102, 3, 0, reading="kallaa"),
    quran("mashq4-alqariah", 101, 1, 0, reading="al-qaari'ah"),
    quran("mashq4-wal-asr", 103, 1, 0, reading="wal-'asr"),
    quran("mashq4-yalid", 112, 3, 1, reading="yalid", rule="qalqalah"),
    quran("mashq4-assamad", 112, 2, 1, reading="as-samad"),
]

# ── Stage 5 · Tajweed rules (Quran words, Qari audio already in the app) ─────

izhar = [
    quran("izhar-anamta", 1, 7, 2, reading="an'amta", makhraj="taraf_al_lisan_noon",
          note="Noon sakin before ع: the noon is said clearly, no ghunnah."),
    quran("izhar-anhu", 111, 2, 2, reading="'anhu", makhraj="taraf_al_lisan_noon"),
    quran("izhar-man-khaffat", 101, 8, 1, 2, reading="man khaffat", makhraj="taraf_al_lisan_noon"),
    quran("izhar-narun-hamiyah", 101, 11, 0, 2, reading="naarun haamiyah", makhraj="taraf_al_lisan_noon",
          note="Tanween before ح: said clearly."),
]
ikhfa = [
    quran("ikhfa-insan", 103, 2, 1, reading="al-insaan", rule="ikhfa", note="Noon sakin before س: hidden in the nose."),
    quran("ikhfa-antum", 109, 3, 1, reading="antum", rule="ikhfa"),
    quran("ikhfa-manfush", 101, 5, 3, reading="al-manfoosh", rule="ikhfa"),
    quran("ikhfa-an-salatihim", 107, 5, 2, 2, reading="'an salaatihim", rule="ikhfa"),
    quran("ikhfa-min-jui", 106, 4, 2, 2, reading="min joo'", rule="ikhfa"),
]
idgham = [
    quran("idgham-amadin-mumaddadah", 104, 9, 1, 2, reading="'amadim mumaddadah", rule="idgham",
          note="Tanween before م: merged, with ghunnah."),
    quran("idgham-malan-wa-addadah", 104, 2, 2, 2, reading="maalaw wa 'addadah", rule="idgham",
          note="Tanween before و: merged, with ghunnah."),
    quran("idgham-hablun-min", 111, 5, 2, 2, reading="hablum mim", rule="idgham"),
    quran("idgham-yakun-lahu", 112, 4, 1, 2, reading="yakul lahu", rule="idgham",
          note="Noon before ل: merged without ghunnah."),
]
iqlab = [
    quran("iqlab-layunbadhanna", 104, 4, 2, reading="layumbadhanna", rule="iqlab",
          note="Noon sakin before ب: it turns to meem, the lips close, with ghunnah."),
]
meem_sakin = [
    quran("meem-tarmihim-bihijarah", 105, 4, 0, 2, reading="tarmeehim bihijaarah", rule="iqlab",
          note="Ikhfa shafawi: meem sakin before ب, the lips close softly, with ghunnah."),
    quran("meem-atamahum-min", 106, 4, 1, 2, reading="at'amahum min", rule="ghunnah",
          note="Idgham shafawi: meem sakin before م, one meem with ghunnah."),
    quran("meem-lakum-dinukum", 109, 6, 0, 2, reading="lakum deenukum", makhraj="ash_shafatain",
          note="Izhar shafawi: meem sakin before any other letter, said clearly."),
]
qalqalah = [
    quran("qalqalah-ahad", 112, 1, 3, reading="ahad", rule="qalqalah", note="د at a stop: a strong bounce."),
    quran("qalqalah-falaq", 113, 1, 3, reading="al-falaq", rule="qalqalah"),
    quran("qalqalah-lahab", 111, 1, 3, reading="lahab", rule="qalqalah"),
    quran("qalqalah-yajal", 105, 2, 1, reading="yaj'al", rule="qalqalah", note="ج sakin in the middle: a small bounce."),
    quran("qalqalah-adraka", 101, 3, 1, reading="adraaka", rule="qalqalah"),
]
ghunnah = [
    quran("ghunnah-inna", 108, 3, 0, reading="inna", rule="ghunnah", note="Noon with shaddah: held for two counts in the nose."),
    quran("ghunnah-annas", 101, 4, 2, reading="an-naas", rule="ghunnah"),
    quran("ghunnah-thumma", 102, 4, 0, reading="thumma", rule="ghunnah", note="Meem with shaddah: two counts."),
    quran("ghunnah-faummuhu", 101, 9, 0, reading="fa-ummuhu", rule="ghunnah"),
    quran("ghunnah-innaa", 108, 1, 0, reading="innaa", rule="ghunnah"),
]
madd = [
    quran("madd-maliki", 1, 4, 0, reading="maaliki", rule="madd", note="Natural madd: two counts."),
    quran("madd-jaa", 110, 1, 1, reading="jaa'a", rule="madd", note="Madd muttasil: hamzah in the same word, four or five counts."),
    quran("madd-dallin", 1, 7, 8, reading="ad-daalleen", rule="madd", note="Madd lazim: six counts."),
    quran("madd-alamin", 1, 2, 3, reading="al-'aalameen", rule="madd", note="At a stop: two, four or six counts."),
]
for item, counts in zip(madd, (2, 4, 6, 6)):
    item["counts"] = counts
mashq5 = [
    quran("mashq5-ikhlas-1", 112, 1, 0, 4, reading="qul huwa allaahu ahad"),
    quran("mashq5-ikhlas-2", 112, 2, 0, 2, reading="allaahu s-samad"),
    quran("mashq5-ikhlas-3", 112, 3, 0, 4, reading="lam yalid wa lam yoolad"),
    quran("mashq5-ikhlas-4", 112, 4, 0, 5, reading="wa lam yakul lahu kufuwan ahad"),
    quran("mashq5-kawthar-1", 108, 1, 0, 3, reading="innaa a'taynaaka l-kawthar"),
    quran("mashq5-kawthar-2", 108, 2, 0, 3, reading="fasalli lirabbika wanhar"),
    quran("mashq5-kawthar-3", 108, 3, 0, 4, reading="inna shaani'aka huwa l-abtar"),
]

SAY_LETTER = "Say the letter's name, as the Qari does."
SAY_SOUND = "Say it as the Qari does."
SAY_WORD = "Say the word, as the Qari does."
SAY_AYAH = "Recite it, as the Qari does."

STAGES = [
    {"id": "basics", "title": "Basics", "label": "Stage 1", "lessons": [
        lesson("mufradaat", 1, "Huroof Mufradaat", "Single letters",
               "The 29 letters, one at a time. Hear each name, see where the letter is made, then say it.",
               SAY_LETTER, mufradaat),
        lesson("murakkabaat", 2, "Murakkabaat", "Joined letters",
               "Letters change shape when they join. Read each joined form by the names of its letters.",
               "Say the letters' names, as the Qari does.", murakkabaat),
        lesson("muqattaat", 3, "Muqatta'aat", "Disjoined letters",
               "The letters that open some surahs, each read by its name.", SAY_SOUND, muqattaat),
        lesson("mashq-1", None, "Mashq", "Practise the stage",
               "Letters that sound alike, side by side. Listen for where each one is made.",
               "Say both letters' names, as the Qari does.", mashq1, mashq=True),
    ]},
    {"id": "harakaat", "title": "Harakaat", "label": "Stage 2", "lessons": [
        lesson("harakaat", 4, "Zabar, zer, pesh", "The short vowels",
               "Zabar reads a, zer reads i, pesh reads u, each short.", SAY_SOUND, harakaat),
        lesson("tanween", 5, "Tanween", "Double vowels",
               "Two zabar read an, two zer in, two pesh un.", SAY_SOUND, tanween),
        lesson("khari", 6, "Khari harakaat", "Standing vowels",
               "The standing zabar, zer and pesh are held for two counts.", SAY_SOUND, khari),
        lesson("mashq-2", None, "Mashq", "Practise the stage",
               "Short words with zabar, zer, pesh and tanween.", SAY_WORD, mashq2, mashq=True),
    ]},
    {"id": "madd-leen", "title": "Madd and Leen", "label": "Stage 3", "lessons": [
        lesson("madda", 7, "Huroof-e-madda", "Letters that lengthen",
               "Alif after zabar, yaa after zer and waw after pesh lengthen the sound to two counts.",
               SAY_SOUND, madda),
        lesson("leen", 8, "Huroof-e-leen", "Soft letters",
               "Waw and yaa with sukoon after a zabar are said softly.", SAY_SOUND, leen),
        lesson("mashq-3", None, "Mashq", "Practise the stage",
               "Words from Al-Fatihah and the last surahs, with madd and leen.", SAY_WORD, mashq3, mashq=True),
    ]},
    {"id": "sukoon-tashdeed", "title": "Sukoon and Tashdeed", "label": "Stage 4", "lessons": [
        lesson("jazm", 9, "Jazm", "The resting letter",
               "A letter with jazm (sukoon) joins the vowel before it.", SAY_SOUND, jazm),
        lesson("tashdeed", 10, "Tashdeed", "The doubled letter",
               "A letter with tashdeed is said twice: once resting, once with its vowel.", SAY_SOUND, tashdeed),
        lesson("tashdeed-sukoon", 11, "Tashdeed with sukoon", "Both together",
               "Words from the Quran with a doubled letter and a resting letter.", SAY_WORD, tashdeed_sukoon),
        lesson("mashq-4", None, "Mashq", "Practise the stage",
               "Words from the last surahs with jazm and tashdeed.", SAY_WORD, mashq4, mashq=True),
    ]},
    {"id": "tajweed", "title": "Tajweed rules", "label": "Stage 5", "lessons": [
        lesson("izhar", 12, "Izhar", "Noon sakin, said clearly",
               "Before a throat letter, noon sakin and tanween are said clearly.", SAY_WORD, izhar),
        lesson("ikhfa", 13, "Ikhfa", "Noon sakin, hidden",
               "Before fifteen letters, the noon is hidden in the nose, with ghunnah.", SAY_WORD, ikhfa),
        lesson("idgham", 14, "Idgham", "Noon sakin, merged",
               "Before ي ر م ل و ن, the noon merges into the next letter.", SAY_WORD, idgham),
        lesson("iqlab", 15, "Iqlab", "Noon sakin, turned",
               "Before ب, the noon turns to meem and the lips close.", SAY_WORD, iqlab),
        lesson("meem-sakin", 16, "Meem sakin", "Three ways",
               "Meem sakin is hidden before ب, merged before م, and clear before the rest.", SAY_WORD, meem_sakin),
        lesson("qalqalah", 17, "Qalqalah", "The bounce",
               "ق ط ب ج د with sukoon bounce as they are released.", SAY_WORD, qalqalah),
        lesson("ghunnah", 18, "Ghunnah", "Two counts in the nose",
               "Noon and meem with shaddah are held for two counts in the nose.", SAY_WORD, ghunnah),
        lesson("madd", 19, "Madd", "Two, four or six",
               "How long a madd is held depends on what follows it.", SAY_WORD, madd),
        lesson("mashq-5", None, "Mashq", "Practise the stage",
               "Whole ayahs of Al-Ikhlas and Al-Kawthar.", SAY_AYAH, mashq5, mashq=True),
    ]},
]


def recited_words(scripts, surah, ayah):
    """The ayah's Uthmani words without the Basmala the text prefixes to ayah 1.

    Positions match /rattil/word's word_index. A pause mark the text writes as
    a word of its own (كَلَّا ۖ) keeps its position, as an empty string here,
    because the Qari's word list counts it too.
    """
    words = scripts["surahs"][surah - 1][ayah - 1]["u"].split("|")
    if ayah == 1 and surah not in NO_BASMALA_PREFIX:
        words = words[4:]
    return words


WAQF = re.compile("[ۖ-ۜ]")


def letters(text):
    return "".join(c for c in text if ("ء" <= c <= "ي" and c != "ـ") or c == "ٱ").replace("ٱ", "ا")


def main():
    scripts = json.loads(SCRIPTS.read_text(encoding="utf-8"))
    timings = {}
    if len(sys.argv) > 1:
        timings = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    ids = set()
    problems = []
    for stage in STAGES:
        for les in stage["lessons"]:
            for item in les["items"]:
                if item["id"] in ids:
                    problems.append(f"duplicate id {item['id']}")
                ids.add(item["id"])
                ref = item.get("quran")
                if not ref:
                    continue
                words = recited_words(scripts, ref["surah"], ref["ayah"])
                run = words[ref["word"]:ref["word"] + ref["count"]]
                if len(run) != ref["count"]:
                    problems.append(f"{item['id']}: {ref} is past the end of the ayah")
                    continue
                if not run[0] or not run[-1]:
                    problems.append(f"{item['id']}: {ref} starts or ends on a bare pause mark")
                    continue
                # The app writes the item from this, so it never has to repeat the
                # Basmala and pause-mark arithmetic above. Pause marks (U+06D6-06DC)
                # belong to a running ayah, not to a word taken out of it.
                item["text"] = " ".join(WAQF.sub("", w) for w in run if w)
                print(item["id"], item["text"])
                key = f"abdurrahmaan_as_sudais:{ref['surah']}:{ref['ayah']}"
                if item["audio"] == "word" and key in timings:
                    qari = [t["word"] for t in timings[key]][ref["word"]:ref["word"] + ref["count"]]
                    # Compare consonant skeletons: the two texts spell long vowels differently.
                    skel = lambda s: letters(s).replace("ا", "").replace("ى", "").replace("ي", "").replace("و", "")
                    if [skel(w) for w in qari] != [skel(w) for w in run]:
                        problems.append(f"{item['id']}: Qari words {qari} != text {run}")
    if problems:
        print("\n".join(problems), file=sys.stderr)
        sys.exit(1)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc = {
        "about": "The Noorani Qaida's lessons, in the order of the book. Built by scripts/build_qaida_content.py; "
                 "edit that, not this file. A Quran item's text is its words in assets/quran/quran_scripts.json "
                 "(Uthmani), without pause marks.",
        "audioSurahs": sorted(AUDIO_SURAHS),
        "stages": STAGES,
    }
    OUT.write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    total = sum(len(les["items"]) for st in STAGES for les in st["lessons"])
    lessons = sum(len(st["lessons"]) for st in STAGES)
    print(f"wrote {OUT.relative_to(ROOT)}: {len(STAGES)} stages, {lessons} lessons, {total} items", file=sys.stderr)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
