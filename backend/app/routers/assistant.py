"""POST /api/v1/rattil/chat -- Rattil AI's assistant, for what its parser can't read.

The app sends a message here only after its own rule-based reader has failed
to understand it, so this sees the open-ended questions ("how do I fix my
ghunnah?") and none of the requests rules already handle. See
app/rattil_assistant.py for what the model is and is not allowed to do.

Signed-in only: its tools read the user's own progress, and the free tier's
limits are shared by everyone using this server.
"""
import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field

from .. import reports
from ..auth import get_current_uid
from ..rattil_assistant import MAX_HISTORY_TURNS, MAX_MESSAGE_CHARS, AssistantBusy, AssistantUnavailable

logger = logging.getLogger(__name__)
router = APIRouter()


class ChatTurn(BaseModel):
    role: str = Field(pattern="^(user|model)$")
    text: str = Field(max_length=MAX_MESSAGE_CHARS * 2)


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=MAX_MESSAGE_CHARS)
    history: list[ChatTurn] = Field(default_factory=list, max_length=MAX_HISTORY_TURNS * 2)


@router.post("/rattil/chat")
async def rattil_chat(request: Request, body: ChatRequest, uid: str = Depends(get_current_uid)):
    assistant = getattr(request.app.state, "rattil_assistant", None)
    if assistant is None:
        raise HTTPException(
            status_code=503,
            detail="Rattil's assistant isn't set up on this server (GEMINI_API_KEY is not configured).",
        )
    try:
        # The Gemini call is blocking I/O; keep it off the event loop so the
        # live-recording socket on the same server keeps flowing.
        # FLOW-RATTIL B2 [Backend]: Server sawal apne Gemini wale assistant ko deta hai. Gemini ki
        #   key sirf server par hai.
        #   Agla: B3, rattil_assistant.py
        reply = await asyncio.to_thread(
            assistant.ask, uid, body.message, [t.model_dump() for t in body.history])
    except AssistantBusy:
        raise HTTPException(status_code=429,
                            detail="Rattil is getting a lot of questions right now -- try again in a minute.")
    except AssistantUnavailable:
        raise HTTPException(status_code=503, detail="Rattil's assistant can't be reached right now.")
    return {"reply": reply.text, "actions": reply.actions}


class ReportRequest(BaseModel):
    question: str = Field(max_length=MAX_MESSAGE_CHARS)
    answer: str = Field(min_length=1, max_length=8000)
    reason: str = Field(pattern=f"^({'|'.join(reports.REASONS)})$")


@router.post("/rattil/report")
async def report_answer(body: ReportRequest, uid: str = Depends(get_current_uid)):
    """An answer of the assistant's that someone found wrong or harmful. See app/reports.py."""
    try:
        await asyncio.to_thread(reports.save, uid, body.question, body.answer, body.reason)
    except Exception:
        logger.exception("A report could not be kept")
        raise HTTPException(status_code=503, detail="Your report could not be sent just now. Try again in a moment.")
    return {"reported": True}
