# Dataset: kya hai, kahan se aaya, kahan istemal hua

Is folder mein project ke saare datasets hain. Audio par double click karein to chal jati hai. Labels `labels.csv` mein hain, jo Excel mein khulti hai.

> GitHub par sirf yeh file hai, kyunke audio kai GB ki hai. Audio team ke PC par hai. Folder dobara banane ka code: [build_dataset_folder.py](../ml/tools/build_dataset_folder.py).

## Ek nazar mein

| Folder | Kya hai | Kitna | Kis kaam aaya |
|---|---|---|---|
| `0_viva_namoone` | QDAT ki 6 recordings: har rule ki ek sahi, ek ghalat | 6 | Viva mein sunane ke liye |
| `1_qdat_training` | **QDAT** dataset | 1,505 recordings, 3.9 ghante | Apna CNN model **train** karna |
| `2_learners_testing` | **RetaSy** Quranic Audio Dataset | 6,828 recordings, 8.7 ghante | App ka **imtihaan** (773 recordings) |
| `3_qari_recordings` | 3 Qaris ka poora Quran | 18,708 ayaat (3 x 6,236) | App mein sunna aur comparison |
| `4_noorani_qaida` | Qaida ki Qari recordings | 347 | Qaida mein user ki awaz se comparison |
| `5_phonemes_aur_tajweed_table` | Quran-Lab ke phonemes aur Tajweed table | 6,236 ayaat, 77,429 lafz | "Sahi tilawat kaisi honi chahiye" |

**Yaad rakhein:** 1 se training hui, 2 se testing hui. Audio hum ne khud record nahi ki, yeh datasets pehle se bane hue hain.

## 0. Viva mein sunane wale namoone

Har jori mein ek hi banda wahi jumla parh raha hai. Farq sirf is jagah sunein:

| Sahi | Ghalat | Kya sunna hai |
|---|---|---|
| `madd_sahi.wav` | `madd_ghalat.wav` | "lanaa innaka": sahi mein "naa" lamba hai (4 count), ghalat mein chhota (2 count) |
| `ghunnah_sahi.wav` | `ghunnah_ghalat.wav` | "innaka": sahi mein noon naak mein rukta hai, ghalat mein foran guzar jata hai |
| `ikhfa_sahi.wav` | `ikhfa_ghalat.wav` | "anta": sahi mein noon chhupa hua hai, ghalat mein saaf "n" |

## 1. QDAT (training)

- **Source:** https://huggingface.co/datasets/obadx/qdat (MIT licence)
- **Kya parha gaya:** sab ne ek hi jumla parha, Surah Al-Ma'idah ayah 109 ka aakhri hissa:
  قَالُوا لَا عِلْمَ لَنَا إِنَّكَ أَنتَ عَلَّامُ الْغُيُوبِ
- **Dhyan rahe:** Hugging Face ke page par Al-Baqarah ayah 32 likha hai, jo ghalat hai. Hum ne alag alag logon ki 30 recordings AI model se sunwa kar dekhin: un mein Al-Ma'idah 109 wala jumla hai.
- **Kis ne parha:** taqreeban 160 log. Har ek ne 9 ya 10 dafa parha, kabhi sahi aur kabhi ghalat.
- **Yehi jumla kyun:** is mein teeno rules aate hain.

| Label | Rule | Jumle mein kahan | 1 | 0 |
|---|---|---|---|---|
| `separate_tide` | Madd munfasil | لنا إنك | madd ki | madd nahi ki |
| `the_tight_noon` | Ghunnah (noon mushaddad) | إنك | ghunnah kiya | nahi kiya |
| `concealment` | Ikhfa | أنت | ikhfa kiya | nahi kiya |

**File ka naam kaise parhein:** `s114_8_madd-0_ghunnah-1_ikhfa-0.wav` matlab reciter 114, recording 8, madd ghalat, ghunnah sahi, ikhfa ghalat. `x` ka matlab label maujood nahi.

**1,505 se 1,323 kaise hui:** 108 recordings hu-ba-hu dobara thin. 74 aisi thin jahan ek hi awaz do alag logon ke naam par thi. Yeh 182 recordings `nikali_hui_duplicates` mein hain.

| Hissa | Recordings | Log | Kaam |
|---|---|---|---|
| `train` | 922 | 103 | Model ne in se seekha |
| `val` | 195 | 22 | Training kab rokni hai, aur threshold |
| `test` | 206 | 23 | Aakhri imtihaan |

