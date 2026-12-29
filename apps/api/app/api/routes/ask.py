"""Ask (revamp D1): `POST /api/ask` and `GET /api/ask/status`, signed in.

One question, one answer, not streamed: the reply must pass the checks in
`services/ask/check.py` before it is shown. No history and no tools are sent,
and nothing about the user.

Two model calls a question (Slice L0): first `services/ask/understand.py`
reads the question alone and names the stock and the sources; then the
answer is written from the fetched items only. The daily limits count
questions, not calls. The stored answer row's token counts are both calls'.

Every outcome is a 200 with a status the app can show; only a missing
sign-in (401) or a malformed question (422) is not.

Off by default (`ASK_ENABLED`). Once on, each question that reaches the model
writes two rows: a `chat_conversations` row (`context_type="ask"`) holding the
question's `chat_messages` row, then the answer's row with the paragraph in
`content` and {status, used, picture} in `tool_results`. Kept as chat rows
are kept today: there is no clean-up job.

The model call is awaited on the event loop (no worker thread is held) with no
database connection checked out (trap 13); at most `ASK_MAX_CONCURRENT` wait
at once per process.
"""
from __future__ import annotations

import logging
import time
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional, Tuple
from urllib.parse import urlparse
from uuid import uuid4

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.config import get_settings
from app.db.session import SessionLocal, get_db
from app.models.chat import ChatConversation, ChatMessage
from app.models.user import User
from app.schemas.ask import AskAnswer, AskRequest, AskStatusView, UsedItem
from app.services.ask import check as checks
from app.services.ask import prompt
from app.services.ask import retrieve
from app.services.ask import understand
from app.services.llm_adapter import LLMAdapterError, get_llm_gateway

router = APIRouter(prefix="/api/ask", tags=["ask"])
_log = logging.getLogger("livermore.ask")

CONTEXT = "ask"
WINDOW = timedelta(hours=24)

# Questions waiting on the model in this process. A plain int, not an asyncio
# primitive (trap 22).
_in_flight = 0

MESSAGES = {
    "turned_off": "Ask isn't switched on yet.",
    "no_model": "Ask needs a language model, and none is configured on this server.",
    "busy": "Ask is busy right now. Try again in a moment.",
    "provider_failed": "The language model didn't answer. Try again in a minute.",
    "rejected": "Livermore couldn't check this answer against its sources, so it isn't shown.",
}


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _model() -> str:
    settings = get_settings()
    return settings.ask_model or settings.llm_model


def _model_configured() -> bool:
    return get_llm_gateway().is_enabled and bool(_model())


def _aware(moment: datetime) -> datetime:
    return moment if moment.tzinfo else moment.replace(tzinfo=timezone.utc)


# ── counting ─────────────────────────────────────────────────────────────────


def _user_questions(db: Session, user_id: str, now: datetime) -> List[datetime]:
    """When this user's Ask questions in the last 24 hours were asked, oldest
    first, leaving out those the provider failed to answer."""
    rows = (
        db.query(ChatMessage.created_at, ChatMessage.conversation_id)
        .join(ChatConversation, ChatConversation.id == ChatMessage.conversation_id)
        .filter(
            ChatConversation.user_id == user_id,
            ChatConversation.context_type == CONTEXT,
            ChatMessage.role == "user",
            ChatMessage.created_at >= now - WINDOW,
        )
        .all()
    )
    if not rows:
        return []
    failed = set()
    answers = (
        db.query(ChatMessage.conversation_id, ChatMessage.tool_results)
        .filter(ChatMessage.conversation_id.in_([r[1] for r in rows]), ChatMessage.role == "assistant")
        .all()
    )
    for conv_id, results in answers:
        if isinstance(results, dict) and results.get("status") == "provider_failed":
            failed.add(conv_id)
    return sorted(_aware(at) for at, conv in rows if conv not in failed)


def _all_questions(db: Session, now: datetime) -> int:
    """Every Ask question in the last 24 hours, provider failures included."""
    return (
        db.query(func.count(ChatMessage.id))
        .join(ChatConversation, ChatConversation.id == ChatMessage.conversation_id)
        .filter(
            ChatConversation.context_type == CONTEXT,
            ChatMessage.role == "user",
            ChatMessage.created_at >= now - WINDOW,
        )
        .scalar()
        or 0
    )


