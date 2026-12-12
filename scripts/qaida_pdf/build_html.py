"""Writes the Noorani Qaida recording script as HTML, for print_pdf.mjs to print.

The script is the app's own lessons (frontend/assets/qaida/qaida.json), laid
out for whoever records the Qari audio: how to record, one page per lesson to
record with its file name and items in order, and the lessons whose Qari audio
the app already has, so the whole Qaida is in one place.

Run from the repository root:
    backend/.venv/Scripts/python.exe -I scripts/qaida_pdf/build_html.py
    node scripts/qaida_pdf/print_pdf.mjs
"""
import html
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
CONTENT = ROOT / "frontend" / "assets" / "qaida" / "qaida.json"
SCRIPTS = ROOT / "frontend" / "assets" / "quran" / "quran_scripts.json"
FONTS = ROOT / "frontend" / "assets" / "fonts"
OUT = HERE / "out" / "qaida.html"
NO_BASMALA_PREFIX = {1, 9}
WAQF = re.compile("[ۖ-ۜ]")

# How to read each lesson that needs a recording, said to the reciter.
HOW = {
    "mufradaat": "Say each letter's Arabic name, clearly and in full, as written under it: Alif, Baa, Taa, Thaa …",
    "murakkabaat": "Say the names of the letters in each joined form, one after another, with no pause inside: "
                   "Laam alif · Baa alif · Baa Taa Thaa.",
    "muqattaat": "Recite each as it is recited in the Quran, with the full madd on the letter names: Alif Laaam Miiim.",
    "mashq-1": "Say the two (or three) letter names one after another, with only a short breath between them.",
    "harakaat": "Say the three sounds, short: ba, bi, bu. Read the sound, not the spelling (not “be zabar ba”).",
    "tanween": "Say the three sounds: ban, bin, bun. Read the sound, not the spelling.",
    "khari": "Hold each sound for two counts: baa, bee, boo.",
    "mashq-2": "Read each word in full, with its harakaat.",
    "madda": "Hold each long vowel for two counts: baa, bee, boo.",
    "leen": "Say the soft sound without stretching it: baw, bay.",
    "jazm": "Join the resting letter to the vowel before it: ab, ib, ub.",
    "tashdeed": "Press the doubled letter: abba, ibbi, ubbu. With noon and meem, hold the ghunnah for two counts.",
}


def recited(scripts, surah, ayah):
    words = scripts["surahs"][surah - 1][ayah - 1]["u"].split("|")
    if ayah == 1 and surah not in NO_BASMALA_PREFIX:
        words = words[4:]
    return words


def item_text(item, scripts):
    ref = item.get("quran")
    if not ref:
        return item["text"]
    run = recited(scripts, ref["surah"], ref["ayah"])[ref["word"]:ref["word"] + ref["count"]]
    return WAQF.sub("", " ".join(w for w in run if w))


def standing_marks(item):
    """A drill with a khari zer (U+0656) or an ulta pesh (U+0657).

    The KFGQPC Hafs font reuses both code points for its open tanween, so it
    draws them as two zer and a tanween. Such a drill is set in Amiri Quran,
    which draws the small alef below and the inverted damma. A Quran word keeps
    the Hafs font: its text comes from the Hafs encoding.
    """
    return not item.get("quran") and any(c in item["text"] for c in "\u0656\u0657")


def needs_recording(lesson):
    return any(item.get("audio") != "word" for item in lesson["items"])


def esc(s):
    return html.escape(s, quote=True)


def lesson_name(lesson):
    return f"Lesson {lesson['number']}" if lesson["number"] else "Mashq"


