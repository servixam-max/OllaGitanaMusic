import re
from datetime import date, datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import get_db
from app.core.security import require_api_token
from app.models.availability import BandAvailability
from app.models.event import BandEvent

router = APIRouter(prefix="/availability", tags=["Availability"])

DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
VALID_STATUSES = ("ocupado", "libre")


class AvailabilityCreateSchema(BaseModel):
    date_from: str = Field(..., examples=["2026-12-31"])
    date_to: Optional[str] = Field(None, examples=["2027-01-02"])
    status: str = Field(default="ocupado")
    note: Optional[str] = None


def _validate_date(value: str, field_name: str) -> date:
    raw = (value or "").strip()
    if not DATE_RE.match(raw):
        raise HTTPException(status_code=400, detail=f"{field_name} debe tener formato YYYY-MM-DD")
    try:
        return datetime.strptime(raw, "%Y-%m-%d").date()
    except ValueError:
        raise HTTPException(status_code=400, detail=f"{field_name} no es una fecha válida")


def format_block(block: BandAvailability) -> dict:
    return {
        "id": block.id,
        "date_from": block.date_from,
        "date_to": block.date_to,
        "status": block.status or "ocupado",
        "note": block.note,
    }


def _event_date_only(raw: Optional[str]):
    raw = (raw or "").strip()
    if not raw:
        return None
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        if dt.tzinfo is not None:
            dt = dt.astimezone(timezone.utc)
        return dt.date()
    except Exception:
        return None


@router.get("")
async def get_availability(db: AsyncSession = Depends(get_db)):
    """Bloques de disponibilidad y próximos bolsos (público, para la web de contratación)."""
    blocks_result = await db.execute(select(BandAvailability).order_by(BandAvailability.date_from))
    blocks = blocks_result.scalars().all()

    events_result = await db.execute(select(BandEvent))
    events = events_result.scalars().all()

    today = date.today()
    upcoming = []
    for event in events:
        ev_date = _event_date_only(event.event_date)
        if ev_date is None or ev_date < today:
            continue
        upcoming.append({
            "id": event.id,
            "name": event.name,
            "event_date": event.event_date,
            "location": event.location,
            "_sort": ev_date,
        })
    upcoming.sort(key=lambda e: e["_sort"])
    for item in upcoming:
        item.pop("_sort", None)

    return {
        "blocks": [format_block(b) for b in blocks],
        "events": upcoming,
    }


@router.post("")
async def create_availability(
    payload: AvailabilityCreateSchema,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    """Añade un bloque de disponibilidad/ocupación (requiere token)."""
    date_from = _validate_date(payload.date_from, "date_from")
    date_to_str: Optional[str] = None
    if payload.date_to:
        date_to = _validate_date(payload.date_to, "date_to")
        if date_to < date_from:
            raise HTTPException(status_code=400, detail="date_to no puede ser anterior a date_from")
        date_to_str = payload.date_to.strip()

    status = (payload.status or "ocupado").strip().lower()
    if status not in VALID_STATUSES:
        raise HTTPException(status_code=400, detail="status debe ser 'ocupado' o 'libre'")

    block = BandAvailability(
        date_from=payload.date_from.strip(),
        date_to=date_to_str,
        status=status,
        note=(payload.note.strip() if payload.note else None) or None,
    )
    db.add(block)
    await db.commit()
    await db.refresh(block)
    return format_block(block)


@router.delete("/{block_id}")
async def delete_availability(
    block_id: str,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    block = await db.get(BandAvailability, block_id)
    if not block:
        raise HTTPException(status_code=404, detail="Bloque de disponibilidad no encontrado")
    await db.delete(block)
    await db.commit()
    return {"message": "Bloque eliminado", "id": block_id}
