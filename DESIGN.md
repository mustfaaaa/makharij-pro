# MakharijPro AI · Design contract

This file is the standing design contract for the Flutter app in `frontend/`. New UI work extends it;
changing a decision means updating this file in the same change. It supersedes the Poppins/gold-fill
theme and refines the "Paper, Ink & Illumination" blueprint (19 Sep 2026) toward the owner's direction.

## Read

A Quran reading and recitation tutor for learners of every level, Android first (web and Windows for
development). Expressive register on Home, Reader, Results, Rattil and onboarding; utility register on
Settings, Progress detail and forms. Dials: variance 5 · motion 4 · density 3 (reading) / 4 (progress).
The #1 action is **recite this passage**.

**Feel:** Mushaf elegance + modern mobile UX + subtle Islamic visual identity + an AI tutor that is
patient and honest. Never a template, a dashboard or a chatbot skin.

## Identity: "Illuminated Parchment"

- **Parchment and ivory** are the ground. **Charcoal** is the ink. **Deep green** is the brand and the
  primary action. **Bronze gold** is illumination only: ayah markers, the surah cartouche, the
  recording ring, hasanah, milestones. Gold never fills a button.
- **Colour inside the Quran text is always information** (a Tajweed rule), never decoration.
- **Imagery** is real photography (see `frontend/assets/images/photos/CREDITS.md`), one photo per
  surface, always contained: an atmospheric header or a banner that fades into the page. Never behind
  Quran text, never tiled, never the same photo on two screens.
- **Pattern**: an 8-point star lattice (`GeometricPattern`) at low opacity in headers, cartouches and
  empty states. It is drawn, so it is sharp at every size and costs no assets.
- **Reciters** appear by a small round portrait where a photograph may be used (`AppPhotos.reciters`), and
  otherwise by the first letter of their name in Arabic. Never a drawn or generated likeness, and never a
  synthetic voice: what is heard is always their own recording.

## Colour tokens (`lib/theme/app_colors.dart`)

| Token | Light | Dark | Role |
|---|---|---|---|
| background | `#F7F2E8` | `#0F1311` | parchment / night |
| surface | `#FFFCF5` | `#151A17` | sheets, raised blocks |
| surfaceAlt | `#EFE8DA` | `#0B0E0C` | sunken: inputs, grouped rows |
| container | `#E6DDCB` | `#1F2622` | selected, tonal buttons |
| raised | `#FFFCF5` | `#242C28` | dock, mini-player (dark: lighter, no shadow) |
| border | `#DDD3C0` | `#2F3833` | hairlines |
| borderStrong | `#857D6E` | `#6C766F` | control outlines (≥3:1) |
| textPrimary | `#1D211F` | `#ECE7DC` | charcoal / ivory ink |
| textSecondary | `#4F5550` | `#B8B4A8` | |
| textMuted | `#626963` | `#959488` | never on container/surfaceAlt |
| primary | `#1E4D3B` | `#8CC4A6` | deep green fill, links, selection |
| textOnPrimary | `#FFFCF5` | `#0D241A` | |
| primarySurface | `#DFEAE1` | `#1E3A2E` | muted emerald wash |
| emerald | `#3F7A61` | `#6FAF8F` | progress fills, non-text accents |
| gold | `#A9823F` | `#CDAA66` | ornament strokes only |
| goldInk | `#7A5A1C` | `#D9BA7C` | bronze text |
| goldWash | `#F2E7CE` | `#2A2517` | marker fill |
| ruleMadd | `#A84E14` | `#E68A4F` | dashed underline |
| ruleGhunnah | `#0F6B63` | `#4FC3B5` | wavy underline (jade, never brand green) |
| ruleShaddah | `#A3284A` | `#EE7F9C` | double underline |
| ruleMakhraj | `#2A5C9E` | `#86B4F0` | dotted underline |
| ruleSkipped | `#626963` | `#959488` | struck through |

All text tokens ≥ 4.5:1 on background and surface in both themes (asserted by
`test/theme_contrast_test.dart`). Dark mode is its own palette: green-black ground, ivory ink,
lighter surfaces for elevation, no shadows.

## Type (bundled in `assets/fonts`)

