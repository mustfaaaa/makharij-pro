"""Which recording each Noorani Qaida item is heard in, and the sounds it is made of.

The recordings are one Qari's, a clip per box of the book:

    Al Qaida Al Nooraniya, by Qamar Apps (qamarapps.com)
    Recited by Mufti Mohammed Ghiyas Mohiuddin, Madrasa Arabia Hifzul Quraan, India
    Creative Commons Attribution-ShareAlike 4.0 (CC BY-SA 4.0)

A clip's number is its lesson and its place in it: 04003 is the third clip of
lesson 4. In most of them the Qari spells the box out first (hamza zabar a) and
then reads it; import_qaida_recordings.py cuts out the reading.

RECORDINGS: item id -> [(clip, sounds), ...]. An item of three syllables read in
three boxes has three. `sounds` is what is said, in the phonetic script both
recognisers write (backend/app/letter_evidence.py): each letter as it is
pronounced, zabar zer pesh as they are, and the long vowels as ا ۦ ۥ after them.
A doubled letter is written once: how long a sound is held is not in them.
"""
from __future__ import annotations

A, I, U = "َ", "ِ", "ُ"
AA, II, UU = A + "ا", I + "ۦ", U + "ۥ"

# The letters by the ids build_qaida_content.py gives them, and their names as recited.
CHAR = {
    "alif": "ا", "baa": "ب", "taa": "ت", "thaa": "ث", "jeem": "ج", "hhaa": "ح", "khaa": "خ", "daal": "د",
    "dhaal": "ذ", "raa": "ر", "zaay": "ز", "seen": "س", "sheen": "ش", "saad": "ص", "daad": "ض", "ttaa": "ط",
    "zzaa": "ظ", "ain": "ع", "ghain": "غ", "faa": "ف", "qaaf": "ق", "kaaf": "ك", "laam": "ل", "meem": "م",
    "noon": "ن", "waw": "و", "haa": "ه", "hamzah": "ء", "yaa": "ي",
}
NAME = {
    "alif": "ءَلِف", "jeem": "جِۦم", "daal": "دَال", "dhaal": "ذَال", "seen": "سِۦن", "sheen": "شِۦن",
    "saad": "صَاد", "daad": "ضَاد", "ain": "عَين", "ghain": "غَين", "qaaf": "قَاف", "kaaf": "كَاف",
    "laam": "لَام", "meem": "مِۦم", "noon": "نُۥن", "waw": "وَاو", "hamzah": "هَمزَه",
    **{i: CHAR[i] + AA for i in ("baa", "taa", "thaa", "hhaa", "khaa", "raa", "zaay", "ttaa", "zzaa", "faa", "haa", "yaa")},
}


def clip(lesson: int, place: int) -> str:
    return f"{lesson:02d}{place:03d}"


def sound(letter_id: str) -> str:
    """The consonant a letter is said with: alif carries a vowel as a hamzah."""
    return "ء" if letter_id == "alif" else CHAR[letter_id]


RECORDINGS: dict[str, list[tuple[str, str]]] = {}

# ── Lesson 1: the letters. Clip 1 is the Basmala, 2 and 3 the title. ─────────

_LETTERS = ("alif baa taa thaa jeem hhaa khaa daal dhaal raa zaay seen sheen saad daad ttaa zzaa ain ghain faa "
            "qaaf kaaf laam meem noon waw haa hamzah yaa").split()
_NAME_CLIP = {i: clip(1, 4 + n) for n, i in enumerate(_LETTERS)}
for _i in _LETTERS:
    RECORDINGS[f"mufradaat-{_i}"] = [(_NAME_CLIP[_i], NAME[_i])]

# Mashq: letters that sound alike, their names one after the other.
ALIKE = [
    ("seen", "saad"), ("taa", "ttaa"), ("dhaal", "zaay", "zzaa"), ("hhaa", "haa"), ("hamzah", "ain"),
    ("kaaf", "qaaf"), ("daal", "daad"), ("thaa", "seen"), ("khaa", "ghain"), ("jeem", "zaay"),
]
for _group in ALIKE:
    RECORDINGS["mashq1-" + "-".join(_group)] = [(_NAME_CLIP[i], NAME[i]) for i in _group]

# ── Lesson 2: joined letters, read by their names. ───────────────────────────

