"""Endpoints públicos (sin token) para la web de contratación y peticiones de canciones."""
from typing import Optional

from fastapi import APIRouter, Depends
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import get_db
from app.models.booking import BookingRequest
from app.models.song_request import SongRequest

router = APIRouter(prefix="/public", tags=["Public API"])


class BookingCreateSchema(BaseModel):
    name: str = Field(..., min_length=1, max_length=120)
    contact: str = Field(..., min_length=1, max_length=160)
    event_date: Optional[str] = Field(None, max_length=50)
    location: Optional[str] = Field(None, max_length=200)
    message: Optional[str] = Field(None, max_length=2000)
    website: Optional[str] = Field(None, max_length=500, description="Honeypot anti-spam")

    @field_validator("name", "contact")
    @classmethod
    def _strip_required(cls, v: str) -> str:
        v = (v or "").strip()
        if not v:
            raise ValueError("campo obligatorio")
        return v

    @field_validator("event_date", "location", "message", "website")
    @classmethod
    def _strip_optional(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        v = v.strip()
        return v or None


class SongRequestCreateSchema(BaseModel):
    event_id: Optional[str] = Field(None, max_length=64)
    title: str = Field(..., min_length=1, max_length=255)
    artist: Optional[str] = Field(None, max_length=255)
    requester: Optional[str] = Field(None, max_length=120)

    @field_validator("title")
    @classmethod
    def _strip_title(cls, v: str) -> str:
        v = (v or "").strip()
        if not v:
            raise ValueError("campo obligatorio")
        return v

    @field_validator("event_id", "artist", "requester")
    @classmethod
    def _strip_optional(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        v = v.strip()
        return v or None


@router.post("/booking", status_code=201)
async def create_booking(payload: BookingCreateSchema, db: AsyncSession = Depends(get_db)):
    """
    Solicitud pública de contratación. Lleva honeypot: si `website` viene relleno
    se responde 200 {ok:true} sin guardar nada.
    """
    if payload.website:
        return JSONResponse({"ok": True}, status_code=200)

    booking = BookingRequest(
        name=payload.name,
        contact=payload.contact,
        event_date=payload.event_date,
        location=payload.location,
        message=payload.message,
        status="nuevo",
    )
    db.add(booking)
    await db.commit()
    await db.refresh(booking)
    return JSONResponse({"ok": True, "id": booking.id}, status_code=201)


@router.post("/song-request", status_code=201)
async def create_song_request(payload: SongRequestCreateSchema, db: AsyncSession = Depends(get_db)):
    """Petición pública de una canción desde la página de un bolo."""
    req = SongRequest(
        event_id=payload.event_id,
        title=payload.title,
        artist=payload.artist,
        requester=payload.requester,
        status="nueva",
    )
    db.add(req)
    await db.commit()
    await db.refresh(req)
    return JSONResponse({"ok": True, "id": req.id}, status_code=201)