- **Figtree** 400/500/600/700 (OFL): interface text. Tabular figures for timers and counts.
- **Amiri** 400/700 (OFL): display in both scripts (screen titles, surah names, headlines).
- **The Quran** is written in the King Fahd Complex's own faces, each with the text encoded for it
  (`assets/quran/quran_scripts.json`), never a font on another text. The reader offers two scripts
  under "Aa": **Uthmani**, KFGQPC HAFS Uthmanic Script (Madinah mushaf), and **IndoPak**, KFGQPC
  Nastaleeq (the mushaf of Pakistan and India). Quran text elsewhere is Uthmani. Licence:
  `assets/fonts/LICENSE-KFGQPC.txt` (free to distribute unmodified, not for sale). Amiri Quran stays
  only as a glyph fallback. Default 28 (IndoPak ×1.08 to read the same size), justified RTL. Four sizes.
- The reader writes the Quran **continuously**, a paragraph per ruku, each ayah closed by its own
  numbered circle in gold. Waqf, sajda and (IndoPak) ruku signs are the script's own; the Uthmani
  text adds a small gold ع where a ruku ends. With translation "Always" or transliteration on, it
  reads ayah by ayah instead, each followed by its line of English.
- No letter-spaced all-caps eyebrows. Hierarchy comes from size and weight. Headings ≥ 1.1 line-height.

## Shape, space, depth, motion

- Spacing 4 · 8 · 12 · 16 · 20 (gutter) · 24 · 32 · 48. Radius: controls 14, containers 20, sheets 28, pills.
- Flat by default, separated by hairlines and space. One soft shadow for floating chrome (light only).
- Motion: press 120ms, state 180–260ms, sheets 300ms; decelerate in, accelerate out; nothing elastic.
  Everything honours `MediaQuery.disableAnimationsOf`. Platform page transitions (swipe-back works); on
  Android a card may grow into the page it opens (420ms, back 320ms). Told once, not on a loop: verdicts
  arriving, a lesson passed. The page the Quran is read on does not animate.

## Honesty rules (non-negotiable)

- Every number, streak, name and milestone on screen comes from the backend, Firestore or the
  bundled Quran text. No placeholder statistics, praise text or level badges.
- The live cursor never marks a mistake; unreached words are never scored; results are a count
  ("26 of 29 words matched"), not a grade.
- Waveforms show real microphone level or real playback position, or nothing.
- The backend's word `confidence` is a phoneme-match ratio, not model confidence: never label it so.

## Screen composition (what the eye meets first)

| Screen | Focal point | Then |
|---|---|---|
| Home | photo header with greeting and Hijri date | continue-recitation block → practise → learn to read (Qaida) → read / listen → progress glance → ayah to reflect on |
| Quran | continue banner | Surah · Juz switch → search → surah list, or the thirty juz |
| Reader | the Quran text on a page | ayah selector → cartouche → start marker → dock (passage · recite · listen) |
| Recording | the recited words inking in | live level ring + timer in the dock |
| Results | "N of M words matched" | rules to review → marked passage → review list → Try again; a passage of up to 40 words comes first |
| Rattil | three cards: Qari (the reciters), Ustad, Mumtahin | prompts → composer |
| Ustad | the word, large | why this word → Qari, his voice as a wave → where the letter is made → Say it |
| Mumtahin | the ayah, its second half covered | Qari → Go on from here → the words left out |
| Recite after the Qari | the ayah's words, taking ink as he says them | whose turn it is → his voice as a wave → wait for me, or only listen → play |
| Two letters | two drawings side by side | pair → what differs → Say it |
| Progress | streak and Quran map | trend → rules → milestones → history |
| Qaida | the lesson list, in the order of the book | stage headings → the lesson to continue → locked lessons |
| Qaida lesson | the letter or word, large, in the Quran font; or, on Full page, the whole lesson as a page of the book | One by one · Full page → lesson accuracy against the 80% mark → (one by one) Qari · Visual · Say it, or (full page) tap to hear, hold to see where it is made → next lesson |

## Decisions log

- 2026-09-19 Blueprint "Paper, Ink & Illumination" published.
- 2026-09-19 Owner direction: deep green brand, real photography, stronger identity. Palette moved to
  "Illuminated Parchment"; ghunnah moved to jade to stay distinct from brand green.
- 2026-09-19 Navigation kept as the app has it (Home · Quran · Rattil · Progress · Profile + drawer),
  restyled only. The raised gold disc is replaced by a standard destination.