JOINED = [  # place in lesson 2, the letters
    (4, "laam alif"), (6, "baa alif"), (17, "kaaf alif"), (27, "noon alif"), (28, "taa alif"), (30, "thaa alif"),
    (31, "baa seen"), (36, "thaa jeem"), (37, "taa hhaa"), (38, "noon khaa"), (43, "noon meem"), (46, "baa yaa"),
    (65, "khaa baa"), (66, "jeem taa"), (78, "baa haa alif"), (82, "jeem daal"), (83, "khaa dhaal"),
    (86, "jeem raa"), (87, "khaa zaay"), (94, "seen laam"), (95, "sheen laam"), (100, "saad baa"),
    (101, "ttaa baa"), (102, "daad alif"), (103, "zzaa alif"), (111, "baa ain daal"), (112, "taa ghain dhaal"),
    (119, "qaaf waw"), (120, "faa waw"), (126, "hhaa meem"),
]
for _place, _names in JOINED:
    _ids = _names.split()
    RECORDINGS["murakkabaat-" + "-".join(_ids)] = [(clip(2, _place), "".join(NAME[i] for i in _ids))]

# ── Lesson 3: the Muqatta'aat. ───────────────────────────────────────────────

for _place, _id, _names in [
    (3, "alif-laam-meem", "alif laam meem"), (4, "alif-laam-meem-saad", "alif laam meem saad"),
    (5, "alif-laam-raa", "alif laam raa"), (6, "alif-laam-meem-raa", "alif laam meem raa"),
    (7, "kaaf-haa-yaa-ain-saad", "kaaf haa yaa ain saad"), (8, "taa-haa", "ttaa haa"),
    (9, "taa-seen-meem", "ttaa seen meem"), (10, "taa-seen", "ttaa seen"), (11, "yaa-seen", "yaa seen"),
    (12, "saad", "saad"), (13, "haa-meem", "hhaa meem"), (14, "ain-seen-qaaf", "ain seen qaaf"),
    (15, "qaaf", "qaaf"), (16, "noon", "noon"),
]:
    RECORDINGS[f"muqattaat-{_id}"] = [(clip(3, _place), "".join(NAME[i] for i in _names.split()))]

# ── Lessons 4, 5 and 8: a letter with each vowel. The book orders the letters
#    by where they are made, from the throat to the lips and back. ───────────

_BY_MAKHRAJ = ("alif haa ain hhaa ghain khaa qaaf kaaf jeem sheen yaa daad laam noon raa ttaa daal taa saad seen "
               "zaay zzaa dhaal thaa faa waw baa meem").split()
for _n, _i in enumerate(_BY_MAKHRAJ):                       # one clip reads all three
    RECORDINGS[f"harakaat-{_i}"] = [(clip(4, 3 + _n), "".join(sound(_i) + v for v in (A, I, U)))]

_TANWEEN = ("meem baa waw faa thaa dhaal zzaa zaay seen saad taa daal ttaa raa noon laam daad yaa sheen jeem kaaf "
            "qaaf khaa ghain hhaa ain haa alif").split()
for _n, _i in enumerate(_TANWEEN):
    RECORDINGS[f"tanween-{_i}"] = [(clip(5, 3 + 3 * _n + k), sound(_i) + v + "ن") for k, v in enumerate((A, I, U))]

# The book writes the lengthened letter as alif, waw, yaa; the app as alif, yaa, waw.
_MADD = ("baa taa thaa hhaa khaa raa zaay ttaa zzaa faa haa yaa alif jeem daal dhaal seen sheen saad daad ain ghain "
         "qaaf kaaf laam meem noon waw").split()
for _n, _i in enumerate(_MADD):
    _long = [(clip(8, 4 + 3 * _n + k), sound(_i) + v) for k, v in ((0, AA), (2, II), (1, UU))]
    RECORDINGS[f"madda-{_i}"] = _long
    RECORDINGS[f"khari-{_i}"] = _long     # بٰ and بَا are one sound: two counts either way

_LEEN = ("taa thaa daal dhaal raa zaay seen sheen saad daad ttaa zzaa laam noon alif baa jeem hhaa khaa ain ghain "
         "faa qaaf kaaf meem waw haa yaa").split()
for _n, _i in enumerate(_LEEN):
    RECORDINGS[f"leen-{_i}"] = [(clip(8, 89 + 2 * _n + k), sound(_i) + A + g) for k, g in enumerate("وي")]

# ── Lesson 10: jazm on sixteen letters, and lesson 12: tashdeed on four. ─────

_JAZM = "baa taa thaa jeem hhaa khaa daal dhaal raa zaay seen sheen saad daad ttaa zzaa".split()
for _n, _i in enumerate(_JAZM):
    RECORDINGS[f"jazm-{_i}"] = [(clip(10, 3 + 3 * _n + k), "ء" + v + CHAR[_i]) for k, v in enumerate((A, I, U))]