def _left(asked: List[datetime], cap: int) -> Tuple[int, Optional[datetime]]:
    left = max(cap - len(asked), 0)
    return left, (asked[0] + WINDOW if asked else None)


# ── writes ───────────────────────────────────────────────────────────────────


def _store_question(user_id: str, question: str, subject: retrieve.Subject, now: datetime) -> str:
    conv_id = str(uuid4())
    with SessionLocal() as db:
        db.add(ChatConversation(
            id=conv_id, user_id=user_id, anon_session_id=None, title="Ask",
            context_type=CONTEXT,
            context_payload={"symbol": subject.symbol, "sector": subject.sector_etf},
            created_at=now, updated_at=now,
        ))
        db.add(ChatMessage(
            id=str(uuid4()), conversation_id=conv_id, role="user", content=question,
            tokens_in=0, tokens_out=0, created_at=now,
        ))
        db.commit()
    return conv_id


def _store_answer(conv_id: str, answer: AskAnswer, tokens_in: int, tokens_out: int) -> None:
    with SessionLocal() as db:
        db.add(ChatMessage(
            id=str(uuid4()), conversation_id=conv_id, role="assistant", content=answer.paragraph,
            tool_results={
                "status": answer.status,
                "headline": answer.headline,
                "used": [u.model_dump() for u in answer.used],
                "picture": answer.picture.model_dump(mode="json") if answer.picture else None,
            },
            tokens_in=tokens_in, tokens_out=tokens_out, created_at=_now(),
        ))
        db.commit()


# ── routes ───────────────────────────────────────────────────────────────────