- 2026-09-19 Playback speeds shown as Slow 0.75× · Normal 1× · Fast 1.25× (Fast is new, UI-only).
- 2026-09-19 Reciters appear as their names in Arabic calligraphy, never photographs (no licensed
  portraits; a likeness of a living person needs consent). With three reciters, all share the width.
  Changed 2026-12-23 at the owner's wish: a small portrait on Rattil's pages where a photograph has an open
  licence. All three have one; Alafasy's is for non-commercial use only (see `CREDITS.md`).
- 2026-09-20 A standalone Quran word marks its rule with a drawn shape beneath it (`MarkedWord`), not
  a text underline: Amiri Quran's deep descent puts the underline through whatever follows.
- 2026-09-20 Contact shows the support address with Copy; the old form faked a send and was removed.
  Help answers were rewritten to match the backend (all 6236 ayat; score = unflagged / recited).
- 2026-09-20 "Achievements" is titled "Milestones" and "Bookmarks" is "Saved", to match the entry
  points that lead to them. Route paths are unchanged.
- 2026-09-20 Rattil screen rebuilt around one question. The three reciter plates
  left the page: the reciter is named on a 52dp row above the composer and chosen
  in a sheet. The header photo (Mushaf on green cloth) sits at 30% inside a deep
  green wash, so it reads as material rather than as a picture, and folds to 62dp
  while the conversation is scrolled. Gold bars beside the wordmark and the line
  under it only appear while a Qari is actually sounding.
- 2026-09-22 Launcher icon: the Mushaf's eight-point star in ivory with a gold edge,
  a voice of five bars inside it, on brand green; with an Android 13 monochrome layer.
  Source art in frontend/assets/icons, regenerated by `dart run flutter_launcher_icons`.
- 2026-09-22 Launch: the native splash is the star alone on #0E271F (no icon plate).
  Flutter continues from that exact frame into the makharij sequence: a head in profile
  draws, a point of sound travels from the throat to the lips lighting each makhraj
  with its letters, leaves as rings and becomes the star. Full (~2.6s) once a day,
  short (~0.8s) otherwise, tap to skip, static when animations are off.
- 2026-09-22 Onboarding rebuilt as three cinematic screens sharing one mood
  (shared/ui/cinematic.dart): a licensed photograph laid into deep green, a slow camera
  drift, light beams and dust on one ambient ticker. 1 · Al-Muzzammil 73:4, the ayah
  Rattil is named after; 2 · the Basmala igniting word by word over a wave of light;
  3 · a frosted verdict card flagged, tried and cleared. Quran text comes from the bundled
  asset; the two demonstrations are labelled "An example". Static when animations are off.
- 2026-09-24 The live highlight now keeps up with the voice. The check that
  looks for mistakes in the words just behind the cursor used to be waited for
  before any more audio was read, so on Al-Mulk 1-6 streamed at real-time pace
  the highlight fell a measured 15 words behind and 15 of 72 words never lit at
  all. It runs beside the cursor now (one at a time, at most every 2s of audio),
  and the cursor stays with the voice while flags arrive a median 3.1s after the
  word instead of 7.4s. The opening no longer waits 5s for a Basmala the reciter
  may not say: with nothing tracked yet the cursor starts wherever they began.
- 2026-09-25 Quran scripts: Uthmani and IndoPak, chosen under "Aa" beside a Basmala written in
  each. The owner did not like Amiri Quran. Each script is the King Fahd Complex font with the text
  encoded for it (quran.com API), lined up word for word with quran_full.json so live highlighting
  and verdicts keep their indices; quran_full.json itself is unchanged because the analysis indexes
  it. Built and checked by ml/tools/build_quran_scripts.py (every word of all 6,236 ayat, 558 rukus,
  14 sajdas). A first IndoPak font (QuranWBW) was dropped: its licence forbids redistribution.
- 2026-09-25 The reader writes ayahs continuously, one paragraph per ruku, as a mushaf does. A tap on
  an ayah opens its translation in a sheet (the ayah tinted meanwhile), since continuous text has no
  room beside the ayah; "Always" and transliteration switch to ayah by ayah. The Basmala line never
  takes ayah 1's tint: it opens the surah, and the Qari's ayah-1 recording does not say it.
