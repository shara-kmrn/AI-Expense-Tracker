from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Query, Request, Response
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from sqlalchemy import delete, func, select, text, update

from app import assistant_openai
from app.api.v1.auth import PrivateRoute
from app.assistant_context import facts
from app.assistant_models import Conversation, Message
from app.auth.dependencies import Database
from app.auth.errors import AuthError
from app.preferences import Owner

router = APIRouter(prefix="/assistant/conversations", tags=["assistant"], route_class=PrivateRoute)


class Question(BaseModel):
    model_config = ConfigDict(extra="forbid")
    content: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=600,
                                             pattern=r"^[^\x00-\x08\x0b-\x1f]+$")]
    expected_turns: int = Field(strict=True, ge=0, le=50)


class Chat(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    updated_at: datetime
    turns: int


class ChatPage(BaseModel):
    items: list[Chat]
    next_offset: int | None


class Entry(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    role: Literal["user", "assistant"]
    content: str
    created_at: datetime


class History(BaseModel):
    items: list[Entry]


def owned(owner, chat):
    return (Conversation.id == chat, Conversation.user_id == owner)


def get_chat(db, owner, chat):
    row = db.scalar(select(Conversation).where(*owned(owner, chat)))
    if row is None:
        raise AuthError(404, "Conversation not found")
    return row


@router.post("", status_code=201)
def create(owner: Owner, db: Database) -> Chat:
    row = Conversation(user_id=owner.id)
    db.add(row)
    db.flush()
    result = Chat.model_validate(row)
    db.commit()
    return result


@router.get("")
def listing(owner: Owner, db: Database, limit: Annotated[int, Query(ge=1, le=50)] = 20,
            offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0) -> ChatPage:
    rows = db.scalars(select(Conversation).where(Conversation.user_id == owner.id)
                      .order_by(Conversation.updated_at.desc(), Conversation.id).offset(offset).limit(limit + 1)).all()
    return ChatPage(items=rows[:limit], next_offset=offset + limit if len(rows) > limit else None)


@router.delete("/{chat}", status_code=204)
def remove(chat: UUID, owner: Owner, db: Database):
    if not db.execute(delete(Conversation).where(*owned(owner.id, chat))).rowcount:
        raise AuthError(404, "Conversation not found")
    db.commit()
    return Response(status_code=204)


@router.get("/{chat}/messages")
def history(chat: UUID, owner: Owner, db: Database) -> History:
    get_chat(db, owner.id, chat)
    rows = db.scalars(select(Message).where(Message.conversation_id == chat).order_by(Message.position)).all()
    return History(items=rows)


@router.post("/{chat}/messages", status_code=201)
def send(chat: UUID, data: Question, request: Request, owner: Owner, db: Database) -> History:
    uid = owner.id
    turns = get_chat(db, uid, chat).turns
    if turns != data.expected_turns or turns >= 50:
        raise AuthError(409, "Reload history or start a new conversation")
    if not request.app.state.assistant_limiter.allow(str(uid)):
        raise AuthError(429, "Try again in a minute")
    prior = db.scalars(select(Message.content).where(Message.conversation_id == chat, Message.role == "user")
                       .order_by(Message.position.desc()).limit(2)).all()
    db.rollback()
    settings = request.app.state.settings
    plan = assistant_openai.interpret(settings, [*reversed(prior), data.content])
    db.execute(text("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY"))
    lines = facts(db, uid, plan.topic, plan.period, data.content)
    db.rollback()
    answer = assistant_openai.explain(settings, plan, lines)
    # Reject stale replies after concurrent sends or deletion.
    changed = db.execute(update(Conversation).where(*owned(uid, chat), Conversation.turns == turns)
                         .values(turns=turns + 1, updated_at=func.now()))
    if not changed.rowcount:
        raise AuthError(409, "Reload history")
    entries = [Message(conversation_id=chat, position=2 * turns + i, role=role, content=content)
               for i, (role, content) in enumerate([("user", data.content), ("assistant", answer)])]
    db.add_all(entries)
    db.flush()
    result = History(items=entries)
    db.commit()
    return result