for _first, _i in ((3, "baa"), (21, "taa"), (39, "thaa"), (57, "jeem")):
    RECORDINGS[f"tashdeed-{_i}"] = [(clip(12, _first + 4 * k), "ء" + v + CHAR[_i] + v) for k, v in enumerate((A, I, U))]

# ── Words and phrases: lessons 6, 9, 11 and 13 to 17. ────────────────────────

WORDS = {
    # Mashq 2: zabar, zer, pesh and tanween
    "mashq2-khalaqa": ("06016", "خَلَقَ"), "mashq2-jaala": ("06011", "جَعَلَ"), "mashq2-ahadun": ("06004", "ءَحَدُن"),
    "mashq2-kutubun": ("06041", "كُتُبُن"),
    "mashq2-akhadha": ("06005", "ءَخَذَ"), "mashq2-dhakara": ("06018", "ذَكَرَ"), "mashq2-rafaa": ("06019", "رَفَعَ"),
    "mashq2-hasada": ("06013", "حَسَدَ"), "mashq2-bakhila": ("06009", "بَخِلَ"), "mashq2-qutila": ("06036", "قُتِلَ"),
    "mashq2-kasaba": ("06042", "كَسَبَ"), "mashq2-wahaba": ("06054", "وَهَبَ"),
    # Mashq 3: madd and leen
    "mashq3-maliki": ("09018", "مَالِكِ"), "mashq3-quraysh": ("09098", "قُرَيشِن"), "mashq3-khawf": ("09012", "خَوفِن"),
    "mashq3-qaala": ("09027", "قَالَ"), "mashq3-naeem": ("09094", "نَعِۦمِن"), "mashq3-rasul": ("09079", "رَسُۥلِن"),
    "mashq3-kayfa": ("09031", "كَيفَ"),
    # Jazm: the letters lesson 10 leaves out, each at rest in a word
    "jazm-word-ain": ("11005", "بَعدُ"), "jazm-word-ghain": ("11032", "لَغوَن"), "jazm-word-faa": ("11036", "نَفسِن"),
    "jazm-word-qaaf": ("11037", "نَقعَن"), "jazm-word-kaaf": ("11093", "يَكسِبُۥنَ"), "jazm-word-laam": ("11015", "خَلقَن"),
    "jazm-word-meem": ("11010", "ءَمرِن"), "jazm-word-noon": ("11097", "ءَنعَمتَ"), "jazm-word-waw": ("09038", "يَومِن"),
    "jazm-word-haa": ("11047", "يَهدِۦ"), "jazm-word-yaa": ("09013", "خَيرُن"),
    # Tashdeed: the letters lesson 12 leaves out. No word of the book doubles ح, ظ or غ.
    "tashdeed-word-khaa": ("16012", "جَاءَتِصَاخَهُ"), "tashdeed-word-daal": ("13006", "عَدَدَ"),
    "tashdeed-word-dhaal": ("13008", "كَذَبَ"), "tashdeed-word-raa": ("13013", "ذَرَتِن"),
    "tashdeed-word-zaay": ("15005", "ءَلمُزَمِلُ"), "tashdeed-word-seen": ("13027", "نُيَسِرُ"),
    "tashdeed-word-sheen": ("14012", "وَشَمسِ"), "tashdeed-word-saad": ("13004", "حُصِلَ"),
    "tashdeed-word-daad": ("13011", "يَحُضُ"), "tashdeed-word-ttaa": ("13023", "عُطِلَت"),
    "tashdeed-word-ain": ("13016", "سُعِرَت"), "tashdeed-word-faa": ("14007", "خَفَت"),
    "tashdeed-word-qaaf": ("14006", "حُقَت"), "tashdeed-word-kaaf": ("13037", "تَزَكَا"),
    "tashdeed-word-laam": ("13035", "تَجَلَا"), "tashdeed-word-meem": ("17037", "مِمَ"),
    "tashdeed-word-noon": ("13012", "جَنَتِن"), "tashdeed-word-waw": ("13014", "قُوَتِن"),
    "tashdeed-word-haa": ("13044", "وَهَاجَن"), "tashdeed-word-yaa": ("13022", "سُيِرَت"),
    # Tashdeed with sukoon
    "tashsuk-tabbat": ("14008", "تَبَت"), "tashsuk-qaddamtu": ("14010", "قَدَمتُ"), "tashsuk-wassubh": ("14011", "وَصُبحِ"),
    "tashsuk-bissabr": ("14014", "بِصَبرِ"), "tashsuk-wassayf": ("14015", "وَصَيفِ"),
    # Mashq 4: words with jazm and tashdeed
    "mashq4-alhamdu": ("11131", "ءَلحَمدُ"), "mashq4-walfajr": ("11132", "وَلفَجرِ"), "mashq4-wal-asr": ("11134", "وَلعَصرِ"),
    "mashq4-malqariah": ("11137", "مَلقَارِعَتُ"), "mashq4-laylatul-qadr": ("11142", "لَيلَتُلقَدرِ"),
    "mashq4-wattin": ("14017", "وَتِۦنِوَزَيتُۥنِ"), "mashq4-hubbil-khayr": ("14022", "لِحُبِلخَيرِ"),
    "mashq4-iyyaka": ("13033", "ءِيَاكَ"),
    # Izhar
    "izhar-anamta": ("11097", "ءَنعَمتَ"), "izhar-min-ahl": ("11144", "مِنءَهلِلكِتَابِ"),
    "izhar-wanhar": ("11054", "وَنحَر"), "izhar-ghuthaan-ahwa": ("17021", "غُثَاءَنءَحوَا"),
    # Ikhfa
    "ikhfa-anta": ("11003", "ءَنتَ"), "ikhfa-kuntu": ("11008", "كُنتُ"), "ikhfa-manfush": ("11141", "كَلعِهنِلمَنفُۥشِ"),
    "ikhfa-yanzurun": ("11095", "يَنظُرُۥنَ"), "ikhfa-inda-dhil-arsh": ("11145", "عِندَذِلعَرشِ"),
    # Idgham
    "idgham-man-yamal": ("17010", "فَمَيَعمَل"), "idgham-sirajan-wahhaja": ("17017", "سِرَاجَوَهَاجَا"),
    "idgham-suhufan-mutahharah": ("17014", "صُحُفَمُطَهَرَه"), "idgham-min-rabbika": ("17012", "مِرَبِكَ"),
    # Iqlab
    "iqlab-layunbadhanna": ("17025", "لَيُمبَذَنَ"), "iqlab-min-badi": ("17026", "مِمبَعدِ"),
    "iqlab-lanasfaan": ("17028", "لَنَسفَعَمبِنَاصِيَه"), "iqlab-min-bayni": ("17027", "مِمبَينِصُلبِ"),
    # Meem sakin
    "meem-tarmihim-bihijarah": ("17035", "تَرمِۦهِمبِحِجَارَه"), "meem-lahum-ma": ("17036", "لَهُمَايَشَاءُۥنَ"),
    "meem-lakum-dinukum": ("17033", "لَكُمدِۦنُكُموَلِيَدِۦنِ"),
    # Qalqalah
    "qalqalah-iqra": ("11051", "ءِقرَء"), "qalqalah-nutfah": ("11103", "نُطفَتِن"), "qalqalah-subhan": ("11019", "صُبحَن"),
    "qalqalah-tajri": ("11046", "تَجرِۦ"), "qalqalah-qadhan": ("11028", "قَدحَن"),
    # Ghunnah
    "ghunnah-inna-alladhina": ("15008", "ءِنَلَذِۦنَ"), "ghunnah-fainna-aljannah": ("14021", "فَءِنَلجَنَتَ"),
    "ghunnah-jannah": ("13012", "جَنَتِن"), "ghunnah-mimma": ("17037", "مِمَ"), "ghunnah-allahumma": ("17038", "ءَلَاهُمَ"),
    # Madd
    "madd-maliki": ("09018", "مَالِكِ"), "madd-jaa": ("09009", "جَاءَ"), "madd-dallin": ("16008", "وَلَضَالِۦنَ"),
    "madd-innaa-atayna": ("17005", "ءِنَاءَعطَينَاكَ"),
    # Mashq 5: longer readings
    "mashq5-ihdina": ("13058", "ءِهدِنَصِرَاطَلمُستَقِۦمَ"), "mashq5-ghafur": ("11147", "وَهُوَلغَفُۥرُلوَدُۥدُ"),
    "mashq5-dhul-arsh": ("11148", "ذُلعَرشِلمَجِۦدُ"), "mashq5-ahsani-taqwim": ("11149", "لَقَدخَلَقنَلءِنسَانَفِۦءَحسَنِتَقوِۦمِن"),
    "mashq5-inna-rabbahum": ("17034", "ءِنَرَبَهُمبِهِم"), "mashq5-tammah": ("16013", "فَءِذَاجَاءَتِطَامَتُلكُبرَا"),
    "mashq5-waswas": ("14025", "مِنشَرِلوَسوَاسِلخَنَاسِ"),
}
RECORDINGS.update({_id: [_said] for _id, _said in WORDS.items()})