- 2026-09-26 A recitation is a place to begin and a direction, not a box around one ayah. The Quran
  tab has a Surah · Juz switch (a SegmentedButton, the app's one control for a choice; there are no
  tabs anywhere else). A juz opens the reader at its first ayah with recitation beginning there; the
  boundaries are the Madinah mushaf's, read from the juz number the scripts asset carries, behind a
  JuzDivision interface so a verified IndoPak division can be added later. The reader always shows
  the whole surah: an "Ayah N" selector under the title goes to an ayah and begins recitation there,
  and a gold hairline with a rosette marks where recitation begins (and where a juz does) between
  paragraphs, rather than hiding what comes before. Ayahs outside the recitation keep full ink and
  step back to 45% while practising; they are never marked. Results offer "Continue from ayah N".
- 2026-09-26 Checking a recitation shows real progress when there is one: the live socket judges the
  recording it already decoded and reports how far it has got, so the processing screen fills its bar
  and says "Checked 2:10 of 6:20". Without that measure (the recording is being uploaded) the bar stays
  indeterminate and only the elapsed time is shown. Results offer "Continue from ayah N" on their own
  full-width row above Try again and Done.
- 2026-09-26 The reader runs on past the end of a surah: reaching the end loads the next one under its own
  cartouche, and a recitation left open is followed into it, the page staying ahead of the reciter. The title
  names the surah at the top of the page; the bookmark shows only while that is the surah opened. Results
  list every surah the recitation covered, each after the first under its name in gold, and name the surah
  wherever it is not the one begun in ("Aal-E-Imran 2 · word 3", "Continue from Aal-E-Imran 4").
- 2026-12-05 Noorani Qaida, from single letters to Tajweed: five stages of lessons with a mashq after
  each, bundled as assets/qaida/qaida.json (built by scripts/build_qaida_content.py). Each item has
  three panes under one SegmentedButton: Qari (the recording), Visual (where it is made) and Say it
  (record, then compared with the Qari). The comparison is DTW over MFCCs against the Qari's recording
  and is labelled "N% similar, compared with the Qari's recording", never accuracy or a verdict on
  pronunciation; the result shows both recordings' real loudness envelopes from the server.
- 2026-12-05 Qaida lessons open in order: the next opens when 80% of a lesson's scored items match the
  Qari (shown as "23 of 29 matched · 79%" against a gold 80% mark). An item is scored only when its
  recording exists: the letter lessons use the owner's own recordings (one take per lesson, cut by
  scripts/split_qaida_takes.py; the reading script is docs/Noorani-Qaida-recording-script.pdf), and until
  one is added the item says so and the lesson does not hold the next back. The Tajweed lessons use
  words cut from Sudais's recitation of surahs 1 and 101–114, which the backend already holds. Best
  similarity per item is kept on the device and in the user's own document (users/{uid}.qaidaProgress).
- 2026-12-05 Home gains a "Learn to read" card between practise and read: the "ا ب ت" tile, and
  "Start lesson 1" until the learner begins, then "Continue lesson N". The drawer has a Noorani Qaida entry.
- 2026-12-05 The makhraj diagram (shared/widgets/makhraj) is a side view of the head drawn on the
  launch-screen geometry, in five legend colours: jawf orange, halq rose (three bands), lisaan blue,
  shafatain red, khayshum teal. These are diagram colours, not tokens, and appear nowhere else. A letter
  is shown as a pulse on its point, in a rounded close-up of the mouth except for throat and jawf letters,
  which need the whole head. The same widget animates the rule screens (qalqalah, madd, ghunnah, ikhfa;
  the areas for Makharij) and each Tajweed item's Visual pane; madd and ghunnah fill one bar per count.
  With animations turned off it shows a still frame.
- 2026-12-07 A Qaida lesson can be seen whole, as a page of the book: "One by one · Full page" at the
  top, remembered for every lesson. The page runs right to left in rows (five across for single letters,
  fewer as items grow); a tap plays the Qari's recording, or says it has not been added yet; a long press
  opens the item's Visual in a sheet, with "Practise this one" to take it one by one. One by one stays
  where items are recorded and compared.
- 2026-12-07 The makhraj diagram draws what each letter touches: the upper and lower front teeth, the
  gums behind them, the hard and soft palate with the uvula, the upper back teeth (faint, being at the
  side), the epiglottis and the voice box, and lips in section. The tongue takes its own shape for each
  makhraj of the tongue -- its tip on the roots of the upper front teeth for ت د ط, on their tips for
  ث ذ ظ, by the lower teeth for ص ز س, on the gums for ل ن ر; its middle on the hard palate for ج ش ي;
  its back on the soft palate for ق and a little forward for ك; its side on the back teeth for ض -- and
  for ف the lower lip rises under the upper teeth. What it touches lights in the area's colour, and is
  named over it with a line down to the point. Letters of the tongue's tip and the lips get a closer
  view than the mouth's, since they differ by a tooth's width.
