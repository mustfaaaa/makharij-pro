# Noorani Qaida recordings

One Qari recording per lesson item, named after the item's `id` in
`frontend/assets/qaida/qaida.json`: `mufradaat-alif.mp3`, `mufradaat-baa.mp3`, and so on.
`.mp3 .m4a .wav .ogg .opus .flac` are accepted. The app picks a new file up the next time a
lesson opens; the server needs no restart.

Each file should hold only that item, said once, with little silence around it. Silence at the
ends is trimmed before comparing, but music, a second voice or a long pause in the middle lowers
every learner's score against it.

Use recordings you have the right to use and to share in the app.

The easy way is one take per lesson, read from `docs/Noorani-Qaida-recording-script.pdf`: put the
takes in `backend/qaida_takes/` (`mufradaat.m4a`, `harakaat.m4a`, ...) and, from the repository root,
run the script that cuts each take at its pauses into these files:

    backend/.venv/Scripts/python.exe -I scripts/split_qaida_takes.py

A take whose pauses do not give exactly the lesson's item count is not cut, and the script says
which lesson to record again. To list which lessons and items still have no recording:

    backend/.venv/Scripts/python.exe -I scripts/split_qaida_takes.py --status
