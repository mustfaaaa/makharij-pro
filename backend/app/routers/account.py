"""DELETE /api/v1/account -- everything kept about whoever is signed in, and their sign-in.

Google Play asks for this in every app that has accounts. It is done here rather than
in the app because the app may only reach the profile itself (firestore.rules), not the
recitations under it.
"""
import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException

from .. import firestore_service
from ..auth import get_current_uid
from ..firebase_admin_setup import delete_sign_in

logger = logging.getLogger(__name__)
router = APIRouter()


def _delete(uid: str) -> int:
    # What is kept goes first: were the sign-in gone and this then failed, nobody
    # could ask again for the rest to be deleted.
    count = firestore_service.delete_everything(uid)
    delete_sign_in(uid)
    return count


@router.delete("/account")
async def delete_account(uid: str = Depends(get_current_uid)):
    """Safe to ask twice: what is already gone is not an error."""
    try:
        count = await asyncio.to_thread(_delete, uid)
    except Exception:
        logger.exception("An account could not be deleted")
        raise HTTPException(status_code=503, detail="Your account could not be deleted just now. Try again in a moment.")
    return {"deleted": True, "documents": count}