- 2026-12-09 A word is shown being said, not only where its letters are made. "How it is said" is the
  first view of a Qaida item's Visual pane (beside "Where it is made", or "The rule" for a Tajweed item),
  and a section of the word sheet for any word of the mushaf. shared/widgets/makhraj/spoken_word.dart
  reads the written word into the sounds it is said with -- letters without marks by their names (ا is
  a-li-f), harakaat, madd counts, shaddah, the silent lam and hamzat al-wasl, the noon and meem rules,
  qalqalah, and stopping on the last letter when the item's reading stops -- and the head acts them out
  in turn: the jaw drops for a zabar, half for a zer, the lips round for a pesh; the tongue or lips go to
  each letter's makhraj and light there; the nose lights for ghunnah and ikhfa; a qalqalah letter
  bounces. Under the drawing a row of the word's sounds (right to left, the Arabic over its reading)
  follows along; tapping one stops on it, and the slower button plays at about half speed. It is a teaching drawing
  of the word itself, the same for every reciter, and the word sheet says that it does not show how the
  learner said it.
- 2026-12-22 The Qaida has one voice: all 347 items are read by Mufti Mohammed Ghiyas Mohiuddin (Al Qaida
  Al Nooraniya, Qamar Apps, CC BY-SA 4.0). This replaces the owner's own takes and the words cut from
  Sudais, and the lessons' content follows his recordings. The Qari pane names him and About credits him.
- 2026-12-22 A Qaida take is checked by its letters and vowels, no longer by how alike it sounds. The
  result says "Said right", or names the mistake in one line ("ص was heard as س."), with "Heard 5 of 6
  sounds" under it and no percentage. A sound that cannot be told is not scored: "Not sure about ص. Say
  it once more, clearly." The percentage stays only when the server has no letter check. Length, shaddah
  and qalqalah are not judged, and the screen does not claim they are.
- 2026-12-23 The makhraj diagram is drawn as an anatomical plate, replacing the flat outline of 2026-12-05
  and 2026-12-07: skin and lips in section, teeth with their roots in the bone, gums, the hard palate, the
  soft palate and uvula, the nose with its shelves, the tongue as muscle, the epiglottis, the voice box with
  its folds, and the spine. It is our own drawing in code (head_anatomy.dart), no picture taken from
  anywhere. The tissues keep their natural colours; the five legend colours are now light on them, strongest
  at the spot where a letter is made, so the spot is never hidden under its own colour. More of the head
  moves: the soft palate drops for ن م and ghunnah and shuts the nose for the rest; the vocal folds close
  for ء, meet for voiced letters and part for the whispered ones; the epiglottis goes back for ع ح; the back
  of the tongue rises for ص ض ط ظ; the jaw and both lips take part. The tongue is a slim band from its
  root to its tip, with the row of lower teeth in view beneath it: cut through the middle, a real one is
  as deep as the jaw, but that hid the teeth and did not read as a tongue to the people learning from it.
  All eight teeth of a side are drawn, above and below: two cutting teeth, the eye tooth, and five behind.
- 2026-12-23 A round close-up under the chin shows the spot itself, joined to its place by a cone and named
  below it. It has three views: "Close-up" enlarges the cut; "From below" shows the roof of the mouth and
  the teeth with the patch the tongue touches, first for ض and ل, whose sides of the tongue a cut cannot
  show; "From the front" shows the lips, for ب م و and for every vowel. In a word it follows the sounds.
  This replaces the closer crops of the mouth, so every letter is seen in the same head. The drawing is up
  to 360 wide wherever it is used.
- 2026-12-23 No part of the drawing is painted twice. Painted afresh every frame it ran at 7 frames a second
  on a vivo Y85A, nearly all of it spent on paths. Now what never moves is one image and each shape of the
  mouth another; a frame lays them down and draws only the point, the rings and the
  streaks of air. The mouth moves in steps so that each round of a scene meets the same shapes,
  and a shape only passed through is painted smaller. So the light on an area is steady: what
  beats is the point and its rings. Anything new that changes the head must also go into its name
  (_shapeOf), or an old image is shown for it.
