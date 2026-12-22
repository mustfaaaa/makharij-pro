# MakharijPro AI: code ka flow

Yeh file batati hai ke app ka kaun sa kaam code mein **kahan** hota hai. Har step ka link seedha us line par le jata hai. Wahi step code mein bhi comment ki shakal mein likha hai, misaal: `FLOW-RECITE 07`.

## Kaise use karein

1. VS Code mein yeh file kholein aur `Ctrl+Shift+V` dabayein (preview).
2. Step ke samne wale link par click karein.
3. Ya `Ctrl+Shift+F` dabayein aur `FLOW-RECITE` likhein: us flow ke saare steps ki list aa jayegi. Ek step ke liye poora naam likhein, jaise `FLOW-RECITE 16`.

Code badalne par line numbers thore aage peeche ho sakte hain. Us waqt step ka naam search karein, comment hamesha sahi jagah hota hai.

| Flow | Kis cheez ka | Yaad rakhne ki line |
|---|---|---|
| [START](#flow-start) | App khulna aur login | App → Splash → Firebase login → Home |
| [RECITE](#flow-recite) | Tilawat check (**sab se ahem**) | Mic → Server → AI → Ghalti ka naam → Save → Result |
| [QAIDA](#flow-qaida) | Noorani Qaida | Qari suno → Bolo → Har awaz ka check → Pass → Agla lesson |
| [RATTIL](#flow-rattil) | Rattil: Qari, Ustad, Mumtahin | Qari: parser → na samjhe to Gemini → player. Ustad: purani ghaltiyan → bolo → check. Mumtahin: Qari shuru kare → yaad se parho → chhoote lafz |
| [ML](#flow-ml) | Research aur accuracy | Data → Split → Muqabla → Training → Imtihaan |

**Hissa** ka matlab: Frontend = phone (Flutter), Backend = server (FastAPI), AI = model ya us ka faisla, ML = research ke scripts jo app mein nahi chalte.

<a id="flow-start"></a>
## FLOW-START: app khulna aur login

Pehle server chalta hai (S1 se S3), phir app (01 se 10).

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| S1 | Backend | Server start: saare endpoints (API ke darwaze) jorna. | [main.py:123](backend/app/main.py#L123) |
| S2 | Backend | Server start: Firebase (login + database) se connection. | [main.py:31](backend/app/main.py#L31) |
| S3 | Backend | Server start: AI model memory mein load. | [main.py:48](backend/app/main.py#L48) |

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| 01 | Frontend | App yahan se shuru hoti hai. Sab se pehle Firebase (login system). | [main.dart:13](frontend/lib/main.dart#L13) |
| 02 | Frontend | Phone mein save settings parhna (theme, text size). | [main.dart:18](frontend/lib/main.dart#L18) |
| 03 | Frontend | Backend server ka address dhoondna. | [main.dart:23](frontend/lib/main.dart#L23) |
| 04 | Frontend | Pehli screen dikhana (Splash). | [main.dart:26](frontend/lib/main.dart#L26) |
| 05 | Frontend | Splash faisla karta hai: login hai to Home, warna Welcome, pehli dafa ho to Onboarding. | [splash_screen.dart:29](frontend/lib/features/splash/presentation/screens/splash_screen.dart#L29) |
| 06 | Frontend | User ne email aur password de kar Login dabaya. | [login_screen.dart:89](frontend/lib/features/authentication/presentation/screens/login_screen.dart#L89) |
| 07 | Frontend | Password seedha Firebase check karta hai. Hamare server ko password kabhi nahi jata. | [auth_service.dart:69](frontend/lib/services/auth_service.dart#L69) |
| 08 | Frontend | Login ka gate: bina login koi screen khole to Welcome par wapas. | [app_router.dart:79](frontend/lib/routes/app_router.dart#L79) |
| 09 | Frontend | Har request ke saath login ka token (waqti pass) lagana. | [api_client.dart:45](frontend/lib/services/api_client.dart#L45) |
| 10 | Backend | Server token check karta hai aur us mein se user ki id (uid) nikalta hai. | [auth.py:30](backend/app/auth.py#L30) |

<a id="flow-recite"></a>
## FLOW-RECITE: tilawat se result tak

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| 01 | Frontend | User ne mic dabaya. | [surah_details_screen.dart:334](frontend/lib/features/quran/presentation/screens/surah_details_screen.dart#L334) |
| 02 | Frontend | Server se live connection (WebSocket) kholna. | [recitation_cubit.dart:124](frontend/lib/features/recitation/presentation/bloc/recitation_cubit.dart#L124) |
| 03 | Backend | Server pehla message parhta hai: token, surah aur ayah. Token yahin check hota hai. | [live.py:487](backend/app/routers/live.py#L487) |
| 04 | Frontend | Mic on. Awaz 16,000 number per second (PCM16) ki shakal mein aati hai. | [recitation_cubit.dart:162](frontend/lib/features/recitation/presentation/bloc/recitation_cubit.dart#L162) |
| 05 | Frontend | Awaz ka har tukra usi waqt server ko bhejna. | [recitation_cubit.dart:174](frontend/lib/features/recitation/presentation/bloc/recitation_cubit.dart#L174) |
| 06 | Backend | Server awaz ka tukra leta hai. Yeh loop tilawat khatam hone tak chalta hai. | [live.py:564](backend/app/routers/live.py#L564) |
| 07 | AI | AI model (Zipformer) awaz ko phonemes, yani awaz ke chhote hisson, mein badalta hai. | [live.py:620](backend/app/routers/live.py#L620) |
| 08 | Backend | Phonemes se pata chalta hai ke user kaun se lafz par pohancha. | [live.py:653](backend/app/routers/live.py#L653) |
| 09 | Frontend | App ko "yahan pohanch gaye" ka message mila, screen par lafz gehra ho jata hai. | [live_recitation_channel.dart:280](frontend/lib/services/live_recitation_channel.dart#L280) |
| 10 | Backend | Guzre hue lafzon ki Tajweed ghalti saath saath check hoti hai (live nishan). | [live.py:690](backend/app/routers/live.py#L690) |
| 11 | Frontend | User ne Stop dabaya. | [surah_details_screen.dart:369](frontend/lib/features/quran/presentation/screens/surah_details_screen.dart#L369) |
| 12 | Frontend | App server ko "finish" bhej kar poori tilawat ka faisla mangti hai. | [recitation_cubit.dart:274](frontend/lib/features/recitation/presentation/bloc/recitation_cubit.dart#L274) |
| 13 | AI | Poori tilawat ke phonemes aur un ka waqt, phir faisla shuru. | [live.py:403](backend/app/routers/live.py#L403) |
| 14 | AI | Kaun si awaz kis lafz ki hai: suni hui awaz ko likhe hue lafzon se jorna. | [phoneme_analysis_service.py:1090](backend/app/phoneme_analysis_service.py#L1090) |
| 15 | AI | Har lafz ke liye: jo hona chahiye tha aur jo suna gaya, dono ka farq mangna. | [phoneme_analysis_service.py:1151](backend/app/phoneme_analysis_service.py#L1151) |
| 16 | AI | Yahan ghalti ka naam rakha jata hai: madd, ghunnah, shaddah, makhraj ya skipped. | [tajweed_diff.py:300](backend/app/tajweed_diff.py#L300) |
| 17 | Backend | Score ka hisab: sahi lafz / jin lafzon ka faisla hua. | [sessions.py:111](backend/app/routers/sessions.py#L111) |
| 18 | Backend | Result Firestore database mein save. Awaz save nahi hoti, sirf nateeja. | [firestore_service.py:201](backend/app/firestore_service.py#L201) |
| 19 | Frontend | Server ka jawab (JSON) app ke result mein badalna. | [recitation_cubit.dart:289](frontend/lib/features/recitation/presentation/bloc/recitation_cubit.dart#L289) |
| 20 | Frontend | Result screen kholna. Flow khatam. | [processing_screen.dart:104](frontend/lib/features/recitation/presentation/screens/processing_screen.dart#L104) |

**Doosra raasta (upload).** Live connection toot jaye ya awaz saaf na ho, to step 12 ke baad app yahan aati hai, phir 14 se aage wahi flow hai:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| B1 | Frontend | Doosra raasta: live na chala to poori recording WAV bana kar upload. | [session_service.dart:510](frontend/lib/services/session_service.dart#L510) |
| B2 | Backend | Server upload ki hui recording leta hai aur alag thread mein check karta hai. | [sessions.py:255](backend/app/routers/sessions.py#L255) |
| B3 | Backend | Awaz ki quality: shor, bohat halki ya kati hui to nahi? Is ke baad flow 14 se aage wahi hai. | [sessions.py:69](backend/app/routers/sessions.py#L69) |

**Misaal:** user ne 4 count wala madd sirf 1 count parha. Step 07 ne 1 count likha, step 14 ne usay sahi lafz se jora, step 16 ne farq dekh kar "madd" ki ghalti lagai, step 17 ne score kam kiya, aur step 20 ne result dikhaya.

<a id="flow-qaida"></a>
## FLOW-QAIDA: Noorani Qaida

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| 01 | Frontend | User ne Play dabaya: Qari ki recording sunna. | [qaida_lesson_screen.dart:192](frontend/lib/features/qaida/presentation/screens/qaida_lesson_screen.dart#L192) |
| 02 | Frontend | User ki awaz record hona shuru. | [qaida_lesson_screen.dart:410](frontend/lib/features/qaida/presentation/screens/qaida_lesson_screen.dart#L410) |
| 03 | Frontend | Recording khatam, ab Qari se comparison mangna. | [qaida_lesson_screen.dart:478](frontend/lib/features/qaida/presentation/screens/qaida_lesson_screen.dart#L478) |
| 04 | Frontend | User ki awaz server ko bhejna, saath item ka naam. | [qaida_service.dart:253](frontend/lib/features/qaida/data/qaida_service.dart#L253) |
| 05 | Backend | Server usi harf ki Qari wali recording nikalta hai. | [qaida.py:184](backend/app/routers/qaida.py#L184) |
| 06 | Backend | Check: awaz aayi bhi ya nahi, aur kati hui to nahi? | [qaida.py:198](backend/app/routers/qaida.py#L198) |
| 07 | Backend | MFCC: awaz ka "fingerprint", har 10 ms par 26 number. | [voice_compare.py:91](backend/app/voice_compare.py#L91) |
| 08 | Backend | DTW: dono awazon ko waqt mein barabar karna, chahe ek tez ho aur doosri aahista. | [voice_compare.py:112](backend/app/voice_compare.py#L112) |
| 09 | Backend | Farq ko 0 se 1 ki similarity mein badalna. | [voice_compare.py:122](backend/app/voice_compare.py#L122) |
| 10 | AI | Item ki har awaz alag check hoti hai: sahi, ghalat ya shak. Model na ho to 07 se 09 wala comparison chalta hai. | [qaida.py:216](backend/app/routers/qaida.py#L216) |
| 11 | Backend | Pass ya fail: har awaz sahi ho to pass. Ek bhi ghalat ho to score 70% se neeche rehta hai. | [qaida.py:122](backend/app/routers/qaida.py#L122) |
| 12 | Frontend | Sab se behtar score phone aur account mein save. | [qaida_service.dart:270](frontend/lib/features/qaida/data/qaida_service.dart#L270) |
| 13 | Frontend | Lesson ke 80% items pass hon to agla lesson khulta hai. | [qaida_service.dart:173](frontend/lib/features/qaida/data/qaida_service.dart#L173) |

Yeh comparison harf **nahi pehchanta**, sirf batata hai ke awaz Qari se kitni milti hai. Is liye milte julte huroof (baa, taa, thaa) mein kamzor hai.

<a id="flow-rattil"></a>
## FLOW-RATTIL: Qari, Ustad aur Mumtahin

Rattil ke pehle safhe par teen cards hain. **Qari** (01 se 05) tilawat sunata hai aur sawalon ke jawab deta hai.

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| 01 | Frontend | User ka jumla pehle app ka apna parser parhta hai (koi AI nahi, foran jawab). | [ask_ai_screen.dart:222](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L222) |
| 02 | Frontend | Parser samajh gaya to 03 par. Na samjha to Gemini se poocho (B1). | [ask_ai_screen.dart:228](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L228) |
| 03 | Frontend | Server se Qari ki audio ke links mangna. | [ask_ai_screen.dart:348](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L348) |
| 04 | Backend | Server har ayah ki mp3 ka link bana kar deta hai. | [rattil.py:70](backend/app/routers/rattil.py#L70) |
| 05 | Frontend | Player Qari ki tilawat chalata hai. | [ask_ai_screen.dart:1077](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L1077) |

**Doosra raasta (Gemini).** Jab parser na samjhe:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| B1 | Frontend | Mushkil sawal server ko bhejna (Gemini ke liye). | [ask_ai_screen.dart:249](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L249) |
| B2 | Backend | Server sawal apne Gemini wale assistant ko deta hai. Gemini ki key sirf server par hai. | [assistant.py:46](backend/app/routers/assistant.py#L46) |
| B3 | AI | Google Gemini se jawab lena. | [rattil_assistant.py:317](backend/app/rattil_assistant.py#L317) |
| B4 | Backend | Gemini ne koi tool manga (jaise meri progress): server asal data nikal kar deta hai. | [rattil_assistant.py:345](backend/app/rattil_assistant.py#L345) |
| B5 | Backend | Hifazat: Gemini ne khud Quran ka text likha ho to usay hata dena. | [rattil_assistant.py:335](backend/app/rattil_assistant.py#L335) |
| B6 | Frontend | Gemini tilawat chalane ka kahe to bhi app ka parser pehle usay check karta hai, phir 03. | [ask_ai_screen.dart:277](frontend/lib/features/ask_ai/presentation/screens/ask_ai_screen.dart#L277) |

**Ustad.** User ke woh lafz jo pehle ghalat hue, ek ek kar ke. Gemini yahan istemal nahi hota:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| U1 | Frontend | Ustad ka safha khulte hi server se sabaq mangna. | [teacher_screen.dart:81](frontend/lib/features/ask_ai/presentation/coach/teacher_screen.dart#L81) |
| U2 | Backend | Sabaq user ki apni purani ghaltiyon se banta hai: jo lafz sab se zyada dafa ghalat hua woh pehle. Gemini ki zaroorat nahi. | [teacher.py:107](backend/app/teacher.py#L107) |
| U3 | Frontend | User ka bola hua ek lafz check ke liye bhejna. | [practice.dart:291](frontend/lib/features/ask_ai/presentation/coach/practice.dart#L291) |
| U4 | AI | Ek lafz do tareeqon se suna jata hai: Qari ke lafzon ke beech rakh kar, aur apne harfon wale model se. Dono mana karein tab hi ghalat, warna dobara bolne ko. | [one_word.py:117](backend/app/one_word.py#L117) |
| U5 | Frontend | Harf ki seerhi: Qaida se akela harf, phir harakaat, phir jazm, aur aakhir mein Quran ka lafz. | [letter_steps_screen.dart:90](frontend/lib/features/ask_ai/presentation/coach/letter_steps_screen.dart#L90) |

**Awaz ke saath chalti tasveer.** Sirf Qaida ke harfon ke liye (harf ki seerhi aur do harfon ka farq): zuban aur hont Qari ki awaz ke waqt par hilte hain:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| Q1 | Frontend | Qaida ka harf aur us ki awaz ka waqt ek saath mangna. | [practice.dart:231](frontend/lib/features/ask_ai/presentation/coach/practice.dart#L231) |
| Q2 | Backend | Qaida ki recording mein har harf kis lamhe bola gaya. | [qaida.py:146](backend/app/routers/qaida.py#L146) |
| Q3 | Frontend | Tasveer Qari ki awaz ke waqt par chalti hai: jis lamhe harf bola gaya, usi lamhe zuban aur hont apni jagah par. | [makhraj_head.dart:157](frontend/lib/shared/widgets/makhraj/makhraj_head.dart#L157) |

**Qari ke peeche parho.** Qari ek hissa parhta hai, lafz siyahi se bharte jate hain, phir woh user ke liye rukta hai:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| P1 | Frontend | Ayah ka ek hissa, us ki awaz, aur har lafz ka waqt mangna. | [follow_screen.dart:86](frontend/lib/features/ask_ai/presentation/coach/follow_screen.dart#L86) |
| P2 | Backend | Qari ki awaz mein har lafz kis waqt aata hai, woh nikalna. | [rattil.py:130](backend/app/routers/rattil.py#L130) |
| P3 | Frontend | Jis lafz tak Qari pohancha wahan tak siyahi bharti hai: parha hua gehra, baqi halka. | [follow_screen.dart:173](frontend/lib/features/ask_ai/presentation/coach/follow_screen.dart#L173) |
| P4 | Frontend | Ab user ki baari: Qari utni der ruka rehta hai. Kuch record nahi hota. | [follow_screen.dart:187](frontend/lib/features/ask_ai/presentation/coach/follow_screen.dart#L187) |

**Mumtahin.** Hifz ka imtihaan: Qari shuru karta hai, user yaad se aage parhta hai:

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| M1 | Frontend | Mumtahin ka sawal mangna: Qari kahan tak parhega, user kahan se. | [examiner_screen.dart:114](frontend/lib/features/ask_ai/presentation/coach/examiner_screen.dart#L114) |
| M2 | Backend | Ayah ka pehla hissa Qari ke liye, baqi user ke liye. Jo ayah pooch li gayi woh dobara nahi. | [examiner.py:77](backend/app/examiner.py#L77) |
| M3 | Frontend | User ne yaad se jo parha, woh check ke liye bhejna. | [examiner_screen.dart:190](frontend/lib/features/ask_ai/presentation/coach/examiner_screen.dart#L190) |
| M4 | AI | Har lafz ki kitni awazein sunai deen: kaafi hon to bola gaya, bohat kam hon to chhoot gaya, warna saaf nahi. | [examiner.py:86](backend/app/examiner.py#L86) |

<a id="flow-ml"></a>
## FLOW-ML: research

**`ml/` folder app chalte waqt istemal nahi hota.** App mein chalne wala AI backend mein hai: `FLOW-RECITE` ke steps 07 aur 13 se 16.

| # | Hissa | Kya hota hai | Code |
|---|---|---|---|
| 01 | ML | Data tayyar karna: asal learners ki recordings, jin par insaan ne sahi ya ghalat likha hai. | [build_manifest.py:67](ml/eval/build_manifest.py#L67) |
| 02 | ML | Training aur test ko bolne wale ke hisab se alag karna. | [split_learners.py:80](ml/train/split_learners.py#L80) |
| 03 | ML | 3 AI models ka muqabla: kaun phonemes mein sab se kam ghalti karta hai (PER). | [compare_recognisers_3way.py:71](ml/eval/compare_recognisers_3way.py#L71) |
| 04 | ML | Training ki tayyari: doosre model (Muaalem) se awaz ke features nikal kar save karna. | [cache_encoder_features.py:104](ml/train/cache_encoder_features.py#L104) |
| 05 | ML | Asal training: ghalti (loss) dekh kar model ke weights theek karna. | [finetune_phoneme_head.py:213](ml/train/finetune_phoneme_head.py#L213) |
| 06 | ML | Imtihaan: app ka asal code (RECITE 14 se 16) asal learners ki clips par chalana. | [run_evaluation.py:51](ml/eval/run_evaluation.py#L51) |
| 07 | ML | Accuracy ke number: kitni sahi tilawat par ghalat ilzam laga, aur kitni asal ghaltiyan pakrin. | [measure_false_alarms.py:96](ml/eval/measure_false_alarms.py#L96) |
| 08 | ML | Aage ka kaam: learner ke "I said it right" jawabon se naya training data banana. | [build_feedback_dataset.py:51](ml/verifier/build_feedback_dataset.py#L51) |
| 09 | ML | Chhota verifier model: kya yeh flag sach mein ghalti hai? Abhi app mein nahi laga. | [train_verifier.py:129](ml/verifier/train_verifier.py#L129) |

**Hamara apna pehla model (Track A, CNN)** ab app mein nahi hai, lekin us ka poora kaam maujood hai:

- **Data aur training:** [02_qdat_manifest.ipynb](ml/notebooks/02_qdat_manifest.ipynb). Section 5 mein data ka split, 7 mein MFCC features, 8c mein CNN model, aur 8d mein training (`model.fit`). Is notebook mein experiment 001 aur 002 hain; save shuda model experiment 003 ka hai.
- **Save shuda model ka card:** [model_card.json](archive/ml/models/makharijpro_tajweed_model_v1/model_card.json).
- **App se hatane ki wajah:** [archive/README.md](archive/README.md).

## Viva mein yeh sawal aayein to

| Sawal | Kholein |
|---|---|
| App kahan se shuru hoti hai? | FLOW-START 01 |
| Login kaise check hota hai? | FLOW-START 07 aur 10 |
| Awaz server tak kaise jati hai? | FLOW-RECITE 04, 05, 06 |
| AI model kahan chalta hai? | FLOW-START S3 (load), FLOW-RECITE 07 (chalna) |
| Madd ki ghalti kahan pakri jati hai? | FLOW-RECITE 16 |
| Score kahan banta hai? | FLOW-RECITE 17 |
| Database mein kahan save hota hai? | FLOW-RECITE 18 |
| Qaida mein number kahan se aata hai? | FLOW-QAIDA 10, 11 (model na ho to 07, 08, 09) |
| Gemini ghalat ayah likh de to? | FLOW-RATTIL B5 |
| Ustad ko purani ghaltiyan kaise yaad hain? | FLOW-RATTIL U2 |
| Hifz mein chhoota hua lafz kaise pata chalta hai? | FLOW-RATTIL M4 |
| Aap ne apna model kahan train kiya? | `02_qdat_manifest.ipynb`, section 8c aur 8d |
| Accuracy kahan naapi? | FLOW-ML 06 aur 07 |