def main():
    content = json.loads(CONTENT.read_text(encoding="utf-8"))
    scripts = json.loads(SCRIPTS.read_text(encoding="utf-8"))
    stages = content["stages"]
    to_record = [(st, les) for st in stages for les in st["lessons"] if needs_recording(les)]
    in_app = [(st, les) for st in stages for les in st["lessons"] if not needs_recording(les)]
    n_items = sum(len(les["items"]) for _, les in to_record)
    # About three seconds an item: the item itself and the pause after it.
    minutes = round(n_items * 3 / 60)

    font_url = lambda name: (FONTS / name).as_uri()
    parts = [f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>MakharijPro · Noorani Qaida · recording script</title>
<style>
@font-face {{ font-family: Quran; src: url('{font_url("UthmanicHafs1Ver18.ttf")}'); }}
@font-face {{ font-family: QaidaStd; src: url('{font_url("AmiriQuran-Regular.ttf")}'); }}
@font-face {{ font-family: Figtree; font-weight: 400; src: url('{font_url("Figtree-Regular.ttf")}'); }}
@font-face {{ font-family: Figtree; font-weight: 600; src: url('{font_url("Figtree-SemiBold.ttf")}'); }}
@font-face {{ font-family: Figtree; font-weight: 700; src: url('{font_url("Figtree-Bold.ttf")}'); }}
@font-face {{ font-family: Amiri; font-weight: 700; src: url('{font_url("Amiri-Bold.ttf")}'); }}
@page {{ size: A4; margin: 16mm 15mm 16mm 15mm; }}
* {{ box-sizing: border-box; }}
body {{ margin: 0; font-family: Figtree; color: #1D211F; font-size: 10.5pt; line-height: 1.45; }}
.page {{ break-after: page; }}
.page:last-child {{ break-after: auto; }}
h1 {{ font-family: Amiri; font-weight: 700; font-size: 30pt; line-height: 1.15; color: #1E4D3B; margin: 0 0 4mm; }}
h2 {{ font-family: Amiri; font-weight: 700; font-size: 20pt; line-height: 1.15; color: #1E4D3B; margin: 0; }}
h3 {{ font-weight: 700; font-size: 11.5pt; margin: 6mm 0 2mm; }}
.muted {{ color: #4F5550; }}
.small {{ font-size: 9pt; }}
.gold {{ color: #7A5A1C; }}
.rule {{ height: 1px; background: #DDD3C0; margin: 4mm 0; }}
.cover {{ display: flex; flex-direction: column; justify-content: center; min-height: 250mm; }}
.cover .ar {{ font-family: Quran; font-size: 54pt; color: #1E4D3B; direction: rtl; margin-bottom: 6mm; }}
.facts {{ display: flex; gap: 6mm; margin-top: 8mm; }}
.fact {{ border: 1px solid #DDD3C0; border-radius: 4mm; padding: 4mm 5mm; flex: 1; }}
.fact b {{ display: block; font-size: 20pt; color: #1E4D3B; }}
ol.steps {{ padding-left: 5mm; margin: 0; }}
ol.steps li {{ margin-bottom: 2.4mm; }}
.box {{ background: #F7F2E8; border: 1px solid #DDD3C0; border-radius: 4mm; padding: 4mm 5mm; margin-top: 4mm; }}
table.ov {{ width: 100%; border-collapse: collapse; margin-top: 3mm; }}
table.ov td, table.ov th {{ text-align: left; padding: 1.05mm 2mm; border-bottom: 1px solid #E6DDCB; font-size: 9pt; line-height: 1.3; vertical-align: top; }}
table.ov th {{ font-weight: 600; color: #4F5550; }}
table.ov tr.stage td {{ font-weight: 700; color: #1E4D3B; padding-top: 2.6mm; }}
.file {{ font-family: Consolas, monospace; font-size: 9.5pt; background: #DFEAE1; color: #1E4D3B; border-radius: 2mm; padding: 0.4mm 1.6mm; }}
.lhead {{ display: flex; justify-content: space-between; align-items: flex-end; }}
.lhead .label {{ font-weight: 600; color: #7A5A1C; font-size: 9.5pt; }}
.meta {{ margin-top: 2mm; display: flex; gap: 4mm; align-items: center; flex-wrap: wrap; }}
.how {{ margin-top: 3mm; background: #F7F2E8; border-left: 1.2mm solid #A9823F; padding: 2.6mm 4mm; border-radius: 1mm; }}
.grid {{ display: grid; grid-template-columns: repeat(4, 1fr); gap: 2.4mm; direction: rtl; margin-top: 4mm; }}
.grid.wide {{ grid-template-columns: repeat(2, 1fr); }}
.cell {{ border: 1px solid #DDD3C0; border-radius: 3mm; padding: 1.6mm 2mm 2mm; text-align: center; break-inside: avoid; position: relative; }}
.cell .n {{ position: absolute; top: 1.4mm; right: 1.8mm; font-size: 8pt; font-weight: 700; color: #7A5A1C; direction: ltr; }}
.cell .a {{ font-family: Quran; font-size: 25pt; line-height: 1.75; direction: rtl; white-space: nowrap; }}
.cell .r {{ font-size: 8.6pt; color: #4F5550; direction: ltr; line-height: 1.25; }}
.grid.wide .cell .a {{ font-size: 22pt; }}
.grid.mid {{ grid-template-columns: repeat(3, 1fr); }}
.grid.mid .cell .a {{ font-size: 20pt; line-height: 1.5; }}
.cell .a.std, .grid.mid .cell .a.std {{ font-family: QaidaStd; font-size: 17pt; line-height: 1.1; padding: 0.6mm 0 4.2mm; }}
.grid.mid .cell {{ padding: 1mm 2mm 1.4mm; }}
.inapp {{ break-inside: avoid; margin-top: 4mm; }}
.inapp .words {{ font-family: Quran; font-size: 16pt; line-height: 1.9; direction: rtl; text-align: right; color: #1D211F; }}
.inapp .words span {{ display: inline-block; margin-left: 5mm; }}
.foot {{ margin-top: 5mm; font-size: 8.5pt; color: #626963; }}
</style></head><body>
"""]

    # ── Cover ────────────────────────────────────────────────────────────────
    parts.append(f"""<section class="page cover">
<div class="ar">ا ب ت</div>
<h1>Noorani Qaida<br>recording script</h1>
<div class="muted" style="font-size:12pt">MakharijPro · the Qari audio for the app's Qaida lessons</div>
<div class="facts">
 <div class="fact"><b>{len(to_record)}</b>lessons to record, one file each</div>
 <div class="fact"><b>{n_items}</b>items, read in order</div>
 <div class="fact"><b>~{minutes} min</b>of reading in all</div>
</div>
<p class="muted" style="margin-top:10mm">The other {len(in_app)} lessons (Tajweed rules and the later Mashq) use words from Al-Fatihah and
the last surahs, whose Qari recordings are already in the app. They are listed at the end so the whole Qaida is here,
but they need no recording.</p>
</section>""")

    # ── How to record ────────────────────────────────────────────────────────
    parts.append("""<section class="page">
<h2>How to record</h2>
<p class="muted">Each learner's voice is compared with your recording, so record each item the way you want a learner to say it.</p>
<h3>For each lesson</h3>
<ol class="steps">
 <li><b>One recording per lesson.</b> Save it under the file name at the top of the lesson's page, for example
  <span class="file">mufradaat.m4a</span>. A phone's voice recorder is fine: .m4a, .mp3 or .wav.</li>
 <li><b>Wait one second</b> after you press record, then begin.</li>
 <li><b>Read the items in order</b>, 1, 2, 3 … from right to left, row by row. Do not say the numbers.</li>
 <li><b>After each item, stop for about two seconds</b> (count “one, two” in your head). Inside an item, such as
  بَ بِ بُ, keep only a short breath between the parts. The long pauses are how the
  recording is cut into items afterwards.</li>
 <li><b>Say each item once.</b> If you make a mistake, stop and record the whole lesson again. A lesson takes one to two minutes.</li>
 <li>Read the line under each lesson's title: it says how that lesson is read.</li>
</ol>
<h3>Read the sound, not the spelling</h3>
<p>For بَ بِ بُ say <b>ba, bi, bu</b>, not “be zabar ba”. The app teaches learners to read,
and compares the sound they make with yours. Only the first lessons (single and joined letters) are read by the letters' names.</p>
<h3>Where and how</h3>
<ul>
 <li>A quiet room with little echo (curtains, carpet, a sofa help). Fan and air conditioner off if you can.</li>
 <li>Phone 20–30 cm from your mouth, at the same distance for the whole lesson.</li>
 <li>Your normal reciting voice, clear and steady. No music, effects or echo added afterwards.</li>
 <li>Record yourself, or a Qari who agrees to the recording being used in the app.</li>
</ul>
<div class="box"><b>When you are done.</b> Put the files in <span class="file">backend/qaida_takes/</span> and run
<span class="file">backend/.venv/Scripts/python.exe -I scripts/split_qaida_takes.py</span>. It cuts each lesson into its
items, checks the count against this script, and saves them where the app finds them. If a count does not match, it says
which lesson to record again.</div>
</section>""")

    # ── Overview ─────────────────────────────────────────────────────────────
    rows = []
    for st in stages:
        rows.append(f'<tr class="stage"><td colspan="4">{esc(st["label"])} · {esc(st["title"])}</td></tr>')
        for les in st["lessons"]:
            rec = needs_recording(les)
            rows.append(
                f"<tr><td>{esc(lesson_name(les))}</td><td>{esc(les['title'])} <span class='muted small'>· {esc(les['subtitle'])}</span></td>"
                f"<td>{len(les['items'])}</td><td>"
                + (f"<span class='file'>{esc(les['id'])}.m4a</span>" if rec else "<span class='muted'>Already in the app</span>")
                + "</td></tr>")
    parts.append(f"""<section class="page">
<h2>The lessons</h2>
<p class="muted">In the order of the book: five stages, a Mashq (practice) lesson after each. A learner passes a lesson at 80% to open the next.</p>
<table class="ov"><tr><th style="width:18%">Lesson</th><th>Title</th><th style="width:9%">Items</th><th style="width:30%">Recording</th></tr>
{''.join(rows)}</table>
</section>""")

    # ── One page per lesson to record ───────────────────────────────────────
    for st, les in to_record:
        n = len(les["items"])
        longest = max(len(item_text(i, scripts)) for i in les["items"])
        layout = " wide" if longest > 20 else " mid" if longest > 6 else ""
        cells = []
        for k, item in enumerate(les["items"], start=1):
            std = " std" if standing_marks(item) else ""
            cells.append(f'<div class="cell"><span class="n">{k}</span><div class="a{std}">{esc(item_text(item, scripts))}</div>'
                         f'<div class="r">{esc(item.get("reading", ""))}</div></div>')
        parts.append(f"""<section class="page">
<div class="lhead"><div><div class="label">{esc(st['label'])} · {esc(st['title'])}</div>
<h2>{esc(lesson_name(les))} · {esc(les['title'])}</h2><div class="muted">{esc(les['subtitle'])}</div></div></div>
<div class="meta"><span>Save as <span class="file">{esc(les['id'])}.m4a</span></span><span class="muted">{n} items · about {max(1, round(n * 3 / 60))} min</span></div>
<div class="how"><b>How to read:</b> {esc(HOW.get(les['id'], les['say']))}</div>
<div class="grid{layout}">{''.join(cells)}</div>
<div class="foot">Read right to left, row by row. About two seconds of silence after each item.</div>
</section>""")

    # ── Lessons whose audio is already in the app ───────────────────────────
    blocks = []
    for st, les in in_app:
        words = "".join(f"<span>{esc(item_text(i, scripts))}</span>" for i in les["items"])
        blocks.append(f"""<div class="inapp"><div class="label gold small">{esc(st['label'])} · {esc(st['title'])}</div>
<h3 style="margin-top:1mm">{esc(lesson_name(les))} · {esc(les['title'])} <span class="muted small" style="font-weight:400">· {esc(les['subtitle'])}</span></h3>
<div class="muted small">{esc(les['intro'])}</div><div class="words">{words}</div></div>""")
    parts.append(f"""<section class="page">
<h2>Already in the app</h2>
<p class="muted">These lessons use words and ayahs from Al-Fatihah and surahs 101–114. The app plays the Qari's own recitation
of each word (Abdur-Rahman As-Sudais), so nothing here needs recording.</p>
{''.join(blocks)}
</section>""")

    parts.append("<script>document.fonts.ready.then(() => { window.__ready = true; });</script></body></html>")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("".join(parts), encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)}: {len(to_record)} lessons to record, {n_items} items, {len(in_app)} in the app")


if __name__ == "__main__":
    main()