- 2026-12-23 Rattil opens on three companions instead of one question. "Qari" recites, and the chat below is
  his; "Ustad" takes the learner's own flagged words one at a time, plays them, shows how they are said and
  listens until they are right; "Mumtahin" has the Qari begin an ayah and the learner go on from memory. The
  last two are judged by our own models and work without Gemini. Owner's decision: the reciters may be shown
  by their own photograph, small, where its licence allows (this replaces the rule of 2026-09-19). No lines are
  put in their mouths: what the Ustad explains is said as the app, not as a reciter.
- 2026-12-23 What a coach says of a take is green only for right. Gold with an arrow means "again", and a take
  that could not be judged is answered in plain ink. The word "wrong" is not used. Among recalled words red
  is only for one that was not heard.
- 2026-12-23 The makhraj drawing follows a recording only for the Qaida: beside each letter of a pair and in a
  letter's steps, tongue, lips and throat are at the letter's place when it is heard. It is a teaching model
  that keeps the reciter's time.
- 2026-12-23 Owner's decision: no drawing beside the Quran while it is recited. A page that moved it through a
  whole ayah was tried on the phone and taken out: the letters go by too fast to follow, and it hid what had
  been recited. In its place "Recite after the Qari": the words take ink as he says them, his voice runs as a
  wave of its real loudness, and then he waits, gold for the learner's turn. Nothing is recorded there. The
  Ustad's words of the Quran have the same wave instead of the drawing.
- 2026-12-23 Two letters are compared as they are read, the first on the right, with one row for each thing in
  which they differ; what they share is said once. Below 200 wide the drawing drops its place label, which would
  cover the close-up; the row "Where" says it.
- 2026-12-23 Owner's decision: six places move, and the page the Quran is read on is not one of them.
  (1) Results: the words take ink in the order they were said, then each mistake its mark, once, when the
  passage is on screen; marks in the review list are drawn from the right (`VerdictsReveal`, `MarkedWord`).
  (2) The makhraj drawing blends each painted step into the next, so the tongue glides between its 15 steps a
  second; held on a sound it is one sharp image. (3) A lesson passed: gold fills the next lesson's star from
  the middle and its lock opens (`LessonStar`), only when it happens on the page. (4) The Continue cards, the
  Tajweed card and the Qaida card grow into their pages (`GrowingCard`, `openFromCard`). (5) Rows laid out
  with their list arrive 35ms apart, at most ten of them; rows come to by scrolling are there at once
  (`ArrivingList`). (6) The coach's pages, a word's sheet and the Qaida show their shape while they load, not
  a spinner.
- 2026-12-23 The makhraj drawing on a weak phone. A long word (المستقيم) ran at 3 to 20 frames a second on a
  vivo Y85A: a shape of the mouth takes it about a tenth of a second to paint, and a word needed more shapes
  than were kept. Now 15 steps a second (20 when slow), 88 MB of shapes, and a passing shape at half the size,
  whose close-up is enlarged from the main image. Shapes are painted ahead while the mouth rests, the rests
  before the shapes between them. A movement never waits: until its shapes are there, the last one ready turns
  into the next one ready. Measured there: the middle movement frame at 60 a second from the first round on,
  about 15 while the mouth rests in that round, and 55 to 60 throughout once a round is painted.
- 2026-12-23 The first drawing opened held the same phone up for 2.1 seconds, and every one after it for 1.1:
  each painted the head's fixed parts anew. Those images are shared by all drawings now (36 MB at most) and kept
  when one closes, and the Qaida's list and lesson paint them beforehand, a layer at a time, while nothing on the
  page moves (`MakhrajHead.prepare`). Longest halt while the sheet comes up: about 0.3 seconds.
- 2026-12-23 A card that grows into its page (`GrowingCard`) moves one picture of the page, not the page, and a
  surah's text is laid out when the growing is over. Meanwhile the page shows its name and an empty frame; the
  loading ring comes only after 0.9 seconds. Home gets the Quran tab's photo and the Quran text ready after its
  first frame. Measured there: opening about 42 frames a second (was 20), going back about 50 (was 27). The first
  opening after the app starts still halts once, for about 0.4 seconds.
- 2026-12-23 A letter that does not come is built up in the Qaida's order (name, zabar zer pesh, jazm, then the
  Quran word), one step to a page, on the same page as the Ustad's words.