@router.get("/status", response_model=AskStatusView)
def ask_status(user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> AskStatusView:
    """Whether Ask is on, and how many questions this user has left. No model call."""
    settings = get_settings()
    asked = _user_questions(db, user.id, _now())
    left, resets_at = _left(asked, settings.ask_daily_cap)
    return AskStatusView(
        enabled=settings.ask_enabled,
        model_configured=_model_configured(),
        daily_cap=settings.ask_daily_cap,
        questions_left=left,
        resets_at=resets_at,
        provider_host=urlparse(settings.llm_base_url).hostname,
    )


@router.post("", response_model=AskAnswer)
async def ask(body: AskRequest, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> AskAnswer:
    global _in_flight
    settings = get_settings()
    now = _now()
    question = body.question.strip()
    if not question:
        raise HTTPException(status_code=422, detail="Ask a question.")
    if user.plan is None:  # pragma: no cover — healed at sign-in
        raise HTTPException(status_code=500, detail="User plan missing — please retry.")
    # Plain values: the session is closed before the model is awaited (trap 17).
    user_id: str = user.id
    tier: str = user.plan.tier

    def reply(status: str, **fields) -> AskAnswer:
        fields.setdefault("message", MESSAGES.get(status))
        return AskAnswer(status=status, as_of=_now(), **fields)

    if not settings.ask_enabled:
        return reply("turned_off")
    if not _model_configured():
        return reply("no_model")

    asked = _user_questions(db, user_id, now)
    left, resets_at = _left(asked, settings.ask_daily_cap)
    if left == 0:
        return reply("daily_cap", questions_left=0, resets_at=resets_at,
                     message=f"You've asked {settings.ask_daily_cap} questions in the last 24 hours.")
    if _all_questions(db, now) >= settings.ask_global_daily_cap:
        return reply("daily_cap", questions_left=left, resets_at=None,
                     message="Ask has answered as many questions as it can today. Try again tomorrow.")
    if _in_flight >= settings.ask_max_concurrent:
        return reply("busy", questions_left=left)

    _in_flight += 1
    started = time.monotonic()
    try:
        names = retrieve.company_names(db)
        db.close()  # no connection is held while the model reads the question (trap 13)
        gateway = get_llm_gateway()
        understood = await understand.understand(question, gateway, _model())
        if not understood.ok or understood.refused:
            _log.warning("ask_understand ok=%s refused=%s reason=%s", understood.ok, understood.refused,
                         understood.reason)
        subject = understand.subject_for(understood, question, body.symbol, names)
        sources = understand.sources_for(understood, subject)
        retrieval_started = time.monotonic()
        with SessionLocal() as read_db:
            stored = retrieve.read_stored(read_db, subject, retrieve._now())
        gathered = await retrieve.gather(subject, stored, retrieve.news_allowed_for(tier, subject.symbol), sources,
                                         metrics=understood.metrics)
        retrieval_ms = int((time.monotonic() - retrieval_started) * 1000)
        about = dict(symbol=subject.symbol, other_symbols=subject.other_symbols, sector=subject.sector_etf,
                     looked_at=gathered.looked_at)
        if not gathered.items:
            name = subject.symbol or subject.sector_etf or "the market"
            _timing("nothing_found", understood, retrieval_ms, 0, 0, 0, started, sources, gathered)
            return reply("nothing_found", questions_left=left,
                         message=f"Livermore has no recent news or price data for {name}.", **about)

        conv_id = _store_question(user_id, question, subject, now)
        model_started = time.monotonic()
        tokens_in = tokens_out = 0
        try:
            completion = await gateway.complete_json(
                messages=prompt.messages(question, gathered.items), model=_model(),
                max_completion_tokens=settings.ask_max_output_tokens,
                timeout_seconds=settings.ask_timeout_seconds,
            )
            tokens_in, tokens_out = completion.tokens_in, completion.tokens_out
            verdict = checks.check(completion.data, gathered.items)
        except LLMAdapterError as exc:
            verdict = checks.Verdict("provider_failed", reason=str(exc)[:200])
        model_ms = int((time.monotonic() - model_started) * 1000)

        counted = verdict.status != "provider_failed"
        answer = _answer(verdict, gathered, about, left - (1 if counted else 0), reply)
        _store_answer(conv_id, answer, understood.tokens_in + tokens_in, understood.tokens_out + tokens_out)
        if verdict.reason:
            _log.warning("ask_check status=%s reason=%s", verdict.status, verdict.reason)
        _timing(answer.status, understood, retrieval_ms, model_ms, tokens_in, tokens_out, started, sources, gathered)
        return answer
    finally:
        _in_flight -= 1


def _timing(status: str, understood: understand.Understood, retrieval_ms: int, model_ms: int,
            tokens_in: int, tokens_out: int, started: float, sources: List[str] = (),
            gathered: Optional[retrieve.Gathered] = None) -> None:
    """One line a question, at WARNING so production shows it (only three
    `livermore.*` loggers print INFO there). No question text, no user.
    `sources` are those fetched; `items` the item ids they gave (Slice M1:
    q1 and t1 among them); `metrics` the figures asked about."""
    items = ",".join(i.id for i in gathered.items) if gathered else ""
    _log.warning(
        "ask_timing status=%s total_ms=%s understand_ms=%s understand_tokens_in=%s understand_tokens_out=%s "
        "retrieval_ms=%s model_ms=%s tokens_in=%s tokens_out=%s sources=%s items=%s metrics=%s",
        status, int((time.monotonic() - started) * 1000), understood.ms, understood.tokens_in,
        understood.tokens_out, retrieval_ms, model_ms, tokens_in, tokens_out, ",".join(sources), items,
        ",".join(understood.metrics),
    )


def _answer(verdict: checks.Verdict, gathered: retrieve.Gathered, about: Dict, left: int, reply) -> AskAnswer:
    if verdict.status == "provider_failed":
        return reply("provider_failed", questions_left=left, **about)
    if verdict.status == "rejected":
        return reply("rejected", questions_left=left, **about)
    if verdict.status == "nothing_found":
        return reply("nothing_found", questions_left=left, message=verdict.paragraph, headline=verdict.headline,
                     **about)
    by_id = {item.id: item for item in gathered.items}
    ids = list(verdict.used)
    if gathered.picture_item and gathered.picture_item not in ids:
        ids.append(gathered.picture_item)
    used = [
        UsedItem(id=i, kind=by_id[i].kind, label=by_id[i].label, source=by_id[i].source,
                 date=by_id[i].date, url=by_id[i].url, shown_as_picture=(i == gathered.picture_item))
        for i in ids
    ]
    return reply("answered", message=gathered.note, headline=verdict.headline, paragraph=verdict.paragraph,
                 used=used,
                 picture=gathered.picture, questions_left=left, **about)
