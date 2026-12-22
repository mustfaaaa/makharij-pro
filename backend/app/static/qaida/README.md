# Noorani Qaida recordings

One recording per lesson item, named after the item's `id` in `frontend/assets/qaida/qaida.json`. All
347 are by one reader.

- **Reader**: Mufti Mohammed Ghiyas Mohiuddin (Madrasa Arabia Hifzul Quraan, India)
- **From**: "Al Qaida Al Nooraniya" by Qamar Apps, http://qamarapps.com
- **Licence**: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/ (their notice:
  http://qamarapps.com/license.html)
- **Changed here**: cut to the item, and for items the book says in parts, joined; made mono and
  brought to one loudness

These files, being changed copies, are under the same licence: whoever shares them must name the
reader and Qamar Apps and keep CC BY-SA 4.0. The app does so on its About screen.

The clips come from https://github.com/tahaaljabre/qaida-noorania-audio (`lesson-01.zip` and on). To
make the files again, from the repository root:

    backend/.venv/Scripts/python.exe -I scripts/import_qaida_recordings.py FOLDER_WITH_THE_ZIPS

`scripts/qaida_recordings.py` says which clips make which item, and `scripts/qaida_cuts.json` where
each is cut. A new item needs an entry there; `scripts/build_qaida_content.py` stops if an item has no
recording. Do not add a file by another reader: the lessons are in one voice.
