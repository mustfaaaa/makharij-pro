"""Rattil AI recitation retrieval (FR-15/FR-17/UC-8). Deliberately simple for now: explicit
surah/ayah numbers, not natural-language request parsing (FR-19) -- that's a layer on top of this
once the frontend chat UI exists to actually need it. No auth required, matching the other public endpoints'
pattern -- listening to a reference recitation isn't tied to a user's personal data the way session
history is.
"""
from typing import Literal

from fastapi import APIRouter, HTTPException, Request, Response

from ..firebase_admin_setup import get_firestore_client
from ..quran_metadata import SURAH_AYAH_COUNTS, SURAH_NAMES
from ..tajweed_reference import basmala_prefix_len

router = APIRouter()


@router.get("/rattil/qaris")
def list_qaris():
    """The Qari selector's data source (FR-16).

    Not async: Firestore blocks, for over 8 s on the first call after a start,
    and on the event loop it held up every other request and live recitation.
    """
    db = get_firestore_client()
    docs = db.collection("qaris").stream()
    qaris = [doc.to_dict() for doc in docs]
    return {"qaris": qaris}


@router.get("/rattil/recitation")
def get_recitation(request: Request, qari_id: str, surah: int,
                   ayah_start: int | None = None, ayah_end: int | None = None):
    """Returns playable URLs for the requested ayah range (FR-17). Omit ayah_start/ayah_end for
    the whole surah. REL-3: unavailable requests get a helpful message listing what IS available,
    not a bare 404."""
    db = get_firestore_client()
    qari_doc = db.collection("qaris").document(qari_id).get()
    if not qari_doc.exists:
        available = [d.id for d in db.collection("qaris").stream()]
        raise HTTPException(status_code=404,
                             detail=f"Unknown qari_id '{qari_id}'. Available: {available}")

    qari = qari_doc.to_dict()
    if surah not in qari.get("availableSurahs", []):
        raise HTTPException(
            status_code=404,
            detail=f"Surah {surah} not available for {qari['nameEnglish']}. "
                   f"Available surahs for this qari: {qari['availableSurahs']}",
        )

    if surah not in SURAH_AYAH_COUNTS:
        raise HTTPException(status_code=500, detail=f"Surah {surah} has no ayah-count metadata")
    max_ayah = SURAH_AYAH_COUNTS[surah]

    start = ayah_start or 1
    end = ayah_end or (ayah_start or max_ayah)
    if start < 1 or end > max_ayah or start > end:
        raise HTTPException(
            status_code=400,
            detail=f"Surah {surah} has {max_ayah} ayat -- requested range {start}-{end} is invalid.",
        )

    # FLOW-RATTIL 04 [Backend]: Server har ayah ki mp3 ka link bana kar deta hai.
    #   Agla: 05, ask_ai_screen.dart
    base_url = str(request.base_url).rstrip("/")
    clips = [
        {"ayah": ayah, "url": f"{base_url}/media/recitations/{qari_id}/{surah:03d}{ayah:03d}.mp3"}
        for ayah in range(start, end + 1)
    ]

    return {
        "qari_id": qari_id,
        "qari_name": qari["nameEnglish"],
        "surah": surah,
        "surah_name": SURAH_NAMES.get(surah, {}),
        "clips": clips,
    }


@router.get("/rattil/word")
def get_reference_word(request: Request, surah: int, ayah: int, word_index: int,
                             qari_id: str = "abdurrahmaan_as_sudais", word_count: int = 1,
                       index_base: Literal["ayah", "display"] = "ayah"):
    """One word of a reference recitation, as a playable WAV.

    Lets the results screen put the reciter's own word next to a Qari saying the
    same word -- being told an elongation was short means much more beside the
    sound of it done properly. No auth, matching the rest of this router: a
    reference recitation isn't anyone's personal data.

    word_count > 1 returns that many words from word_index on as one clip,
    for rules that work across a word boundary (the Noorani Qaida's idgham and
    iqlab lessons).

    index_base says what word_index counts. "ayah" is the ayah's own words, as
    the Qaida numbers them. "display" is the words the app shows, which before a
    surah's first ayah begin with the Basmala; that is heard from Al-Fatihah.

    The repository holds 15 surahs (Al-Fatihah and 101-114). Another ayah is
    fetched the first time it is asked for, and a 404 says so when that fails.

    Not async: fetching an ayah and finding the word in it take a second or more,
    and on the event loop that would hold up everyone's live recitation.
    """
    service = getattr(request.app.state, "reference_words", None)
    if service is None:
        raise HTTPException(
            status_code=503,
            detail="Reference audio isn't available on this server (phoneme model not loaded).",
        )

    if not 1 <= word_count <= 8:
        raise HTTPException(status_code=400, detail="word_count must be between 1 and 8.")
    if index_base == "display":
        prefix = basmala_prefix_len(surah, ayah)
        if 0 <= word_index < prefix:
            surah, ayah = 1, 1
        else:
            word_index -= prefix
    if not service.fetch(qari_id, surah, ayah):
        raise HTTPException(
            status_code=404,
            detail=f"No reference audio for {qari_id} surah {surah} ayah {ayah}, and it could not be "
                   f"fetched. Always available: surahs {sorted(SURAH_AYAH_COUNTS)}",
        )

    wav = service.word_wav(qari_id, surah, ayah, word_index, word_count)
    if wav is None:
        raise HTTPException(
            status_code=404,
            detail=f"Word {word_index} could not be located in surah {surah} ayah {ayah}.",
        )

    # Immutable: the reference recordings never change, so a client that has
    # played this word once should never fetch it again.
    return Response(content=wav, media_type="audio/wav",
                    headers={"Cache-Control": "public, max-age=31536000, immutable"})
