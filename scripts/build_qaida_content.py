"""Builds frontend/assets/qaida/qaida.json, the Noorani Qaida's lessons.

Five stages in the order of the book, a Mashq (practice) lesson after each:

  1 Basics               Huroof Mufradaat · Murakkabaat · Muqatta'aat · Mashq
  2 Harakaat             Zabar, zer, pesh · Tanween · Khari harakaat · Mashq
  3 Madd and Leen        Huroof-e-madda · Huroof-e-leen · Mashq
  4 Sukoon and Tashdeed  Jazm · Tashdeed · Tashdeed with sukoon · Mashq
  5 Tajweed rules        Izhar · Ikhfa · Idgham · Iqlab · Meem sakin · Qalqalah · Ghunnah · Madd · Mashq

Two kinds of item:

* Drill items (a letter, a syllable, a joined form, a word on its own) are
  written here.
* Quran items name a word (or a run of words) by surah, ayah and word index.
  The app writes them from the bundled Quran text, never from this file. The
  word index counts the words actually recited: without the Basmala the text
  prefixes to ayah 1, and with a standalone pause mark counted as a word.

One Qari is heard throughout. Which of his recordings an item is, and the
sounds it is made of, are in qaida_recordings.py; an item is only here if he
reads it, so the words are the ones his book has.

Run from the repository root:
    backend/.venv/Scripts/python.exe -I scripts/build_qaida_content.py

It also writes backend/app/qaida_sounds.json, what the server listens for in a
learner's take, and fails when an item has no recording or a recording no item.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

from qaida_recordings import ALIKE, JOINED, RECORDINGS  # noqa: E402

OUT = ROOT / "frontend" / "assets" / "qaida" / "qaida.json"
SCRIPTS = ROOT / "frontend" / "assets" / "quran" / "quran_scripts.json"
SOUNDS = ROOT / "backend" / "app" / "qaida_sounds.json"
NO_BASMALA_PREFIX = {1, 9}

# id, letter, English name, Arabic name as the Qari says it, makhraj id (backend MAKHRAJ_LABELS, plus jawf), transliteration stem
LETTERS = [
    ("alif", "ا", "Alif", "أَلِف", "jawf", ""),
    ("baa", "ب", "Baa", "بَا", "ash_shafatain", "b"),
    ("taa", "ت", "Taa", "تَا", "taraf_al_lisan_tdt", "t"),
    ("thaa", "ث", "Thaa", "ثَا", "taraf_al_lisan_thdhz", "th"),
    ("jeem", "ج", "Jeem", "جِيم", "wasat_al_lisan", "j"),
    ("hhaa", "ح", "Haa", "حَا", "wasat_al_halq", "h"),
    ("khaa", "خ", "Khaa", "خَا", "adnal_halq", "kh"),
    ("daal", "د", "Daal", "دَال", "taraf_al_lisan_tdt", "d"),
    ("dhaal", "ذ", "Dhaal", "ذَال", "taraf_al_lisan_thdhz", "dh"),
    ("raa", "ر", "Raa", "رَا", "taraf_al_lisan_reh", "r"),
    ("zaay", "ز", "Zaay", "زَا", "taraf_al_lisan_szs", "z"),
    ("seen", "س", "Seen", "سِين", "taraf_al_lisan_szs", "s"),
    ("sheen", "ش", "Sheen", "شِين", "wasat_al_lisan", "sh"),
    ("saad", "ص", "Saad", "صَاد", "taraf_al_lisan_szs", "s"),
    ("daad", "ض", "Daad", "ضَاد", "janib_al_lisan", "d"),
    ("ttaa", "ط", "Taa", "طَا", "taraf_al_lisan_tdt", "t"),
    ("zzaa", "ظ", "Zaa", "ظَا", "taraf_al_lisan_thdhz", "z"),
    ("ain", "ع", "Ain", "عَيْن", "wasat_al_halq", "'"),
    ("ghain", "غ", "Ghain", "غَيْن", "adnal_halq", "gh"),
    ("faa", "ف", "Faa", "فَا", "batn_ush_shafah", "f"),
    ("qaaf", "ق", "Qaaf", "قَاف", "aqsal_lisan_qaf", "q"),
    ("kaaf", "ك", "Kaaf", "كَاف", "aqsal_lisan_kaf", "k"),
    ("laam", "ل", "Laam", "لَام", "taraf_al_lisan_lam", "l"),
    ("meem", "م", "Meem", "مِيم", "ash_shafatain", "m"),
    ("noon", "ن", "Noon", "نُون", "taraf_al_lisan_noon", "n"),
    ("waw", "و", "Waw", "وَاو", "ash_shafatain", "w"),
    ("haa", "ه", "Haa", "هَا", "aqsal_halq", "h"),
    ("hamzah", "ء", "Hamzah", "هَمْزَة", "aqsal_halq", ""),
    ("yaa", "ي", "Yaa", "يَا", "wasat_al_lisan", "y"),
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


def quran(item_id, surah, ayah, word, count=1, reading=None, rule=None, makhraj=None, note=None):
    item = {"id": item_id, "quran": {"surah": surah, "ayah": ayah, "word": word, "count": count}}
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

murakkabaat = []
for _, names in JOINED:
    ids = names.split()
    murakkabaat.append(drill("murakkabaat-" + "-".join(ids), "".join(BY_ID[x][1] for x in ids),
                             " ".join(BY_ID[ids[0]][2] if k == 0 else BY_ID[x][2].lower() for k, x in enumerate(ids)),
                             BY_ID[ids[0]][4]))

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

# Letters that sound alike, said one after the other.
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

HARAKAAT_WORDS = [  # id, text, reading, makhraj of the first letter
    ("khalaqa", "خَلَقَ", "khalaqa", "adnal_halq"), ("jaala", "جَعَلَ", "ja'ala", "wasat_al_lisan"),
    ("akhadha", "أَخَذَ", "akhadha", "aqsal_halq"), ("dhakara", "ذَكَرَ", "dhakara", "taraf_al_lisan_thdhz"),
    ("rafaa", "رَفَعَ", "rafa'a", "taraf_al_lisan_reh"), ("hasada", "حَسَدَ", "hasada", "wasat_al_halq"),
    ("kasaba", "كَسَبَ", "kasaba", "aqsal_lisan_kaf"), ("wahaba", "وَهَبَ", "wahaba", "ash_shafatain"),
    ("bakhila", "بَخِلَ", "bakhila", "ash_shafatain"), ("qutila", "قُتِلَ", "qutila", "aqsal_lisan_qaf"),
    ("kutubun", "كُتُبٌ", "kutubun", "aqsal_lisan_kaf"), ("ahadun", "أَحَدٌ", "ahadun", "aqsal_halq"),
]
mashq2 = [drill(f"mashq2-{i}", t, r, m) for i, t, r, m in HARAKAAT_WORDS]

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
    drill("mashq3-qaala", "قَالَ", "qaala", rule="madd"),
    quran("mashq3-naeem", 82, 13, 3, reading="na'eemin", rule="madd"),
    quran("mashq3-rasul", 81, 19, 2, reading="rasoolin", rule="madd"),
    quran("mashq3-quraysh", 106, 1, 1, reading="qurayshin", makhraj="wasat_al_lisan",
          note="Leen: the yaa after a zabar, said softly."),
    drill("mashq3-khawf", "خَوْفٍ", "khawfin", "ash_shafatain", note="Leen: the waw after a zabar, said softly."),
    quran("mashq3-kayfa", 88, 17, 4, reading="kayfa", makhraj="wasat_al_lisan"),
]

# ── Stage 4 · Sukoon and Tashdeed ────────────────────────────────────────────

# The book reads jazm on sixteen letters with each vowel, and tashdeed on four;
# the other letters are read in words.
jazm = []
for i in "baa taa thaa jeem hhaa khaa daal dhaal raa zaay seen sheen saad daad ttaa zzaa".split():
    l, m, s = BY_ID[i][1], BY_ID[i][4], stem(i)
    jazm.append(drill(f"jazm-{i}", "  ".join(v + l + SUKOON for v in ("أَ", "إِ", "أُ")), f"a{s} i{s} u{s}", m))
jazm += [
    quran("jazm-word-ain", 95, 7, 2, reading="ba'du", makhraj="wasat_al_halq", note="The ع rests."),
    quran("jazm-word-ghain", 78, 35, 3, reading="laghwan", makhraj="adnal_halq", note="The غ rests."),
    quran("jazm-word-faa", 86, 4, 2, reading="nafsin", makhraj="batn_ush_shafah", note="The ف rests."),
    quran("jazm-word-qaaf", 100, 4, 2, reading="naq'an", rule="qalqalah", note="The ق rests, with a small bounce."),
    quran("jazm-word-kaaf", 83, 14, 9, reading="yaksiboona", makhraj="aqsal_lisan_kaf", note="The ك rests."),
    quran("jazm-word-laam", 79, 27, 2, reading="khalqan", makhraj="taraf_al_lisan_lam", note="The ل rests."),
    quran("jazm-word-meem", 97, 4, 8, reading="amrin", makhraj="ash_shafatain", note="The م rests."),
    quran("jazm-word-noon", 1, 7, 2, reading="an'amta", makhraj="taraf_al_lisan_noon", note="The ن rests."),
    quran("jazm-word-waw", 90, 14, 3, reading="yawmin", makhraj="ash_shafatain", note="The و rests."),
    quran("jazm-word-haa", 61, 5, 22, reading="yahdee", makhraj="aqsal_halq", note="The ه rests."),
    quran("jazm-word-yaa", 97, 3, 2, reading="khayrun", makhraj="wasat_al_lisan", note="The ي rests."),
]
tashdeed = []
for i in ("baa", "taa", "thaa", "jeem"):
    l, m, s = BY_ID[i][1], BY_ID[i][4], stem(i)
    tashdeed.append(drill(f"tashdeed-{i}", "  ".join(v + l + SHADDA + h for v, h in (("أَ", FATHA), ("إِ", KASRA), ("أُ", DAMMA))),
                          f"a{s}{s}a i{s}{s}i u{s}{s}u", m))
tashdeed += [
    quran("tashdeed-word-khaa", 80, 33, 1, 2, reading="jaa'ati s-saakhkhah", makhraj="adnal_halq", note="The خ is doubled, after a long madd."),
    drill("tashdeed-word-daal", "عَدَّدَ", "'addada", "taraf_al_lisan_tdt", note="The د is doubled."),
    quran("tashdeed-word-dhaal", 92, 16, 1, reading="kadhdhaba", makhraj="taraf_al_lisan_thdhz", note="The ذ is doubled."),
    quran("tashdeed-word-raa", 99, 7, 3, reading="dharratin", makhraj="taraf_al_lisan_reh", note="The ر is doubled."),
    quran("tashdeed-word-zaay", 73, 1, 1, reading="al-muzzammil", makhraj="taraf_al_lisan_szs", note="The ز is doubled, and the م after it."),
    drill("tashdeed-word-seen", "نُيَسِّرُ", "nuyassiru", "taraf_al_lisan_szs", note="The س is doubled."),
    quran("tashdeed-word-sheen", 91, 1, 0, reading="wash-shamsi", makhraj="wasat_al_lisan", note="The ش is doubled."),
    drill("tashdeed-word-saad", "حُصِّلَ", "hussila", "taraf_al_lisan_szs", note="The ص is doubled."),
    quran("tashdeed-word-daad", 107, 3, 1, reading="yahuddu", makhraj="janib_al_lisan", note="The ض is doubled."),
    quran("tashdeed-word-ttaa", 81, 4, 2, reading="'uttilat", makhraj="taraf_al_lisan_tdt", note="The ط is doubled."),
    quran("tashdeed-word-ain", 81, 12, 2, reading="su''irat", makhraj="wasat_al_halq", note="The ع is doubled."),
    quran("tashdeed-word-faa", 101, 8, 2, reading="khaffat", makhraj="batn_ush_shafah", note="The ف is doubled."),
    drill("tashdeed-word-qaaf", "حُقَّتْ", "huqqat", "aqsal_lisan_qaf", note="The ق is doubled."),
    quran("tashdeed-word-kaaf", 87, 14, 3, reading="tazakkaa", makhraj="aqsal_lisan_kaf", note="The ك is doubled."),
    quran("tashdeed-word-laam", 92, 2, 2, reading="tajallaa", makhraj="taraf_al_lisan_lam", note="The ل is doubled."),
    quran("tashdeed-word-meem", 86, 5, 2, reading="mimma", rule="ghunnah", note="The م is doubled: two counts in the nose."),
    quran("tashdeed-word-noon", 88, 10, 1, reading="jannatin", rule="ghunnah", note="The ن is doubled: two counts in the nose."),
    quran("tashdeed-word-waw", 81, 20, 1, reading="quwwatin", makhraj="ash_shafatain", note="The و is doubled."),
    quran("tashdeed-word-haa", 78, 13, 2, reading="wahhaajan", makhraj="aqsal_halq", note="The ه is doubled."),
    quran("tashdeed-word-yaa", 81, 3, 2, reading="suyyirat", makhraj="wasat_al_lisan", note="The ي is doubled."),
]

tashdeed_sukoon = [
    quran("tashsuk-tabbat", 111, 1, 0, reading="tabbat"),
    quran("tashsuk-qaddamtu", 89, 24, 2, reading="qaddamtu"),
    quran("tashsuk-wassubh", 81, 18, 0, reading="was-subhi"),
    quran("tashsuk-bissabr", 103, 3, 8, reading="bis-sabri"),
    quran("tashsuk-wassayf", 106, 2, 3, reading="was-sayfi"),
]
mashq4 = [
    quran("mashq4-alhamdu", 1, 2, 0, reading="al-hamdu"),
    quran("mashq4-iyyaka", 1, 5, 0, reading="iyyaaka"),
    quran("mashq4-wal-asr", 103, 1, 0, reading="wal-'asri"),
    quran("mashq4-walfajr", 89, 1, 0, reading="wal-fajri", rule="qalqalah"),
    quran("mashq4-malqariah", 101, 2, 0, 2, reading="mal-qaari'atu"),
    quran("mashq4-laylatul-qadr", 97, 3, 0, 2, reading="laylatul-qadri", rule="qalqalah"),
    quran("mashq4-hubbil-khayr", 100, 8, 1, 2, reading="lihubbil-khayri"),
    quran("mashq4-wattin", 95, 1, 0, 2, reading="wat-teeni waz-zaytooni"),
]

# ── Stage 5 · Tajweed rules ──────────────────────────────────────────────────

izhar = [
    quran("izhar-anamta", 1, 7, 2, reading="an'amta", makhraj="taraf_al_lisan_noon",
          note="Noon sakin before ع: the noon is said clearly, no ghunnah."),
    quran("izhar-wanhar", 108, 2, 2, reading="wanhar", makhraj="taraf_al_lisan_noon", note="Noon sakin before ح."),
    quran("izhar-min-ahl", 98, 1, 4, 3, reading="min ahlil-kitaabi", makhraj="taraf_al_lisan_noon", note="Noon sakin before a hamzah."),
    quran("izhar-ghuthaan-ahwa", 87, 5, 1, 2, reading="ghuthaa'an ahwaa", makhraj="taraf_al_lisan_noon",
          note="Tanween before a hamzah: said clearly."),
]
ikhfa = [
    quran("ikhfa-anta", 88, 21, 2, reading="anta", rule="ikhfa", note="Noon sakin before ت: hidden in the nose."),
    quran("ikhfa-kuntu", 78, 40, 13, reading="kuntu", rule="ikhfa"),
    quran("ikhfa-yanzurun", 83, 23, 2, reading="yanzuroona", rule="ikhfa", note="Before ظ."),
    quran("ikhfa-manfush", 101, 5, 2, 2, reading="kal-'ihnil-manfooshi", rule="ikhfa", note="Before ف."),
    quran("ikhfa-inda-dhil-arsh", 81, 20, 2, 3, reading="'inda dhil-'arshi", rule="ikhfa", note="Before د."),
]
idgham = [
    quran("idgham-man-yamal", 99, 7, 0, 2, reading="famay ya'mal", rule="idgham", note="Noon sakin before ي: merged, with ghunnah."),
    quran("idgham-sirajan-wahhaja", 78, 13, 1, 2, reading="siraajaw wahhaajaa", rule="idgham",
          note="Tanween before و: merged, with ghunnah."),
    quran("idgham-suhufan-mutahharah", 98, 2, 4, 2, reading="suhufam mutahharah", rule="idgham",
          note="Tanween before م: merged, with ghunnah."),
    quran("idgham-min-rabbika", 78, 36, 1, 2, reading="mir rabbika", rule="idgham", note="Noon before ر: merged without ghunnah."),
]
iqlab = [
    quran("iqlab-layunbadhanna", 104, 4, 2, reading="layumbadhanna", rule="iqlab",
          note="Noon sakin before ب: it turns to meem, the lips close, with ghunnah."),
    quran("iqlab-min-badi", 98, 4, 6, 2, reading="mim ba'di", rule="iqlab"),
    quran("iqlab-min-bayni", 86, 7, 1, 3, reading="mim baynis-sulbi", rule="iqlab"),
    quran("iqlab-lanasfaan", 96, 15, 4, 2, reading="lanasfa'am bin-naasiyah", rule="iqlab", note="Tanween before ب."),
]
meem_sakin = [
    quran("meem-tarmihim-bihijarah", 105, 4, 0, 2, reading="tarmeehim bihijaarah", rule="iqlab",
          note="Ikhfa shafawi: meem sakin before ب, the lips close softly, with ghunnah."),
    quran("meem-lahum-ma", 50, 35, 0, 3, reading="lahum maa yashaa'oona", rule="ghunnah",
          note="Idgham shafawi: meem sakin before م, one meem with ghunnah."),
    quran("meem-lakum-dinukum", 109, 6, 0, 4, reading="lakum deenukum wa liya deen", makhraj="ash_shafatain",
          note="Izhar shafawi: meem sakin before any other letter, said clearly."),
]
qalqalah = [
    quran("qalqalah-iqra", 96, 1, 0, reading="iqra'", rule="qalqalah", note="ق sakin in the middle: a small bounce."),
    drill("qalqalah-nutfah", "نُطْفَةٍ", "nutfatin", rule="qalqalah", note="ط sakin."),
    quran("qalqalah-subhan", 100, 3, 1, reading="subhan", rule="qalqalah", note="ب sakin."),
    quran("qalqalah-tajri", 85, 11, 7, reading="tajree", rule="qalqalah", note="ج sakin."),
    quran("qalqalah-qadhan", 100, 2, 1, reading="qadhan", rule="qalqalah", note="د sakin."),
]
ghunnah = [
    quran("ghunnah-mimma", 86, 5, 2, reading="mimma", rule="ghunnah", note="Meem with shaddah: two counts."),
    quran("ghunnah-jannah", 88, 10, 1, reading="jannatin", rule="ghunnah", note="Noon with shaddah: held for two counts in the nose."),
    quran("ghunnah-allahumma", 3, 26, 1, reading="allaahumma", rule="ghunnah"),
    quran("ghunnah-inna-alladhina", 85, 10, 0, 2, reading="innal-ladheena", rule="ghunnah"),
    quran("ghunnah-fainna-aljannah", 79, 41, 0, 2, reading="fa-innal-jannata", rule="ghunnah"),
]
madd = [
    quran("madd-maliki", 1, 4, 0, reading="maaliki", rule="madd", note="Natural madd: two counts."),
    quran("madd-jaa", 110, 1, 1, reading="jaa'a", rule="madd", note="Madd muttasil: hamzah in the same word, four or five counts."),
    quran("madd-innaa-atayna", 108, 1, 0, 2, reading="innaa a'taynaaka", rule="madd",
          note="Madd munfasil: hamzah at the start of the next word, four or five counts."),
    quran("madd-dallin", 1, 7, 7, 2, reading="walad-daalleen", rule="madd", note="Madd lazim: six counts."),
]
for item, counts in zip(madd, (2, 4, 4, 6)):
    item["counts"] = counts
mashq5 = [
    quran("mashq5-inna-rabbahum", 100, 11, 0, 3, reading="inna rabbahum bihim"),
    quran("mashq5-dhul-arsh", 85, 15, 0, 3, reading="dhul-'arshil-majeedu"),
    quran("mashq5-ghafur", 85, 14, 0, 3, reading="wa huwal-ghafoorul-wadoodu"),
    quran("mashq5-ihdina", 1, 6, 0, 3, reading="ihdinas-siraatal-mustaqeema"),
    quran("mashq5-waswas", 114, 4, 0, 4, reading="min sharril-waswaasil-khannaasi"),
    quran("mashq5-ahsani-taqwim", 95, 4, 0, 6, reading="laqad khalaqnal-insaana fee ahsani taqweemin"),
    quran("mashq5-tammah", 79, 34, 0, 4, reading="fa-idhaa jaa'atit-taammatul-kubraa"),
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
               "Words from the Quran with madd and leen.", SAY_WORD, mashq3, mashq=True),
    ]},
    {"id": "sukoon-tashdeed", "title": "Sukoon and Tashdeed", "label": "Stage 4", "lessons": [
        lesson("jazm", 9, "Jazm", "The resting letter",
               "A letter with jazm (sukoon) joins the vowel before it.", SAY_SOUND, jazm),
        lesson("tashdeed", 10, "Tashdeed", "The doubled letter",
               "A letter with tashdeed is said twice: once resting, once with its vowel.", SAY_SOUND, tashdeed),
        lesson("tashdeed-sukoon", 11, "Tashdeed with sukoon", "Both together",
               "Words from the Quran with a doubled letter and a resting letter.", SAY_WORD, tashdeed_sukoon),
        lesson("mashq-4", None, "Mashq", "Practise the stage",
               "Words from the Quran with jazm and tashdeed.", SAY_WORD, mashq4, mashq=True),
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
               "Longer readings from the Quran, every rule together.", SAY_AYAH, mashq5, mashq=True),
    ]},
]


def recited_words(scripts, surah, ayah):
    """The ayah's Uthmani words without the Basmala the text prefixes to ayah 1.

    A pause mark the text writes as a word of its own (كَلَّا ۖ) keeps its
    position, as an empty string here.
    """
    words = scripts["surahs"][surah - 1][ayah - 1]["u"].split("|")
    if ayah == 1 and surah not in NO_BASMALA_PREFIX:
        words = words[4:]
    return words


WAQF = re.compile("[ۖ-ۜ]")


def main():
    scripts = json.loads(SCRIPTS.read_text(encoding="utf-8"))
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
    problems += [f"no recording for {i}" for i in sorted(ids - RECORDINGS.keys())]
    problems += [f"a recording for no item: {i}" for i in sorted(RECORDINGS.keys() - ids)]
    if problems:
        print("\n".join(problems), file=sys.stderr)
        sys.exit(1)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc = {
        "about": "The Noorani Qaida's lessons, in the order of the book. Built by scripts/build_qaida_content.py; "
                 "edit that, not this file. A Quran item's text is its words in assets/quran/quran_scripts.json "
                 "(Uthmani), without pause marks.",
        "stages": STAGES,
    }
    OUT.write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    sounds = {item: "".join(said for _, said in parts) for item, parts in RECORDINGS.items()}
    SOUNDS.write_text(json.dumps(sounds, ensure_ascii=False, indent=0) + "\n", encoding="utf-8")
    total = sum(len(les["items"]) for st in STAGES for les in st["lessons"])
    lessons = sum(len(st["lessons"]) for st in STAGES)
    print(f"wrote {OUT.relative_to(ROOT)}: {len(STAGES)} stages, {lessons} lessons, {total} items", file=sys.stderr)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