Koi banda do hisson mein nahi hai. Warna model awaz pehchan leta aur number jhoota achha aata.

**Sahi aur ghalat ki ginti (1,323 mein):** madd 741 / 582, ghunnah 1,040 / 282 (ek ka label nahi), ikhfa 689 / 634. Ghunnah mein sahi bohat zyada hain, is liye training mein kam wali class ko zyada weight diya.

**Kami:** sirf ek jumla hai aur label poori recording ka hai, har lafz ka nahi. Is liye yeh model app ke liye kaafi nahi tha.

## 2. RetaSy Quranic Audio Dataset (testing)

- **Source:** https://huggingface.co/datasets/RetaSy/quranic_audio_dataset (paper: https://arxiv.org/abs/2405.02675)
- **Kis ne parha:** 1,289 aam log, zyada tar woh jin ki zuban Arabic nahi.

| Folder | Recordings | Matlab |
|---|---|---|
| `sahi_tilawat` | 353 | Insaan ne sun kar "sahi" kaha |
| `ghalat_tilawat` | 420 | Insaan ne sun kar "ghalat" kaha |
| `test_mein_istemal_nahi` | 6,055 | 5,600 par label hi nahi. Baqi Quran nahi thin, adhoori thin, ya un ki ayah pehchani nahi gayi |

**File ka naam:** `surah001_ayah003_...wav` matlab Al-Fatihah ayah 3.

**Nateeja:** 773 recordings app ke asal code se guzarin. Ghalat tilawat mein se 71.0% pakri gayi. Sahi tilawat mein se 36.5% par ghalat nishan laga.

Sahi wali 353 recordings se Muaalem model ka aakhri hissa bhi train kiya gaya (tajurba, app mein nahi laga).

**Kami:** label poori recording ka hai. Is liye yeh nahi naap sakte ke app ne *sahi lafz* pakra ya nahi.

## 3. Qari recordings

Abdul Rahman As-Sudais, Mishary Rashid Alafasy aur Yasser Al-Dosari. Source: https://everyayah.com. File `067001.mp3` matlab surah 67, ayah 1.

Report mein 258 recordings likhi hain (86 ayaat x 3). Baad mein teeno Qaris ka poora Quran add hua, is liye ab 18,708 hain. Yeh training ke liye nahi, sunne aur comparison ke liye hain.

## 4. Noorani Qaida

Har folder ek lesson hai, aur har file ek harf ya lafz, misaal `mufradaat/mufradaat-baa.mp3`. User ki har awaz ko hamara apna letter model check karta hai; woh model na ho to in recordings se comparison hota hai (MFCC aur DTW). Model kis data par train hua: [ml/qaida/README.md](../ml/qaida/README.md).

## 5. Phonemes aur Tajweed table

- `quran_phonetics.jsonl`, `ayah_tokens.jsonl`: har ayah ke sahi phonemes. Source: Quran-Lab, https://huggingface.co/datasets/Quran-Lab/quran-tajweed-phonetics (licence saath rakha hai).
- `tajweed_reference.parquet`: har lafz ka makhraj aur rules, 77,429 lafz. Yeh table hum ne nikali: [extract_tajweed_reference.py](../ml/tools/extract_tajweed_reference.py).

## Viva ke sawal

| Sawal | Jawab |
|---|---|
| Kaun sa dataset use kiya? | Training ke liye QDAT, testing ke liye RetaSy |
| Kitna data hai? | QDAT 1,505, saaf kar ke 1,323. RetaSy 6,828, jin mein se 773 test ke qabil thin |
| Labels kis ne lagaye? | Dataset banane walon ne lagwaye, hum ne nahi. Hum ne sirf saaf kiya aur duplicate nikale |
| Labels kya hain? | QDAT mein 3 rules par 0 ya 1. RetaSy mein poori tilawat sahi ya ghalat |
| Split kaise kiya? | 922 / 195 / 206, bolne wale ke hisab se |
| Khud data kyun nahi banaya? | Har recording par Tajweed ke mahir se label lagwana parta. App mein user ka feedback jama hota hai, yeh aage ka kaam hai |
| App wala model kis data par train hua? | Woh Quran-Lab ka bana hua model hai, hum ne train nahi kiya. Hum ne use apne data par test kiya |
