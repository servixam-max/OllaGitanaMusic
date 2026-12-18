import json
from datetime import datetime, timedelta, timezone
from typing import List, Optional
from pydantic import BaseModel, Field
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import Response
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select

from app.core.database import get_db
from app.core.prefix import get_forwarded_prefix
from app.core.qr import make_qr_png
from app.core.security import require_api_token
from app.models.event import BandEvent

router = APIRouter(prefix="/events", tags=["Events & Setlists"])

class SetlistItemSchema(BaseModel):
    id: Optional[int] = None
    title: str
    artist: str
    notes: Optional[str] = None

class EventCreateSchema(BaseModel):
    name: str = Field(..., examples=["Concierto Chiringuito El Sol"])
    event_date: str = Field(..., examples=["2026-10-24T21:00:00"])
    location: Optional[str] = Field(None, examples=["Málaga"])
    notes: Optional[str] = Field(None, examples=["Prueba de sonido 19:30"])
    setlist: List[SetlistItemSchema] = Field(default_factory=list)
    ticket_url: Optional[str] = None
    merch_url: Optional[str] = None
    tip_url: Optional[str] = None
    fee: Optional[str] = None
    contact: Optional[str] = None

class EventUpdateSchema(BaseModel):
    name: Optional[str] = None
    event_date: Optional[str] = None
    location: Optional[str] = None
    notes: Optional[str] = None
    setlist: Optional[List[SetlistItemSchema]] = None
    ticket_url: Optional[str] = None
    merch_url: Optional[str] = None
    tip_url: Optional[str] = None
    fee: Optional[str] = None
    contact: Optional[str] = None

def _parse_setlist(event: BandEvent) -> list:
    try:
        return json.loads(event.setlist_json) if event.setlist_json else []
    except Exception:
        return []

def format_event(event: BandEvent) -> dict:
    setlist = _parse_setlist(event)
    return {
        "id": event.id,
        "name": event.name,
        "event_date": event.event_date,
        "location": event.location,
        "notes": event.notes,
        "setlist": setlist,
        "ticket_url": event.ticket_url,
        "merch_url": event.merch_url,
        "tip_url": event.tip_url,
        "fee": event.fee,
        "contact": event.contact,
        "created_at": event.created_at.isoformat() if event.created_at else None
    }


# ---------------------------------------------------------------- Calendario ICS

def _parse_event_dt(raw: Optional[str]) -> Optional[datetime]:
    raw = (raw or "").strip()
    if not raw:
        return None
    try:
        normalized = raw.replace("Z", "+00:00")
        dt = datetime.fromisoformat(normalized)
    except Exception:
        return None
    if dt.tzinfo is not None:
        # Hora local flotante: descartamos la zona (se asume la del evento)
        dt = dt.replace(tzinfo=None)
    return dt


def _ics_escape(value: str) -> str:
    text = str(value or "")
    text = text.replace("\\", "\\\\")
    text = text.replace(";", r"\;")
    text = text.replace(",", r"\,")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    text = text.replace("\n", r"\n")
    return text


def _ics_fold(line: str) -> str:
    """Pliega líneas largas a 75 octetos como pide RFC 5545."""
    raw = line.encode("utf-8")
    if len(raw) <= 75:
        return line
    chunks = []
    first = True
    while raw:
        limit = 75 if first else 74
        cut = raw[:limit]
        # No partir a mitad de un carácter UTF-8
        while cut:
            try:
                chunk = cut.decode("utf-8")
                break
            except UnicodeDecodeError:
                cut = cut[:-1]
        else:
            break
        chunks.append(chunk if first else " " + chunk)
        raw = raw[len(cut):]
        first = False
    return "\r\n".join(chunks)


def _event_vevent(event: BandEvent, now_utc: datetime) -> str:
    raw_date = (event.event_date or "").strip()
    all_day = bool(raw_date) and "T" not in raw_date and " " not in raw_date
    dt = _parse_event_dt(raw_date)

    lines = ["BEGIN:VEVENT", f"UID:{event.id}@ollagitana", f"DTSTAMP:{now_utc.strftime('%Y%m%dT%H%M%SZ')}"]

    if dt is not None and all_day:
        dt_end = dt + timedelta(days=1)
        lines.append(f"DTSTART;VALUE=DATE:{dt.strftime('%Y%m%d')}")
        lines.append(f"DTEND;VALUE=DATE:{dt_end.strftime('%Y%m%d')}")
    elif dt is not None:
        dt_end = dt + timedelta(hours=2)
        lines.append(f"DTSTART:{dt.strftime('%Y%m%dT%H%M%S')}")
        lines.append(f"DTEND:{dt_end.strftime('%Y%m%dT%H%M%S')}")
    else:
        # Fecha no parseable: evento sin hora con la fecha en el texto
        lines.append(f"DTSTART:{now_utc.strftime('%Y%m%dT%H%M%S')}")
        lines.append(f"DTEND:{(now_utc + timedelta(hours=2)).strftime('%Y%m%dT%H%M%S')}")

    lines.append(f"SUMMARY:{_ics_escape(event.name)}")
    if event.location:
        lines.append(f"LOCATION:{_ics_escape(event.location)}")

    desc_parts = []
    if event.notes:
        desc_parts.append(event.notes)
    setlist = _parse_setlist(event)
    if setlist:
        desc_parts.append("Setlist:")
        for idx, item in enumerate(setlist, start=1):
            title = item.get("title", "") if isinstance(item, dict) else str(item)
            artist = item.get("artist", "") if isinstance(item, dict) else ""
            desc_parts.append(f"{idx}. {title} — {artist}".rstrip(" —"))
    description = "\n".join(desc_parts)
    if description:
        lines.append(f"DESCRIPTION:{_ics_escape(description)}")

    lines.append("END:VEVENT")
    return "\r\n".join(lines)


