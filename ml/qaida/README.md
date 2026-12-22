# The Qaida's letter model

`backend/app/qaida_letters.npz` (2.2 MB) tells which of the 28 letters was said at one moment of a
take. `backend/app/qaida_letters.py` uses it to check a Noorani Qaida item: every letter and every
zabar, zer and pesh of it. Made on 2026-12-22.

## Why it was needed

The Qaida used to be checked by comparing the sound of a take with the Qari's recording (MFCC and
DTW). On the project owner's voice that passed 94% of right takes, and also 76% of takes where a
letter much like it had been said (س for ص) and 68% where any other letter had. A recogniser trained
on recitation does not solve it alone: of single letters by speakers it never heard, it puts the
right one first for 53%.

## What it is

The second recogniser's encoder (HisnLabs Tajweed v2, Apache-2.0) already hears the difference, so
its inner layers are read at the moment a letter is said: three short windows around it, 3,072
numbers. Two small networks (256 directions, one hidden layer of 192) turn them into 28 scores, and
the recogniser's own opinion is added with a weight of 0.3. The encoder itself is not changed.
Training runs in plain numpy, in about half a minute.

## Data

| Recordings | Letters used | Licence |
|---|---|---|
| Hijaiyah Letter Pronunciation dataset, Aaz M Hafidz Azis, [Mendeley Data r5fy2dd98g](https://data.mendeley.com/datasets/r5fy2dd98g/1): 21,600 recordings | 10,791, the half labelled right | CC BY 4.0 |
| Al Qaida Al Nooraniya by [Qamar Apps](http://qamarapps.com), read by Mufti Mohammed Ghiyas Mohiuddin | 5,036, with the same clips a little faster and slower | CC BY-SA 4.0 |
| The project owner's own Qaida takes | 3,845, the same way | the owner's |

Things to know about the dataset:

- Every recording is a letter with a jazm after a hamzah: أَبْ إِبْ أُبْ. None has a vowel after the
  letter, which is why the other two sources are in the training: without them the model got 17% of
  letters before a vowel.
- Several of its 20 folders hold the same files, more than its description says. By MD5 there are 12
  separate groups of speakers, and a group is never on both sides of a test here.
- The half labelled wrong holds other letters (ع as ء, ص as س) but also the right letter with a
  wrong quality, such as no qalqalah. Its labels do not say which, so it is not trained on: doing so
  lowered the right-first rate from 87.5% to 85.2%.

## Results

**Single letters, speakers never heard** (six groups in turn, 10,791 letters): the right letter comes
first for **87.3%**, from 83.2% to 91.4% by group. Weakest: ظ 47%, غ 48%, ض 67%, ث 74%.

**Whole items, voices never heard**, through the server's own code (`takes.py`). "Again" means that the
app asks for the take once more; "told" that it says what was wrong.

| Voice | Takes | Passed | Again | Told |
|---|---|---|---|---|
| **Right readings** | | | | |
| dataset, groups 1, 2 and 4 | 698 | 93.7% | 6.3% | 0.0% |
| owner | 247 | 91.9% | 6.5% | 1.6% |
| Qari | 347 | 87.0% | 11.0% | 2.0% |
| **A letter much like it instead** | | | | |
| dataset, groups 1, 2 and 4 | 1,343 | 10.6% | 28.7% | 60.7% |
| owner | 509 | 10.0% | 18.7% | 71.3% |
| Qari | 775 | 7.2% | 21.3% | 71.5% |
| **Any other letter instead** | | | | |
| owner | 776 | 1.5% | 23.5% | 75.0% |
| Qari | 640 | 0.2% | 10.5% | 89.4% |
| **Another vowel** | | | | |
| owner | 464 | 1.5% | 18.3% | 80.2% |
| Qari | 664 | 0.8% | 12.2% | 87.0% |

The limits were set on the owner, the Qari and dataset groups 0, 3 and 5, so their rows are a little
kind; groups 1, 2 and 4 were looked at once, after the limits were fixed. Wrong readings are mostly
right ones judged as if another letter had been asked for (see `takes.py`). Real mistakes differ:
they are often half way between two letters, and will be caught less often than these.

## What it does not do

- It does not judge how long a sound is held (madd), whether a letter is doubled (shaddah), or a
  letter's quality (qalqalah, heavy and light).
- One letter of a drill's three said as its look-alike passes 15% of the time and is mostly asked for
  again, not named.
- Before a jazm, a zer or pesh is often heard as a zabar ("إِبْ" as "أَبْ") even when said right. There
  the app never calls it wrong; it asks again.
- An item read together with another passes in 8% to 28% of takes.
- It has not been tested on children, or on many phones and rooms.

`backend/app/qaida_allowance.json` holds how much each sound of the Qari's own recordings is doubted by
a model that never heard him. A learner is not held to what cannot be heard in his.

## Again from the start

`letters.py` and `takes.py` say how at the top. The dataset and the Qari's zips are not in the
repository; the owner's takes are in the git history (`backend/app/static/qaida` at 9300090). The
order is `features`, `train`, `allowance`, `speakers`, then `takes.py`. After a new training run
`allowance` again, since it belongs to the model.