def _build_calendar(events: List[BandEvent]) -> str:
    now_utc = datetime.now(timezone.utc)
    parts = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Olla Gitana Music//API v1.5//ES",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
        "X-WR-CALNAME:Olla Gitana",
    ]
    for event in events:
        parts.extend(_event_vevent(event, now_utc).split("\r\n"))
    parts.append("END:VCALENDAR")
    body = "\r\n".join(_ics_fold(line) for line in parts) + "\r\n"
    return body


@router.get("/calendar.ics")
async def events_calendar(db: AsyncSession = Depends(get_db)):
    """Calendario ICS con todos los eventos de la banda."""
    result = await db.execute(select(BandEvent))
    events = list(result.scalars().all())
    events.sort(key=lambda e: (_parse_event_dt(e.event_date) or datetime.max))
    return Response(content=_build_calendar(events), media_type="text/calendar; charset=utf-8")


@router.get("/{event_id}/calendar.ics")
async def event_calendar(event_id: str, db: AsyncSession = Depends(get_db)):
    """Calendario ICS con un único evento."""
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")
    return Response(content=_build_calendar([event]), media_type="text/calendar; charset=utf-8")


@router.get("/{event_id}/qr.png")
async def event_qr(
    event_id: str,
    request: Request,
    size: int = Query(360, ge=120, le=1200),
    db: AsyncSession = Depends(get_db),
):
    """QR PNG del enlace público de la página del bolo."""
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")
    prefix = get_forwarded_prefix(request)
    link = f"{prefix}/public/gig/{event.id}"
    return Response(content=make_qr_png(link, size=size), media_type="image/png")


@router.get("")
async def list_events(db: AsyncSession = Depends(get_db)):
    """
    Lista todos los eventos de la banda.

    Ordena por proximidad real: primero el próximo bolo (el más cercano en el
    futuro) y después el resto por fecha ascendente, con los ya celebrados al
    final. Así el evento de hoy siempre aparece arriba sin hacer scroll.
    """
    query = select(BandEvent)
    result = await db.execute(query)
    events = result.scalars().all()

    now = datetime.now(timezone.utc).replace(tzinfo=None)

    def parse_date(event: BandEvent) -> datetime:
        raw = (event.event_date or "").strip()
        if not raw:
            return datetime.max
        try:
            normalized = raw.replace("Z", "+00:00")
            dt = datetime.fromisoformat(normalized)
            if dt.tzinfo is not None:
                dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
            return dt
        except Exception:
            return datetime.max

    def sort_key(event: BandEvent):
        dt = parse_date(event)
        # 0 = futuros (más cercano primero), 1 = pasados (más reciente primero), 2 = sin fecha
        if dt == datetime.max:
            return (2, 0.0)
        if dt >= now:
            return (0, (dt - now).total_seconds())
        return (1, (now - dt).total_seconds())

    ordered = sorted(events, key=sort_key)
    return [format_event(e) for e in ordered]

@router.post("")
async def create_event(
    payload: EventCreateSchema,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    """
    Crea un nuevo evento con su setlist inicial.
    """
    setlist_json = json.dumps([item.model_dump() for item in payload.setlist])
    event = BandEvent(
        name=payload.name,
        event_date=payload.event_date,
        location=payload.location,
        notes=payload.notes,
        setlist_json=setlist_json,
        ticket_url=payload.ticket_url,
        merch_url=payload.merch_url,
        tip_url=payload.tip_url,
        fee=payload.fee,
        contact=payload.contact,
    )
    db.add(event)
    await db.commit()
    await db.refresh(event)
    return format_event(event)

@router.get("/{event_id}")
async def get_event(event_id: str, db: AsyncSession = Depends(get_db)):
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")
    return format_event(event)

@router.put("/{event_id}")
async def update_event(
    event_id: str,
    payload: EventUpdateSchema,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")

    if payload.name is not None:
        event.name = payload.name
    if payload.event_date is not None:
        event.event_date = payload.event_date
    if payload.location is not None:
        event.location = payload.location
    if payload.notes is not None:
        event.notes = payload.notes
    if payload.setlist is not None:
        event.setlist_json = json.dumps([item.model_dump() for item in payload.setlist])
    if payload.ticket_url is not None:
        event.ticket_url = payload.ticket_url
    if payload.merch_url is not None:
        event.merch_url = payload.merch_url
    if payload.tip_url is not None:
        event.tip_url = payload.tip_url
    if payload.fee is not None:
        event.fee = payload.fee
    if payload.contact is not None:
        event.contact = payload.contact

    await db.commit()
    await db.refresh(event)
    return format_event(event)

@router.delete("/{event_id}")
async def delete_event(
    event_id: str,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")

    await db.delete(event)
    await db.commit()
    return {"message": "Evento eliminado correctamente"}
